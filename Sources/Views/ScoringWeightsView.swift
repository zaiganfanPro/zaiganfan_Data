import SwiftUI

/// 评分权重设置面板：六维权重（主题 / 质量 / 构图 / 稳定性 / 叙事价值 / 独特性），
/// 默认 30 / 20 / 15 / 10 / 15 / 10；缺失维度自动按有效权重重新归一化。
struct ScoringWeightsView: View {
    let onSave: (ScoringWeights) -> Void
    let onCancel: () -> Void

    @State private var draft: ScoringWeights

    init(weights: ScoringWeights,
         onSave: @escaping (ScoringWeights) -> Void,
         onCancel: @escaping () -> Void) {
        self.onSave = onSave
        self.onCancel = onCancel
        _draft = State(initialValue: weights.clamped())
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(T.separator).frame(height: 1)
            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 12) {
                    Text("六维权重参考《AI 自动剪辑开发方案》的 ClipSelector 评分：默认 主题 30 / 质量 20 / 构图 15 / 稳定性 10 / 叙事价值 15 / 独特性 10。")
                        .font(.system(size: 11))
                        .foregroundColor(T.sub)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(ScoreDimension.allCases, id: \.rawValue) { dim in
                        weightRow(dim)
                        Rectangle().fill(T.separator.opacity(0.5)).frame(height: 1)
                    }
                    summaryBlock
                }
                .padding(18)
            }
            Rectangle().fill(T.separator).frame(height: 1)
            footer
        }
    }

    // MARK: - 顶部

    private var header: some View {
        HStack(spacing: 8) {
            IconView(systemName: "slider.horizontal.3", fallback: "⚙", size: 14, color: T.accent)
            VStack(alignment: .leading, spacing: 1) {
                Text("评分权重设置").font(.system(size: 15).bold()).foregroundColor(T.text)
                Text("调整自动选片六个评分维度的占比，保存后立即按新权重重新评分挑片。")
                    .font(.system(size: 11)).foregroundColor(T.sub)
            }
            Spacer()
            TBButton(title: "恢复默认", icon: "arrow.counterclockwise", fallback: "↺", style: .quiet) {
                draft = .default
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(T.panelBG)
    }

    // MARK: - 单个维度

    private func weightRow(_ dim: ScoreDimension) -> some View {
        let binding = Binding<Double>(
            get: { draft[dim] },
            set: { draft[dim] = $0 }
        )
        return HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(dim.displayName).font(.system(size: 12).bold()).foregroundColor(T.text)
                    let pct = draft.total > 0 ? draft[dim] / draft.total * 100 : 0
                    Text(String(format: "权重 %d · 占比 %.0f%%", Int(draft[dim]), pct))
                        .font(.system(size: 10.5))
                        .foregroundColor(T.sub)
                }
                Text(dim.explanation)
                    .font(.system(size: 10.5))
                    .foregroundColor(T.sub)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(width: 320, alignment: .leading)

            Slider(value: binding, in: 0...60, step: 5)
                .frame(minWidth: 100)

            Text("\(Int(draft[dim]))")
                .font(T.mono)
                .foregroundColor(T.text)
                .frame(width: 30, alignment: .trailing)
        }
    }

    // MARK: - 合计与归一化说明

    private var summaryBlock: some View {
        let total = draft.total
        let normalized = ScoreDimension.allCases.map { dim -> String in
            let pct = total > 0 ? draft[dim] / total * 100 : 100.0 / Double(ScoreDimension.allCases.count)
            return String(format: "%@ %.0f%%", dim.displayName, pct)
        }.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text("权重合计 \(Int(total))").font(.system(size: 12).bold()).foregroundColor(T.text)
                if total == 0 {
                    Text("（全为 0 时按等权计算）").font(.system(size: 10.5)).foregroundColor(T.orange)
                }
            }
            Text("按当前权重归一化：\(normalized)")
                .font(.system(size: 10.5))
                .foregroundColor(T.sub)
                .fixedSize(horizontal: false, vertical: true)
            Text("说明：未填「一句话需求」时主题匹配不计入；静态图片不计稳定性 —— 缺失维度会按其余有效权重重新归一化，不会拉低总分。")
                .font(.system(size: 10.5))
                .foregroundColor(T.faint)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6).fill(T.panelBG))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(T.separator.opacity(0.6), lineWidth: 0.6))
    }

    // MARK: - 底部

    private var footer: some View {
        HStack(spacing: 8) {
            Text("权重范围 0~60，步长 5").font(.system(size: 10.5)).foregroundColor(T.faint)
            Spacer()
            TBButton(title: "取消", style: .secondary) { onCancel() }
            TBButton(title: "保存", icon: "checkmark", fallback: "✓", style: .blue) {
                onSave(draft.clamped())
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(T.panelBG)
    }
}
