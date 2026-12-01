import Combine
import CoreGraphics
import Dispatch

struct FinderStamp {
    let revision: UInt64
    let receivedAt: DispatchTime
    var expiresAt: DispatchTime { receivedAt + .milliseconds(1_500) }

    func isFresh(at now: DispatchTime = .now()) -> Bool {
        now >= receivedAt && now < expiresAt
    }
}

struct FinderFrame {
    let image: CGImage
    let stamp: FinderStamp
}

// Main-queue state. The shutter observes only changes in readiness, not the bitmap rate.
final class FinderFeed: ObservableObject {
    @Published private(set) var image: CGImage?
    @Published private(set) var stalled = false
    private(set) var stamp: FinderStamp?
    var readinessChanged: ((Bool) -> Void)?
    private var expiryPending = false

    @discardableResult
    func deliver(_ frame: FinderFrame, revision: UInt64) -> Bool {
        guard frame.stamp.revision == revision, frame.stamp.isFresh() else { return false }
        let wasReady = stamp != nil
        stamp = frame.stamp
        if stalled { stalled = false }
        image = frame.image
        if !wasReady { readinessChanged?(true) }
        armExpiry()
        return true
    }

    func clear(stalled: Bool = false) {
        let wasReady = stamp != nil
        stamp = nil
        if self.stalled != stalled { self.stalled = stalled }
        if image != nil { image = nil }
        if wasReady { readinessChanged?(false) }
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
