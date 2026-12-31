import Foundation

/// 中文内容描述生成器：把识别出的标签 + 元数据组合成自然的中文描述句子。
/// 用于素材预览浮层与批量重命名后的中文日志（纯本地生成，不联网）。
enum SummaryGenerator {

    static func summary(for result: AnalysisResult, kind: AssetItem.AssetKind) -> String {
        let zh = ChineseLabelService.shared
        let typeName = result.mediaType ?? MetadataExtractor.mediaTypeName(kind)

        // 取前 3 个标签并翻译，去重
        var seen = Set<String>()
        var labels: [String] = []
        for raw in result.labels.prefix(4) {
            let t = zh.chinese(for: raw)
            if !t.isEmpty, seen.insert(t).inserted { labels.append(t) }
            if labels.count >= 3 { break }
        }

        var sentence: String
        if let first = labels.first {
            var s = "画面主体为\(first)"
            if labels.count > 1 {
                s += "，包含\(labels.dropFirst().joined(separator: "、"))等元素"
            }
            sentence = s
        } else if let subject = result.subject, !subject.isEmpty {
            sentence = "画面主体为\(zh.chinese(for: subject))"
        } else {
            sentence = "\(typeName)素材"
        }

        var meta: [String] = []
        if let w = result.width, let h = result.height, w > 0, h > 0 {
            meta.append("分辨率 \(w)×\(h)")
        }
        if let d = result.duration, d > 0 {
            meta.append("时长 \(formatDuration(d))")
        }
        if let creator = result.creator, !creator.isEmpty {
            meta.append("拍摄设备 \(creator)")
        }
        if let location = result.location, !location.isEmpty {
            meta.append("地点 \(location)")
        }

        var full = sentence
        if !meta.isEmpty { full += "，" + meta.joined(separator: "，") }
        if result.confidence > 0 {
            full += String(format: "（识别置信度 %.0f%%）", result.confidence * 100)
        }
        return full
    }

    static func formatDuration(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        if total >= 3600 {
            return "\(total / 3600) 小时 \((total % 3600) / 60) 分"
        }
        if total >= 60 {
            return "\(total / 60) 分 \(total % 60) 秒"
        }
        return "\(total) 秒"
    }
}
