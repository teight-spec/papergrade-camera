import Combine
import CoreGraphics
import Foundation

struct ExposedImage {
    let bytes: Data
    let recipe: Recipe
    let seed: UInt32
}

struct PrintVisit: Equatable {
    enum Origin: Equatable {
        case camera, sheet
        var backTitle: String { self == .camera ? "回照相机" : "收好，回印样" }
    }
    let id = UUID()
    let negative: Negative
    let origin: Origin
}

enum StudioRoute: Equatable {
    case camera, sheet, printRoom(PrintVisit)
}

enum ExposurePhase: Equatable {
    case idle, exposing(UUID), writing(UUID), failed(String)

    var busy: Bool {
        switch self { case .exposing, .writing: return true; default: return false }
    }
    var text: String? {
        switch self {
        case .idle: return nil
        case .exposing: return "正在曝光"
        case .writing: return "底片入册中"
        case let .failed(detail): return detail
        }
    }
}

struct RecentThumbnailRequest: Hashable {
    let generation: UInt64
    let negativeID: UUID
    let proofID: UUID
}

struct RecentNegative {
    let negative: Negative
    let image: CGImage?
}

// Owns the actual capture→durable journal→review flow used by Studio. It can
// receive a generated JPEG on the hosted unit test without pretending it came
// from a physical camera. No turn/page change is part of a successful write.
@MainActor final class StudioJourney: ObservableObject {
    @Published private(set) var route = StudioRoute.camera
    @Published private(set) var exposure = ExposurePhase.idle
    @Published private(set) var negatives: [Negative] = []
    @Published private(set) var recent: RecentNegative?
    @Published private(set) var unreadable = 0
    @Published private(set) var loading = false
    @Published private(set) var archiveError: String?
    @Published private(set) var removing: Set<UUID> = []

    private let archive: NegativeArchive
    private var inventoryGeneration: UInt64 = 0
    private var hasIndex = false
    private var latestCommitted: UUID?
    private var thumbnailGeneration: UInt64 = 0
    private var attempted: RecentThumbnailRequest?

    init(archive: NegativeArchive) { self.archive = archive }
    var isCamera: Bool { route == .camera }
    var inventoryPending: Bool { loading || (!hasIndex && archiveError == nil) }
    var emptyRecentDescription: String {
        if inventoryPending { return "正在读取最近底片" }
        if archiveError != nil || unreadable > 0 { return "暂未读到最近底片" }
        return "还没有底片"
    }

    func beginExposure() -> UUID? {
        guard isCamera, !exposure.busy else { return nil }
        let ticket = UUID()
        exposure = .exposing(ticket)
        return ticket
    }

    func exposureFailed(_ ticket: UUID, detail: String) {
        guard exposure == .exposing(ticket) else { return }
        exposure = .failed(detail)
    }

    @discardableResult
    func commit(_ shot: ExposedImage, for ticket: UUID) async -> Negative? {
        guard exposure == .exposing(ticket) else { return nil }
        exposure = .writing(ticket)
        do {
            let negative = try await archive.expose(jpeg: shot.bytes, recipe: shot.recipe, seed: shot.seed)
            // The UUID is first published only after the archive's atomic move, never from a finder frame.
            invalidateIndex()
            // Normal capture is a head insertion, not a rescan of the archive.
            if let start = negatives.first, Negative.newer(start, negative) {
                insertInOrder(negative) // Handle unusual external clock changes without reordering old cards.
            } else { negatives.insert(negative, at: 0) }
            latestCommitted = negative.id
            chooseRecent(negative)
            exposure = .idle
            return negative
        } catch {
            if exposure == .writing(ticket) {
                exposure = .failed((error as? StudioError)?.errorDescription ?? "底片未能入册。请检查设备空间后重试。")
            }
            return nil
        }
    }

    // Public to the internal acceptance fixture, which applies a genuinely
    // superseded archive read after a new capture/deletion rather than sleeping.
    func beginInventory() -> UInt64 {
        inventoryGeneration &+= 1
        loading = true
        return inventoryGeneration
    }
    @discardableResult
    func acceptInventory(_ found: Inventory, for generation: UInt64) -> Bool {
        guard generation == inventoryGeneration, loading else { return false }
        negatives = found.negatives
        unreadable = found.unreadable
        hasIndex = true; loading = false; archiveError = nil
        chooseRecent(recentFromIndex())
        return true
    }
    private func invalidateIndex() {
        inventoryGeneration &+= 1; loading = false
    }
    func refresh(force: Bool = false) async {
        guard !loading, force || !hasIndex else { return }
        let generation = beginInventory()
        do {
            let found = try await archive.inventory()
            try Task.checkCancellation()
            _ = acceptInventory(found, for: generation)
        } catch {
            guard generation == inventoryGeneration else { return }
            loading = false
            if !Task.isCancelled { archiveError = "未能打开底片册。请检查设备储存或解锁后重试。" }
        }
    }

    func openSheet() {
        guard isCamera, !exposure.busy else { return }
        go(.sheet)
    }
    func backFromSheet() {
        guard route == .sheet else { return }
        go(.camera)
    }
    @discardableResult
    func openRecent(_ id: UUID) -> Bool {
        guard isCamera, !exposure.busy, let card = recent?.negative, card.id == id, !removing.contains(id) else { return false }
        go(.printRoom(PrintVisit(negative: card, origin: .camera)))
        return true
    }
    @discardableResult
    func openFromSheet(_ id: UUID) -> Bool {
        guard route == .sheet, !removing.contains(id), let card = negatives.first(where: { $0.id == id }) else { return false }
        go(.printRoom(PrintVisit(negative: card, origin: .sheet)))
        return true
    }
    @discardableResult
    func finish(_ visit: PrintVisit, with updated: Negative) -> Bool {
        guard case let .printRoom(current) = route, current.id == visit.id,
              updated.id == current.negative.id, !removing.contains(updated.id) else { return false }
        invalidateIndex()
        if let i = negatives.firstIndex(where: { $0.id == updated.id }) { negatives[i] = updated }
        else { insertInOrder(updated) }
        if recent?.negative.id == updated.id { chooseRecent(updated) }
        go(current.origin == .camera ? .camera : .sheet)
        return true
    }

    func remove(_ id: UUID) async throws {
        guard route == .sheet, !removing.contains(id), negatives.contains(where: { $0.id == id }) else { return }
        removing.insert(id)
        defer { removing.remove(id) }
        try await archive.delete(id)
        invalidateIndex()
        negatives.removeAll { $0.id == id }
        if latestCommitted == id { latestCommitted = nil }
        if recent?.negative.id == id { chooseRecent(recentFromIndex()) }
        if !hasIndex { await refresh() }
    }

    var thumbnailRequest: RecentThumbnailRequest? {
        guard isCamera, let recent, recent.image == nil else { return nil }
        let key = RecentThumbnailRequest(generation: thumbnailGeneration, negativeID: recent.negative.id, proofID: recent.negative.thumbnail)
        return attempted == key ? nil : key
    }
    @discardableResult
    func acceptThumbnail(_ image: CGImage?, for request: RecentThumbnailRequest) -> Bool {
        guard request == thumbnailRequest, let card = recent?.negative else { return false }
        attempted = request
        let bounded = image.flatMap { max($0.width, $0.height) <= NegativeArchive.proofSide ? $0 : nil }
        recent = RecentNegative(negative: card, image: bounded)
        return true
    }
    func loadThumbnail(_ request: RecentThumbnailRequest) async {
        guard request == thumbnailRequest else { return }
        do {
            let image = try await archive.recentThumbnail(request)
            try Task.checkCancellation()
            _ = acceptThumbnail(image, for: request)
        } catch {
            if !Task.isCancelled { _ = acceptThumbnail(nil, for: request) }
        }
    }

    private func go(_ next: StudioRoute) {
        thumbnailGeneration &+= 1
        route = next
    }
    private func chooseRecent(_ item: Negative?) {
        let old = recent
        if let item {
            if old?.negative.id == item.id && old?.negative.thumbnail == item.thumbnail {
                if old?.negative != item { recent = RecentNegative(negative: item, image: old?.image) }
                return
            }
            thumbnailGeneration &+= 1
            recent = RecentNegative(negative: item, image: nil)
        } else if old != nil {
            thumbnailGeneration &+= 1
            recent = nil
        }
    }
    private func recentFromIndex() -> Negative? {
        if let latestCommitted, let exact = negatives.first(where: { $0.id == latestCommitted }) { return exact }
        return negatives.first
    }
    private func insertInOrder(_ negative: Negative) {
        let index = negatives.firstIndex { Negative.newer(negative, $0) } ?? negatives.endIndex
        negatives.insert(negative, at: index)
    }
}
