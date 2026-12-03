import SwiftUI
import UIKit

struct CameraScreen: View {
    @ObservedObject var rig: CaptureRig
    @Binding var recipe: Recipe
    let count: Int
    var loadingInventory = false
    let exposure: ExposurePhase
    let recent: RecentNegative?
    let emptyRecent: String
    let openSheet: () -> Void
    let openRecent: (UUID) -> Void
    let shutter: () -> Void
    private var archiving: Bool { exposure.busy }
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { g in
            if typeSize.isAccessibilitySize {
                scrolling(in: g.size)
            } else if g.size.width > g.size.height {
                HStack(spacing: 18) {
                    finder.frame(maxWidth: .infinity, maxHeight: .infinity)
                    ViewThatFits(in: .vertical) {
                        landscapeControls
                        ScrollView { landscapeControls }
                    }.frame(width: min(315, g.size.width*0.43))
                }.padding(14)
            } else {
                CameraPortrait(heading: heading, finder: finder, station: station) { scrolling(in: g.size) }
            }
        }
        .onChange(of: exposure) { phase in
            if case let .failed(detail) = phase {
                UIAccessibility.post(notification: .announcement, argument: detail)
            }
        }
        .onChange(of: rig.meterNote) { note in
            if let note {
                UIAccessibility.post(notification: .announcement, argument: note)
            }
        }
    }

    private var landscapeControls: some View {
        VStack(alignment: .leading, spacing: 9) {
            heading; station
        }.fixedSize(horizontal: false, vertical: true)
    }

    private func scrolling(in viewport: CGSize) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                heading
                finder.frame(height: min(330, max(160, viewport.height*0.38)))
                station
            }.padding(.horizontal, 18).padding(.vertical, 10)
                .frame(maxWidth: 840).frame(maxWidth: .infinity)
        }
    }

    private var heading: some View {
        CameraHeader(count: count, loading: loadingInventory, busy: archiving, openSheet: openSheet)
    }
    private var finder: some View {
        ZStack {
            Ink.black
            FinderGlass(feed: rig.feed, mode: rig.mode, canMeter: meterEnabled,
                        retry: { rig.setPresenting(true, force: true) }, center: rig.centerMeter,
                        tapped: rig.tapMeter)
        }
        .overlay { Rectangle().strokeBorder(Ink.paper.opacity(0.18), lineWidth: 1) }
    }
    private var station: some View {
        VStack(spacing: 11) {
            HStack {
                if let status = exposure.text {
                    HStack(spacing: 6) {
                        if archiving { ProgressView().controlSize(.small).tint(Ink.secondary).accessibilityHidden(true) }
                        Text(status).font(.caption).foregroundStyle(Ink.secondary)
                    }.accessibilityElement(children: .combine)
                } else if rig.differentFrameRatio && rig.mode == .ready {
                    Text("取景与底片比例不同，底片保留完整画面").font(.caption).foregroundStyle(Ink.secondary)
                } else {
                    Text("\(Recipe.filters[recipe.filter]) · \(recipe.grain == 0 ? "无颗粒" : Recipe.grains[recipe.grain])")
                        .font(.caption).foregroundStyle(Ink.secondary)
                }
                Spacer()
                if !rig.evValues.isEmpty {
                    Menu {
                        ForEach(rig.evValues, id: \.self) { stop in
                            Button { rig.setBias(stop) } label: {
                                if abs(rig.exposureBias-stop) < 0.025 { Label(evLabel(stop), systemImage: "checkmark") }
                                else { Text(evLabel(stop)) }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "plusminus").accessibilityHidden(true)
                            Text(rig.applyingBias ? "EV …" : evLabel(rig.exposureBias)).monospacedDigit()
                            Image(systemName: "chevron.down").font(.caption2).accessibilityHidden(true)
                        }.font(.subheadline).foregroundStyle(Ink.paper)
                            .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                    }.disabled(archiving || rig.applyingBias || rig.mode != .ready)
                    .accessibilityLabel("相机曝光补偿")
                    .accessibilityValue(rig.applyingBias ? "正在调整曝光" : evLabel(rig.exposureBias))
                }
            }
            if let note = rig.meterNote {
                Text(note).font(.caption).foregroundStyle(Ink.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
            ChoiceRail(title: "相纸", values: Recipe.papers, selection: recipe.paper, light: false) { recipe.paper = $0 }
                .disabled(archiving)
            Rectangle().fill(Ink.secondary.opacity(0.26)).frame(height: 1).accessibilityHidden(true)
            CameraShutterRow(
                recent: CameraRecentButton(recent: recent, emptyDescription: emptyRecent, busy: archiving, openRecent: openRecent),
                settings: settings, canShoot: canShoot, shutter: shutter)
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.14), value: rig.meterNote)
    }

    private var settings: some View {
        Menu {
            if rig.canCenter {
                Button { rig.centerMeter() } label: { Label("重新以中央为准", systemImage: "scope") }
                    .disabled(!meterEnabled)
            }
            Section("滤镜") { ForEach(Recipe.filters.indices, id: \.self) { i in
                Button { recipe.filter = i } label: { if i == recipe.filter { Label(Recipe.filters[i], systemImage: "checkmark") } else { Text(Recipe.filters[i]) } }
            } }
            Section("颗粒") { ForEach(Recipe.grains.indices, id: \.self) { i in
                Button { recipe.grain = i } label: { if i == recipe.grain { Label(Recipe.grains[i], systemImage: "checkmark") } else { Text(Recipe.grains[i]) } }
            } }
        } label: { CameraRecipeLabel()
        }.disabled(archiving).accessibilityIdentifier("camera.recipe")
            .accessibilityLabel("配方，调配滤镜与颗粒").accessibilityValue("\(Recipe.filters[recipe.filter])，\(Recipe.grains[recipe.grain])")
    }
    private func evLabel(_ value: Float) -> String {
        if abs(value) < 0.005 { return "0 EV" }
        return value.formatted(.number.precision(.fractionLength(0...2)).sign(strategy: .always())) + " EV"
    }
    private var canShoot: Bool { rig.mode == .ready && rig.hasMatchingFrame && !rig.applyingBias && !archiving }
    private var meterEnabled: Bool { canShoot && rig.canCenter }
}
