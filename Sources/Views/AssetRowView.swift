import SwiftUI
import AppKit

/// 缩略图视图：先读缓存（同步，瞬间显示），未命中时异步加载，避免每行重复解码。
struct ThumbnailView: View {
    let url: URL
    let kind: AssetItem.AssetKind
    var size: CGFloat = 46
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6).fill(T.fill.opacity(0.22))
            if let image = image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: size, height: size)
                    .clipped()
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
            } else {
                IconView(systemName: iconName, fallback: fallbackGlyph, size: size * 0.38, color: T.faint)
                    .transition(.opacity)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .onAppear { load() }
    }

    private var iconName: String {
        switch kind {
        case .image: return "photo"
        case .video: return "film"
        case .audio: return "waveform"
        case .other: return "doc"
        }
    }

    private var fallbackGlyph: String {
        switch kind {
        case .image: return "▣"
        case .video: return "▶"
        case .audio: return "♫"
        case .other: return "≡"
        }
    }

    private func load() {
        if let hit = MediaImageService.shared.cachedThumbnail(for: url) {
            image = hit
            return
        }
        guard kind == .image || kind == .video else { return }
        Task {
            let loaded = await MediaImageService.shared.thumbnail(for: url, kind: kind)
            guard !Task.isCancelled else { return }
            // 缩略图异步就绪后淡入，避免列表滚动时“突现”
            withAnimation(Motion.hover) { image = loaded }
        }
    }
}

/// 素材列表行：固定高度 68，三段信息（原名 / 建议名或状态 / 中文描述），避免文字互相覆盖。
struct AssetRowView: View {
    let item: AssetItem
    let onOpen: () -> Void
    let onRemove: () -> Void
    let onReanalyze: () -> Void
    let onToggleSelect: () -> Void
    @State private var hovered = false
    @State private var checkPulse: CGFloat = 1

    var body: some View {
        HStack(spacing: 10) {
            // 勾选框：独立命中区域，点击不触发整行预览；勾选时带轻微回弹
            Button(action: {
                onToggleSelect()
                checkPulse = 1.22
                withAnimation(Animation.spring(response: 0.28, dampingFraction: 0.48)) {
                    checkPulse = 1
                }
            }) {
                IconView(systemName: item.isSelected ? "checkmark.square.fill" : "square",
                         fallback: item.isSelected ? "☑" : "☐",
                         size: 15,
                         color: item.isSelected ? T.accent : (hovered ? T.sub : T.faint))
                    .scaleEffect(checkPulse)
            }
            .buttonStyle(PlainButtonStyle())
            .frame(width: 22, height: 22)
            .contentShape(Rectangle())

            ThumbnailView(url: item.url, kind: item.kind, size: 46)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(item.originalName)
                        .font(.system(size: 13))
                        .foregroundColor(T.text)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(formattedSize)
                        .font(.system(size: 10))
                        .foregroundColor(T.faint)
                        .lineLimit(1)
                }
                secondLine
                if let summary = item.analysis?.summary, !summary.isEmpty {
                    Text(summary)
                        .font(.system(size: 11))
                        .foregroundColor(T.sub)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            trailing
        }
        .padding(.horizontal, 14)
        .frame(height: 68)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(hovered ? T.rowHover.opacity(0.65) : Color.clear)
                .padding(.horizontal, 4)
        )
        .contentShape(Rectangle())
        .onTapGesture { onOpen() }
        .onHover { inside in hovered = inside }
        .animation(Motion.hover)
        .contextMenu {
            Button("预览素材内容") { onOpen() }
            Button("重新分析") { onReanalyze() }
            Divider()
            Button("从列表移除") { onRemove() }
        }
    }

    @ViewBuilder
    private var secondLine: some View {
        HStack(spacing: 5) {
            switch item.status {
            case .analyzed:
                if let name = item.suggestedName, !name.isEmpty {
                    IconView(systemName: "arrow.right", fallback: "→", size: 9, color: T.faint)
                    Text(name + (item.ext.isEmpty ? "" : "." + item.ext))
                        .font(.system(size: 12))
                        .foregroundColor(T.accent)
                        .lineLimit(1)
                        .truncationMode(.middle)
                } else {
                    Text("已识别 · 当前模板没有可用命名字段")
                        .font(.system(size: 11))
                        .foregroundColor(T.orange)
                        .lineLimit(1)
                }
            case .renamed:
                IconView(systemName: "checkmark.circle.fill", fallback: "✓", size: 10, color: T.green)
                Text("已重命名：" + item.url.lastPathComponent)
                    .font(.system(size: 12))
                    .foregroundColor(T.green)
                    .lineLimit(1)
                    .truncationMode(.middle)
            case .analyzing:
                Text("正在识别…").font(.system(size: 11)).foregroundColor(T.blue)
            case .failed:
                Text("识别失败：\(item.errorMessage ?? "未知错误")")
                    .font(.system(size: 11)).foregroundColor(T.red).lineLimit(1)
            case .pending:
                Text("待分析").font(.system(size: 11)).foregroundColor(T.sub)
            case .skipped:
                Text("已跳过").font(.system(size: 11)).foregroundColor(T.sub)
            }
        }
        .frame(height: 16, alignment: .leading)
    }

    @ViewBuilder
    private var trailing: some View {
        HStack(spacing: 8) {
            if let analysis = item.analysis, analysis.confidence > 0 {
                BadgeView(text: String(format: "%.0f%%", analysis.confidence * 100),
                          color: analysis.confidence >= 0.6 ? T.green : (analysis.confidence >= 0.3 ? T.orange : T.sub))
            }
            switch item.status {
            case .analyzed: BadgeView(text: "已识别", color: T.green)
            case .renamed: BadgeView(text: "已重命名", color: T.green)
            case .analyzing: BadgeView(text: "识别中", color: T.blue)
            case .failed: BadgeView(text: "失败", color: T.red)
            case .pending: BadgeView(text: "待分析", color: T.sub)
            case .skipped: BadgeView(text: "已跳过", color: T.sub)
            }
            Button(action: onRemove) {
                IconView(systemName: "xmark", fallback: "×", size: 10, color: T.faint)
            }
            .buttonStyle(PlainButtonStyle())
        }
    }

    private var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: item.fileSize, countStyle: .file)
    }
}
