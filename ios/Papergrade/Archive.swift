import Foundation
import CoreGraphics

struct Recipe: Codable, Equatable, Hashable {
    var paper = 0
    var filter = 0
    var grain = 0

    static let papers = ["银盐", "雾面", "硬调", "纤维"]
    static let filters = ["全色", "黄镜", "红镜", "绿镜"]
    static let grains = ["无", "细粒", "粗粒"]
    var valid: Bool { Self.papers.indices.contains(paper) && Self.filters.indices.contains(filter) && Self.grains.indices.contains(grain) }
    var label: String { valid ? [Self.papers[paper], Self.filters[filter], Self.grains[grain]].joined(separator: " · ") : "无法读取配方" }
}

// A single optional route back to the photographed look. Never a reset to defaults.
struct ShutterRecall {
    struct Action {
        let target: Recipe
        let undo: Bool
        var title: String { undo ? "撤销还原" : "还原拍摄配方" }
    }
    private let original: Recipe?
    private var before: Recipe?
    init(original: Recipe? = nil) { self.original = original?.valid == true ? original : nil }
    var hasOriginal: Bool { original != nil }
    func matchesOriginal(_ current: Recipe) -> Bool { original == current }
    func action(for current: Recipe) -> Action? {
        guard let original else { return nil }
        if current != original { return Action(target: original, undo: false) }
        return before.map { Action(target: $0, undo: true) }
    }
    mutating func take(for current: Recipe) -> Recipe? {
        guard let step = action(for: current) else { return nil }
        before = step.undo ? nil : current
        return step.target
    }
    mutating func edited() { before = nil }
}

// The original look belongs to the exposure, not to mutable print or finder preferences.
// A separate tiny record survives old versions rewriting card.json. No old records are guessed.
private struct ShutterRecord: Codable {
    let version: Int
    let id: UUID
    let seed: UInt32
    let recipe: Recipe
}

struct Negative: Identifiable, Codable, Hashable {
    let version: Int
    let id: UUID
    let date: Date
    let seed: UInt32
    let sourceWidth: Int
    let sourceHeight: Int
    var recipe: Recipe
    var thumbnail: UUID
    var number: String { String(id.uuidString.prefix(6)) }
    static func newer(_ a: Negative, _ b: Negative) -> Bool {
        if a.date != b.date { return a.date > b.date }
        return a.id.uuidString < b.id.uuidString
    }
}

struct Inventory {
    let negatives: [Negative]
    let unreadable: Int
}

enum StudioError: LocalizedError {
    case badSource, write, metadata, missing, photoDenied, photoRestricted, shot, interrupted
    var errorDescription: String? {
        switch self {
        case .badSource: return "无法显影：底片图像损坏或尺寸不受支持。"
        case .write: return "写入未完成。请检查剩余储存空间后重试。"
        case .metadata: return "这张底片的配方记录无法读取，原文件未被改动。"
        case .missing: return "找不到这张底片。请返回接触印样重新选择。"
        case .photoDenied: return "没有添加照片的权限。可在「设置」中允许纸阶添加照片，再回来重试。"
        case .photoRestricted: return "系统限制了添加照片，未保存到系统相册。"
        case .shot: return "这次曝光没有完成。请重试。"
        case .interrupted: return "相机已暂停，这次曝光未存入底片册。"
        }
    }
}

// One optional proof reader, not another capture render queue. Declining an
// obsolete request before decode saves work, and the archive can commit while
// this tiny, already-generated file is read.
private actor RecentProofReader {
    func read(_ url: URL, maximumSide: Int) throws -> CGImage {
        try Task.checkCancellation()
        let image = try Darkroom.decode(at: url, maximumSide: maximumSide)
        try Task.checkCancellation()
        return image
    }
}

// One optional strip pass at a time; never holds the main archive/export actor
// while decoding the bounded derivative or processing four papers.
private actor StripProofLane {
    func render(_ url: URL, card: Negative, filter: Int, grain: Int, position: StripPosition) throws -> StripBatch {
        try Darkroom.paperStrips(at: url, originalWidth: card.sourceWidth, originalHeight: card.sourceHeight,
                               filter: filter, grain: grain, seed: card.seed, position: position)
    }
}

// All archive/preview/export work is serialized here; at most one large still is decoded at a time.
// One directory per negative, no global database. A failed write can never replace a source image.
actor NegativeArchive {
    static let shared = NegativeArchive()
    static let proofSide = 352
    private let recentProofs = RecentProofReader()
    private let stripProofs = StripProofLane()
    private let fm = FileManager.default
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private let rootOverride: URL?
    private var activePrints = [String:URL]()
    init(root: URL? = nil) { self.rootOverride = root }

    private func root() throws -> URL {
        let url: URL
        if let rootOverride { url = rootOverride }
        else {
            let base = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            url = base.appendingPathComponent("Papergrade/Negatives", isDirectory: true)
        }
        try fm.createDirectory(at: url, withIntermediateDirectories: true)
        #if os(iOS)
        var mutable = url, values = URLResourceValues()
        values.isExcludedFromBackup = true
        try mutable.setResourceValues(values)
        try fm.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: url.path)
        #endif
        return url
    }
    private func printCache() throws -> URL {
        let base = rootOverride ?? fm.temporaryDirectory
        let url = base.appendingPathComponent(".papergrade-prints", isDirectory: true)
        try fm.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    private func folder(_ id: UUID) throws -> URL {
        try root().appendingPathComponent(id.uuidString, isDirectory: true)
    }
    private func negativeURL(_ directory: URL) -> URL { directory.appendingPathComponent("negative.jpg") }
    private func shutterURL(_ directory: URL) -> URL { directory.appendingPathComponent("shutter-recipe.json") }
    private func cardURL(_ directory: URL) -> URL { directory.appendingPathComponent("card.json") }
    private func thumbURL(_ directory: URL, _ id: UUID) -> URL { directory.appendingPathComponent("proof-\(id.uuidString).jpg") }

    private func read(_ directory: URL, id: UUID) throws -> Negative {
        let card = try decoder.decode(Negative.self, from: Data(contentsOf: cardURL(directory)))
        guard card.id == id, card.version == 1, card.recipe.valid,
              card.sourceWidth > 0, card.sourceHeight > 0,
              fm.fileExists(atPath: negativeURL(directory).path) else { throw StudioError.metadata }
        return card
    }

    // Finder preferences are separate from exposure records. Never store a seed or EV here.
    private func finderPreferenceURL() throws -> URL { try root().appendingPathComponent(".finder-recipe.json") }
    func finderPreferences() throws -> Recipe {
        let url = try finderPreferenceURL()
        guard fm.fileExists(atPath: url.path) else { return Recipe() }
        let bytes = try Data(contentsOf: url)
        guard let saved = try? decoder.decode(Recipe.self, from: bytes), saved.valid else { return Recipe() }
        return saved
    }
    func rememberFinder(_ recipe: Recipe) throws {
        try Task.checkCancellation()
        guard recipe.valid else { throw StudioError.metadata }
        // Compare inside the serialized writer, not against a possibly stale UI cache.
        if try finderPreferences() == recipe { return }
        try encoder.encode(recipe).write(to: finderPreferenceURL(), options: .atomic)
    }

    func inventory() throws -> Inventory {
        try Task.checkCancellation()
        var negatives: [Negative] = [], unreadable = 0
        let entries = try fm.contentsOfDirectory(at: root(), includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        for entry in entries {
            try Task.checkCancellation()
            guard let id = UUID(uuidString: entry.lastPathComponent) else { continue }
            do { negatives.append(try read(entry, id: id)) }
            catch { unreadable += 1 } // Never destroy a damaged exposure while scanning the sheet.
        }
        return Inventory(negatives: negatives.sorted(by: Negative.newer), unreadable: unreadable)
    }

    // Safe to run at launch, on this single actor, before any new capture. A visible UUID
    // directory is committed; only hidden staging/trash folders with a valid UUID are reaped.
    func cleanStaging() throws {
        if let cache = try? printCache(), let prints = try? fm.contentsOfDirectory(at: cache, includingPropertiesForKeys: nil) {
            for file in prints where activePrints[file.lastPathComponent] == nil && file.pathExtension == "png" && UUID(uuidString: file.deletingPathExtension().lastPathComponent) != nil {
                try? fm.removeItem(at: file)
            }
        }
        let entries = try fm.contentsOfDirectory(at: root(), includingPropertiesForKeys: nil)
        for entry in entries {
            let name = entry.lastPathComponent
            for prefix in [".stage-", ".trash-"] where name.hasPrefix(prefix) {
                if UUID(uuidString: String(name.dropFirst(prefix.count))) != nil { try? fm.removeItem(at: entry) }
            }
            if let id = UUID(uuidString: name), let current = try? read(entry, id: id),
               let children = try? fm.contentsOfDirectory(at: entry, includingPropertiesForKeys: nil) {
                let keep = thumbURL(entry, current.thumbnail).lastPathComponent
                for child in children {
                    let n = child.lastPathComponent
                    if n != keep, n.hasPrefix("proof-"), n.hasSuffix(".jpg"), UUID(uuidString: String(n.dropFirst(6).dropLast(4))) != nil {
                        try? fm.removeItem(at: child)
                    }
                }
            }
        }
    }

    func expose(jpeg: Data, recipe: Recipe, seed: UInt32) throws -> Negative {
        guard recipe.valid else { throw StudioError.metadata }
        let dimensions = try Darkroom.dimensions(data: jpeg)
        let id = UUID(), thumbnail = UUID(), directory = try root()
        let stage = directory.appendingPathComponent(".stage-\(id.uuidString)", isDirectory: true)
        try fm.createDirectory(at: stage, withIntermediateDirectories: false)
        defer { if fm.fileExists(atPath: stage.path) { try? fm.removeItem(at: stage) } }
        let src = negativeURL(stage)
        try jpeg.write(to: src, options: .atomic)
        let card = Negative(version: 1, id: id, date: Date(), seed: seed, sourceWidth: dimensions.0,
                            sourceHeight: dimensions.1, recipe: recipe, thumbnail: thumbnail)
        // Publish with the original JPEG and seed in the same staged-directory commit.
        try encoder.encode(ShutterRecord(version: 1, id: id, seed: seed, recipe: recipe))
            .write(to: shutterURL(stage), options: .atomic)
        try makeProof(card, directory: stage)
        try encoder.encode(card).write(to: cardURL(stage), options: .atomic)
        try fm.moveItem(at: stage, to: directory.appendingPathComponent(id.uuidString, isDirectory: true))
        return card
    }

    // Read only on opening a print room, never during inventory or the camera render loop.
    func shutterRecipe(for n: Negative) -> Recipe? {
        guard let dir = try? folder(n.id) else { return nil }
        let url = shutterURL(dir)
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, (1...4096).contains(size),
              let data = try? Data(contentsOf: url), let r = try? decoder.decode(ShutterRecord.self, from: data),
              r.version == 1, r.id == n.id, r.seed == n.seed, r.recipe.valid else { return nil }
        return r.recipe
    }

    private func makeProof(_ n: Negative, directory: URL) throws {
        let image = try Darkroom.render(at: negativeURL(directory), recipe: n.recipe, seed: n.seed, maximumSide: Self.proofSide)
        try Darkroom.write(image, to: thumbURL(directory, n.thumbnail), png: false)
    }
    func thumbnail(_ n: Negative) throws -> CGImage {
        let directory = try folder(n.id)
        let current = try read(directory, id: n.id)
        let url = thumbURL(directory, current.thumbnail)
        if !fm.fileExists(atPath: url.path) { try makeProof(current, directory: directory) }
        return try Darkroom.decode(at: url, maximumSide: Self.proofSide)
    }
    func recentThumbnail(_ requested: RecentThumbnailRequest) async throws -> CGImage {
        try Task.checkCancellation()
        let directory = try folder(requested.negativeID)
        let card = try read(directory, id: requested.negativeID)
        guard card.thumbnail == requested.proofID else { throw StudioError.missing }
        let url = thumbURL(directory, card.thumbnail)
        // Use only the existing small derivative. Missing or corrupt data shows
        // the real short ID, never a rebuilt proof on the shooting hot path.
        guard let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              (1...1_048_576).contains(size) else { throw StudioError.badSource }
        let image = try await recentProofs.read(url, maximumSide: Self.proofSide)
        try Task.checkCancellation()
        let current = try read(directory, id: requested.negativeID)
        guard current.thumbnail == requested.proofID else { throw StudioError.missing }
        return image
    }
    func preview(_ id: UUID, recipe: Recipe, compare: Bool) throws -> PreviewFrame {
        guard recipe.valid else { throw StudioError.metadata }
        try Task.checkCancellation()
        let directory = try folder(id), current = try read(directory, id: id)
        let url = negativeURL(directory)
        if !compare {
            return PreviewFrame(positive: try Darkroom.render(at: url, recipe: recipe, seed: current.seed, maximumSide: Darkroom.previewSide), tonal: nil)
        }
        let input = try Darkroom.decode(at: url, maximumSide: Darkroom.previewSide)
        let film = PapergradeFilm(paper: recipe.paper, filter: recipe.filter, grain: recipe.grain, seed: current.seed)
        return try Darkroom.paired(input, film: film)
    }

    func testStrip(_ id: UUID, filter: Int, grain: Int, position: StripPosition = .whole) async throws -> StripBatch {
        try Task.checkCancellation()
        let directory = try folder(id), card = try read(directory, id: id)
        let result = try await stripProofs.render(negativeURL(directory), card: card, filter: filter, grain: grain, position: position)
        try Task.checkCancellation()
        guard (try read(directory, id: id)).seed == card.seed else { throw StudioError.missing }
        return result
    }

    // Thumbnail first; card.json's atomic exchange is the commit. The previous card remains
    // usable if preparation fails, and the previous thumbnail is only removed after commit.
    func remember(_ id: UUID, recipe: Recipe) throws -> Negative {
        guard recipe.valid else { throw StudioError.metadata }
        let directory = try folder(id)
        var card = try read(directory, id: id)
        guard card.recipe != recipe else { return card }
        let old = thumbURL(directory, card.thumbnail)
        card.recipe = recipe; card.thumbnail = UUID()
        do {
            try makeProof(card, directory: directory)
            try encoder.encode(card).write(to: cardURL(directory), options: .atomic)
        } catch {
            try? fm.removeItem(at: thumbURL(directory, card.thumbnail)); throw error
        }
        try? fm.removeItem(at: old)
        return card
    }
    func makePrint(_ id: UUID, recipe: Recipe) throws -> URL {
        let directory = try folder(id), card = try read(directory, id: id)
        let image = try Darkroom.render(at: negativeURL(directory), recipe: recipe, seed: card.seed, maximumSide: Darkroom.maxSide)
        try Task.checkCancellation()
        let url = try printCache().appendingPathComponent("\(UUID().uuidString).png")
        do { try Darkroom.write(image, to: url, png: true); try Task.checkCancellation(); activePrints[url.lastPathComponent] = url; return url }
        catch { try? fm.removeItem(at: url); throw error }
    }
    func releasePrint(_ file: URL) {
        guard let originalURL = activePrints.removeValue(forKey: file.lastPathComponent) else { return }
        try? fm.removeItem(at: originalURL)
    }
    func delete(_ id: UUID) throws {
        let directory = try folder(id), base = try root()
        guard fm.fileExists(atPath: directory.path) else { throw StudioError.missing }
        let trash = base.appendingPathComponent(".trash-\(UUID().uuidString)", isDirectory: true)
        try fm.moveItem(at: directory, to: trash) // Logical removal is atomic.
        try? fm.removeItem(at: trash)
    }
}
