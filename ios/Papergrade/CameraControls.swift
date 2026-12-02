import SwiftUI

struct Masthead: View {
    let title: String
    var light = false
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 7) {
                RoundedRectangle(cornerRadius: 1).fill(light ? Ink.darkRed : Ink.vermilion).frame(width: 11, height: 5).accessibilityHidden(true)
                Text("PAPERGRADE").font(.system(.caption2, design: .monospaced).weight(.semibold)).tracking(2)
            }
            Text(title).font(.system(.largeTitle, design: .serif).weight(.regular))
        }
        .foregroundStyle(light ? Ink.black : Ink.paper)
        .accessibilityElement(children: .ignore).accessibilityLabel("纸阶，\(title)").accessibilityAddTraits(.isHeader)
    }
}

struct CameraHeader: View {
    let count: Int
    var loading = false
    let busy: Bool
    let openSheet: () -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .bottom) {
                Masthead(title: "照相机").fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 8)
                shortcut.fixedSize(horizontal: true, vertical: false)
            }
            VStack(alignment: .leading, spacing: 4) { Masthead(title: "照相机"); shortcut }
        }
    }

    private var shortcut: some View {
        Button(action: openSheet) {
            Label("印样", systemImage: "square.grid.2x2")
                .font(.subheadline.weight(.medium)).foregroundStyle(Ink.paper)
                .padding(.horizontal, 7).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(busy)
            .accessibilityIdentifier("camera.sheet")
            .accessibilityLabel("印样").accessibilityValue(loading && count == 0 ? "正在读取底片" : "\(count) 张底片")
            .accessibilityHint("打开本机接触印样")
    }
}

struct CameraRecentButton: View {
    let recent: RecentNegative?
    let emptyDescription: String
    let busy: Bool
    let openRecent: (UUID) -> Void

    var body: some View {
        Button {
            if let id = recent?.negative.id { openRecent(id) }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                ZStack(alignment: .topTrailing) {
                    Rectangle().fill(Ink.panel)
                    if let image = recent?.image {
                        Image(decorative: image, scale: 1).resizable().scaledToFit().padding(2)
                        Circle().fill(Ink.vermilion).frame(width: 4, height: 4).padding(3)
                    } else {
                        Image(systemName: "rectangle.dashed")
                            .font(.subheadline)
                            .foregroundStyle(Ink.secondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }.frame(width: 54, height: 32)
                    .overlay { Rectangle().strokeBorder(Ink.paper.opacity(0.58), lineWidth: 1) }
                    .clipped().accessibilityHidden(true)
                Text("回看").font(.caption)
                Text(recent?.negative.number ?? "—").font(.system(.caption2, design: .monospaced))
                    .lineLimit(1).foregroundStyle(Ink.secondary)
            }
            .frame(minWidth: 54, minHeight: 44, alignment: .leading)
            .foregroundStyle(Ink.paper).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(busy || recent == nil)
            .accessibilityIdentifier("camera.recent")
            .accessibilityLabel("回看最近底片")
            .accessibilityValue(recent.map { "\($0.negative.number)，\($0.negative.recipe.label)" } ?? emptyDescription)
            .accessibilityHint(recent == nil ? "" : "打开这张已入册的底片")
    }
}

struct CameraRecipeLabel: View {
    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: "slider.horizontal.3").font(.title3).accessibilityHidden(true)
            Text("配方").font(.caption)
        }.frame(minWidth: 52, minHeight: 48).foregroundStyle(Ink.paper).contentShape(Rectangle())
    }
}

struct CameraShutterRow<Recent: View, Tail: View>: View {
    let recent: Recent
    let settings: Tail
    let canShoot: Bool
    let shutter: () -> Void

    var body: some View {
        SymmetricCameraRow {
            recent
            Button(action: shutter) {
                ZStack {
                    Circle().strokeBorder(Ink.paper, lineWidth: 1.5).frame(width: 76, height: 76)
                    Circle().fill(Ink.paper).frame(width: 61, height: 61)
                    Circle().strokeBorder(Ink.black.opacity(0.16), lineWidth: 1).frame(width: 58, height: 58)
                }.opacity(canShoot ? 1 : 0.38).contentShape(Circle())
            }.buttonStyle(.plain).disabled(!canShoot)
                .accessibilityIdentifier("camera.shutter").accessibilityLabel("快门，拍摄底片")
                .accessibilityHint("拍摄并留在取景。底片只保存在本机。")
            settings
        }.padding(.vertical, 2)
    }
}

// Both wings get exactly the same proposal regardless of the real thumbnail
// or label intrinsic widths; the shutter is always at the viewport midpoint.
private struct SymmetricCameraRow: Layout {
    private let gap: CGFloat = 7

    private func sideWidth(full: CGFloat, center: CGFloat) -> CGFloat {
        max(0, (full - center - 2*gap)/2)
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard subviews.count == 3 else { return .zero }
        let center = subviews[1].sizeThatFits(.unspecified)
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ??
            (center.width + 2*(gap + max(subviews[0].sizeThatFits(.unspecified).width, subviews[2].sizeThatFits(.unspecified).width)))
        let side = ProposedViewSize(width: sideWidth(full: width, center: center.width), height: nil)
        return CGSize(width: width, height: max(center.height, subviews[0].sizeThatFits(side).height, subviews[2].sizeThatFits(side).height))
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 3 else { return }
        let center = subviews[1].sizeThatFits(.unspecified)
        let side = ProposedViewSize(width: sideWidth(full: bounds.width, center: center.width), height: nil)
        subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.midY), anchor: .leading, proposal: side)
        subviews[1].place(at: CGPoint(x: bounds.midX, y: bounds.midY), anchor: .center, proposal: ProposedViewSize(center))
        subviews[2].place(at: CGPoint(x: bounds.maxX, y: bounds.midY), anchor: .trailing, proposal: side)
    }
}
