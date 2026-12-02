import SwiftUI
import UIKit

struct ChoiceRail: View {
    let title: String
    let values: [String]
    let selection: Int
    let light: Bool
    var choose: (Int) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    private var fg: Color { light ? Ink.black : Ink.paper }
    private var secondary: Color { light ? Ink.graphite : Ink.secondary }
    @ViewBuilder private func chip(_ index: Int) -> some View {
        Button { choose(index) } label: {
            Text(values[index]).font(.subheadline.weight(selection == index ? .semibold : .regular))
                .padding(.horizontal, 10).frame(minWidth: 44, minHeight: 44)
                .foregroundStyle(selection == index ? (light ? Ink.paper : Ink.black) : fg)
                .background { if selection == index { RoundedRectangle(cornerRadius: 5).fill(fg) } }
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel("\(title)，\(values[index])")
            .accessibilityAddTraits(selection == index ? .isSelected : [])
    }
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 4) {
                Text(title).font(.caption).foregroundStyle(secondary).fixedSize()
                Spacer(minLength: 4)
                ForEach(values.indices, id: \.self) { chip($0).fixedSize() }
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.caption).foregroundStyle(secondary)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 140 : 100), spacing: 3)], spacing: 2) {
                    ForEach(values.indices, id: \.self) { chip($0) }
                }
            }
        }
    }
}

struct PaperAction: View {
    let symbol: String, text: String
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).accessibilityHidden(true)
            Text(text).font(.body.weight(.semibold))
        }
            .foregroundStyle(Ink.paper).padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 50)
            .background(RoundedRectangle(cornerRadius: 7).fill(Ink.black))
            .contentShape(Rectangle())
    }
}

// UIInterfaceOrientation (not physical UIDevice face-up/down) determines BOTH connected outputs.
struct OrientationBeacon: UIViewRepresentable {
    let changed: (UIInterfaceOrientation) -> Void
    final class Beacon: UIView {
        var changed: ((UIInterfaceOrientation) -> Void)?
        private var last = UIInterfaceOrientation.unknown
        override func layoutSubviews() { super.layoutSubviews(); report() }
        override func didMoveToWindow() { super.didMoveToWindow(); report() }
        func report() {
            guard let current = window?.windowScene?.interfaceOrientation, current != .unknown, current != last else { return }
            last = current
            DispatchQueue.main.async { [weak self] in self?.changed?(current) }
        }
    }
    func makeUIView(context: Context) -> Beacon { let v = Beacon(); v.changed = changed; v.isUserInteractionEnabled = false; return v }
    func updateUIView(_ uiView: Beacon, context: Context) { uiView.changed = changed; uiView.report() }
}
