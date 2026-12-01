import Foundation
import CoreGraphics
import CoreImage
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
#if os(iOS)
import XCTest
@testable import Papergrade
#if targetEnvironment(simulator)
import CryptoKit
import Photos
#endif
#endif

private enum CheckError: Error, CustomStringConvertible { case fail(String); var description: String { switch self { case .fail(let s): return s } } }
private func expect(_ condition: Bool, _ message: String) throws { if !condition { throw CheckError.fail(message) } }

private func sourceJPEG(width w: Int = 96, height h: Int = 64, orientation: Int = 6) throws -> Data {
    // Four asymmetric quadrants in buffer top-row order. This is a generated TEST fixture,
    // never an app resource/negative. Both GPS and EXIF make unintended metadata copying visible.
    let colors: [[UInt8]] = [[240,15,15],[15,235,35],[10,35,240],[240,225,25]]
    var bytes = Data(count: w*h*4)
    bytes.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) in
        let p = raw.bindMemory(to: UInt8.self)
        for y in 0..<h { for x in 0..<w {
            let rgb = colors[(y < h/2 ? 0 : 2) + (x < w/2 ? 0 : 1)]
            let i = (y*w+x)*4
            p[i] = rgb[0]; p[i+1] = rgb[1]; p[i+2] = rgb[2]; p[i+3] = 255
        } }
    }
    let info = CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.noneSkipLast.rawValue)
    guard let provider = CGDataProvider(data: bytes as CFData),
          let image = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 4*w, space: Darkroom.sRGB, bitmapInfo: info,
                              provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { throw StudioError.badSource }
    let output = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else { throw StudioError.write }
    let meta: [CFString:Any] = [
        kCGImageDestinationLossyCompressionQuality: 1.0,
        kCGImagePropertyOrientation: orientation,
        kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 12.25, kCGImagePropertyGPSLatitudeRef: "N",
                                       kCGImagePropertyGPSLongitude: 46.5, kCGImagePropertyGPSLongitudeRef: "E"],
        kCGImagePropertyExifDictionary: [kCGImagePropertyExifUserComment: "PRIVATE TEST NEGATIVE"]
    ]
    CGImageDestinationAddImage(dest, image, meta as CFDictionary)
    guard CGImageDestinationFinalize(dest) else { throw StudioError.write }
    return output as Data
}
private func rgbBytes(_ src: CGImage) throws -> [UInt8] {
    let w = src.width, h = src.height
    guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w*4, space: Darkroom.sRGB,
                             bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.noneSkipLast.rawValue),
          let p = ctx.data?.assumingMemoryBound(to: UInt8.self) else { throw StudioError.badSource }
    ctx.draw(src, in: CGRect(x: 0, y: 0, width: w, height: h))
    return Array(UnsafeBufferPointer(start: p, count: w*h*4))
}
private func metadata(_ url: URL) throws -> [CFString:Any] {
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), let meta = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString:Any] else { throw StudioError.metadata }
    return meta
}
private func runArchiveChecks() async throws {
    let fm = FileManager.default
    let base = fm.temporaryDirectory.appendingPathComponent("pg-archive-test-\(UUID().uuidString)", isDirectory: true)
    defer { try? fm.removeItem(at: base) }
    let archive = NegativeArchive(root: base)
    try expect(try await archive.finderPreferences() == Recipe(), "first launch did not use neutral silver paper")
    let pref = Recipe(paper: 3, filter: 1, grain: 2)
    try await archive.rememberFinder(pref)
    try expect(try await NegativeArchive(root: base).finderPreferences() == pref, "finder preferences did not survive relaunch")
    let prefURL = base.appendingPathComponent(".finder-recipe.json")
    let savedKeys = try JSONSerialization.jsonObject(with: Data(contentsOf: prefURL)) as? [String:Any]
    try expect(Set(savedKeys?.keys.map { $0 } ?? []) == Set(["paper","filter","grain"]), "finder prefs collected more than three controls")
    try Data("{\"paper\":99,\"filter\":0,\"grain\":0}".utf8).write(to: prefURL)
    try expect(try await archive.finderPreferences() == Recipe(), "invalid stored index did not recover")
    let start = try await archive.inventory()
    try expect(start.negatives.isEmpty && start.unreadable == 0, "new app's contact sheet must be empty")
    let source = try sourceJPEG(), first = Recipe()
    let s: UInt32 = 0xCAFE1234
    let n = try await archive.expose(jpeg: source, recipe: first, seed: s)
    let directory = base.appendingPathComponent(n.id.uuidString), original = directory.appendingPathComponent("negative.jpg")
    try expect(try Data(contentsOf: original) == source, "negative changed at capture")
    try expect(n.sourceWidth == 64 && n.sourceHeight == 96, "orientation 6 must exchange the capture dimensions")
    try expect(try metadata(original)[kCGImagePropertyGPSDictionary] != nil, "invalid GPS fixture")
    try expect(try metadata(original)[kCGImagePropertyExifDictionary] != nil, "invalid EXIF fixture")
    do { _ = try await archive.expose(jpeg: Data([1,2,3]), recipe: first, seed: s); throw CheckError.fail("invalid capture accepted") } catch is StudioError {}
    let old = try await archive.makePrint(n.id, recipe: first); defer { try? fm.removeItem(at: old) }
    let positive = try Darkroom.decode(at: old, maximumSide: Darkroom.maxSide)
    try expect(positive.width == 64 && positive.height == 96, "export was cropped or re-rotated")
    let metadataOut = try metadata(old)
    let outEXIF = metadataOut[kCGImagePropertyExifDictionary] as? [CFString:Any]
    try expect(metadataOut[kCGImagePropertyGPSDictionary] == nil && outEXIF?[kCGImagePropertyExifUserComment] == nil, "source GPS or EXIF comment leaked: \(metadataOut)")
    let sourceEXIF = try metadata(original)[kCGImagePropertyExifDictionary] as? [CFString:Any]
    try expect(sourceEXIF?[kCGImagePropertyExifUserComment] as? String == "PRIVATE TEST NEGATIVE", "invalid EXIF comment fixture")
    try expect((metadataOut[kCGImagePropertyOrientation] as? Int ?? 1) == 1, "orientation should be baked once")
    let pix = try rgbBytes(positive), std = PapergradeFilm(paper: 0, filter: 0, grain: 0, seed: s)
    let cw = [(10,35,240), (240,15,15), (240,225,25), (15,235,35)] // TL, TR, BL, BR after 90° clockwise
    for i in 0..<4 {
        let x = i%2 == 0 ? 16 : 48, y = i<2 ? 24 : 72, c = cw[i]
        let want = std.gray(UInt8(c.0), UInt8(c.1), UInt8(c.2), x: x,y: y)
        try expect(abs(Int(want) - Int(pix[4*(y*64+x)])) <= 3, "wrong oriented quadrant \(i)")
    }
    print("PASS  JPEG capture and oriented crop-free PNG; no source GPS/EXIF comment, original unchanged")

    let edited = Recipe(paper: 2, filter: 2, grain: 2)
    let testStrip = try await archive.testStrip(n.id, filter: edited.filter, grain: edited.grain)
    try expect(testStrip.count == 4, "missing paper samples")
    let chips = try testStrip.map(rgbBytes)
    try expect(Set(chips.map { Data($0) }).count == 4, "paper strip tiles should use four distinct real renderings")
    let kept = try await archive.remember(n.id, recipe: edited)
    try expect(kept.thumbnail != n.thumbnail, "thumbnail didn't follow recipe")
    let second = try await archive.makePrint(n.id, recipe: edited); defer { try? fm.removeItem(at: second) }
    let repeatFile = try await archive.makePrint(n.id, recipe: edited); defer { try? fm.removeItem(at: repeatFile) }
    try expect(old != second && second != repeatFile, "exports share destructive output URL")
    let colorful = try rgbBytes(Darkroom.decode(at: original, maximumSide: Darkroom.maxSide))
    let drained = try rgbBytes(Darkroom.decode(at: second, maximumSide: Darkroom.maxSide))
    let expected = PapergradeFilm(paper: edited.paper, filter: edited.filter, grain: edited.grain, seed: s)
    let repeated = try rgbBytes(Darkroom.decode(at: repeatFile, maximumSide: Darkroom.maxSide))
    try expect(pix != drained && repeated == drained, "edits or stable grain failed")
    for y in 0..<96 { for x in 0..<64 {
        let i = (y*64+x)*4
        let want = expected.gray(colorful[i], colorful[i+1], colorful[i+2], x: x, y: y)
        try expect(drained[i] == want && drained[i+1] == want && drained[i+2] == want, "non-neutral or non-conforming PNG code at \(x),\(y)")
    } }
    try expect(try Data(contentsOf: original) == source, "redevelopment overwrote the negative")
    let proof = try await archive.thumbnail(kept); try expect(proof.width > 0, "contact proof unreadable")
    let restored = try await NegativeArchive(root: base).inventory()
    try expect(restored.negatives == [kept], "persisted gallery/recipe cannot be reconstructed")
    print("PASS  four real paper samples; all 6144 exported pixels exactly match canonical Swift; seed/recipe survives reopen")

    let cache = second.deletingLastPathComponent()
    let before = Set(try fm.contentsOfDirectory(atPath: cache.path))
    let task = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        return try await archive.makePrint(n.id, recipe: edited)
    }
    do { _ = try await task.value; throw CheckError.fail("cancelled render committed") } catch is CancellationError {}
    try expect(try Set(fm.contentsOfDirectory(atPath: cache.path)) == before, "cancelled render left a file")
    let stale = base.appendingPathComponent(".stage-\(UUID().uuidString)"), bad = base.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: stale, withIntermediateDirectories: true)
    try fm.createDirectory(at: bad, withIntermediateDirectories: true)
    try Data("bad".utf8).write(to: bad.appendingPathComponent("card.json"))
    let unrecognized = base.appendingPathComponent(".stage-not-ours")
    try Data([0]).write(to: unrecognized)
    try await archive.cleanStaging()
    try expect(fm.fileExists(atPath: second.path), "active export was removed before Photos could commit it")
    try await NegativeArchive(root: base).cleanStaging() // New process: the output is no longer in flight.
    try expect(!fm.fileExists(atPath: stale.path) && fm.fileExists(atPath: unrecognized.path), "staged cleanup boundary broken")
    try expect(!fm.fileExists(atPath: second.path), "abandoned private export not removed")
    let scan = try await archive.inventory()
    try expect(scan.unreadable == 1 && scan.negatives == [kept] && fm.fileExists(atPath: bad.path), "damaged data was hidden/destructively cleaned")
    try await archive.delete(n.id)
    let after = try await archive.inventory()
    try expect(after.negatives.isEmpty && after.unreadable == 1 && !fm.fileExists(atPath: original.path), "delete did not remove exactly the selected local exposure")
    print("PASS  cancellation, abandoned writes, corrupt card quarantine-by-omission and precise local removal")

    let squared = Darkroom.cappedSide(width: 90_000, height: 90_000, requested: 9000)
    try expect(squared <= 4096 && squared*squared <= Darkroom.maxPixels, "square raster exceeds pixel budget")
    for w in stride(from: 4151, through: 16483, by: 493) { for h in stride(from: 3233, through: 12559, by: 409) {
        let long = Darkroom.cappedSide(width: w, height: h, requested: 8192)
        let short = Int(ceil(Double(min(w,h))*Double(long)/Double(max(w,h))))
        try expect(long*short <= Darkroom.maxPixels && long <= Darkroom.maxSide, "rounding exceeds the surface budget")
    } }
    let large = try sourceJPEG(width: 5000, height: 1600, orientation: 1)
    let stock = try await archive.expose(jpeg: large, recipe: first, seed: s)
    let printURL = try await archive.makePrint(stock.id, recipe: first)
    let geom = try metadata(printURL)
    try expect(geom[kCGImagePropertyPixelWidth] as? Int == 4096 && (1309...1312).contains(geom[kCGImagePropertyPixelHeight] as? Int ?? 0), "oversized image not proportionally downsampled")
    try fm.removeItem(at: printURL)
    print("PASS  true 5000×1600 input printed with a 4096-pixel long edge; ceil-safe 12,582,912-pixel bound")
}
private func runFinderGeometryChecks() throws {
    let encoded = CGSize(width: 96, height: 64)
    let aperture = CGRect(x: 12, y: 6, width: 64, height: 48)  // Asymmetric real crop, not the raster bounds.
    let viewport = CGSize(width: 300, height: 300)
    let input = try sourceJPEG(orientation: 1)
    guard let source = CGImageSourceCreateWithData(input as CFData, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw StudioError.badSource }
    let colors = try rgbBytes(image)
    let turns: [(FinderTurn, (CGPoint) -> CGPoint)] = [
        (.natural, { $0 }),
        (.clockwise, { CGPoint(x: 1 - $0.y, y: $0.x) }),
        (.half, { CGPoint(x: 1 - $0.x, y: 1 - $0.y) }),
        (.counterclockwise, { CGPoint(x: $0.y, y: 1 - $0.x) })
    ]
    let rawLandmarks = [
        CGPoint(x: 0.20, y: 0.22), CGPoint(x: 0.74, y: 0.24),
        CGPoint(x: 0.22, y: 0.78), CGPoint(x: 0.82, y: 0.74)
    ]
    // Model a real camera API's crop into a larger unrotated sensor aperture. The
    // Swift map must use the API's calibration, not fake this via bitmap normalization.
    func toSensor(_ r: CGRect) -> CGRect { CGRect(x: (r.minX + 52)/240, y: (r.minY + 37)/160, width: r.width/240, height: r.height/160) }
    func toOutput(_ r: CGRect) -> CGRect { CGRect(x: r.minX*240 - 52, y: r.minY*160 - 37, width: r.width*240, height: r.height*160) }

    for (turn, forward) in turns {
        guard let g = FinderGeometry(encoded: encoded, aperture: aperture, turn: turn, maximumSide: 32),
              let shown = FinderGeometry.fit(bitmap: g.bitmap, in: viewport),
              let bitmap = CGContext(data: nil, width: Int(g.bitmap.width), height: Int(g.bitmap.height), bitsPerComponent: 8,
                                     bytesPerRow: Int(g.bitmap.width)*4, space: Darkroom.sRGB,
                                     bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            throw CheckError.fail("could not create an oriented test raster")
        }
        // The production CI chain and independent CPU raster share the same affine.
        // Core Image extent is testable even without a Metal device or software CI renderer.
        let chain = g.raster(CIImage(cgImage: image))
        try expect(chain.extent == CGRect(origin: .zero, size: g.bitmap), "Core Image bounds and tap viewport diverged")
        bitmap.interpolationQuality = .none
        bitmap.concatenate(g.rasterTransform)
        bitmap.draw(image, in: CGRect(origin: .zero, size: encoded))
        guard let rendered = bitmap.makeImage() else { throw CheckError.fail("failed to materialize a real rotated image") }
        let samples = try rgbBytes(rendered)
        let bar = shown.minX > 0 ? CGPoint(x: shown.minX/2, y: shown.midY) : CGPoint(x: shown.midX, y: shown.minY/2)
        try expect(FinderGeometry.unitPoint(at: bar, in: shown) == nil, "letterbox accepted a focus tap")
        try expect(FinderGeometry.unitPoint(at: CGPoint(x: shown.minX, y: shown.midY), in: shown) == nil, "outside image line accepted")
        for raw in rawLandmarks {
            let visible = forward(raw)
            let touch = CGPoint(x: shown.minX + visible.x*shown.width, y: shown.minY + visible.y*shown.height)
            guard let unit = FinderGeometry.unitPoint(at: touch, in: shown), let patch = g.region(at: unit),
                  let sensor = FinderGeometry.calibratedPoint(output: patch, toSensor: toSensor, toOutput: toOutput) else {
                throw CheckError.fail("true aspect-fit interior did not map")
            }
            let x = aperture.minX + raw.x*aperture.width, y = aperture.minY + raw.y*aperture.height
            try expect(abs(patch.midX-x) < 0.0001 && abs(patch.midY-y) < 0.0001, "tap did not return to its delivered unrotated sample pixel")
            try expect(abs(sensor.x-(x+52)/240) < 0.0001 && abs(sensor.y-(y+37)/160) < 0.0001, "tap skipped sensor calibration")
            let rawOffset = (Int(y)*image.width + Int(x))*4
            let renderX = Int(unit.x*CGFloat(rendered.width)), renderY = Int(unit.y*CGFloat(rendered.height))
            let displayOffset = (renderY*rendered.width + renderX)*4
            for channel in 0..<3 {
                try expect(abs(Int(samples[displayOffset+channel])-Int(colors[rawOffset+channel])) <= 4,
                           "Core Image orientation/crop disagrees with tap for an asymmetric landmark")
            }
            try expect(FinderGeometry.calibratedPoint(output: patch, toSensor: { _ in .zero }, toOutput: toOutput) == nil,
                       "absent camera calibration was accepted")
            try expect(FinderGeometry.calibratedPoint(output: patch, toSensor: toSensor, toOutput: { toOutput($0).offsetBy(dx: 3, dy: 0) }) == nil,
                       "inconsistent camera calibration was accepted")
        }
    }
    try expect(FinderGeometry(encoded: encoded, aperture: aperture.offsetBy(dx: 40, dy: 0), turn: .natural) == nil, "out-of-buffer aperture accepted")
    try expect(FinderGeometry.fit(bitmap: CGSize(width: -96, height: 64), in: viewport) == nil, "invalid bitmap dimensions accepted")
    print("PASS  four production render transforms match actual rotated raster pixels, asymmetric crop, aspect-fit bars and calibration rejection")
}

@MainActor private func runFinderTapGuards() throws {
    let feed = FinderFeed()
    guard let image = CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 8,
                                space: Darkroom.sRGB, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?.makeImage() else {
        throw CheckError.fail("could not create metering frame")
    }
    let extent = CGRect(x: 0, y: 0, width: 2, height: 2)
    let original = FinderGeometry(encoded: extent.size, aperture: extent, turn: .natural)!
    let rotated = FinderGeometry(encoded: extent.size, aperture: extent, turn: .half)!
    let basis = FinderMeterBasis(geometry: original, output: ObjectIdentifier(feed))
    let stamp = FinderStamp(revision: 1, receivedAt: .now())
    let tap = FinderTap(unit: CGPoint(x: 0.2, y: 0.3), viewport: extent.size, basis: basis, stamp: stamp)
    _ = feed.deliver(FinderFrame(image: image, stamp: stamp), revision: 1)
    feed.showMark(for: tap)
    try expect(feed.mark == nil, "unverified geometry produced a mark")
    _ = feed.deliver(FinderFrame(image: image, stamp: stamp, meter: basis), revision: 1)
    feed.showMark(for: tap)
    try expect(feed.mark != nil, "a fresh matching image could not show metering feedback")
    let fresh = FinderStamp(revision: 2, receivedAt: .now())
    _ = feed.deliver(FinderFrame(image: image, stamp: fresh, meter: FinderMeterBasis(geometry: rotated, output: basis.output)), revision: 2)
    feed.showMark(for: tap)
    try expect(feed.mark == nil, "rotation restored stale feedback on a different image")
    let expired = FinderTap(unit: tap.unit, viewport: tap.viewport, basis: basis,
                            stamp: FinderStamp(revision: 1, receivedAt: .now() - .seconds(3)))
    let again = FinderStamp(revision: 1, receivedAt: .now())
    _ = feed.deliver(FinderFrame(image: image, stamp: again, meter: basis), revision: 1)
    feed.showMark(for: expired)
    try expect(feed.mark == nil, "an expired tap restored a dead focus mark")
    print("PASS  finder metering feedback rejects unverified, rotated and expired frames")
}

@MainActor private func runFinderChecks() async throws {
    guard let image = CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 8,
                                space: Darkroom.sRGB, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?.makeImage() else {
        throw CheckError.fail("could not make finder fixture")
    }
    let feed = FinderFeed()
    let revision: UInt64 = 7
    var shutterReadiness = [Bool]()
    feed.readinessChanged = { shutterReadiness.append($0) }
    let now = DispatchTime.now()
    let old = FinderFrame(image: image, stamp: FinderStamp(revision: revision, receivedAt: now - .seconds(2)))
    let first = FinderFrame(image: image, stamp: FinderStamp(revision: revision, receivedAt: now))
    try expect(!first.stamp.isFresh(at: first.stamp.expiresAt), "the stale deadline must be exclusive")
    try expect(!feed.deliver(old, revision: revision), "a delayed bitmap brought a dead finder to life")
    try expect(!feed.deliver(first, revision: revision + 1), "old settings brought a superseded finder to life")
    try expect(feed.deliver(first, revision: revision) && feed.image != nil, "first fresh frame did not activate finder")
    try expect(shutterReadiness == [true], "shutter was not enabled by a matching frame")
    let timeout = now + .seconds(5)
    while !feed.stalled && .now() < timeout { try await Task.sleep(nanoseconds: 25_000_000) }
    try expect(feed.stalled && feed.image == nil && feed.stamp == nil && shutterReadiness == [true, false], "an unreported stream dropout left a frozen image or a live shutter")
    try expect(!feed.deliver(old, revision: revision) && feed.stalled, "a stale delayed frame cleared the retry state")
    let recovered = FinderFrame(image: image, stamp: FinderStamp(revision: revision, receivedAt: .now()))
    try expect(feed.deliver(recovered, revision: revision) && !feed.stalled && shutterReadiness == [true, false, true], "same-session recovery did not restore finder and shutter")
    feed.clear()
    try expect(feed.image == nil && !feed.stalled && shutterReadiness.last == false, "explicit lifecycle reset must not be reported as a stall")
    print("PASS  live finder expires after silent frame loss; stale/superseded frames never enable shutter; recovery restores it")
}
// Deliberately huge intrinsic finder plus simple geometric chrome. Use the actual
// CameraPortrait (ViewThatFits, insets, and layout), never another implementation.
private struct CameraLayoutFixture: View {
    var body: some View {
        CameraPortrait(
            heading: Color.white.frame(height: 58),
            finder: Color(red: 0, green: 0, blue: 1).frame(idealHeight: 1900, maxHeight: .infinity),
            station: VStack(spacing: 11) {
                Color.gray.frame(height: 44) // EV row
                Color.white.frame(height: 44) // Paper selector
                Color.gray.frame(height: 1)
                Circle().fill(Color(red: 0, green: 1, blue: 0)).frame(width: 76, height: 76).padding(.vertical, 2)
            },
            fallback: Color(red: 1, green: 0, blue: 0))
            .background(Color.black)
    }
}

@MainActor private func runCameraLayoutChecks() throws {
    var finderRows = [Int]()
    for (w, h) in [(390,742), (320,570), (320,300)] {
        let renderer = ImageRenderer(content: CameraLayoutFixture().frame(width: CGFloat(w), height: CGFloat(h)))
        renderer.scale = 1
        guard let image = renderer.cgImage, image.width == w, image.height == h else {
            throw CheckError.fail("could not render a \(w)×\(h) synthetic camera layout")
        }
        let pixels = try rgbBytes(image)
        func channel(_ y: Int, _ component: Int) -> UInt8 { pixels[(y*w + w/2)*4 + component] }
        let shutter = (0..<h).filter { channel($0, 1) > 165 && channel($0, 0) < 85 && channel($0, 2) < 85 }
        let finder = (0..<h).filter { channel($0, 2) > 165 && channel($0, 0) < 85 && channel($0, 1) < 85 }
        if h == 300 {
            try expect(shutter.isEmpty && finder.isEmpty && channel(h/2, 0) > 165 && channel(h/2, 1) < 85,
                       "true constrained height must pick the scroll fallback, not clip fixed controls")
            continue
        }
        guard let last = shutter.last else { throw CheckError.fail("normal \(w)×\(h) viewport lost the shutter") }
        let inset = h - 1 - last
        try expect((8...22).contains(inset), "\(w)×\(h) shutter bottom inset was \(inset) pt, expected 8–22")
        try expect((74...76).contains(shutter.count), "\(w)×\(h) shutter is clipped; only \(shutter.count) rows")
        try expect(finder.count >= 104, "\(w)×\(h) did not allocate a usable finder")
        finderRows.append(finder.count)
    }
    try expect(finderRows.count == 2 && abs(finderRows[0] - finderRows[1] - (742 - 570)) <= 2,
               "the extra vertical space should go to the finder, not below the shutter")
    print("PASS  SwiftUI portrait shutter stays fully visible 8–22pt from bottom at both normal sizes; short viewport uses fallback")
}

#if os(iOS)
final class ArchiveIntegrationTests: XCTestCase {
    func testDurableNonDestructiveCameraPrintPipeline() async throws { try await runArchiveChecks() }
    func testPortraitShutterStaysPinnedAndUnclipped() async throws { try await runCameraLayoutChecks() }
    func testFinderExpiresAndRecoversWithoutSessionInterruption() async throws { try await runFinderChecks() }
    func testFinderMapsOnlyCurrentAspectFitImageToCameraPixels() async throws {
        try runFinderGeometryChecks()
        try await runFinderTapGuards()
    }

    func testCommitsOneGeneratedPrintWithAddOnlyPhotos() async throws {
        #if targetEnvironment(simulator)
        let env = ProcessInfo.processInfo.environment
        guard let optIn = env["PAPERGRADE_DISPOSABLE_CI_SIMULATOR"],
              let deviceID = UUID(uuidString: optIn),
              let actual = env["SIMULATOR_UDID"], UUID(uuidString: actual) == deviceID,
              env["PAPERGRADE_UNIT_TEST_HOST"] == "1",
              Bundle.main.bundleIdentifier == "studio.papergrade.camera" else {
            throw XCTSkip("Requires the explicitly opted-in hosted CI test on its freshly created simulator UUID.")
        }
        // Fail closed rather than asking for permission if the runner provisioned the wrong service.
        // The read/write query checks status only; it neither asks for access nor fetches an asset.
        func hasReadPermission() -> Bool {
            let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
            return status == .authorized || status == .limited
        }
        try expect(Bundle.main.object(forInfoDictionaryKey: "NSPhotoLibraryUsageDescription") == nil,
                   "the host declares whole-library permission")
        try expect(!hasReadPermission(), "the disposable host was granted access to existing photos")
        try expect(PHPhotoLibrary.authorizationStatus(for: .addOnly) == .authorized,
                   "runner did not grant photos-add on the disposable test destination")

        let fm = FileManager.default
        let cache = try fm.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let receipt = cache.appendingPathComponent("Papergrade-CI-Photos-\(deviceID.uuidString).sha256")
        try expect(!fm.fileExists(atPath: receipt.path), "this disposable simulator already ran the Photos test")
        let base = fm.temporaryDirectory.appendingPathComponent("pg-photo-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: base) }
        let archive = NegativeArchive(root: base)
        let input = try sourceJPEG()
        let negative = try await archive.expose(jpeg: input, recipe: Recipe(), seed: 0x5047_4349)
        let original = base.appendingPathComponent(negative.id.uuidString).appendingPathComponent("negative.jpg")
        let recipe = Recipe(paper: 2, filter: 1, grain: 1)
        try await PhotosWriter.authorize()
        _ = try await archive.remember(negative.id, recipe: recipe)
        let printFile = try await archive.makePrint(negative.id, recipe: recipe)
        let png = try Data(contentsOf: printFile)
        try expect(png.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]), "the submitted file is not PNG")
        let image = try Darkroom.decode(at: printFile, maximumSide: 1080)
        try expect(image.width == 64 && image.height == 96, "Photos input lost the original frame geometry")
        let props = try metadata(printFile)
        let exif = props[kCGImagePropertyExifDictionary] as? [CFString:Any]
        try expect(props[kCGImagePropertyGPSDictionary] == nil && exif?[kCGImagePropertyExifUserComment] == nil,
                   "Photos input contained source metadata")
        let pix = try rgbBytes(image)
        for i in stride(from: 0, to: pix.count, by: 4) {
            let r = pix[i], g = pix[i + 1], b = pix[i + 2]
            try expect(r == g && g == b, "Photos input contains chroma")
        }

        try await PhotosWriter.commit(file: printFile, number: negative.number)
        await archive.releasePrint(printFile)
        try expect(!fm.fileExists(atPath: printFile.path), "archive did not release the temporary export")
        try expect(try Data(contentsOf: original) == input, "the Photos write changed the local negative")
        try expect(!hasReadPermission(), "writing promoted the app's Photos access")

        // Only a fingerprint of generated dummy pixels leaves the test sandbox, as a host-readable
        // receipt. The app never reads a Photos asset, and normal/unit/device runs never get here.
        let sha = SHA256.hash(data: png).map { String(format: "%02x", $0) }.joined()
        try Data((sha + "\n").utf8).write(to: receipt, options: .atomic)
        print("PASS  PhotoKit acknowledged one add-only PNG write on the disposable simulator; read-back is a separate host check")
        #else
        throw XCTSkip("Never writes to Photos on physical devices.")
        #endif
    }
}
#else
@main private struct Runner {
    static func main() async throws {
        try await runArchiveChecks()
        try await runFinderChecks()
        try runFinderGeometryChecks()
        try runFinderTapGuards()
        try runCameraLayoutChecks()
    }
}
#endif
