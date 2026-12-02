import SwiftUI

private final class CachedThumbnail {
    let image: CGImage
    init(_ image: CGImage) { self.image = image }
}

private enum ThumbnailMemory {
    static let cache: NSCache<NSString, CachedThumbnail> = {
        let store = NSCache<NSString, CachedThumbnail>()
        store.countLimit = 120
        store.totalCostLimit = 16 * 1024 * 1024
        return store
    }()

    static func key(for n: Negative) -> NSString {
        "\(n.id.uuidString)-\(n.thumbnail.uuidString)" as NSString
    }

    static func image(for n: Negative) -> CGImage? {
        cache.object(forKey: key(for: n))?.image
    }

    static func store(_ image: CGImage, for n: Negative) {
        let cost = max(1, image.bytesPerRow * image.height)
        cache.setObject(CachedThumbnail(image), forKey: key(for: n), cost: cost)
    }
}

struct ContactSheet: View {
    let items: [Negative]
    let unreadable: Int
    let loading: Bool
    let loadError: String?
    let back: () -> Void, retry: () -> Void
    let open: (Negative) -> Void, remove: (UUID) -> Void
    @State private var managing = false
    @State private var candidate: Negative?
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 17) {
                HStack {
                    Button(action: back) {
                        Label("照相机", systemImage: "chevron.left")
                            .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                    }
                    Spacer()
                    if !items.isEmpty {
                        Button(managing ? "完成" : "管理") { managing.toggle() }
                            .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                    }
                }.font(.subheadline.weight(.medium))
                Masthead(title: "接触印样", light: true)
                HStack {
                    Text(loading && items.isEmpty ? "本机 · 正在读取" : "本机 · \(items.count) 张底片").monospacedDigit()
                    Spacer()
                    if loading && !items.isEmpty {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small).tint(Ink.graphite).accessibilityHidden(true)
                            Text("正在更新")
                        }.accessibilityElement(children: .combine)
                    }
                }.font(.caption).foregroundStyle(Ink.graphite)
                Rectangle().fill(Ink.graphite).frame(height: 1).accessibilityHidden(true)
                if let loadError {
                    VStack(alignment: .leading) {
                        Text(loadError)
                        Button("重新读取", action: retry)
                            .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                    }.font(.subheadline)
                }
                if unreadable > 0 {
                    Text("另有 \(unreadable) 条记录无法读取，原文件已保留。").font(.subheadline).foregroundStyle(Ink.darkRed)
                }
                if loading && items.isEmpty {
                    HStack(spacing: 8) {
                        ProgressView().accessibilityHidden(true)
                        Text("打开底片册").font(.subheadline)
                    }.frame(minHeight: 44).accessibilityElement(children: .combine)
                } else if items.isEmpty && loadError == nil {
                    VStack(alignment: .leading, spacing: 15) {
                        Image(systemName: "square.grid.2x2").font(.largeTitle).foregroundStyle(Ink.graphite).accessibilityHidden(true)
                        Text("还没有底片").font(.system(.title, design: .serif))
                        Text("拍摄后，可在这里打开底片、重新冲印。").font(.body).foregroundStyle(Ink.graphite)
                        Button(action: back) { PaperAction(symbol: "camera", text: "回到照相机") }.buttonStyle(.plain)
                    }.padding(.vertical, 25)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 270 : 148), spacing: 12)], alignment: .leading, spacing: 22) {
                        ForEach(items) { n in
                            NegativeCard(n: n, managing: managing) {
                                if managing { candidate = n } else { open(n) }
                            }
                        }
                    }
                }
                if !items.isEmpty { Text("删除底片前，请先保存需要的印相。").font(.caption).foregroundStyle(Ink.graphite).padding(.vertical, 7) }
            }.padding(.horizontal, 20).padding(.bottom, 22).frame(maxWidth: 900).frame(maxWidth: .infinity)
        }.foregroundStyle(Ink.black)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: managing)
            .alert("删除这张本机底片？", isPresented: Binding(get: { candidate != nil }, set: { if !$0 { candidate = nil } }), presenting: candidate) { n in
                Button("保留", role: .cancel) {}
                Button("删除底片", role: .destructive) { remove(n.id) }
            } message: { n in Text("底片 \(n.number) 和本机配方将无法恢复。系统「照片」中已保存的印相不受影响。") }
    }
}

private struct NegativeCard: View {
    let n: Negative, managing: Bool
    let action: () -> Void
    @State private var thumbnail: CGImage?
    @State private var failed = false

    private var shownThumbnail: CGImage? { thumbnail ?? ThumbnailMemory.image(for: n) }
    private var thumbnailState: String {
        if shownThumbnail != nil { return "" }
        return failed ? "缩图读取失败，仍可打开" : "正在读取缩图"
    }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                ZStack {
                    Rectangle().fill(Ink.panel)
                    if let pic = shownThumbnail {
                        Image(decorative: pic, scale: 1).resizable().scaledToFit().padding(4)
                    } else if failed {
                        VStack(spacing: 4) {
                            Image(systemName: "photo.badge.exclamationmark").accessibilityHidden(true)
                            Text("无缩图").font(.caption2)
                        }.foregroundStyle(Ink.paper)
                    } else {
                        VStack(spacing: 4) {
                            ProgressView().tint(Ink.paper).accessibilityHidden(true)
                            Text("读取中").font(.caption2).foregroundStyle(Ink.secondary)
                        }
                    }
                }.aspectRatio(1.22, contentMode: .fit)
                    .overlay(alignment: .topTrailing) {
                        if managing {
                            Image(systemName: "trash").padding(8).background(Ink.paper, in: Circle()).padding(6)
                                .foregroundStyle(Ink.darkRed).accessibilityHidden(true)
                        }
                    }
                HStack {
                    Text(n.number).font(.system(.caption2, design: .monospaced).weight(.semibold))
                    Spacer()
                    Text(Recipe.papers[n.recipe.paper]).font(.caption)
                }
                Text(n.date.formatted(.dateTime.year().month().day().locale(Locale(identifier: "zh_CN"))))
                    .font(.caption2).foregroundStyle(Ink.graphite)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityLabel("\(managing ? "删除" : "冲印")底片 \(n.number)，\(n.date.formatted(date: .abbreviated, time: .shortened))，\(n.recipe.label)")
            .accessibilityValue(thumbnailState)
            .task(id: n.thumbnail) {
                if let cached = ThumbnailMemory.image(for: n) {
                    thumbnail = cached; failed = false
                    return
                }
                thumbnail = nil; failed = false
                do {
                    let pic = try await NegativeArchive.shared.thumbnail(n)
                    try Task.checkCancellation()
                    ThumbnailMemory.store(pic, for: n)
                    thumbnail = pic; failed = false
                } catch {
                    if !Task.isCancelled { failed = true; thumbnail = nil }
                }
            }
    }
}
