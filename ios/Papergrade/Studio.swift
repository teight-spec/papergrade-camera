import SwiftUI
import UIKit

private enum Place { case camera, sheet, printRoom }
struct StudioNotice: Identifiable {
    let id = UUID()
    let title: String
    let detail: String
    var settings = false
}

@main
struct PapergradeApp: App {
    var body: some Scene {
        WindowGroup {
            #if DEBUG
            // Native integration tests create private temporary archives and do not ask for camera access.
            if ProcessInfo.processInfo.environment["PAPERGRADE_UNIT_TEST_HOST"] == "1" { Color.clear }
            else { Studio() }
            #else
            Studio()
            #endif
        }
    }
}

struct Studio: View {
    @Environment(\.scenePhase) private var scene
    @StateObject private var rig = CaptureRig()
    @State private var place: Place = .camera
    @State private var recipe = Recipe()
    @State private var restoredFinder = false
    @State private var finderTouched = false
    @State private var negatives: [Negative] = []
    @State private var selected: Negative?
    @State private var missingCount = 0
    @State private var loading = true
    @State private var archiveError: String?
    @State private var archiving = false
    @State private var notice: StudioNotice?
    @State private var revision: UInt64 = 0

    private var light: Bool { place != .camera }
    var body: some View {
        ZStack {
            (light ? Ink.paper : Ink.black).ignoresSafeArea()
            switch place {
            case .camera:
                CameraScreen(rig: rig, recipe: Binding(get: { recipe }, set: { finderTouched = true; recipe = $0 }), count: negatives.count, archiving: archiving,
                             openSheet: { place = .sheet }, shutter: shoot)
            case .sheet:
                ContactSheet(items: negatives, unreadable: missingCount, loading: loading, loadError: archiveError,
                             back: { place = .camera }, retry: { Task { await refresh() } },
                             open: { selected = $0; place = .printRoom }, remove: remove)
            case .printRoom:
                if let selected {
                    PrintRoom(negative: selected) { updated in
                        replace(updated); self.selected = nil; place = .sheet
                    } showNotice: { notice = $0 }
                    .id(selected.id)
                }
            }
        }
        .background { OrientationBeacon { rig.interface($0) } }
        .preferredColorScheme(light ? .light : .dark)
        .tint(light ? Ink.darkRed : Ink.paper)
        .task {
            if !restoredFinder {
                let saved = (try? await NegativeArchive.shared.finderPreferences()) ?? Recipe()
                // Do not replace a choice made while the tiny preference file was being read.
                if !finderTouched { recipe = saved }
                restoredFinder = true
                rig.select(recipe); reconcileCamera()
            }
            try? await NegativeArchive.shared.cleanStaging()
            await refresh()
        }
        .task(id: restoredFinder ? recipe : nil) {
            let choice = recipe
            guard restoredFinder else { return }
            do {
                try await NegativeArchive.shared.rememberFinder(choice)
            } catch {
                if !Task.isCancelled && finderTouched {
                    notice = StudioNotice(title: "未能记住调配", detail: "本次取景不受影响。下次打开时可能不会保留这些选择。")
                }
            }
        }
        .onAppear { reconcileCamera() }
        .onChange(of: scene) { phase in
            reconcileCamera()
            if phase == .active { Task { await refresh() } }
        }
        .onChange(of: place) { _ in reconcileCamera() }
        .onChange(of: recipe) { rig.select($0) }
        .alert(item: $notice) { n in
            if n.settings { return Alert(title: Text(n.title), message: Text(n.detail),
                primaryButton: .default(Text("打开设置")) { openSystemSettings() }, secondaryButton: .cancel(Text("返回"))) }
            return Alert(title: Text(n.title), message: Text(n.detail), dismissButton: .default(Text("好")))
        }
    }

    private func reconcileCamera() { rig.setPresenting(restoredFinder && place == .camera && scene == .active) }
    private func refresh() async {
        revision &+= 1; let request = revision
        do {
            let inventory = try await NegativeArchive.shared.inventory()
            guard revision == request else { return }
            negatives = inventory.negatives; missingCount = inventory.unreadable; archiveError = nil
        } catch {
            if revision == request { archiveError = "未能打开底片册。请检查设备储存或解锁后重试。"; loading = false }
        }
        if revision == request { loading = false }
    }
    private func replace(_ n: Negative) {
        revision &+= 1; negatives.removeAll { $0.id == n.id }; negatives.append(n); negatives.sort { $0.date > $1.date }; loading = false
    }
    private func shoot() {
        guard !archiving else { return }; archiving = true
        rig.expose { result in
            switch result {
            case let .failure(error):
                archiving = false
                notice = StudioNotice(title: "曝光未完成", detail: (error as? StudioError)?.errorDescription ?? "未取得照片。请重试。")
            case let .success(shot):
                Task { @MainActor in
                    do {
                        let n = try await NegativeArchive.shared.expose(jpeg: shot.bytes, recipe: shot.recipe, seed: shot.seed)
                        replace(n); rig.nextExposure(); selected = n; archiving = false; place = .printRoom
                        UIAccessibility.post(notification: .announcement, argument: "底片已存入接触印样。")
                    } catch {
                        archiving = false
                        notice = StudioNotice(title: "底片未能入册", detail: (error as? StudioError)?.errorDescription ?? "请检查设备空间，再次曝光。")
                    }
                }
            }
        }
    }
    private func remove(_ id: UUID) {
        Task { @MainActor in
            do { try await NegativeArchive.shared.delete(id); revision &+= 1; negatives.removeAll { $0.id == id } }
            catch { notice = StudioNotice(title: "未能删除", detail: "没有更改其他底片。请刷新印样后重试。") }
        }
    }
}

func openSystemSettings() {
    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
}
