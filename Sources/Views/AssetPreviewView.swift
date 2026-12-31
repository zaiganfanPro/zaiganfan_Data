import SwiftUI
import AppKit

/// 素材内容预览：点击素材后展示大图 / 视频帧 + 中文内容描述 + 元数据 + 标签；
/// 可选「AI 深度描述」由本地视觉大模型手动生成（不阻塞界面，不影响内置识别）。
struct AssetPreviewView: View {
    @EnvironmentObject var vm: AppViewModel
    let assetID: UUID
    let onClose: () -> Void

    @State private var image: NSImage?
    @State private var loading = true

    private var item: AssetItem? { vm.assets.first(where: { $0.id == assetID }) }

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(T.separator).frame(height: 1)
            if let item = item {
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 14) {
                        previewArea(item)
                        summaryArea(item)
                        metaArea(item)
                        if let analysis = item.analysis, !analysis.labels.isEmpty {
                            tagsArea(analysis)
                        }
                    }
                    .padding(18)
                }
            } else {
                Spacer()
                Text("素材已从列表移除").font(.system(size: 13)).foregroundColor(T.sub)
                Spacer()
            }
            Rectangle().fill(T.separator).frame(height: 1)
            footer
        }
        .onAppear { loadImage() }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 8) {
            IconView(systemName: "eye", fallback: "◉", size: 13, color: T.accent)
            Text("素材内容预览").font(.system(size: 15).bold()).foregroundColor(T.text)
            Spacer()
            TBButton(title: "关闭", style: .secondary) { onClose() }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
    }

    // MARK: - 预览图

    private func previewArea(_ item: AssetItem) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8).fill(T.previewBG)
            if let image = image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: 740, maxHeight: 292)
            } else if loading {
                Text("正在加载预览…").font(.system(size: 12)).foregroundColor(T.sub)
            } else {
                VStack(spacing: 6) {
                    IconView(systemName: iconName(item.kind), fallback: fallbackGlyph(item.kind), size: 36, color: T.faint)
                    Text("暂不支持预览此类型素材").font(.system(size: 11)).foregroundColor(T.sub)
                }
            }
        }
        .frame(height: 300)
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    // MARK: - 中文描述

    private func summaryArea(_ item: AssetItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                IconView(systemName: "text.quote", fallback: "“", size: 11, color: T.accent)
                Text("中文内容描述").font(.system(size: 12).bold()).foregroundColor(T.text)
                Spacer()
                if let modelID = item.analysis?.modelIdentifier {
                    BadgeView(text: vm.modelManager.displayName(for: modelID), color: T.sub)
                }
            }
            if let summary = item.analysis?.summary, !summary.isEmpty {
                Text(summary)
                    .font(.system(size: 13))
                    .foregroundColor(T.text)
                    .lineLimit(nil)
                    .fixedSize(horizontal: false, vertical: true)
            } else if item.status == .analyzing {
                Text("正在识别素材内容…").font(.system(size: 12)).foregroundColor(T.sub)
            } else {
                Text("尚未生成描述。点击下方「重新分析」用内置模型识别。")
                    .font(.system(size: 12)).foregroundColor(T.sub)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(T.fill.opacity(0.12)))
    }

    // MARK: - 元数据

    @ViewBuilder
    private func metaArea(_ item: AssetItem) -> some View {
        let rows = metaRows(item)
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                Text("识别信息").font(.system(size: 12).bold()).foregroundColor(T.text)
                ForEach(Array(rows.enumerated()), id: \.offset) { pair in
                    HStack(alignment: .top, spacing: 8) {
                        Text(pair.element.0)
                            .font(.system(size: 11))
                            .foregroundColor(T.sub)
                            .frame(width: 68, alignment: .leading)
                        Text(pair.element.1)
                            .font(.system(size: 11))
                            .foregroundColor(T.text)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                }
            }
            .padding(.horizontal, 2)
        }
    }

    private func metaRows(_ item: AssetItem) -> [(String, String)] {
        var rows: [(String, String)] = []
        rows.append(("原始文件名", item.originalName))
        if let suggested = item.suggestedName, !suggested.isEmpty {
            rows.append(("建议文件名", suggested + (item.ext.isEmpty ? "" : "." + item.ext)))
        }
        rows.append(("文件大小", ByteCountFormatter.string(fromByteCount: item.fileSize, countStyle: .file)))
        guard let a = item.analysis else { return rows }
        if let type = a.mediaType { rows.append(("类型", type)) }
        if let w = a.width, let h = a.height, w > 0, h > 0 { rows.append(("分辨率", "\(w) × \(h)")) }
        if let d = a.duration, d > 0 { rows.append(("时长", SummaryGenerator.formatDuration(d))) }
        if let date = a.date {
            let f = DateFormatter()
            f.dateFormat = "yyyy-MM-dd HH:mm"
            rows.append(("拍摄/创建时间", f.string(from: date)))
        }
        if let creator = a.creator, !creator.isEmpty { rows.append(("作者/设备", creator)) }
        if let location = a.location, !location.isEmpty { rows.append(("地点", location)) }
        rows.append(("识别模型", vm.modelManager.displayName(for: a.modelIdentifier)))
        if a.confidence > 0 {
            rows.append(("识别置信度", String(format: "%.0f%%", a.confidence * 100)))
        }
        return rows
    }

    // MARK: - 标签

    private func tagsArea(_ analysis: AnalysisResult) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("识别标签（中文）").font(.system(size: 12).bold()).foregroundColor(T.text)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(analysis.labels.prefix(8).enumerated()), id: \.offset) { pair in
                        BadgeView(text: ChineseLabelService.shared.chinese(for: pair.element), color: T.accent)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    // MARK: - 底部操作

    private var footer: some View {
        HStack(spacing: 8) {
            let busy = vm.deepDescribingIDs.contains(assetID)
            TBButton(
                title: busy ? "本地大模型生成中…" : "AI 深度描述（可选）",
                icon: "sparkles", fallback: "✦",
                style: .secondary,
                disabled: busy || item == nil
            ) { vm.deepDescribe(assetID: assetID) }

            if let item = item, item.kind == .image || item.kind == .video {
                if !vm.vlm.isAvailable {
                    Text("未检测到本地大模型运行时（可选扩展，不影响内置识别）")
                        .font(.system(size: 10)).foregroundColor(T.faint).lineLimit(1)
                } else if busy {
                    Text("首次调用需加载本地大模型，请稍候…")
                        .font(.system(size: 10)).foregroundColor(T.orange).lineLimit(1)
                }
            }
            Spacer(minLength: 6)
            TBButton(title: "重新分析", icon: "arrow.clockwise", fallback: "↻", style: .secondary) {
                vm.reanalyze(id: assetID)
                onClose()
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(T.panelBG)
    }

    // MARK: - 加载

    private func loadImage() {
        guard let item = item else { return }
        loading = true
        image = nil
        guard item.kind == .image || item.kind == .video else {
            loading = false
            return
        }
        Task {
            let loaded = await MediaImageService.shared.preview(for: item.url, kind: item.kind)
            if !Task.isCancelled {
                image = loaded
                loading = false
            }
        }
    }

    private func iconName(_ kind: AssetItem.AssetKind) -> String {
        switch kind {
        case .image: return "photo"
        case .video: return "film"
        case .audio: return "waveform"
        default: return "doc"
        }
    }

    private func fallbackGlyph(_ kind: AssetItem.AssetKind) -> String {
        switch kind {
        case .image: return "▣"
        case .video: return "▶"
        case .audio: return "♫"
        default: return "≡"
        }
    }
}
