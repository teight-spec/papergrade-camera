import SwiftUI

struct StripPositionMenu: View {
    let position: StripPosition
    let choose: (StripPosition) -> Void

    var body: some View {
        Menu {
            ForEach(StripPosition.allCases) { item in
                Button { choose(item) } label: {
                    if position == item { Label(item.title, systemImage: "checkmark") }
                    else { Text(item.title) }
                }.accessibilityAddTraits(position == item ? .isSelected : [])
            }
        } label: {
            HStack(spacing: 6) {
                Text("试条位置").foregroundStyle(Ink.graphite)
                Text(position.title).fontWeight(.semibold)
                Image(systemName: "chevron.down").font(.caption2).accessibilityHidden(true)
            }
            .font(.caption).foregroundStyle(Ink.black)
            .padding(.horizontal, 8).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }.accessibilityIdentifier("proof.strip-position")
            .accessibilityLabel("试条位置").accessibilityValue(position.title)
            .accessibilityHint("只改变四张相纸的试条，不裁剪印相")
    }
}

// Shared by the actual full proof and tiles; one projected image rectangle
// drives both content and markup. The markup never participates in layout or hit testing.
struct ProofFittedImage: View {
    let image: CGImage
    var outline: ProofWindow? = nil

    var body: some View {
        GeometryReader { geo in
            if let fit = FinderGeometry.fit(bitmap: CGSize(width: image.width, height: image.height), in: geo.size) {
                Image(decorative: image, scale: 1).resizable()
                    .frame(width: fit.width, height: fit.height)
                    .position(x: fit.midX, y: fit.midY)
                if let outline, outline.position != .whole {
                    let selected = outline.project(onto: fit)
                    ProofOutline(bounds: selected)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
        }
    }
}

// Draw both bands in one viewport. Snap INWARD to the device pixel grid so
// nothing spills into the letterbox and no one-point stroke straddles pixels.
private struct ProofOutline: View {
    let bounds: CGRect
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let scale = max(1, displayScale)
        let left = ceil(bounds.minX*scale), top = ceil(bounds.minY*scale)
        let right = floor(bounds.maxX*scale), bottom = floor(bounds.maxY*scale)
        let unitPixels = min(floor(scale), floor(min(right-left, bottom-top)/8))
        if unitPixels >= 1 {
            let unit = unitPixels/scale
            let rect = CGRect(x: left/scale, y: top/scale, width: (right-left)/scale, height: (bottom-top)/scale)
            let fill = FillStyle(eoFill: true, antialiased: false)
            ZStack {
                ProofRing(bounds: rect, thickness: 3*unit).fill(Ink.black, style: fill)
                ProofRing(bounds: rect.insetBy(dx: unit, dy: unit), thickness: 2*unit).fill(Ink.paper, style: fill)
            }
        }
    }
}

private struct ProofRing: Shape {
    let bounds: CGRect
    let thickness: CGFloat
    func path(in _: CGRect) -> Path {
        var path = Path(bounds)
        path.addRect(bounds.insetBy(dx: thickness, dy: thickness))
        return path
    }
}
