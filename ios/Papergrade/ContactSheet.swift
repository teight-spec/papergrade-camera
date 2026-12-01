import SwiftUI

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
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 17) {
                HStack {
                    Button(action: back) { Label("照相机", systemImage: "chevron.left").frame(minHeight: 44) }
                    Spacer()
                    if !items.isEmpty { Button(managing ? "完成" : "管理") { managing.toggle() }.frame(minWidth: 44, minHeight: 44) }
                }.font(.subheadline.weight(.medium))
                Masthead(title: "接触印样", light: true)
                HStack {
                    Text("02 / CONTACT SHEET").tracking(1)
                    Spacer()
                    Text("\(items.count) 张底片").monospacedDigit()
                }.font(.caption).foregroundStyle(Ink.graphite)
                Rectangle().fill(Ink.graphite).frame(height: 1)
                if let loadError {
                    VStack(alignment: .leading) { Text(loadError); Button("重新读取", action: retry).frame(minHeight: 44) }.font(.subheadline)
                } else if unreadable > 0 {
                    Text("另有 \(unreadable) 条记录无法读取，原文件已保留。").font(.subheadline).foregroundStyle(Ink.darkRed)
                }
                if loading && items.isEmpty { ProgressView("打开底片册") }
                else if items.isEmpty && loadError == nil {
                    VStack(alignment: .leading, spacing: 15) {
                        Image(systemName: "square.grid.2x2").font(.largeTitle).foregroundStyle(Ink.graphite).accessibilityHidden(true)
                        Text("第一格，留给你。").font(.system(.title, design: .serif))
                        Text("在照相机里曝光一次，底片就会留在这里。只有手动保存的黑白印相才会进入系统「照片」。").font(.body).foregroundStyle(Ink.graphite)
                        Button(action: back) { PaperAction(symbol: "camera", text: "回到照相机") }.buttonStyle(.plain)
                    }.padding(.vertical, 25)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 270 : 148), spacing: 12)], alignment: .leading, spacing: 22) {
                        ForEach(items) { n in
                            Button { if managing { candidate = n } else { open(n) } } label: { NegativeCard(n: n, managing: managing) }
                                .buttonStyle(.plain)
                                .accessibilityLabel("\(managing ? "删除" : "冲印")底片 \(n.number)，\(n.date.formatted(date: .abbreviated, time: .shortened))，\(n.recipe.label)")
                        }
                    }
                }
                Text("底片仅存于本机 · 删除前请先保存需要的印相").font(.caption).foregroundStyle(Ink.graphite).padding(.vertical, 7)
            }.padding(.horizontal, 20).padding(.bottom, 22).frame(maxWidth: 900).frame(maxWidth: .infinity)
        }.foregroundStyle(Ink.black)
            .alert("删除这张本机底片？", isPresented: Binding(get: { candidate != nil }, set: { if !$0 { candidate = nil } }), presenting: candidate) { n in
                Button("保留", role: .cancel) {}
                Button("删除底片", role: .destructive) { remove(n.id) }
            } message: { n in Text("底片 \(n.number) 和本机配方将无法恢复。系统「照片」中已保存的印相不受影响。") }
    }
}

private struct NegativeCard: View {
    let n: Negative, managing: Bool
    @State private var thumbnail: CGImage?
    @State private var failed = false
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                Rectangle().fill(Ink.panel)
                if let thumbnail { Image(decorative: thumbnail, scale: 1).resizable().scaledToFit().padding(4) }
                else if failed { Image(systemName: "photo.badge.exclamationmark").foregroundStyle(Ink.paper) }
                else { ProgressView().tint(Ink.paper) }
            }.aspectRatio(1.22, contentMode: .fit)
                .overlay(alignment: .topTrailing) { if managing { Image(systemName: "trash").padding(8).background(Ink.paper, in: Circle()).padding(6).foregroundStyle(Ink.darkRed) } }
            HStack {
                Text(n.number).font(.system(.caption2, design: .monospaced).weight(.semibold))
                Spacer()
                Text(Recipe.papers[n.recipe.paper]).font(.caption)
            }
            Text(n.date.formatted(.dateTime.year().month().day().locale(Locale(identifier: "zh_CN"))))
                .font(.caption2).foregroundStyle(Ink.graphite)
        }.contentShape(Rectangle())
        .task(id: n.thumbnail) {
            do { let pic = try await NegativeArchive.shared.thumbnail(n); try Task.checkCancellation(); thumbnail = pic; failed = false }
            catch { if !Task.isCancelled { failed = true; thumbnail = nil } }
        }
    }
}
