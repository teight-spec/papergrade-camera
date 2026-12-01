import CoreGraphics
import CoreImage

// The rear sensor's natural video orientation is landscapeRight. These same turns
// render the finder and invert a tap back into the unrotated video output's pixels.
enum FinderTurn: Equatable {
    case natural, clockwise, half, counterclockwise

    var swapsAxes: Bool { self == .clockwise || self == .counterclockwise }
    func rotation(in unturned: CGSize) -> CGAffineTransform {
        switch self {
        case .natural: return .identity
        case .clockwise: return CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: unturned.width)
        case .half: return CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: unturned.width, ty: unturned.height)
        case .counterclockwise: return CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: unturned.height, ty: 0)
        }
    }

    func unturned(_ p: CGPoint) -> CGPoint {
        switch self {
        case .natural: return p
        case .clockwise: return CGPoint(x: p.y, y: 1 - p.x)
        case .half: return CGPoint(x: 1 - p.x, y: 1 - p.y)
        case .counterclockwise: return CGPoint(x: 1 - p.y, y: p.x)
        }
    }
}

struct FinderGeometry: Equatable {
    let encoded: CGSize
    let aperture: CGRect // Unrotated encoded pixels, origin at top-left.
    let turn: FinderTurn
    private let reduced: CGSize // Before display rotation.

    init?(encoded: CGSize, aperture: CGRect, turn: FinderTurn, maximumSide: CGFloat = 576) {
        guard Self.usable(CGRect(origin: .zero, size: encoded)), Self.usable(aperture),
              aperture.width >= 2, aperture.height >= 2, maximumSide.isFinite, maximumSide >= 2,
              CGRect(origin: .zero, size: encoded).contains(aperture) else { return nil }
        let scale = min(1, maximumSide / max(aperture.width, aperture.height))
        self.encoded = encoded; self.aperture = aperture; self.turn = turn
        reduced = CGSize(width: max(1, floor(aperture.width * scale)), height: max(1, floor(aperture.height * scale)))
    }

    var bitmap: CGSize { turn.swapsAxes ? CGSize(width: reduced.height, height: reduced.width) : reduced }

    private var sourceCrop: CGRect {
        // Core Image and Core Graphics use a lower-left origin.
        CGRect(x: aperture.minX, y: encoded.height - aperture.maxY, width: aperture.width, height: aperture.height)
    }

    var rasterTransform: CGAffineTransform {
        let crop = sourceCrop
        return CGAffineTransform(translationX: -crop.minX, y: -crop.minY)
            .concatenating(CGAffineTransform(scaleX: reduced.width / crop.width, y: reduced.height / crop.height))
            .concatenating(turn.rotation(in: reduced))
    }

    func raster(_ input: CIImage) -> CIImage {
        input.cropped(to: sourceCrop).transformed(by: rasterTransform)
    }

    func region(at unit: CGPoint) -> CGRect? {
        guard Self.interior(unit) else { return nil }
        let natural = turn.unturned(unit)
        let x = aperture.minX + natural.x * aperture.width
        let y = aperture.minY + natural.y * aperture.height
        // A small nonempty pixel-space patch avoids zero-area conversion edge cases.
        let r = CGRect(x: x - 0.5, y: y - 0.5, width: 1, height: 1).intersection(aperture)
        return Self.usable(r) ? r : nil
    }

    static func calibratedPoint(output patch: CGRect, toSensor: (CGRect) -> CGRect,
                                toOutput: (CGRect) -> CGRect) -> CGPoint? {
        guard usable(patch) else { return nil }
        let sensor = toSensor(patch)
        guard usable(sensor), CGRect(x: 0, y: 0, width: 1, height: 1).contains(sensor) else { return nil }
        let check = toOutput(sensor)
        // A conversion with no live port can return zero or unrelated coordinates.
        // Require a round trip through the same real output, to one encoded pixel.
        guard usable(check), abs(patch.minX - check.minX) <= 1, abs(patch.minY - check.minY) <= 1,
              abs(patch.maxX - check.maxX) <= 1, abs(patch.maxY - check.maxY) <= 1 else { return nil }
        let point = CGPoint(x: sensor.midX, y: sensor.midY)
        return interior(point) ? point : nil
    }

    static func fit(bitmap: CGSize, in viewport: CGSize) -> CGRect? {
        guard usable(CGRect(origin: .zero, size: bitmap)), usable(CGRect(origin: .zero, size: viewport)) else { return nil }
        let scale = min(viewport.width / bitmap.width, viewport.height / bitmap.height)
        let w = bitmap.width * scale, h = bitmap.height * scale
        return CGRect(x: (viewport.width - w) / 2, y: (viewport.height - h) / 2, width: w, height: h)
    }

    static func unitPoint(at p: CGPoint, in image: CGRect) -> CGPoint? {
        guard usable(image) else { return nil }
        let unit = CGPoint(x: (p.x - image.minX) / image.width, y: (p.y - image.minY) / image.height)
        return interior(unit) ? unit : nil
    }

    private static func interior(_ p: CGPoint) -> Bool { p.x > 0 && p.x < 1 && p.y > 0 && p.y < 1 }
    private static func usable(_ r: CGRect) -> Bool {
        !r.isNull && !r.isInfinite && r.minX.isFinite && r.minY.isFinite && r.maxX.isFinite &&
        r.maxY.isFinite && r.size.width > 0 && r.size.height > 0
    }
}
