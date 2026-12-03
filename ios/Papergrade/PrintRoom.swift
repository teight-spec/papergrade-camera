import SwiftUI
import UIKit

private enum SavePhase { case idle, remembering, asking, developing, committing }

struct PrintRoom: View {
    let negative: Negative
    let origin: PrintVisit.Origin
    let close: (Negative) -> Void
    let showNotice: (StudioNotice) -> Void
    @State private var review: PrintPreviewState
    @State private var kept: Negative
    @State private var strips: StripReviewState
    @State private var savePhase = SavePhase.idle
    @State private var saveTask: Task<Void,Never>?
    @State private var rememberFailed = false
    @State private var recall = ShutterRecall()
    @State private var success: Recipe?
    @Environment(\.scenePhase) private var scene
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(negative: Negative, origin: PrintVisit.Origin = .sheet, close: @escaping (Negative) -> Void, showNotice: @escaping (StudioNotice) -> Void) {
        self.negative = negative; self.origin = origin; self.close = close; self.showNotice = showNotice
        _review = State(initialValue: PrintPreviewState(recipe: negative.recipe)); _kept = State(initialValue: negative)
        _strips = State(initialValue: StripReviewState(negativeID: negative.id, recipe: negative.recipe))
    }
    private var recipe: Recipe { review.recipe }
    private var stripOutline: ProofWindow? {
        guard let box = strips.outline, box.sourceWidth == negative.sourceWidth, box.sourceHeight == negative.sourceHeight else { return nil }
        return box
    }
    private var locked: Bool { savePhase != .idle }
    var body: some View {
        GeometryReader { g in
            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    HStack {
                        Button(action: finish) {
                            Label(origin.backTitle, systemImage: "chevron.left")
                                .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                        }
                            .disabled(locked)
                        Spacer()
                        Text("NO. \(negative.number)").font(.system(.caption2, design: .monospaced)).foregroundStyle(Ink.graphite)
                    }.font(.subheadline.weight(.medium))
                    Masthead(title: "冲印台", light: true)
                    proof.frame(height: min(max(g.size.height * 0.39, 190), 520))
                    HStack {
                        Text(review.usingReference ? "底片灰阶参考" : "当前印相")
                        Spacer()
                        Text("\(String(negative.sourceWidth)) × \(String(negative.sourceHeight))").monospacedDigit()
                            .accessibilityLabel("原底片，\(negative.sourceWidth) 乘 \(negative.sourceHeight) 像素")
                    }.font(.caption2).foregroundStyle(Ink.graphite)
                    TonalProofPanel(review: review, locked: locked,
                        expand: { review.setExpanded(!review.expanded) }, swap: { review.toggleReference() }, retry: { review.retry() })
                    Rectangle().fill(Ink.graphite).frame(height: 1).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 8) {
                        ViewThatFits(in: .horizontal) {
                            HStack {
                                Text("相纸试条").font(.headline).fixedSize()
                                Spacer(minLength: 8)
                                positionMenu.fixedSize()
                            }
                            VStack(alignment: .leading, spacing: 1) {
                                Text("相纸试条").font(.headline)
                                positionMenu
                            }
                        }
                        if strips.failed {
                            Button("重试试条") { strips.retry() }
                                .font(.subheadline).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle()).disabled(locked)
                        }
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: typeSize.isAccessibilitySize ? 2 : 4), spacing: 9) {
                            ForEach(Recipe.papers.indices, id: \.self) { paper in testChip(paper) }
                        }
                    }
                    ChoiceRail(title: "滤镜", values: Recipe.filters, selection: recipe.filter, light: true) { choose(\.filter, $0) }
                        .disabled(locked)
                    ChoiceRail(title: "颗粒", values: Recipe.grains, selection: recipe.grain, light: true) { choose(\.grain, $0) }
                        .disabled(locked)
                    if !review.usingReference, let choice = recall.action(for: recipe) {
                        Button {
                            guard !locked, let next = recall.take(for: recipe) else { return }
                            review.choose(next); strips.configure(next)
                        } label: {
                            Label(choice.title, systemImage: choice.undo ? "arrow.uturn.backward" : "camera")
                                .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                        }.font(.subheadline).disabled(locked)
                            .accessibilityValue(choice.target.label)
                    }
                    Text("预览按屏幕缩小；完整颗粒以保存的印相为准。")
                        .font(.caption).foregroundStyle(Ink.graphite)
                    if rememberFailed {
                        Button(origin == .camera ? "不保存配方，回照相机" : "不保存配方，返回印样") { close(kept) }
                            .font(.subheadline).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                    }
                    if savePhase == .idle {
                        Button(action: export) { PaperAction(symbol: success == recipe ? "checkmark" : "square.and.arrow.down",
                            text: success == recipe ? "已保存 · 再存一张" : "保存黑白印相到「照片」") }
                            .buttonStyle(.plain).disabled(!review.canSave).opacity(review.canSave ? 1 : 0.48)
                        if review.usingReference {
                            Text("参考不保存。回当前印相后可保存。").font(.caption).foregroundStyle(Ink.graphite)
                        }
                    } else {
                        VStack {
                            HStack(spacing: 8) {
                                ProgressView().accessibilityHidden(true)
                                Text(stageDescription).font(.subheadline)
                            }.frame(minHeight: 44).accessibilityElement(children: .combine)
                            if savePhase == .asking || savePhase == .developing {
                                Button("取消本次保存") { saveTask?.cancel() }
                                    .font(.subheadline).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                            }
                        }.frame(maxWidth: .infinity)
                    }
                    Text("只添加这张印相，不写入位置。彩色底片不变。").font(.caption).foregroundStyle(Ink.graphite)
                }.padding(.horizontal, 20).padding(.bottom, 26).frame(maxWidth: 870).frame(maxWidth: .infinity)
            }
        }
        .foregroundStyle(Ink.black)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.14), value: savePhase)
        .task(id: negative.id) {
            let original = await NegativeArchive.shared.shutterRecipe(for: negative)
            if !Task.isCancelled { recall = ShutterRecall(original: original) }
        }
        .task(id: review.request) {
            let target = review.request
            guard review.waiting else { return }
            do {
                // Coalesce a quick sweep across a strip. A new generation cancels
                // this task and independently prevents an old return from publishing.
                try await Task.sleep(nanoseconds: 45_000_000)
                let result = try await NegativeArchive.shared.preview(negative.id, recipe: target.recipe, compare: target.compare)
                try Task.checkCancellation()
                if !review.accept(result, for: target) { review.reject(target) }
            } catch { if !Task.isCancelled { review.reject(target) } }
        }
        .task(id: strips.request) {
            let target = strips.request
            guard strips.waiting else { return }
            do {
                // Debounce quick Menu/filter changes; only the latest key may
                // present any tile or its frame, independently of the full proof.
                try await Task.sleep(nanoseconds: 40_000_000)
                let result = try await NegativeArchive.shared.testStrip(target.negativeID, filter: target.filter,
                    grain: target.grain, position: target.position)
                try Task.checkCancellation()
                if !strips.accept(result, for: target) { strips.reject(target) }
            } catch { if !Task.isCancelled { strips.reject(target) } }
        }
        .onChange(of: scene) { if $0 == .background && (savePhase == .asking || savePhase == .developing) { saveTask?.cancel() } }
        .onDisappear {
            review.setExpanded(false)
            strips.close()
            if savePhase != .committing { saveTask?.cancel() }
        }
    }

    private var proof: some View {
        ZStack {
            Rectangle().fill(Ink.panel)
            if let image = review.visible {
                ProofFittedImage(image: image, outline: stripOutline).padding(6)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(review.usingReference ? "底片灰阶参考，同尺寸，不可保存" : "黑白印相预览，\(recipe.label)")
                    .accessibilityValue("试条位置，\(strips.position.title)，预览始终为整张")
            } else if review.failed {
                VStack(spacing: 8) {
                    Text(review.expanded ? "阶调校样暂时不可用" : "这张底片暂时不能显影").font(.subheadline)
                    if !review.expanded {
                        Button("重试显影") { review.retry() }
                            .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                    }
                }.foregroundStyle(Ink.paper)
            } else {
                VStack(spacing: 8) {
                    ProgressView().tint(Ink.paper).accessibilityHidden(true)
                    Text(review.usingReference ? "正在更新底片参考" : "正在显影").font(.subheadline)
                }.foregroundStyle(Ink.paper).accessibilityElement(children: .combine)
            }
        }
    }
    private var positionMenu: some View {
        StripPositionMenu(position: strips.position) { if !locked { strips.choose($0) } }
            .disabled(locked)
    }
    private func testChip(_ index: Int) -> some View {
        let chosen = recipe.paper == index
        let ready = strips.batch?.tiles.indices.contains(index) == true
        let tileStatus = ready ? (chosen ? "已选" : "") : (strips.failed ? "生成失败" : "正在生成")
        return Button { choose(\.paper, index) } label: {
            VStack(spacing: 4) {
                ZStack {
                    Rectangle().fill(Ink.panel)
                    if let batch = strips.batch, batch.tiles.indices.contains(index) {
                        ProofFittedImage(image: batch.tiles[index])
                    } else if strips.failed {
                        VStack(spacing: 2) {
                            Image(systemName: "photo").accessibilityHidden(true)
                            Text("生成失败").font(.caption2)
                        }.foregroundStyle(Ink.paper)
                    } else {
                        VStack(spacing: 2) {
                            ProgressView().controlSize(.small).tint(Ink.paper).accessibilityHidden(true)
                            Text("正在生成").font(.caption2)
                        }.foregroundStyle(Ink.secondary)
                    }
                }.aspectRatio(1.32, contentMode: .fit)
                HStack(spacing: 4) {
                    if chosen { Image(systemName: "checkmark").font(.caption.weight(.bold)).foregroundStyle(Ink.darkRed).accessibilityHidden(true) }
                    Text(Recipe.papers[index]).font(.subheadline.weight(chosen ? .semibold : .regular))
                }.frame(minHeight: 28)
            }.padding(3).overlay(Rectangle().strokeBorder(chosen ? Ink.darkRed : Ink.rule, lineWidth: chosen ? 2 : 1)).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(locked)
            .accessibilityLabel("相纸试条，\(Recipe.papers[index])，\(strips.position.title)")
            .accessibilityValue(tileStatus)
            .accessibilityAddTraits(chosen ? .isSelected : [])
    }
    private func choose(_ field: WritableKeyPath<Recipe, Int>, _ index: Int) {
        guard !locked else { return }
        var next = recipe; next[keyPath: field] = index
        guard next != recipe else { return }
        recall.edited()
        review.choose(next); strips.configure(next)
    }
    private var stageDescription: String {
        switch savePhase {
        case .remembering: return "正在收好配方"
        case .asking: return "等待添加照片的许可"
        case .developing: return "正在冲印完整尺寸"
        case .committing: return "正在写入系统「照片」"
        case .idle: return ""
        }
    }
    private func finish() {
        guard !locked else { return }
        guard recipe != kept.recipe else { close(kept); return }
        savePhase = .remembering
        let selected = recipe
        saveTask = Task { @MainActor in
            defer { savePhase = .idle; saveTask = nil }
            do {
                let updated = try await NegativeArchive.shared.remember(negative.id, recipe: selected)
                kept = updated; close(updated)
            } catch {
                if Task.isCancelled { return }
                rememberFailed = true
                showNotice(StudioNotice(title: "配方未收好", detail: "原底片与上次配方仍在。可重试，或不保存本次更改返回。"))
            }
        }
    }
    private func export() {
        guard !locked, review.canSave else { return }
        let selected = recipe
        savePhase = .asking
        saveTask = Task { @MainActor in
            defer { savePhase = .idle; saveTask = nil }
            do {
                try await PhotosWriter.authorize()
                try Task.checkCancellation()
                savePhase = .developing
                kept = try await NegativeArchive.shared.remember(negative.id, recipe: selected)
                try Task.checkCancellation()
                let url = try await NegativeArchive.shared.makePrint(negative.id, recipe: selected)
                defer { Task { await NegativeArchive.shared.releasePrint(url) } }
                try Task.checkCancellation()
                savePhase = .committing
                try await PhotosWriter.commit(file: url, number: negative.number)
                success = selected
                showNotice(StudioNotice(title: "黑白印相已保存到「照片」", detail: "已添加一张无定位信息的 PNG。纸阶里的彩色底片仍然保留。"))
            } catch is CancellationError {
                // Before PhotoKit submission only. No success notice and no orphaned print.
            } catch {
                let e = error as? StudioError
                let permitsSettings: Bool
                if case .photoDenied? = e { permitsSettings = true } else { permitsSettings = false }
                showNotice(StudioNotice(title: "印相未保存", detail: e?.errorDescription ?? "系统未能完成写入。请检查权限和储存空间，再点击保存。", settings: permitsSettings))
            }
        }
    }
}
