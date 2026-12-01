import Foundation
import CoreGraphics
import CoreImage
import CryptoKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
#if os(iOS)
import XCTest
@testable import Papergrade
#if targetEnvironment(simulator)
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
private func runShutterRecipeChecks() async throws {
    let fm = FileManager.default, base = fm.temporaryDirectory.appendingPathComponent("pg-recall-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: base) }
    let archive = NegativeArchive(root: base), raw = try sourceJPEG(orientation: 6)
    let finder = Recipe(paper: 1, filter: 2, grain: 0)
    let shot = Recipe(paper: 3, filter: 1, grain: 2), edited = Recipe(paper: 2, filter: 3, grain: 1)
    let card = try await archive.expose(jpeg: raw, recipe: shot, seed: 0xCAFEBABE)
    let originalPrint = try await archive.makePrint(card.id, recipe: shot)
    let originalRaster = try rgbBytes(Darkroom.decode(at: originalPrint, maximumSide: Darkroom.maxSide))
    await archive.releasePrint(originalPrint)
    let dir = base.appendingPathComponent(card.id.uuidString), record = dir.appendingPathComponent("shutter-recipe.json")
    let pristine = try Data(contentsOf: record)
    _ = try await archive.remember(card.id, recipe: edited)
    try await archive.rememberFinder(finder)
    let reopened = NegativeArchive(root: base)
    guard let persisted = try await reopened.inventory().negatives.first else { throw StudioError.missing }
    try expect(persisted.recipe == edited && persisted.seed == card.seed, "reopening changed working recipe/seed")
    let captured = await reopened.shutterRecipe(for: persisted)
    try expect(captured == shot && captured != finder, "lost shutter settings or confused them with finder defaults")
    var switcher = ShutterRecall(original: captured)
    try expect(switcher.action(for: shot) == nil, "offered a meaningless restore on an untouched print")
    var proof = PrintPreviewState(recipe: edited)
    let stale = proof.request
    let editedFrame = try await reopened.preview(card.id, recipe: edited, compare: false)
    guard let restored = switcher.take(for: proof.recipe) else { throw CheckError.fail("missing shutter restore") }
    proof.choose(restored)
    try expect(!proof.canSave && !proof.accept(editedFrame, for: stale), "old edit could be saved under the shutter look")
    let restoredFrame = try await reopened.preview(card.id, recipe: restored, compare: false)
    try expect(proof.accept(restoredFrame, for: proof.request) && proof.canSave, "restored proof failed to become saveable")
    try expect(try rgbBytes(restoredFrame.positive) != rgbBytes(editedFrame.positive), "fixture cannot distinguish the two looks")
    let reprint = try await reopened.makePrint(card.id, recipe: restored)
    try expect(try rgbBytes(Darkroom.decode(at: reprint, maximumSide: Darkroom.maxSide)) == originalRaster,
               "an as-shot reprint was not pixel-identical to the shutter print")
    await reopened.releasePrint(reprint)
    try expect(switcher.action(for: restored)?.undo == true && switcher.take(for: restored) == edited, "undo lost the working edit")
    _ = switcher.take(for: edited)
    switcher.edited()
    try expect(switcher.action(for: shot) == nil, "manual editing left an unrelated undo behind")
    let kept = try await reopened.remember(card.id, recipe: restored)
    try expect(kept.recipe == shot && (try Data(contentsOf: record)) == pristine, "working commit changed shutter evidence")
    try expect(try await reopened.finderPreferences() == finder, "reprint changed future exposures")
    try expect(try Data(contentsOf: dir.appendingPathComponent("negative.jpg")) == raw, "recall changed original file")
    // Missing, invalid and another exposure's valid record cannot retroactively invent a capture look.
    let other = try await reopened.expose(jpeg: raw, recipe: finder, seed: card.seed)
    let foreign = try Data(contentsOf: base.appendingPathComponent(other.id.uuidString).appendingPathComponent("shutter-recipe.json"))
    for bytes in [Data("{}".utf8), foreign, Data(repeating: 0, count: 4097)] {
        try bytes.write(to: record, options: .atomic)
        try expect(await reopened.shutterRecipe(for: kept) == nil, "misattributed damaged/foreign shutter metadata")
    }
    try fm.removeItem(at: record) // synthetic legacy card with a known working recipe only
    _ = try await reopened.remember(card.id, recipe: edited)
    let legacy = await reopened.shutterRecipe(for: kept)
    try expect(legacy == nil && ShutterRecall(original: legacy).action(for: edited) == nil && !fm.fileExists(atPath: record.path),
               "restoring legacy edits fabricated a shutter look")
    try expect(try await reopened.inventory().negatives.count == 2, "missing optional capture record blocked legacy archive")
    print("PASS  as-shot and working recipes survive reopening; exact original PNG pixels, undo, unmodified finder/JPEG, honest legacy fallback")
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
    let testStrip = try await archive.testStrip(n.id, filter: edited.filter, grain: edited.grain).tiles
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
private func opaqueFixture(_ w: Int, _ h: Int, color: (Int, Int) -> (UInt8, UInt8, UInt8)) throws -> CGImage {
    var data = Data(count: w*h*4)
    data.withUnsafeMutableBytes { (bytes: UnsafeMutableRawBufferPointer) in
        let raw = bytes.bindMemory(to: UInt8.self)
        for y in 0..<h { for x in 0..<w {
            let i = (y*w+x)*4, c = color(x,y)
            raw[i] = c.0; raw[i+1] = c.1; raw[i+2] = c.2; raw[i+3] = 255
        } }
    }
    let fmt = CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.noneSkipLast.rawValue)
    guard let provider = CGDataProvider(data: data as CFData),
          let image = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 4*w,
                              space: Darkroom.sRGB, bitmapInfo: fmt, provider: provider,
                              decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { throw StudioError.badSource }
    return image
}

private func independentBins(_ image: CGImage) throws -> [Int] {
    let rgb = try rgbBytes(image)
    let w = image.width, h = image.height
    let cols = min(128,w), rows = min(128,h)
    var result = [Int](repeating: 0, count: 32)
    // Independent decode and fraction calculation, not the production centers or render buffers.
    for row in 0..<rows {
        let y = Int((Double(row) + 0.5) / Double(rows) * Double(h) + 1e-9)
        for col in 0..<cols {
            let x = Int((Double(col) + 0.5) / Double(cols) * Double(w) + 1e-9)
            let i = (y*w+x)*4, r = rgb[i], g = rgb[i+1], b = rgb[i+2]
            try expect(r == g && g == b, "histogram proof is not achromatic")
            result[Int(r)/8] += 1
        }
    }
    return result
}

private func checkActualToneBins(_ frame: PreviewFrame) throws -> TonalProof {
    guard let tones = frame.tonal else { throw CheckError.fail("paired request produced no comparison") }
    try expect(tones.reference.width == frame.positive.width && tones.reference.height == frame.positive.height,
               "relative sharpness was faked with a differently sized reference")
    try expect(try independentBins(tones.reference) == tones.negative.values, "bottom reference chart did not sample its own bitmap")
    try expect(try independentBins(frame.positive) == tones.positive.values, "print chart did not sample its own bitmap, including grain")
    let expected = min(128, frame.positive.width) * min(128, frame.positive.height)
    try expect(tones.negative.count == expected && tones.positive.count == expected, "pair does not share one bounded spatial sample")
    return tones
}

private func runTonalGoldenChecks() throws {
    let image = try opaqueFixture(137,83) { x,y in
        let k = min(y,82-y)
        return (UInt8(truncatingIfNeeded: 17*x + 3*k), UInt8(truncatingIfNeeded: 5*x + 9*k),
                UInt8(truncatingIfNeeded: 7*x + 190 - 3*k))
    }
    let expected = [
        (1,0,"41f27b8989899d3e9c058e61cadd4fdb6ce40320c472050c7e1d1bb34697a35d"),
        (2,3,"a3064de971248ca5f6f48394e5fa3bbfc6f8a6205e200062ab7b1b99a5b72e9e")
    ]
    for (paper, filter, golden) in expected {
        let paired = try Darkroom.paired(image, film: PapergradeFilm(paper: paper, filter: filter, grain: 0, seed: 0))
        let tones = try checkActualToneBins(paired)
        let counts = tones.negative.values + tones.positive.values
        var bytes = Data()
        for count in counts {
            var n = UInt32(count).bigEndian
            withUnsafeBytes(of: &n) { bytes.append(contentsOf: $0) }
        }
        let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        try expect(digest == golden && tones.negative.count == 10_624, "shared black-and-white paired-bin oracle differed: \(digest)")
    }
    let film = PapergradeFilm(paper: 0, filter: 0, grain: 0, seed: 0)
    for (w, h) in [(256,1), (1,256), (256,128)] {
        let gradient = try opaqueFixture(w,h) { x,y in let n = UInt8(w == 1 ? y : x); return (n,n,n) }
        let tones = try checkActualToneBins(Darkroom.paired(gradient, film: film))
        let perBin = 4*min(128,min(w,h))
        try expect(tones.negative.values == Array(repeating: perBin, count: 32), "even 8-bit ramp, center-grid endpoints, or thin image statistics incorrect")
    }
    let boundary = try opaqueFixture(4,1) { x,_ in let n: UInt8 = [7,8,247,248][x]; return (n,n,n) }
    let edge = try checkActualToneBins(Darkroom.paired(boundary, film: film))
    try expect(edge.negative.dark == 1 && edge.negative.light == 1 && edge.negative.values[1] == 1 && edge.negative.values[30] == 1,
               "end bin thresholds shifted")
    let singleton = try opaqueFixture(1,1) { _,_ in (248,34,108) }
    let one = try checkActualToneBins(Darkroom.paired(singleton, film: film))
    let v = PapergradeFilm.neutral(248,34,108)
    try expect(one.negative.count == 1 && one.negative.values[Int(v)/8] == 1, "1×1 non-neutral sample lost or recolored")
    try expect(TonalShare(count: 1, total: 16_384).text == "<0.1%" && !TonalShare(count: 0, total: 16_384).rare,
               "rounding hid a true nonzero tail or mislabeled an empty tail")
    print("PASS  both shared 137×83 paired-bin SHA-256 oracles, full 8-bit ramp, sparse endpoints, narrow/1×1 fixtures")
}

@MainActor private func disclosureHeight(_ state: PrintPreviewState, width: Int, type: DynamicTypeSize) throws -> Int {
    let renderer = ImageRenderer(content: TonalProofPanel(review: state, locked: false, expand: {}, swap: {}, retry: {})
        .environment(\.dynamicTypeSize, type)
        .frame(width: CGFloat(width)).background(Ink.paper))
    renderer.scale = 1
    guard let rendered = renderer.cgImage, rendered.width == width else {
        throw CheckError.fail("actual proof disclosure did not render")
    }
    return rendered.height
}

@MainActor private func runTonalPreviewChecks() async throws {
    let fm = FileManager.default
    let base = fm.temporaryDirectory.appendingPathComponent("pg-tonal-\(UUID().uuidString)", isDirectory: true)
    defer { try? fm.removeItem(at: base) }
    let archive = NegativeArchive(root: base)
    let input = try sourceJPEG(width: 153, height: 137), seed: UInt32 = 0xB9F2
    let first = Recipe(), second = Recipe(paper: 2, filter: 2, grain: 2)
    let n = try await archive.expose(jpeg: input, recipe: first, seed: seed)
    let raw = base.appendingPathComponent(n.id.uuidString).appendingPathComponent("negative.jpg")
    let filesBefore = try Set(fm.subpathsOfDirectory(atPath: base.path))
    var state = PrintPreviewState(recipe: first)
    let originalRequest = state.request
    let plain = try await archive.preview(n.id, recipe: first, compare: false)
    try expect(!state.expanded && plain.tonal == nil && state.accept(plain, for: originalRequest) && state.canSave,
               "ordinary review lost its direct no-comparison path or can't save")
    let collapsedHeight = try disclosureHeight(state, width: 284, type: .large)
    try expect((44...50).contains(collapsedHeight), "closed disclosure unexpectedly occupies chart space")

    state.setExpanded(true)
    let opened = state.request
    try expect(state.visible == nil && state.tonal == nil && !state.canSave, "pair entry retained an old rendered image")
    let firstPair = try await archive.preview(n.id, recipe: first, compare: true)
    let tone1 = try checkActualToneBins(firstPair)
    try expect(state.accept(firstPair, for: opened) && state.canSave, "current approved comparison did not publish")
    try expect(plain.positive.width == 137 && plain.positive.height == 153 &&
               firstPair.positive.width == 137 && firstPair.positive.height == 153, "EXIF orientation lost in proof")
    let ordinary = try rgbBytes(plain.positive), compiledPair = try rgbBytes(firstPair.positive)
    for i in stride(from: 0, to: ordinary.count, by: 4) {
        try expect(ordinary[i] == compiledPair[i], "enabling comparison changed the current print")
    }
    let firstHeight = try disclosureHeight(state, width: 284, type: .large)
    let zoomedHeight = try disclosureHeight(state, width: 284, type: .accessibility3)
    try expect(firstHeight > collapsedHeight + 120 && zoomedHeight >= firstHeight,
               "open or accessible card did not lay out at narrow width: collapsed \(collapsedHeight), open \(firstHeight), accessible \(zoomedHeight)")
    state.toggleReference()
    try expect(state.visible === tone1.reference && !state.canSave && state.recipe == first, "look at reference mutated recipe or enabled saving")

    state.choose(second)
    let invalidated = state.request
    let superseded = try await archive.preview(n.id, recipe: second, compare: true)
    state.choose(first)
    state.choose(second)
    let latest = state.request
    try expect(state.usingReference && state.visible == nil && state.tonal == nil && !state.canSave,
               "new recipe briefly showed stale tones or switched away from reference")
    try expect(!state.accept(superseded, for: invalidated) && !state.accept(firstPair, for: opened), "stale A→B→A return replaced active dialogue")
    state.reject(invalidated)
    try expect(state.waiting, "a stale error replaced the active request")
    let secondPair = try await archive.preview(n.id, recipe: second, compare: true)
    let tone2 = try checkActualToneBins(secondPair)
    try expect(tone2.negative == tone1.negative && tone2.positive != tone1.positive, "editing print must change only the printed distribution")
    let original = try rgbBytes(Darkroom.decode(at: raw, maximumSide: Darkroom.previewSide))
    let reference = try rgbBytes(tone2.reference)
    let ref1 = try rgbBytes(tone1.reference)
    let developed = try rgbBytes(secondPair.positive)
    let film = PapergradeFilm(paper: second.paper, filter: second.filter, grain: second.grain, seed: seed)
    for y in 0..<153 { for x in 0..<137 {
        let i = (y*137+x)*4
        let r = original[i], g = original[i+1], b = original[i+2]
        let expectNeutral = PapergradeFilm.neutral(r,g,b), expectPrint = film.gray(r,g,b,x: x,y: y)
        try expect(reference[i] == expectNeutral && reference[i+1] == expectNeutral && reference[i+2] == expectNeutral &&
                   ref1[i] == expectNeutral && developed[i] == expectPrint && developed[i+1] == expectPrint && developed[i+2] == expectPrint,
                   "real proof code at \(x),\(y) did not use the common sRGB source or definite grain")
    } }
    try expect(state.accept(secondPair, for: latest) && state.visible === tone2.reference && !state.canSave,
               "latest pair reset reference selection or unlocked save")
    state.toggleReference()
    try expect(state.visible === secondPair.positive && state.canSave, "return did not restore current print/save")
    state.setExpanded(false)
    try expect(state.tonal == nil && !state.usingReference && state.visible === secondPair.positive && !state.waiting,
               "collapse retained comparison resources or rerendered the valid print")

    // A failed render while on the reference route must allow a direct return to ordinary print.
    state.setExpanded(true)
    let again = state.request
    try expect(!state.accept(secondPair, for: latest), "old presentation reappeared on reopen")
    try expect(state.accept(secondPair, for: again), "valid reopened presentation did not publish")
    state.toggleReference()
    state.choose(first)
    let failed = state.request
    state.reject(failed)
    state.toggleReference()
    try expect(!state.expanded && !state.usingReference && state.waiting && state.recipe == first,
               "failed comparison left the user stuck on reference or altered their recipe")
    let cancelled = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        return try await archive.preview(n.id, recipe: second, compare: true)
    }
    do { _ = try await cancelled.value; throw CheckError.fail("cancelled paired request ran to completion") } catch is CancellationError {}
    try expect(try Set(fm.subpathsOfDirectory(atPath: base.path)) == filesBefore && Data(contentsOf: raw) == input,
               "simply viewing a comparison wrote or replaced archive data")
    let export = try await archive.makePrint(n.id, recipe: second)
    try expect(try independentBins(Darkroom.decode(at: export, maximumSide: Darkroom.previewSide)) == tone2.positive.values,
               "save pipeline did not produce the selected print or saved neutral reference")
    await archive.releasePrint(export)
    try expect(!fm.fileExists(atPath: export.path) && (try Data(contentsOf: raw)) == input, "review/export changed the negative")
    print("PASS  oriented JPEG two actual proof rasters and sampled bins; old renders rejected; reference disables save; real card rendered including Dynamic Type")
}

@MainActor private func runCameraJourneyChecks() async throws {
    let fm = FileManager.default
    let base = fm.temporaryDirectory.appendingPathComponent("pg-journey-\(UUID().uuidString)", isDirectory: true)
    defer { try? fm.removeItem(at: base) }
    let archive = NegativeArchive(root: base)
    let journey = StudioJourney(archive: archive)
    try expect(journey.recent == nil && journey.emptyRecentDescription == "正在读取最近底片",
               "an unfinished cold read was mislabeled as an empty collection")
    await journey.refresh()
    try expect(journey.isCamera && journey.recent == nil && journey.emptyRecentDescription == "还没有底片",
               "known empty camera shows a fake recent entry")
    let firstRecipe = Recipe(paper: 1, filter: 2, grain: 1), secondRecipe = Recipe(paper: 3, filter: 1, grain: 0)
    try await archive.rememberFinder(firstRecipe)
    let firstShot = ExposedImage(bytes: try sourceJPEG(width: 96, height: 64), recipe: firstRecipe, seed: 0xAEF)
    let secondShot = ExposedImage(bytes: try sourceJPEG(width: 112, height: 78, orientation: 1), recipe: secondRecipe, seed: 0xBAD)
    guard let firstTicket = journey.beginExposure() else { throw CheckError.fail("could not invoke the first camera capture") }
    try expect(journey.recent == nil && journey.thumbnailRequest == nil && journey.exposure.busy,
               "a frame or ID escaped before real persistence")
    guard let first = await journey.commit(firstShot, for: firstTicket), let beforeThumb = journey.thumbnailRequest else {
        throw CheckError.fail("first actual JPEG did not commit")
    }
    let staleIndex = journey.beginInventory()
    let once = try await archive.inventory()
    let oldThumb = try await archive.recentThumbnail(beforeThumb)
    try expect(journey.isCamera && journey.recent?.negative == first && journey.recent?.image == nil &&
               !journey.exposure.busy && once.negatives.count == 1, "first commit navigated or published a fabricated thumbnail")
    _ = await journey.commit(firstShot, for: firstTicket) // duplicate callback must not make another exposure
    guard let secondTicket = journey.beginExposure() else { throw CheckError.fail("could not take another picture on the same camera") }
    try expect(journey.isCamera && journey.recent?.negative.id == first.id && !journey.openRecent(first.id),
               "second pending commit replaced the most recent durable entry early")
    guard let second = await journey.commit(secondShot, for: secondTicket), let latestThumb = journey.thumbnailRequest else {
        throw CheckError.fail("second actual JPEG did not commit")
    }
    try expect(first.id != second.id && second.recipe == secondRecipe && journey.isCamera && !journey.exposure.busy,
               "two captures did not yield distinct durable records on the same screen")
    try expect(!journey.acceptInventory(once, for: staleIndex) && !journey.acceptThumbnail(oldThumb, for: beforeThumb) &&
               journey.recent?.negative == second && journey.recent?.image == nil,
               "older index or delayed thumbnail replaced second durable capture")
    await journey.loadThumbnail(latestThumb)
    guard let newTile = journey.recent, let actualTile = newTile.image else { throw CheckError.fail("newest real thumbnail did not publish") }
    let firstPath = base.appendingPathComponent(first.id.uuidString).appendingPathComponent("negative.jpg")
    let secondPath = base.appendingPathComponent(second.id.uuidString).appendingPathComponent("negative.jpg")
    let proofURL = base.appendingPathComponent(second.id.uuidString).appendingPathComponent("proof-\(second.thumbnail.uuidString).jpg")
    try expect(try Data(contentsOf: firstPath) == firstShot.bytes && Data(contentsOf: secondPath) == secondShot.bytes,
               "capture continuity resized or overwrote the original JPEG")
    try expect(try rgbBytes(actualTile) == rgbBytes(Darkroom.decode(at: proofURL, maximumSide: NegativeArchive.proofSide)) &&
               max(actualTile.width, actualTile.height) <= NegativeArchive.proofSide, "recent tile did not use the actual bounded archive derivative")
    try checkCameraJourneyLayout(newTile)

    try expect(!journey.openRecent(first.id) && journey.openRecent(second.id), "a stale tap opened the wrong recent UUID")
    guard case let .printRoom(fromCamera) = journey.route else { throw CheckError.fail("one tap did not open actual PrintRoom route") }
    try expect(fromCamera.negative == second && fromCamera.origin == .camera && fromCamera.origin.backTitle == "回照相机",
               "recent route used wrong record, recipe, or return label")
    let proof = try await archive.preview(fromCamera.negative.id, recipe: fromCamera.negative.recipe, compare: false)
    try expect(proof.positive.width == 112 && proof.positive.height == 78, "review did not open the actual second image")
    let printEdit = Recipe(paper: 2, filter: 3, grain: 2)
    let updated = try await archive.remember(second.id, recipe: printEdit)
    try expect(!journey.finish(fromCamera, with: first) && journey.finish(fromCamera, with: updated) &&
               journey.isCamera && journey.recent?.negative == updated && journey.recent?.image == nil,
               "return route or updated proof identity is incorrect")
    guard let missingThumb = journey.thumbnailRequest else { throw CheckError.fail("new proof was not requested") }
    let newProofURL = base.appendingPathComponent(second.id.uuidString).appendingPathComponent("proof-\(updated.thumbnail.uuidString).jpg")
    try fm.removeItem(at: newProofURL) // generated scratch archive only
    await journey.loadThumbnail(missingThumb)
    try expect(!fm.fileExists(atPath: newProofURL.path) && journey.recent?.image == nil &&
               journey.recent?.negative.number == updated.number && journey.thumbnailRequest == nil,
               "missing optional thumbnail rebuilt a source or removed the real short-ID fallback")
    try expect(journey.openRecent(updated.id), "record with no thumbnail could not be reopened")
    guard case let .printRoom(revisit) = journey.route else { throw CheckError.fail("reopen did not activate review") }
    try expect(revisit.negative.recipe == printEdit && !journey.finish(fromCamera, with: updated) &&
               journey.finish(revisit, with: updated) && journey.isCamera, "a prior visit closed a new visit of the same ID")

    let junk = Data("broken synthetic proof".utf8)
    try junk.write(to: newProofURL)
    if let request = journey.thumbnailRequest { await journey.loadThumbnail(request) }
    try expect(try Data(contentsOf: newProofURL) == junk && journey.recent?.image == nil,
               "recent read repaired or rendered a damaged optional thumbnail")
    guard let failed = journey.beginExposure() else { throw CheckError.fail("camera did not release busy state") }
    journey.exposureFailed(failed, detail: "测试中的相机不可用")
    try expect(journey.recent?.negative.id == second.id && !journey.exposure.busy, "sensor failure lost the latest record")
    journey.openSheet()
    try expect(journey.route == .sheet && journey.openFromSheet(first.id), "sheet requires camera success or failed to open the previous card")
    guard case let .printRoom(fromSheet) = journey.route else { throw CheckError.fail("sheet did not open review") }
    try expect(fromSheet.origin == .sheet && fromSheet.origin.backTitle == "收好，回印样" &&
               fromSheet.negative.recipe == firstRecipe && journey.finish(fromSheet, with: first) && journey.route == .sheet,
               "sheet and recent review routes were conflated")

    let reopenedArchive = NegativeArchive(root: base)
    let reopened = StudioJourney(archive: reopenedArchive)
    await reopened.refresh()
    try expect(reopened.recent?.negative == updated && reopened.negatives.map(\.id) == [second.id, first.id],
               "cold read lost or chose the wrong durable negative")
    guard let oldCameraRequest = reopened.thumbnailRequest else { throw CheckError.fail("reopened camera did not request its recent thumbnail") }
    reopened.openSheet()
    let beforeDelete = reopened.beginInventory()
    let oldIndex = try await reopenedArchive.inventory()
    try await reopened.remove(second.id)
    reopened.backFromSheet()
    try expect(!reopened.acceptInventory(oldIndex, for: beforeDelete) && !reopened.acceptThumbnail(actualTile, for: oldCameraRequest) &&
               reopened.recent?.negative.id == first.id && !fm.fileExists(atPath: secondPath.path),
               "delayed work resurrected a deleted thumbnail or discarded the surviving record")
    let printDir = base.appendingPathComponent(".papergrade-prints", isDirectory: true)
    let exports = (try? fm.contentsOfDirectory(atPath: printDir.path)) ?? []
    let surviving = try Data(contentsOf: firstPath)
    let finder = try await reopenedArchive.finderPreferences()
    try expect(exports.isEmpty && surviving == firstShot.bytes && finder == firstRecipe,
               "capture/recent/print review wrote an export, replaced the original, or altered finder preferences")
    print("PASS  two actual durable JPEG captures stay on camera; one-tap print uses exact committed ID/origin; stale/corrupt/reopened/deleted work is safe; zero prints")
}

private struct CameraJourneyLayoutFixture: View {
    let recent: RecentNegative?
    var body: some View {
        CameraPortrait(
            heading: CameraHeader(count: recent == nil ? 0 : 2, busy: false, openSheet: {}),
            finder: Color(red: 0, green: 0, blue: 1).frame(idealHeight: 1900, maxHeight: .infinity),
            station: VStack(spacing: 11) {
                Color.gray.frame(height: 44)
                Color.gray.frame(height: 44)
                Color.gray.frame(height: 1)
                CameraShutterRow(
                    recent: CameraRecentButton(recent: recent, emptyDescription: "还没有底片", busy: false, openRecent: { _ in }),
                    settings: CameraRecipeLabel(), canShoot: true, shutter: {})
            },
            fallback: Color.red)
            .background(Ink.black)
    }
}

@MainActor private func checkCameraJourneyLayout(_ actualRecent: RecentNegative) throws {
    for (width,height) in [(320,570), (390,742)] {
        var centers = [CGFloat]()
        for recent: RecentNegative? in [nil, actualRecent] {
            let renderer = ImageRenderer(content: CameraJourneyLayoutFixture(recent: recent)
                .frame(width: CGFloat(width), height: CGFloat(height)))
            renderer.scale = 1
            guard let image = renderer.cgImage, image.width == width, image.height == height else {
                throw CheckError.fail("actual new camera station did not render")
            }
            let pixels = try rgbBytes(image)
            func code(_ x: Int, _ y: Int, _ c: Int) -> Int { Int(pixels[(y*width+x)*4+c]) }
            func paper(_ x: Int, _ y: Int) -> Bool { code(x,y,0)>168 && code(x,y,1)>163 && code(x,y,2)>150 }
            let x = width/2
            let rows = (height-100..<height).filter { paper(x,$0) }
            guard let top = rows.first, let bottom = rows.last else { throw CheckError.fail("shutter missing in production row") }
            let inset = height-1-bottom, span = bottom-top+1, middle = (top+bottom)/2
            try expect((8...22).contains(inset) && (74...76).contains(span),
                       "\(width)×\(height) actual shutter clips or floats: \(span)pt, inset \(inset)pt")
            let columns = (x-42...x+42).filter { paper($0,middle) }
            guard let left = columns.first, let right = columns.last else { throw CheckError.fail("shutter ring width missing") }
            let midpoint = CGFloat(left+right+1)/2
            try expect(abs(midpoint-CGFloat(width)/2) <= 1, "latest proof made the shutter row asymmetrical")
            centers.append(midpoint)
            let redRegistration = (height-100..<height).contains { y in
                (18..<74).contains { px in
                    let r = code(px,y,0), g = code(px,y,1), b = code(px,y,2)
                    return r > 140 && r > g+45 && r > b+45
                }
            }
            try expect(redRegistration == (recent != nil), "empty recent has a false photo indicator or real proof did not render")
        }
        try expect(centers[0] == centers[1], "recent data caused the shutter to move in the same viewport")
    }
    print("PASS  actual header, recent tile, recipe label and 76pt shutter render at 320×570/390×742, same center and ≈12pt lower inset")
}

// Same authored precursor as shared/strip_geometry.py. Encode a real lossy JPEG
// twice, with an upright tag and with EXIF-6, without bundling any fixture media.
private func authoredStripJPEG(orientation: Int) throws -> Data {
    let source = try opaqueFixture(240,360) { x,y in
        let value: UInt8
        if (12..<84).contains(x) && (14..<68).contains(y) { value = ((x-12)/6).isMultiple(of: 2) ? 19 : 37 }
        else if (156..<228).contains(x) && (292..<346).contains(y) { value = ((x-156)/6).isMultiple(of: 2) ? 214 : 238 }
        else { value = 143 }
        return (value,value,value)
    }
    return try encodeStripTestJPEG(source, orientation: orientation)
}
private func encodeStripTestJPEG(_ source: CGImage, orientation: Int) throws -> Data {
    let output = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else { throw StudioError.write }
    let options: [CFString:Any] = [kCGImagePropertyOrientation: orientation, kCGImageDestinationLossyCompressionQuality: 0.94]
    CGImageDestinationAddImage(dest, source, options as CFDictionary)
    guard CGImageDestinationFinalize(dest) else { throw StudioError.write }
    return output as Data
}
private struct AuthoredStripFixture {
    let bytes: Data
    let negative: Negative
    let uprightSource: CGImage
    let dark: StripPosition
    let pale: StripPosition
    let darkWindow: CGRect
    let paleWindow: CGRect
    let darkCenter: CGPoint
    let paleCenter: CGPoint

    static func archive(_ rotated: Bool, in archive: NegativeArchive, under root: URL, recipe: Recipe) async throws -> Self {
        let bytes = try authoredStripJPEG(orientation: rotated ? 6 : 1)
        let item = try await archive.expose(jpeg: bytes, recipe: recipe, seed: 0x31AE)
        let path = root.appendingPathComponent(item.id.uuidString).appendingPathComponent("negative.jpg")
        let decoded = try Darkroom.decode(at: path, maximumSide: 360)
        let dims = rotated ? (360,240) : (240,360)
        try expect(decoded.width == dims.0 && decoded.height == dims.1, "fixture orientation was not baked")
        return Self(bytes: bytes, negative: item, uprightSource: decoded,
            dark: rotated ? .upperRight : .upperLeft, pale: rotated ? .lowerLeft : .lowerRight,
            darkWindow: rotated ? CGRect(x: 225,y: 0,width: 135,height: 90) : CGRect(x: 0,y: 0,width: 90,height: 135),
            paleWindow: rotated ? CGRect(x: 0,y: 150,width: 135,height: 90) : CGRect(x: 150,y: 225,width: 90,height: 135),
            darkCenter: rotated ? CGPoint(x: 319,y: 48) : CGPoint(x: 48,y: 41),
            paleCenter: rotated ? CGPoint(x: 41,y: 192) : CGPoint(x: 192,y: 319))
    }
}
private func checkStripCodes(_ batch: StripBatch, in box: CGRect, input: CGImage, filter: Int, grain: Int, seed: UInt32) throws {
    // The expected rectangle and source sampling are independent of the product
    // geometry and crop rasterizer. Compare every native rendered paper pixel.
    let w = Int(box.width), h = Int(box.height), x0 = Int(box.minX), y0 = Int(box.minY)
    let win = batch.window
    try expect(win.x == x0 && win.y == y0 && win.width == w && win.height == h,
               "unexpected upright proof window: \(win)")
    try expect(batch.tiles.count == 4 && batch.tiles.allSatisfy { $0.width == w && $0.height == h },
               "paper crops disagree or letterbox pixels leaked into the raster")
    let decoded = try rgbBytes(input)
    for (paper, tile) in batch.tiles.enumerated() {
        let actual = try rgbBytes(tile), film = PapergradeFilm(paper: paper, filter: filter, grain: grain, seed: seed)
        for y in 0..<h { for x in 0..<w {
            let origin = 4*((y+y0)*input.width+x+x0), i = 4*(y*w+x)
            let want = film.gray(decoded[origin], decoded[origin+1], decoded[origin+2], x: x+x0, y: y+y0)
            if actual[i] != want || actual[i+1] != want || actual[i+2] != want {
                throw CheckError.fail("paper \(paper) differs from actual source crop at \(x),\(y): \(actual[i]) vs \(want)")
            }
        } }
    }
}

@MainActor private func runProofRegionChecks() async throws {
    let fm = FileManager.default, base = fm.temporaryDirectory.appendingPathComponent("pg-strip-\(UUID().uuidString)", isDirectory: true)
    defer { try? fm.removeItem(at: base) }
    let archive = NegativeArchive(root: base)
    let recipe = Recipe(paper: 1, filter: 2, grain: 2)
    try expect(StripPosition.allCases.map { $0.title } == ["整张","左上","上方","右上","左侧","中央","右侧","左下","下方","右下"],
               "menu order no longer corresponds to upright row-major positions")
    // At this size both strip decodes preserve every source pixel. Give the
    // two renderings the same recipe and compare their identical source area,
    // including after EXIF orientation. No strip coordinate helper in this oracle.
    for orientation in [1,6] {
        let jpeg = try sourceJPEG(width: 200, height: 200, orientation: orientation)
        let n = try await archive.expose(jpeg: jpeg, recipe: recipe, seed: 123)
        let original = base.appendingPathComponent(n.id.uuidString).appendingPathComponent("negative.jpg")
        for grain in [0,2] {
            let full = try await archive.testStrip(n.id, filter: recipe.filter, grain: grain)
            let crop = try await archive.testStrip(n.id, filter: recipe.filter, grain: grain, position: .lowerRight)
            try expect(full.tiles.count == 4 && crop.tiles.count == 4, "not all paper grades present")
            for paper in full.tiles.indices {
                let f = full.tiles[paper], c = crop.tiles[paper]
                try expect(f.width == 200 && f.height == 200 && c.width == 75 && c.height == 75,
                           "overlap fixture was resampled")
                let whole = try rgbBytes(f), region = try rgbBytes(c)
                for y in 0..<75 {
                    let i = 4*((y+125)*200+125), j = 4*y*75
                    try expect(whole[i..<(i+300)].elementsEqual(region[j..<(j+300)]),
                               "same source pixels changed between proof positions at grain " + String(grain))
                }
            }
        }
        try expect(try Data(contentsOf: original) == jpeg, "checking strip overlap altered the negative")
    }
    for rotate in [false,true] {
        let f = try await AuthoredStripFixture.archive(rotate, in: archive, under: base, recipe: recipe)
        let n = f.negative
        var state = StripReviewState(negativeID: n.id, recipe: recipe)
        let wholeKey = state.request
        let whole = try await archive.testStrip(n.id, filter: recipe.filter, grain: recipe.grain)
        try expect(state.position == .whole && state.accept(whole, for: wholeKey) && state.outline == nil &&
                   whole.window.width == n.sourceWidth && whole.window.height == n.sourceHeight,
                   "the default is not the entire original, or shows a spurious mask")
        let full = try await archive.preview(n.id, recipe: recipe, compare: true)
        var review = PrintPreviewState(recipe: recipe)
        review.setExpanded(true)
        let unchanged = review.request
        try expect(review.accept(full, for: unchanged) && review.canSave, "full proof did not become exportable")

        state.choose(f.dark)
        let obsoleteDark = state.request
        let dark = try await archive.testStrip(n.id, filter: recipe.filter, grain: recipe.grain, position: f.dark)
        state.choose(f.pale); state.choose(f.dark)
        try expect(!state.accept(dark, for: obsoleteDark) && !state.accept(whole, for: wholeKey) &&
                   state.waiting && state.batch == nil && state.outline == nil, "a stale crop resurfaced after rapid A→B→A")
        let darkerKey = state.request
        try expect(state.accept(dark, for: darkerKey) && state.outline?.position == f.dark, "new valid region did not leave a frame")
        try checkStripCodes(dark, in: f.darkWindow, input: f.uprightSource, filter: recipe.filter, grain: recipe.grain, seed: n.seed)

        var newPaper = recipe; newPaper.paper = 3
        state.configure(newPaper)
        try expect(state.request == darkerKey && state.batch != nil && state.outline == dark.window,
                   "paper selection reprocessed all four tiles or dropped their matched outline")
        state.choose(f.pale)
        let oldPale = state.request
        let pale = try await archive.testStrip(n.id, filter: recipe.filter, grain: recipe.grain, position: f.pale)
        try checkStripCodes(pale, in: f.paleWindow, input: f.uprightSource, filter: recipe.filter, grain: recipe.grain, seed: n.seed)
        let darkGray = try rgbBytes(dark.tiles[0]), paleGray = try rgbBytes(pale.tiles[0])
        let lo = stride(from: 0, to: darkGray.count, by: 4).map { darkGray[$0] }
        let hi = stride(from: 0, to: paleGray.count, by: 4).map { paleGray[$0] }
        try expect(lo.min() ?? 255 < 30 && hi.max() ?? 0 > 230 && Set(lo.filter { $0 < 84 }).count > 5 &&
                   Set(hi.filter { $0 > 185 }).count > 8, "representative edge zones lost genuine dark/pale texture")
        var changed = newPaper
        changed.filter = 3; changed.grain = 1; state.configure(changed)
        try expect(!state.accept(pale, for: oldPale) && state.position == f.pale && state.batch == nil,
                   "an obsolete filter/grain produced an active crop")
        let latest = state.request
        let filtered = try await archive.testStrip(n.id, filter: changed.filter, grain: changed.grain, position: f.pale)
        try expect(state.accept(filtered, for: latest), "new settings did not resolve same region")
        try checkStripCodes(filtered, in: f.paleWindow, input: f.uprightSource, filter: changed.filter, grain: changed.grain, seed: n.seed)
        try expect(review.request == unchanged && review.visible === full.positive && review.canSave &&
                   review.tonal?.negative.count == full.tonal?.negative.count,
                   "strip requests interfered with the full print or toner comparison")

        // Change paper while a region remains selected, then save normally. The
        // archive/export APIs never see a region or a destructive crop.
        _ = try await archive.remember(n.id, recipe: changed)
        let export = try await archive.makePrint(n.id, recipe: changed)
        let png = try Darkroom.decode(at: export, maximumSide: 360)
        let independentFull = try Darkroom.positive(f.uprightSource, film: PapergradeFilm(paper: changed.paper, filter: changed.filter, grain: changed.grain, seed: n.seed))
        try expect(png.width == n.sourceWidth && png.height == n.sourceHeight &&
                   rgbBytes(png) == rgbBytes(independentFull), "export used a proof window or the wrong paper")
        let exports = try fm.contentsOfDirectory(atPath: export.deletingLastPathComponent().path)
        try expect(exports.count == 1, "changing a window wrote an extra raster")
        await archive.releasePrint(export)
        let original = base.appendingPathComponent(n.id.uuidString).appendingPathComponent("negative.jpg")
        try expect(try Data(contentsOf: original) == f.bytes, "proof or save modified the JPEG")
        state.close()
        try expect(state.position == .whole && state.outline == nil && !state.accept(filtered, for: latest),
                   "exit retained a recipe window or let previous work republish")
    }

    for (w,h,box) in [(2,2,CGRect(x: 1,y: 1,width: 1,height: 1)), (7,9,CGRect(x: 4,y: 5,width: 3,height: 4))] {
        let source = try opaqueFixture(w,h) { x,y in (UInt8(70+11*x), UInt8(40+14*y), UInt8(110+10*y)) }
        let bytes = try encodeStripTestJPEG(source, orientation: 1)
        let n = try await archive.expose(jpeg: bytes, recipe: Recipe(), seed: 17)
        let path = base.appendingPathComponent(n.id.uuidString).appendingPathComponent("negative.jpg")
        let pixels = try Darkroom.decode(at: path, maximumSide: 30)
        let batch = try await archive.testStrip(n.id, filter: 3, grain: 0, position: .lowerRight)
        try checkStripCodes(batch, in: box, input: pixels, filter: 3, grain: 0, seed: n.seed)
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await archive.testStrip(n.id, filter: 0, grain: 0, position: .upperLeft)
        }
        do { _ = try await cancelled.value; throw CheckError.fail("cancelled strip lane published") } catch is CancellationError {}
    }
    print("PASS  original EXIF 1/6 fixtures, exact four-paper ROI pixels, tiny/odd edges, stale/cancelled requests, whole-frame export and unchanged original")
}

@MainActor private func runProofFittingChecks() async throws {
    let fm = FileManager.default, base = fm.temporaryDirectory.appendingPathComponent("pg-strip-layout-\(UUID().uuidString)", isDirectory: true)
    defer { try? fm.removeItem(at: base) }
    let archive = NegativeArchive(root: base)
    let backdrop = Color(red: 0.70, green: 0.035, blue: 0.45)
    func render(_ image: CGImage, outline: ProofWindow? = nil, width: Int, height: Int, inset: CGFloat = 0, scale: Int = 1) throws -> [UInt8] {
        let renderer = ImageRenderer(content: ProofFittedImage(image: image, outline: outline).padding(inset)
            .frame(width: CGFloat(width), height: CGFloat(height)).background(backdrop)
            .environment(\.displayScale, CGFloat(scale)))
        renderer.scale = CGFloat(scale)
        renderer.isOpaque = true
        guard let result = renderer.cgImage, result.width == width*scale && result.height == height*scale else {
            throw CheckError.fail("native proof did not render at bounded size")
        }
        return try rgbBytes(result)
    }
    // Independent test geometry; does not use FinderGeometry.fit or ProofWindow.project.
    func fit(sourceW: Int, sourceH: Int, width: Int, height: Int, inset: Double = 0) -> (Double,Double,Double) {
        let scale = min((Double(width)-2*inset)/Double(sourceW),(Double(height)-2*inset)/Double(sourceH))
        return ((Double(width)-Double(sourceW)*scale)/2, (Double(height)-Double(sourceH)*scale)/2, scale)
    }

    for rotate in [false,true] {
        let f = try await AuthoredStripFixture.archive(rotate, in: archive, under: base, recipe: Recipe())
        let n = f.negative
        let defaultStrip = try await archive.testStrip(n.id, filter: 0, grain: 0)
        let full = try await archive.preview(n.id, recipe: Recipe(), compare: false)
        let crop = try await archive.testStrip(n.id, filter: 0, grain: 0, position: f.dark)
        let small = try render(defaultStrip.tiles[0], width: 64, height: 48)
        let (tileX,tileY,tileScale) = fit(sourceW: n.sourceWidth, sourceH: n.sourceHeight, width: 64, height: 48)
        func tile(_ p: CGPoint) -> UInt8 { small[(Int(tileY+Double(p.y)*tileScale)*64+Int(tileX+Double(p.x)*tileScale))*4] }
        try expect(tile(f.darkCenter) < 75 && tile(f.paleCenter) > 190 && small[0] > 140 && small[1] < 45,
                   "real whole-frame tile clipped off a detail patch or painted its letterbox")

        let orientation = rotate ? 6 : 1
        for (w,h,scale) in [(192,192,1), (192,192,2), (173,139,1)] {
            let (left,top,pitch) = fit(sourceW: n.sourceWidth, sourceH: n.sourceHeight, width: w, height: h, inset: 6)
            let plain = try render(full.positive, width: w, height: h, inset: 6, scale: scale)
            let defaultFrame = try render(full.positive, outline: defaultStrip.window, width: w, height: h, inset: 6, scale: scale)
            let marked = try render(full.positive, outline: crop.window, width: w, height: h, inset: 6, scale: scale)
            try expect(plain == defaultFrame, "整张 added an outline or modified the proof")
            let s = Double(scale), rasterW = w*scale, rasterH = h*scale
            let expected = CGRect(x: (left+Double(f.darkWindow.minX)*pitch)*s, y: (top+Double(f.darkWindow.minY)*pitch)*s,
                                  width: Double(f.darkWindow.width)*pitch*s, height: Double(f.darkWindow.height)*pitch*s)
            var minX = rasterW, minY = rasterH, maxX = -1, maxY = -1, count = 0
            var low = 255, high = 0, lowDelta = 0, highDelta = 0
            var dark = Array(repeating: Set<Int>(), count: 4), light = dark
            var outside = 0, interior = 0
            let core = expected.insetBy(dx: 3*s, dy: 3*s)
            for y in 0..<rasterH { for x in 0..<rasterW {
                let i = 4*(y*rasterW+x)
                if plain[i] == marked[i] && plain[i+1] == marked[i+1] && plain[i+2] == marked[i+2] { continue }
                let pixel = CGRect(x: x, y: y, width: 1, height: 1)
                minX = min(minX,x); minY = min(minY,y); maxX = max(maxX,x); maxY = max(maxY,y); count += 1
                // One destination pixel can straddle a fractional edge; never
                // allow a pixel whose footprint misses the requested outline.
                if !pixel.intersects(expected) { outside += 1 }
                if core.contains(pixel) { interior += 1 }
                let before = (Int(plain[i])+Int(plain[i+1])+Int(plain[i+2]))/3
                let after = (Int(marked[i])+Int(marked[i+1])+Int(marked[i+2]))/3
                let delta = after-before
                low = min(low,after); high = max(high,after)
                lowDelta = min(lowDelta,delta); highDelta = max(highDelta,delta)
                // Independently measure both visible bands along the middle
                // half of EACH edge. Ignore corners, fractional coverage and
                // OS color-space rounding; require strong relative contrast
                // in the correct outer/inner bands, not two isolated pixels.
                func tally(_ edge: Int, along: Int, distance: Double) {
                    if delta <= -35 && distance >= -0.5 && distance <= 1.5*s { dark[edge].insert(along) }
                    if delta >= 35 && distance >= 0.5*s && distance <= 3*s + 0.5 { light[edge].insert(along) }
                }
                let px = pixel.midX, py = pixel.midY
                if py >= expected.minY + expected.height/4 && py < expected.maxY - expected.height/4 {
                    tally(0, along: y, distance: px-expected.minX)
                    tally(1, along: y, distance: expected.maxX-px)
                }
                if px >= expected.minX + expected.width/4 && px < expected.maxX - expected.width/4 {
                    tally(2, along: x, distance: py-expected.minY)
                    tally(3, along: x, distance: expected.maxY-py)
                }
            } }
            let actual = CGRect(x: minX, y: minY, width: max(0,maxX-minX+1), height: max(0,maxY-minY+1))
            let darkCounts = dark.map { $0.count }, lightCounts = light.map { $0.count }
            let edgeQuorums = [expected.height, expected.height, expected.width, expected.width].map { Int($0*0.35) }
            let details = "EXIF \(orientation), \(w)×\(h) @\(scale)×: expected \(expected), actual \(actual), changed \(count), outside \(outside), interior \(interior), dark/light \(darkCounts)/\(lightCounts), codes \(low)...\(high), delta \(lowDelta)...\(highDelta)"
            try expect(count > 0 && outside == 0 && interior == 0 && abs(actual.minX-expected.minX) <= 1 &&
                       abs(actual.minY-expected.minY) <= 1 && abs(actual.maxX-expected.maxX) <= 1 && abs(actual.maxY-expected.maxY) <= 1,
                       "native outline does not trace the exact in-image geometry; \(details)")
            try expect(edgeQuorums.indices.allSatisfy { darkCounts[$0] >= edgeQuorums[$0] && lightCounts[$0] >= edgeQuorums[$0] },
                       "native outline did not show two contrasting bands on every edge; \(details)")
            print("PASS  proof outline \(details)")
        }
    }
    print("PASS  true SwiftUI whole-fit thumbnails preserve both small edge patches; two-tone ROI matches full image bounds and touches no interior")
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
    func testRestoreAsShotAfterReopenReprintsOriginalPixelsWithoutChangingFinder() async throws { try await runShutterRecipeChecks() }
    func testDurableNonDestructiveCameraPrintPipeline() async throws { try await runArchiveChecks() }
    func testPortraitShutterStaysPinnedAndUnclipped() async throws { try await runCameraLayoutChecks() }
    func testCameraStaysReadyAcrossDurableCapturesAndReturnsByOrigin() async throws { try await runCameraJourneyChecks() }
    func testTonalProofMatchesSharedGoldenBins() throws { try runTonalGoldenChecks() }
    func testStripWindowsMatchRealUprightJPEGAndNeverCropExport() async throws { try await runProofRegionChecks() }
    func testProofStripFitAndOutlineUseExactlyTheDisplayedFrame() async throws { try await runProofFittingChecks() }
    func testTonalPreviewUsesPairedBitmapsAndRejectsStaleGenerations() async throws { try await runTonalPreviewChecks() }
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
        var review = PrintPreviewState(recipe: recipe)
        review.setExpanded(true)
        let requested = review.request
        let paired = try await archive.preview(negative.id, recipe: recipe, compare: true)
        try expect(review.accept(paired, for: requested), "pre-save comparison did not publish")
        review.toggleReference()
        try expect(!review.canSave, "reference must never be handed to Photos")
        review.toggleReference()
        review.setExpanded(false)
        try expect(review.canSave && review.tonal == nil && review.recipe == recipe, "current print not restored before the one PhotoKit write")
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
        try await runShutterRecipeChecks()
        try await runFinderChecks()
        try runFinderGeometryChecks()
        try runFinderTapGuards()
        try runCameraLayoutChecks()
        try runTonalGoldenChecks()
        try await runTonalPreviewChecks()
        try await runCameraJourneyChecks()
        try await runProofRegionChecks()
        try await runProofFittingChecks()
    }
}
#endif
