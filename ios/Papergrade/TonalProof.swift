import CoreGraphics
import Foundation

enum TonalSampling {
    static func centers(_ extent: Int) -> [Int] {
        let count = min(128, extent)
        guard count > 0 else { return [] }
        return (0..<count).map { ((2 * $0 + 1) * extent) / (2 * count) }
    }
}

struct TonalBins: Equatable {
    let values: [Int] // 32 bands; 0…7 and 248…255 at the ends.
    var count: Int { values.reduce(0, +) }
    var dark: Int { values[0] }
    var light: Int { values[31] }
}

struct TonalShare {
    let count: Int
    let total: Int
    var rare: Bool { count > 0 && count * 1_000 < total }
    var text: String {
        guard total > 0 else { return "0.0%" }
        if rare { return "<0.1%" }
        return (Double(count)/Double(total)).formatted(.percent.precision(.fractionLength(1)))
    }
    var spoken: String { rare ? "小于百分之零点一" : text }
}

struct TonalProof {
    let reference: CGImage
    let negative: TonalBins
    let positive: TonalBins
    var maximumBin: Int { max(1, negative.values.max() ?? 0, positive.values.max() ?? 0) }
}

struct PreviewFrame {
    let positive: CGImage
    let tonal: TonalProof?
}

// Used by the actual print room and the async regression tests. A recipe can
// recur (A→B→A), so equality of recipes alone never authorizes a render result.
struct PrintPreviewState {
    struct Request: Hashable {
        let generation: UInt64
        let recipe: Recipe
        let compare: Bool
    }

    private(set) var request: Request
    private(set) var positive: CGImage?
    private(set) var tonal: TonalProof?
    private(set) var usingReference = false
    private(set) var failed = false
    var recipe: Recipe { request.recipe }
    var expanded: Bool { request.compare }
    var waiting: Bool { positive == nil && !failed }
    var visible: CGImage? { usingReference ? tonal?.reference : positive }
    var canSave: Bool { !usingReference && positive != nil }

    init(recipe: Recipe) { request = Request(generation: 0, recipe: recipe, compare: false) }

    private mutating func advance(recipe: Recipe, compare: Bool, preservePrint: Bool = false) {
        request = Request(generation: request.generation &+ 1, recipe: recipe, compare: compare)
        tonal = nil
        usingReference = compare && usingReference
        failed = false
        if !preservePrint { positive = nil }
    }

    mutating func choose(_ next: Recipe) {
        guard next.valid, next != recipe else { return }
        advance(recipe: next, compare: expanded)
    }
    mutating func setExpanded(_ enabled: Bool) {
        guard expanded != enabled else { return }
        // Release the prior print on entry so a paired render never retains two
        // full proof bitmaps; on exit keep the already rendered current print.
        advance(recipe: recipe, compare: enabled, preservePrint: !enabled)
    }
    mutating func toggleReference() {
        guard expanded, usingReference || tonal != nil else { return }
        // A failed pair can still be bypassed to develop the ordinary print.
        if usingReference && failed { setExpanded(false) }
        else { usingReference.toggle() }
    }
    mutating func retry() { advance(recipe: recipe, compare: expanded) }

    @discardableResult
    mutating func accept(_ frame: PreviewFrame, for completed: Request) -> Bool {
        guard completed == request, waiting, (frame.tonal != nil) == completed.compare else { return false }
        if let tonal = frame.tonal {
            guard tonal.reference.width == frame.positive.width, tonal.reference.height == frame.positive.height else { return false }
        }
        positive = frame.positive; tonal = frame.tonal
        return true
    }
    mutating func reject(_ completed: Request) {
        guard completed == request, waiting else { return }
        failed = true
    }
}
