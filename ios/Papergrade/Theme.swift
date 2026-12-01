import SwiftUI
import UIKit

enum Ink {
    static let black = Color(red: 0.050, green: 0.055, blue: 0.052)
    static let panel = Color(red: 0.085, green: 0.090, blue: 0.086)
    static let paper = Color(red: 0.927, green: 0.911, blue: 0.862)
    static let secondary = Color(red: 0.683, green: 0.684, blue: 0.646)
    static let graphite = Color(red: 0.315, green: 0.320, blue: 0.298)
    static let rule = Color(red: 0.770, green: 0.759, blue: 0.713)
    static let vermilion = Color(red: 0.84, green: 0.30, blue: 0.18)
    static let darkRed = Color(red: 0.57, green: 0.19, blue: 0.12)
}

struct Masthead: View {
    let title: String
    var light = false
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 7) {
                RoundedRectangle(cornerRadius: 1).fill(light ? Ink.darkRed : Ink.vermilion).frame(width: 11, height: 5)
                Text("PAPERGRADE").font(.system(.caption2, design: .monospaced).weight(.semibold)).tracking(2)
            }
            Text(title).font(.system(.largeTitle, design: .serif).weight(.regular))
        }
        .foregroundStyle(light ? Ink.black : Ink.paper)
        .accessibilityElement(children: .ignore).accessibilityLabel("纸阶，\(title)").accessibilityAddTraits(.isHeader)
    }
}

struct ToolButton: View {
    let symbol: String, label: String
    var light = false
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.title3)
                Text(label).font(.caption)
            }.frame(minWidth: 52, minHeight: 48)
        }.buttonStyle(.plain).foregroundStyle(light ? Ink.black : Ink.paper).accessibilityLabel(label)
    }
}

struct ChoiceRail: View {
    let title: String
    let values: [String]
    let selection: Int
    let light: Bool
    var choose: (Int) -> Void
    private var fg: Color { light ? Ink.black : Ink.paper }
    private var secondary: Color { light ? Ink.graphite : Ink.secondary }
    @ViewBuilder private func chip(_ index: Int) -> some View {
        Button { choose(index) } label: {
            Text(values[index]).font(.subheadline.weight(selection == index ? .semibold : .regular))
                .padding(.horizontal, 10).frame(minWidth: 44, minHeight: 44)
                .foregroundStyle(selection == index ? (light ? Ink.paper : Ink.black) : fg)
                .background { if selection == index { RoundedRectangle(cornerRadius: 5).fill(fg) } }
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
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 3)], spacing: 2) {
                    ForEach(values.indices, id: \.self) { chip($0) }
                }
            }
        }
    }
}

struct PaperAction: View {
    let symbol: String, text: String
    var body: some View {
        HStack(spacing: 8) { Image(systemName: symbol); Text(text).font(.body.weight(.semibold)) }
            .foregroundStyle(Ink.paper).padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 50)
            .background(RoundedRectangle(cornerRadius: 7).fill(Ink.black))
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
