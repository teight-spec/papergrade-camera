import Combine
import CoreGraphics
import Dispatch
import Foundation

struct FinderStamp {
    let revision: UInt64
    let receivedAt: DispatchTime
    var expiresAt: DispatchTime { receivedAt + .milliseconds(1_500) }

    func isFresh(at now: DispatchTime = .now()) -> Bool {
        now >= receivedAt && now < expiresAt
    }
}

struct FinderMeterBasis: Equatable {
    let geometry: FinderGeometry
    let output: ObjectIdentifier
}

struct FinderTap {
    let unit: CGPoint
    let viewport: CGSize
    let basis: FinderMeterBasis
    let stamp: FinderStamp
}

struct FinderMark: Equatable {
    let id = UUID()
    let tap: FinderTap
    static func == (lhs: FinderMark, rhs: FinderMark) -> Bool { lhs.id == rhs.id }
}

struct FinderFrame {
    let image: CGImage
    let stamp: FinderStamp
    var meter: FinderMeterBasis? = nil
}

// Main-queue state. The shutter observes only changes in readiness, not the bitmap rate.
final class FinderFeed: ObservableObject {
    @Published private(set) var image: CGImage?
    @Published private(set) var stalled = false
    private(set) var stamp: FinderStamp?
    private(set) var meter: FinderMeterBasis?
    @Published private(set) var mark: FinderMark?
    var readinessChanged: ((Bool) -> Void)?
    private var expiryPending = false

    @discardableResult
    func deliver(_ frame: FinderFrame, revision: UInt64) -> Bool {
        guard frame.stamp.revision == revision, frame.stamp.isFresh() else { return false }
        let wasReady = stamp != nil
        if let mark, mark.tap.basis != frame.meter || mark.tap.stamp.revision != frame.stamp.revision { self.mark = nil }
        stamp = frame.stamp
        meter = frame.meter
        if stalled { stalled = false }
        image = frame.image
        if !wasReady { readinessChanged?(true) }
        armExpiry()
        return true
    }

    func clear(stalled: Bool = false) {
        let wasReady = stamp != nil
        stamp = nil; meter = nil
        if mark != nil { mark = nil }
        if self.stalled != stalled { self.stalled = stalled }
        if image != nil { image = nil }
        if wasReady { readinessChanged?(false) }
    }

    func matches(_ tap: FinderTap) -> Bool {
        guard let current = stamp else { return false }
        return current.revision == tap.stamp.revision && current.isFresh() && tap.stamp.isFresh() && meter == tap.basis
    }

    func showMark(for tap: FinderTap) {
        guard matches(tap) else { return }
        let feedback = FinderMark(tap: tap)
        mark = feedback
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(850)) { [weak self] in
            if self?.mark?.id == feedback.id { self?.mark = nil }
        }
    }

    func expireIfNeeded() {
        if let stamp, !stamp.isFresh() { clear(stalled: true) }
    }

    private func armExpiry() {
        guard !expiryPending, let stamp else { return }
        // At most one queued check. If frames kept arriving, wake at the newer deadline.
        expiryPending = true
        DispatchQueue.main.asyncAfter(deadline: stamp.expiresAt) { [weak self] in
            guard let self else { return }
            self.expiryPending = false
            self.expireIfNeeded()
            self.armExpiry()
        }
    }
}
