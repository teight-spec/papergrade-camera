import SwiftUI

struct TonalProofPanel: View {
    let review: PrintPreviewState
    let locked: Bool
    let expand: () -> Void
    let swap: () -> Void
    let retry: () -> Void
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: review.expanded ? 10 : 0) {
            disclosureHeader
            if review.expanded { expandedBody }
        }
        .foregroundStyle(Ink.black)
        .padding(.horizontal, 12).padding(.bottom, review.expanded ? 13 : 0)
        .background(Ink.rule.opacity(review.expanded ? 0.23 : 0.11), in: RoundedRectangle(cornerRadius: 6))
        .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Ink.rule, lineWidth: 1).allowsHitTesting(false) }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: review.expanded)
    }

    private var disclosureHeader: some View {
        Button(action: expand) {
            HStack(spacing: 9) {
                Image(systemName: "chart.xyaxis.line").foregroundStyle(Ink.graphite).accessibilityHidden(true)
                Text("阶调").fontWeight(.semibold)
                if !review.expanded {
                    Text("对比底片与印相明暗分布")
                        .font(.caption)
                        .foregroundStyle(Ink.graphite)
                        .lineLimit(1)
                }
                Spacer()
                Image(systemName: review.expanded ? "chevron.up" : "chevron.down").font(.caption).accessibilityHidden(true)
            }.font(.subheadline).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(locked)
        .accessibilityLabel("阶调校样").accessibilityValue(review.expanded ? "已展开" : "已折叠")
    }

    @ViewBuilder
    private var expandedBody: some View {
        if let tonal = review.tonal {
            tonalLoadedSection(tonal)
        } else if review.failed {
            Text("暂时无法计算阶调。关闭阶调可单独冲印。").font(.subheadline).foregroundStyle(Ink.graphite)
            Button("重新计算", action: retry).font(.subheadline).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle()).disabled(locked)
        } else {
            HStack(spacing: 8) {
                ProgressView().accessibilityHidden(true)
                Text("正在计算阶调").font(.subheadline)
            }.frame(minHeight: 44).accessibilityElement(children: .combine)
        }

        if review.usingReference || review.tonal != nil {
            referenceSwapButton
        }
        if review.tonal != nil {
            Text("底片灰阶取自同一张 JPEG，未加相纸、滤镜或颗粒。")
                .font(.caption).foregroundStyle(Ink.graphite).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private func tonalLoadedSection(_ tonal: TonalProof) -> some View {
        graph(tonal)
        if textSize.isAccessibilitySize {
            stackedLegends(tonal)
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) {
                    legend("底片灰阶", tonal.negative, dashed: true).fixedSize()
                    Spacer(minLength: 0)
                    legend("当前印相", tonal.positive, dashed: false).fixedSize()
                }
                stackedLegends(tonal)
            }
        }
        let top = TonalShare(count: tonal.maximumBin, total: tonal.negative.count)
        Text("每档占比 0–\(top.text) · 校样取样 \(tonal.negative.count.formatted()) 点")
            .font(.caption2).foregroundStyle(Ink.graphite).monospacedDigit()
    }

    private var referenceSwapButton: some View {
        Button(action: swap) {
            Label(review.usingReference ? "回当前印相" : "看底片参考",
                  systemImage: review.usingReference ? "arrow.uturn.backward" : "circle.lefthalf.filled")
                .font(.subheadline.weight(.semibold))
                .frame(minWidth: 44, minHeight: 44).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(locked)
            .accessibilityHint(review.usingReference ? "返回后可保存当前印相" : "在原预览位置显示同尺寸灰阶；不改变配方")
    }

    private func graph(_ tonal: TonalProof) -> some View {
        VStack(spacing: 4) {
            TonalPlot(tonal: tonal).frame(height: 74)
            HStack {
                Text("0  暗"); Spacer(); Text("亮  255")
            }.font(.system(.caption2, design: .monospaced)).foregroundStyle(Ink.graphite)
        }.accessibilityHidden(true)
    }

    private func stackedLegends(_ tonal: TonalProof) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            legend("底片灰阶", tonal.negative, dashed: true)
            legend("当前印相", tonal.positive, dashed: false)
        }
    }

    private func legend(_ title: String, _ bins: TonalBins, dashed: Bool) -> some View {
        let dark = TonalShare(count: bins.dark, total: bins.count)
        let light = TonalShare(count: bins.light, total: bins.count)
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                TonalLine(dashed: dashed).frame(width: 17, height: 8)
                Text(title).font(.caption.weight(.semibold))
            }
            Text("暗端 \(dark.text) · 亮端 \(light.text)").font(.caption2).monospacedDigit().foregroundStyle(Ink.graphite)
        }.accessibilityElement(children: .ignore)
            .accessibilityLabel("\(title)，暗端\(dark.spoken)，\(dark.count)点，亮端\(light.spoken)，\(light.count)点")
    }
}

private struct TonalLine: View {
    let dashed: Bool
    var body: some View {
        Canvas { context, size in
            var line = Path()
            line.move(to: CGPoint(x: 0, y: size.height/2))
            line.addLine(to: CGPoint(x: size.width, y: size.height/2))
            context.stroke(line, with: .color(dashed ? Ink.graphite : Ink.black),
                           style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: dashed ? [2,3] : []))
        }.accessibilityHidden(true)
    }
}

private struct TonalPlot: View {
    let tonal: TonalProof
    var body: some View {
        Canvas { context, size in
            let right = max(0, size.width - 1), baseline = max(0, size.height - 2)
            let top: CGFloat = 4
            let maximum = CGFloat(tonal.maximumBin)
            var guides = Path()
            for k in 0...4 {
                let x = right*CGFloat(k)/4
                guides.move(to: CGPoint(x: x, y: top))
                guides.addLine(to: CGPoint(x: x, y: baseline))
            }
            guides.move(to: CGPoint(x: 0, y: baseline))
            guides.addLine(to: CGPoint(x: right, y: baseline))
            context.stroke(guides, with: .color(Ink.graphite.opacity(0.23)), lineWidth: 0.5)

            func points(_ bins: TonalBins) -> [CGPoint] {
                bins.values.enumerated().map { i, n in
                    CGPoint(x: right*(CGFloat(i) + 0.5)/32,
                            y: baseline - (baseline - top)*CGFloat(n)/maximum)
                }
            }
            func path(_ points: [CGPoint]) -> Path {
                var result = Path()
                if let first = points.first { result.move(to: first); result.addLines(Array(points.dropFirst())) }
                return result
            }

            let developed = points(tonal.positive)
            let printCurve = path(developed)
            if let first = developed.first, let last = developed.last {
                var wash = printCurve
                wash.addLine(to: CGPoint(x: last.x, y: baseline))
                wash.addLine(to: CGPoint(x: first.x, y: baseline))
                wash.closeSubpath()
                context.fill(wash, with: .color(Ink.black.opacity(0.08)))
            }
            context.stroke(printCurve, with: .color(Ink.black), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            context.stroke(path(points(tonal.negative)), with: .color(Ink.graphite),
                           style: StrokeStyle(lineWidth: 1.25, lineCap: .round, lineJoin: .round, dash: [2.5,3.5]))
        }.accessibilityHidden(true)
    }
}
