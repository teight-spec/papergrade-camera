import SwiftUI

// Shared by the real camera and the regression fixture; the fallback is a
// normal CameraScreen scroll view, but the fixed path has no scroll container.
struct CameraPortrait<Heading: View, Finder: View, Station: View, Fallback: View>: View {
    let heading: Heading
    let finder: Finder
    let station: Station
    private let fallback: () -> Fallback

    init(heading: Heading, finder: Finder, station: Station, @ViewBuilder fallback: @escaping () -> Fallback) {
        self.heading = heading
        self.finder = finder
        self.station = station
        self.fallback = fallback
    }

    init(heading: Heading, finder: Finder, station: Station, fallback: Fallback) {
        self.init(heading: heading, finder: finder, station: station) { fallback }
    }

    var body: some View {
        ViewThatFits(in: .vertical) {
            CameraPortraitLayout {
                heading
                finder.frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
                station
            }.padding(.horizontal, 18).padding(.vertical, 10)
                .frame(maxWidth: 840).frame(maxWidth: .infinity)
            fallback()
        }
    }
}

// The finder is a flexible viewport, not an image with a meaningful intrinsic height.
// Offer ViewThatFits the genuine minimum (controls plus a usable viewport); once
// selected, fill the actual height and anchor the shutter station at the bottom.
private struct CameraPortraitLayout: Layout {
    let spacing: CGFloat = 12
    let minimumFinder: CGFloat = 104

    private func chrome(at width: CGFloat, in subviews: Subviews) -> (heading: CGFloat, station: CGFloat) {
        let proposal = ProposedViewSize(width: width, height: nil)
        return (subviews[0].sizeThatFits(proposal).height, subviews[2].sizeThatFits(proposal).height)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard subviews.count == 3 else { return .zero }
        let width: CGFloat
        if let proposed = proposal.width, proposed.isFinite { width = max(0, proposed) }
        else { width = max(subviews[0].sizeThatFits(.unspecified).width, subviews[2].sizeThatFits(.unspecified).width) }
        let sizes = chrome(at: width, in: subviews)
        let minimum = sizes.heading + sizes.station + minimumFinder + spacing * 2
        let available = proposal.height.flatMap { $0.isFinite ? $0 : nil } ?? minimum
        return CGSize(width: width, height: max(available, minimum))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 3 else { return }
        let sizes = chrome(at: bounds.width, in: subviews)
        let fitHeight = max(0, bounds.height - sizes.heading - sizes.station - spacing * 2)
        let left = bounds.minX
        subviews[0].place(at: CGPoint(x: left, y: bounds.minY), anchor: .topLeading,
                          proposal: ProposedViewSize(width: bounds.width, height: sizes.heading))
        subviews[1].place(at: CGPoint(x: left, y: bounds.minY + sizes.heading + spacing), anchor: .topLeading,
                          proposal: ProposedViewSize(width: bounds.width, height: fitHeight))
        subviews[2].place(at: CGPoint(x: left, y: bounds.maxY), anchor: .bottomLeading,
                          proposal: ProposedViewSize(width: bounds.width, height: sizes.station))
    }
}
