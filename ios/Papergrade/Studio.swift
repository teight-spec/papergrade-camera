import SwiftUI
import UIKit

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
    @StateObject private var journey = StudioJourney(archive: NegativeArchive.shared)
    @State private var recipe = Recipe()
    @State private var restoredFinder = false
    @State private var finderTouched = false
    @State private var notice: StudioNotice?

    private var light: Bool { !journey.isCamera }
    var body: some View {
        ZStack {
            (light ? Ink.paper : Ink.black).ignoresSafeArea()
            switch journey.route {
            case .camera:
                CameraScreen(rig: rig, recipe: Binding(get: { recipe }, set: { finderTouched = true; recipe = $0 }),
                    count: journey.negatives.count, loadingInventory: journey.inventoryPending,
                    exposure: journey.exposure, recent: journey.recent,
                    emptyRecent: journey.emptyRecentDescription, openSheet: journey.openSheet,
                    openRecent: { _ = journey.openRecent($0) }, shutter: shoot)
            case .sheet:
                ContactSheet(items: journey.negatives, unreadable: journey.unreadable,
                    loading: journey.loading, loadError: journey.archiveError,
                    back: journey.backFromSheet, retry: { Task { await journey.refresh(force: true) } },
                    open: { _ = journey.openFromSheet($0.id) }, remove: remove)
            case let .printRoom(visit):
                PrintRoom(negative: visit.negative, origin: visit.origin) { updated in
                    journey.finish(visit, with: updated)
                } showNotice: { notice = $0 }
                .id(visit.id)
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
            await journey.refresh()
        }
        .task(id: journey.route == .sheet) {
            if journey.route == .sheet { await journey.refresh() }
        }
        .task(id: journey.thumbnailRequest) {
            if let request = journey.thumbnailRequest { await journey.loadThumbnail(request) }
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
            if phase == .active { Task { await journey.refresh() } }
        }
        .onChange(of: journey.route) { _ in reconcileCamera() }
        .onChange(of: recipe) { rig.select($0) }
        .alert(notice?.title ?? "", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } }), presenting: notice) { n in
            if n.settings {
                Button("打开设置") { openSystemSettings() }
                Button("返回", role: .cancel) {}
            } else {
                Button("好", role: .cancel) {}
            }
        } message: { n in
            Text(n.detail)
        }
    }

    private func reconcileCamera() { rig.setPresenting(restoredFinder && journey.isCamera && scene == .active) }
    private func shoot() {
        guard let ticket = journey.beginExposure() else { return }
        rig.expose { result in
            switch result {
            case let .failure(error):
                journey.exposureFailed(ticket, detail: (error as? StudioError)?.errorDescription ?? "未取得照片，请重试。")
            case let .success(shot):
                Task { @MainActor in
                    if let n = await journey.commit(shot, for: ticket) {
                        rig.nextExposure()
                        if scene == .active {
                            UIAccessibility.post(notification: .announcement, argument: "底片 \(n.number) 已入册。")
                        }
                    }
                }
            }
        }
    }
    private func remove(_ id: UUID) {
        Task { @MainActor in
            do { try await journey.remove(id) }
            catch { notice = StudioNotice(title: "未能删除", detail: "没有更改其他底片。请刷新印样后重试。") }
        }
    }

}

func openSystemSettings() {
    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
}
