import QuartzCore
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

private struct FinderGlass: View {
    @ObservedObject var feed: FinderFeed
    let mode: CameraMode
    let canMeter: Bool
    let retry: () -> Void
    let center: () -> Void
    let tapped: (FinderTap, UIInterfaceOrientation) -> Void
    @State private var waited = false
    var body: some View {
        Group {
            switch mode {
            case .ready, .shooting:
                if let image = feed.image {
                    if canMeter {
                        liveImage(image)
                            .accessibilityAction(named: Text("以中央对焦或测光"), center)
                    } else { liveImage(image) }
                } else if feed.stalled {
                    status("取景画面已暂停", "等待新的相机画面。", action: mode == .ready ? "重新取景" : nil, retry)
                } else if waited {
                    status("取景尚未就绪", "尚未收到相机画面。可重试，也可查看已有底片。", action: "重新取景", retry)
                } else { opening("正在取景") }
            case .blocked:
                status("相机权限未开启", "可先查看接触印样；要拍摄，请在「设置」中允许使用相机。", action: "打开设置", openSystemSettings)
            case .restricted:
                status("相机使用受限", "系统限制了相机权限。已有底片仍可查看、冲印。")
            case .noCamera:
                status("未找到后置相机", "需要有后置相机的 iPhone 才能曝光。没有实拍时，印样册保持空白。", action: "重新检查", retry)
            case .interrupted:
                status("相机暂时被占用", "中断结束后会恢复取景。", action: "重新取景", retry)
            case let .failed(detail):
                status("取景器已暂停", detail, action: "重试", retry)
            case .requesting: opening("等待相机许可")
            default: opening("正在打开取景器")
            }
        }
        .task(id: mode) {
            waited = false
            guard mode == .ready else { return }
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            if !Task.isCancelled { waited = true }
        }
    }
    private func liveImage(_ image: CGImage) -> some View {
        GeometryReader { g in
            if let rect = FinderGeometry.fit(bitmap: CGSize(width: image.width, height: image.height), in: g.size) {
                Image(decorative: image, scale: 1).resizable()
                    .frame(width: rect.width, height: rect.height)
                    .overlay {
                        if canMeter, let basis = feed.meter, let stamp = feed.stamp {
                            let selection = feed.mark.flatMap { $0.tap.viewport == g.size ? $0 : nil }
                            FinderTouchPlane(mark: selection) { unit, orientation in
                                tapped(FinderTap(unit: unit, viewport: g.size, basis: basis, stamp: stamp), orientation)
                            }.accessibilityHidden(true)
                        }
                    }
                    .position(x: rect.midX, y: rect.midY)
            }
        }.accessibilityElement(children: .ignore).accessibilityLabel("实时黑白取景画面")
    }

    private func opening(_ t: String) -> some View {
        VStack(spacing: 10) {
            ProgressView().tint(Ink.secondary).accessibilityHidden(true)
            Text(t).font(.caption).foregroundStyle(Ink.secondary)
        }.accessibilityElement(children: .combine)
    }
    private func status(_ title: String, _ detail: String, action: String? = nil, _ work: @escaping () -> Void = {}) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Rectangle().fill(Ink.vermilion).frame(width: 25, height: 2).accessibilityHidden(true)
                Text(title).font(.title3.weight(.semibold)).foregroundStyle(Ink.paper)
                Text(detail).font(.subheadline).foregroundStyle(Ink.secondary).fixedSize(horizontal: false, vertical: true)
                if let action {
                    Button(action: work) {
                        Label(action, systemImage: "arrow.up.forward")
                            .font(.subheadline.weight(.semibold))
                            .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain).foregroundStyle(Ink.paper)
                }
            }.frame(maxWidth: 430, alignment: .leading).padding(22).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}


// This surface is exactly the bitmap's aspect-fit box, not the letterboxed finder.
// Read the actual UIWindowScene at the tap/draw boundary, not accelerometer orientation.
private struct FinderTouchPlane: UIViewRepresentable {
    let mark: FinderMark?
    let activate: (CGPoint, UIInterfaceOrientation) -> Void

    func makeUIView(context: Context) -> Surface { Surface() }
    func updateUIView(_ view: Surface, context: Context) {
        view.activate = activate
        if view.mark != mark {
            view.mark = mark
            view.drawMark()
        }
    }

    final class Surface: UIView {
        var activate: ((CGPoint, UIInterfaceOrientation) -> Void)?
        var mark: FinderMark?
        private let ring = CAShapeLayer()
        private var drawnMarkID: UUID?
        private var drawnBounds: CGRect = .zero

        init() {
            super.init(frame: .zero)
            backgroundColor = .clear
            clipsToBounds = true
            isAccessibilityElement = false
            accessibilityElementsHidden = true
            ring.fillColor = UIColor.clear.cgColor
            ring.strokeColor = UIColor(Ink.vermilion).cgColor
            ring.lineWidth = 2
            ring.isHidden = true
            layer.addSublayer(ring)
            let press = UITapGestureRecognizer(target: self, action: #selector(tap(_:)))
            press.cancelsTouchesInView = false
            addGestureRecognizer(press)
        }
        required init?(coder: NSCoder) { nil }
        override func layoutSubviews() {
            super.layoutSubviews()
            if bounds != drawnBounds { drawMark() }
        }
        override func didMoveToWindow() { super.didMoveToWindow(); drawMark() }

        @objc private func tap(_ recognizer: UITapGestureRecognizer) {
            guard recognizer.state == .ended, let orientation = window?.windowScene?.interfaceOrientation,
                  let unit = FinderGeometry.unitPoint(at: recognizer.location(in: self), in: bounds) else { return }
            activate?(unit, orientation)
        }

        func drawMark() {
            let currentID = mark?.id
            if currentID == drawnMarkID && bounds == drawnBounds { return }
            drawnMarkID = currentID
            drawnBounds = bounds
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            guard let tap = mark?.tap, let turn = window?.windowScene?.interfaceOrientation.papergradeVideo?.papergradeTurn,
                  turn == tap.basis.geometry.turn else { ring.isHidden = true; return }
            let x = bounds.minX + tap.unit.x * bounds.width, y = bounds.minY + tap.unit.y * bounds.height
            ring.path = UIBezierPath(ovalIn: CGRect(x: x - 13, y: y - 13, width: 26, height: 26)).cgPath
            ring.isHidden = false
        }
    }
}
