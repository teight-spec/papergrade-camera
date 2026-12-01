import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

enum Darkroom {
    static let previewSide = 1080
    static let stripSide = 220
    // Sufficient decode detail for a 3/8 window before the common 220px crop,
    // with no allocation of the full camera raster.
    static let stripWindowDecodeSide = 608
    static let maxSide = 4096
    static let maxPixels = 12_582_912
    static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    private static func source(_ url: URL) throws -> CGImageSource {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { throw StudioError.badSource }
        return src
    }
    private static func geometry(_ src: CGImageSource) throws -> (w: Int, h: Int, orientation: Int) {
        guard CGImageSourceGetCount(src) > 0, let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int,
              (1...100_000).contains(w), (1...100_000).contains(h) else { throw StudioError.badSource }
        return (w,h,p[kCGImagePropertyOrientation] as? Int ?? 1)
    }
    static func dimensions(data: Data) throws -> (Int,Int) {
        guard let src = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetType(src) as String? == UTType.jpeg.identifier else { throw StudioError.badSource }
        let g = try geometry(src)
        return (5...8).contains(g.orientation) ? (g.h,g.w) : (g.w,g.h)
    }
    static func cappedSide(width: Int, height: Int, requested: Int) -> Int {
        let side = max(width,height)
        let scale = min(1.0, sqrt(Double(maxPixels) / (Double(width)*Double(height))))
        var limit = max(1, min(maxSide, requested, Int(floor(Double(side)*scale))))
        // Image I/O may round the short edge up by a pixel.
        while limit > 1 && limit * Int(ceil(Double(min(width,height))*Double(limit)/Double(side))) > maxPixels { limit -= 1 }
        return limit
    }
    static func decode(at url: URL, maximumSide: Int) throws -> CGImage {
        let src = try source(url), g = try geometry(src)
        return try decoded(src, width: g.w, height: g.h, maximumSide: maximumSide)
    }
    private static func decoded(_ src: CGImageSource, width: Int, height: Int, maximumSide: Int) throws -> CGImage {
        let limit = cappedSide(width: width, height: height, requested: maximumSide)
        let options: [CFString:Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: limit,
            kCGImageSourceShouldCacheImmediately: true]
        guard let image = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary),
              image.width <= limit, image.height <= limit else { throw StudioError.badSource }
        return image
    }

    static func paperStrips(at url: URL, originalWidth: Int, originalHeight: Int, filter: Int, grain: Int,
                            seed: UInt32, position: StripPosition) throws -> StripBatch {
        try Task.checkCancellation()
        let src = try source(url), g = try geometry(src)
        let (w,h) = (5...8).contains(g.orientation) ? (g.h,g.w) : (g.w,g.h)
        guard w == originalWidth, h == originalHeight, let window = ProofWindow(position: position, width: w, height: h) else {
            throw StudioError.badSource
        }
        let whole = try decoded(src, width: g.w, height: g.h, maximumSide: position == .whole ? stripSide : stripWindowDecodeSide)
        try Task.checkCancellation()
        let input = position == .whole ? whole : try cropStrip(whole, to: window)
        let tiles = try Recipe.papers.indices.map { paper in
            try Task.checkCancellation()
            return try positive(input, film: PapergradeFilm(paper: paper, filter: filter, grain: grain, seed: seed), proofWindow: window)
        }
        return StripBatch(window: window, tiles: tiles)
    }

    private static func cropStrip(_ image: CGImage, to window: ProofWindow) throws -> CGImage {
        let scale = min(1, CGFloat(stripSide)/CGFloat(max(window.width, window.height)))
        let w = max(1, Int((CGFloat(window.width)*scale).rounded()))
        let h = max(1, Int((CGFloat(window.height)*scale).rounded()))
        let info = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.noneSkipLast.rawValue
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w*4,
                                  space: sRGB, bitmapInfo: info) else { throw StudioError.badSource }
        // A normalized clip, not an integer crop of the reduced bitmap. The
        // same true source edges remain indicated on a differently sized proof.
        let sx = CGFloat(w)/CGFloat(window.width), sy = CGFloat(h)/CGFloat(window.height)
        let draw = CGRect(x: -CGFloat(window.x)*sx,
                          y: -CGFloat(window.sourceHeight-window.y-window.height)*sy,
                          width: CGFloat(window.sourceWidth)*sx, height: CGFloat(window.sourceHeight)*sy)
        ctx.interpolationQuality = image.width == window.sourceWidth && image.height == window.sourceHeight && scale == 1 ? .none : .medium
        ctx.draw(image, in: draw)
        guard let result = ctx.makeImage() else { throw StudioError.badSource }
        return result
    }

    // One opaque RGBA sRGB bitmap. Core Graphics color-manages the source profile on draw.
    // The canonical integer transform writes three strictly equal sRGB codes in place.
    static func positive(_ image: CGImage, film: PapergradeFilm) throws -> CGImage {
        try positive(image, film: film, proofWindow: nil)
    }

    private static func positive(_ image: CGImage, film: PapergradeFilm, proofWindow: ProofWindow?) throws -> CGImage {
        let w = image.width, h = image.height
        guard w > 0, h > 0, max(w,h) <= maxSide, w*h <= maxPixels,
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w*4,
                space: sRGB, bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.noneSkipLast.rawValue),
              let base = ctx.data?.assumingMemoryBound(to: UInt8.self) else { throw StudioError.badSource }
        ctx.interpolationQuality = .none
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        // Anchor strip grain to the upright original, not to the selected
        // crop or thumbnail origin. Full prints keep their existing path.
        let sourceXs = proofWindow.map { window in (0..<w).map { window.x + $0 * window.width / w } }
        for y in 0..<h {
            if y.isMultiple(of: 32) { try Task.checkCancellation() }
            let sourceY = proofWindow.map { $0.y + y * $0.height / h } ?? y
            var p = base.advanced(by: y*ctx.bytesPerRow)
            for x in 0..<w {
                let v = film.gray(p[0], p[1], p[2], x: sourceXs?[x] ?? x, y: sourceY)
                p[0] = v; p[1] = v; p[2] = v; p += 4
            }
        }
        guard let output = ctx.makeImage() else { throw StudioError.badSource }
        return output
    }
    static func render(at url: URL, recipe: Recipe, seed: UInt32, maximumSide: Int) throws -> CGImage {
        guard recipe.valid else { throw StudioError.metadata }
        try Task.checkCancellation()
        let image = try decode(at: url, maximumSide: maximumSide)
        return try positive(image, film: PapergradeFilm(paper: recipe.paper, filter: recipe.filter, grain: recipe.grain, seed: seed))
    }
    // This path runs only when the darkroom comparison is open. One decode,
    // one input color conversion, and one extra sRGB bitmap of preview size.
    static func paired(_ image: CGImage, film: PapergradeFilm) throws -> PreviewFrame {
        try Task.checkCancellation()
        let w = image.width, h = image.height
        let info = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.noneSkipLast.rawValue
        guard w > 0, h > 0, max(w,h) <= previewSide,
              let print = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w*4, space: sRGB, bitmapInfo: info),
              let gray = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w*4, space: sRGB, bitmapInfo: info),
              let printed = print.data?.assumingMemoryBound(to: UInt8.self),
              let neutral = gray.data?.assumingMemoryBound(to: UInt8.self) else { throw StudioError.badSource }
        print.interpolationQuality = .none
        print.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        for y in 0..<h {
            if y.isMultiple(of: 32) { try Task.checkCancellation() }
            var p = printed.advanced(by: y*print.bytesPerRow), n = neutral.advanced(by: y*gray.bytesPerRow)
            for x in 0..<w {
                let direct = PapergradeFilm.neutral(p[0], p[1], p[2]), developed = film.gray(p[0], p[1], p[2], x: x, y: y)
                n[0] = direct; n[1] = direct; n[2] = direct; n[3] = 255; n += 4
                p[0] = developed; p[1] = developed; p[2] = developed; p += 4
            }
        }
        // Sample the actual displayed output codes, after paper/filter/grain.
        // At most 128×128 points on each image and identical positions on both.
        let xs = TonalSampling.centers(w), ys = TonalSampling.centers(h)
        var neg = [Int](repeating: 0, count: 32), pos = neg
        for y in ys {
            try Task.checkCancellation()
            let p = printed.advanced(by: y*print.bytesPerRow), n = neutral.advanced(by: y*gray.bytesPerRow)
            for x in xs {
                neg[Int(n[x*4] >> 3)] += 1; pos[Int(p[x*4] >> 3)] += 1
            }
        }
        guard let developed = print.makeImage(), let reference = gray.makeImage() else { throw StudioError.badSource }
        return PreviewFrame(positive: developed, tonal: TonalProof(reference: reference,
            negative: TonalBins(values: neg), positive: TonalBins(values: pos)))
    }

    static func write(_ image: CGImage, to url: URL, png: Bool) throws {
        // A fresh destination receives only our developed pixels. Do not copy the source
        // CGImageSource, EXIF/IPTC/XMP/GPS, date, orientation, preview, or maker dictionary.
        let type = png ? UTType.png.identifier : UTType.jpeg.identifier
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, type as CFString, 1, nil) else { throw StudioError.write }
        let properties: [CFString:Any] = png ? [:] : [kCGImageDestinationLossyCompressionQuality: 0.87]
        CGImageDestinationAddImage(dest, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw StudioError.write }
    }
}
