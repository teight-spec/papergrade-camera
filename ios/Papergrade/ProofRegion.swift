import CoreGraphics
import Foundation

enum StripPosition: Int, CaseIterable, Identifiable {
    case whole, upperLeft, upper, upperRight, left, center, right, lowerLeft, lower, lowerRight

    var id: Int { rawValue }
    var title: String {
        ["整张", "左上", "上方", "右上", "左侧", "中央", "右侧", "左下", "下方", "右下"][rawValue]
    }
}

// Integral edges in EXIF-upright original pixels, never decoded preview points,
// raw orientation, or the surrounding letterbox. The fractional projection
// makes the strip renderer and the onscreen outline use the same boundaries.
struct ProofWindow: Equatable {
    let position: StripPosition
    let sourceWidth: Int
    let sourceHeight: Int
    let x: Int
    let y: Int
    let width: Int
    let height: Int

    init?(position: StripPosition, width w: Int, height h: Int) {
        guard (1...100_000).contains(w), (1...100_000).contains(h) else { return nil }
        sourceWidth = w; sourceHeight = h; self.position = position
        if position == .whole { x = 0; y = 0; width = w; height = h }
        else {
            let index = position.rawValue - 1
            width = (3*w + 7)/8; height = (3*h + 7)/8
            x = (w-width)*(index % 3)/2; y = (h-height)*(index / 3)/2
        }
    }

    func project(onto image: CGRect) -> CGRect {
        let sx = image.width/CGFloat(sourceWidth), sy = image.height/CGFloat(sourceHeight)
        return CGRect(x: image.minX + CGFloat(x)*sx, y: image.minY + CGFloat(y)*sy,
                      width: CGFloat(width)*sx, height: CGFloat(height)*sy)
    }
}

struct StripBatch {
    let window: ProofWindow
    let tiles: [CGImage]
}

// Only this state observes a strip location. It is independent of the full
// preview, paper save and tonality workflows; a paper tap doesn't rerender it.
struct StripReviewState {
    struct Request: Hashable {
        let negativeID: UUID
        let generation: UInt64
        let position: StripPosition
        let filter: Int
        let grain: Int
    }

    private(set) var request: Request
    private(set) var batch: StripBatch?
    private(set) var failed = false
    var waiting: Bool { batch == nil && !failed }
    var position: StripPosition { request.position }

    init(negativeID: UUID, recipe: Recipe) {
        request = Request(negativeID: negativeID, generation: 0, position: .whole, filter: recipe.filter, grain: recipe.grain)
    }
    private mutating func advance(position: StripPosition, filter: Int, grain: Int) {
        request = Request(negativeID: request.negativeID, generation: request.generation &+ 1,
                          position: position, filter: filter, grain: grain)
        batch = nil; failed = false
    }
    mutating func choose(_ position: StripPosition) {
        guard position != self.position else { return }
        advance(position: position, filter: request.filter, grain: request.grain)
    }
    mutating func configure(_ recipe: Recipe) {
        guard recipe.valid, recipe.filter != request.filter || recipe.grain != request.grain else { return }
        advance(position: position, filter: recipe.filter, grain: recipe.grain)
    }
    mutating func retry() { advance(position: position, filter: request.filter, grain: request.grain) }
    mutating func close() { advance(position: .whole, filter: request.filter, grain: request.grain) }

    @discardableResult
    mutating func accept(_ rendered: StripBatch, for completed: Request) -> Bool {
        guard completed == request, waiting, rendered.window.position == position,
              rendered.tiles.count == Recipe.papers.count, let first = rendered.tiles.first,
              rendered.tiles.allSatisfy({ $0.width == first.width && $0.height == first.height }) else { return false }
        batch = rendered
        return true
    }
    mutating func reject(_ completed: Request) {
        guard completed == request, waiting else { return }
        failed = true
    }
    var outline: ProofWindow? {
        guard let window = batch?.window, window.position != .whole else { return nil }
        return window
    }
}
