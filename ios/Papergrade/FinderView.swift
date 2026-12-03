import QuartzCore
import SwiftUI
import UIKit

struct FinderGlass: View {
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
