import SwiftUI

struct CameraScreen: View {
    @ObservedObject var rig: CaptureRig
    @Binding var recipe: Recipe
    let count: Int, archiving: Bool
    let openSheet: () -> Void, shutter: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        GeometryReader { g in
            if g.size.width > g.size.height && !typeSize.isAccessibilitySize {
                HStack(spacing: 18) {
                    finder.frame(maxWidth: .infinity, maxHeight: .infinity)
                    ScrollView { VStack(alignment: .leading, spacing: 9) { heading; station } }
                        .frame(width: min(315, g.size.width*0.43))
                }.padding(14)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 15) {
                        heading
                        finder.frame(height: max(205, g.size.height - (typeSize.isAccessibilitySize ? 365 : 281)))
                        station
                    }.padding(.horizontal, 18).padding(.vertical, 10).frame(maxWidth: 840)
                        .frame(maxWidth: .infinity)
                }
            }
        }
    }
    private var heading: some View {
        Masthead(title: "照相机")
    }
    private var finder: some View {
        ZStack {
            Color.black
            FinderGlass(feed: rig.feed, mode: rig.mode, retry: { rig.setPresenting(true, force: true) })
            if archiving {
                VStack(spacing: 7) { ProgressView().tint(Ink.paper); Text("底片入册中").font(.subheadline) }
                    .padding(16).background(Ink.black.opacity(0.85), in: RoundedRectangle(cornerRadius: 5))
                    .foregroundStyle(Ink.paper)
            }
        }
        .overlay { Rectangle().strokeBorder(Color.white.opacity(0.18), lineWidth: 1) }
    }
    private var station: some View {
        VStack(spacing: 11) {
            HStack {
                if rig.differentFrameRatio && rig.mode == .ready {
                    Text("取景与底片比例不同，底片保留完整画面").font(.caption).foregroundStyle(Ink.secondary)
                } else {
                    Text("\(Recipe.filters[recipe.filter]) · \(recipe.grain == 0 ? "无颗粒" : Recipe.grains[recipe.grain])")
                        .font(.caption).foregroundStyle(Ink.secondary)
                }
                Spacer()
                if !rig.evValues.isEmpty {
                    Menu {
                        ForEach(rig.evValues, id: \.self) { stop in
                            Button { rig.setBias(stop) } label: {
                                if abs(rig.exposureBias-stop) < 0.025 { Label(evLabel(stop), systemImage: "checkmark") }
                                else { Text(evLabel(stop)) }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "plusminus"); Text(evLabel(rig.exposureBias)).monospacedDigit()
                            Image(systemName: "chevron.down").font(.caption2)
                        }.font(.subheadline).foregroundStyle(Ink.paper).frame(minHeight: 44)
                    }.disabled(archiving || rig.applyingBias || rig.mode != .ready)
                    .accessibilityLabel("相机曝光补偿").accessibilityValue(evLabel(rig.exposureBias))
                }
            }
            if let note = rig.meterNote {
                Text(note).font(.caption).foregroundStyle(Ink.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
            ChoiceRail(title: "相纸", values: Recipe.papers, selection: recipe.paper, light: false) { recipe.paper = $0 }
                .disabled(archiving)
            Rectangle().fill(Ink.secondary.opacity(0.26)).frame(height: 1)
            HStack {
                ToolButton(symbol: "square.grid.2x2", label: "接触印样", action: openSheet)
                    .accessibilityValue("\(count) 张底片").disabled(archiving)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button(action: shutter) {
                    ZStack {
                        Circle().strokeBorder(Ink.paper, lineWidth: 1.5).frame(width: 76, height: 76)
                        Circle().fill(Ink.paper).frame(width: 61, height: 61)
                        Circle().strokeBorder(Ink.black.opacity(0.16), lineWidth: 1).frame(width: 58, height: 58)
                    }.opacity(canShoot ? 1 : 0.38)
                }.buttonStyle(.plain).disabled(!canShoot)
                    .accessibilityLabel("快门，拍摄底片").accessibilityHint("拍摄并打开冲印台。彩色底片只保存在本机。")
                Menu {
                    if rig.canCenter {
                        Button { rig.centerMeter() } label: { Label("重新以中央为准", systemImage: "scope") }
                            .disabled(rig.mode != .ready || rig.applyingBias)
                    }
                    Section("滤镜") { ForEach(Recipe.filters.indices, id: \.self) { i in
                        Button { recipe.filter = i } label: { if i == recipe.filter { Label(Recipe.filters[i], systemImage: "checkmark") } else { Text(Recipe.filters[i]) } }
                    } }
                    Section("颗粒") { ForEach(Recipe.grains.indices, id: \.self) { i in
                        Button { recipe.grain = i } label: { if i == recipe.grain { Label(Recipe.grains[i], systemImage: "checkmark") } else { Text(Recipe.grains[i]) } }
                    } }
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: "slider.horizontal.3").font(.title3)
                        Text("调配").font(.caption)
                    }.frame(minWidth: 52, minHeight: 48).foregroundStyle(Ink.paper)
                }.disabled(archiving).accessibilityLabel("调配滤镜与颗粒").accessibilityValue("\(Recipe.filters[recipe.filter])，\(Recipe.grains[recipe.grain])")
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }.padding(.vertical, 2)
        }
    }
    private func evLabel(_ value: Float) -> String {
        if abs(value) < 0.005 { return "0 EV" }
        return value.formatted(.number.precision(.fractionLength(0...2)).sign(strategy: .always())) + " EV"
    }
    private var canShoot: Bool { rig.mode == .ready && rig.hasMatchingFrame && !rig.applyingBias && !archiving }
}

private struct FinderGlass: View {
    @ObservedObject var feed: FinderFeed
    let mode: CameraMode
    let retry: () -> Void
    @State private var waited = false
    var body: some View {
        Group {
            switch mode {
            case .ready, .shooting:
                if let image = feed.image {
                    Image(decorative: image, scale: 1).resizable().scaledToFit()
                        .accessibilityElement(children: .ignore).accessibilityLabel("实时黑白取景画面")
                } else if feed.stalled {
                    status("取景画面已暂停", "等待新的相机画面。", action: mode == .ready ? "重新取景" : nil, retry)
                } else if waited {
                    status("取景尚未就绪", "尚未收到相机画面。可重试，也可查看已有底片。", action: "重新取景", retry)
                } else { opening("正在取景") }
            case .blocked:
                status("相机权限未开启", "可先查看接触印样；要拍摄，请在「设置」中允许使用相机。", action: "打开设置", openSystemSettings)
            case .restricted:
                status("相机使用受限", "系统限制了相机权限。已有底片仍可查看、冲印。")
            case .noCamera:
                status("未找到后置相机", "需要有后置相机的 iPhone 才能曝光。没有实拍时，印样册保持空白。", action: "重新检查", retry)
            case .interrupted:
                status("相机暂时被占用", "中断结束后会恢复取景。", action: "重新取景", retry)
            case let .failed(detail):
                status("取景器已暂停", detail, action: "重试", retry)
            case .requesting: opening("等待相机许可")
            default: opening("正在打开取景器")
            }
        }
        .task(id: mode) {
            waited = false
            guard mode == .ready else { return }
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            if !Task.isCancelled { waited = true }
        }
    }
    private func opening(_ t: String) -> some View {
        VStack(spacing: 10) { ProgressView().tint(Ink.secondary); Text(t).font(.caption).foregroundStyle(Ink.secondary) }
    }
    private func status(_ title: String, _ detail: String, action: String? = nil, _ work: @escaping () -> Void = {}) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Rectangle().fill(Ink.vermilion).frame(width: 25, height: 2)
                Text(title).font(.title3.weight(.semibold)).foregroundStyle(Ink.paper)
                Text(detail).font(.subheadline).foregroundStyle(Ink.secondary).fixedSize(horizontal: false, vertical: true)
                if let action { Button(action: work) { Label(action, systemImage: "arrow.up.forward").font(.subheadline.weight(.semibold)).frame(minHeight: 44) }.buttonStyle(.plain).foregroundStyle(Ink.paper) }
            }.frame(maxWidth: 430, alignment: .leading).padding(22).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
