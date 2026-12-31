import Foundation

/// 模板引擎：把 AnalysisResult + 模板渲染为文件名（不含扩展名）
struct TemplateEngine {

    /// 渲染单个素材的建议文件名（不含扩展名）；无法识别时返回 nil（由调用方按"重命名未识别文件"开关处理）
    static func render(item: AssetItem, template: NamingTemplate, sequence: Int) -> String? {
        guard let analysis = item.analysis else { return nil }

        var parts: [String] = []
        for token in template.tokens {
            guard let value = value(for: token, analysis: analysis, item: item,
                                    template: template, sequence: sequence),
                  !value.isEmpty else { continue }
            // 避免相邻字段完全重复（例如 主题 与 标题 相同）
            if let last = parts.last {
                if last == value { continue }
                if token == .title && value.hasPrefix(last + "-") { parts.removeLast() }
            }
            parts.append(value)
        }
        guard !parts.isEmpty else { return nil }

        let joined = parts.joined(separator: template.separator.value)
        let cleaned = sanitize(joined)
        return cleaned.isEmpty ? nil : cleaned
    }

    private static func value(for token: NamingTemplate.Token, analysis: AnalysisResult,
                              item: AssetItem, template: NamingTemplate, sequence: Int) -> String? {
        switch token {
        case .date:
            guard let date = analysis.date else { return nil }
            let f = DateFormatter()
            f.dateFormat = template.dateFormat.format
            return f.string(from: date)
        case .subject:
            return translate(analysis.subject, language: template.outputLanguage)
        case .title:
            guard let subject = analysis.subject, !subject.isEmpty else { return nil }
            let mainTitle = translate(subject, language: template.outputLanguage) ?? ""
            guard !mainTitle.isEmpty else { return nil }
            if let scene = analysis.scene, !scene.isEmpty, scene != subject {
                if let sceneText = translate(scene, language: template.outputLanguage), !sceneText.isEmpty, sceneText != mainTitle {
                    return "\(mainTitle)-\(sceneText)"
                }
            }
            return mainTitle
        case .type:
            // 优先使用受控内容分类（照片/截图/海报…），回退到媒体类型（图片/视频/音频）
            if let c = analysis.category, !c.isEmpty { return c }
            return analysis.mediaType
        case .creator:
            return analysis.creator
        case .identifier:
            return String(format: "%04d", sequence)
        case .location:
            return analysis.location
        case .status:
            return template.statusLabel
        case .project: return template.project
        case .organization: return template.organization
        case .sequence:
            return String(format: "%02d", sequence)
        case .custom:
            return template.customLabel
        case .original:
            return item.stem
        }
    }

    private static func translate(_ value: String?, language: NamingTemplate.OutputLanguage) -> String? {
        guard let value = value, !value.isEmpty else { return nil }
        switch language {
        case .chinese: return ChineseLabelService.shared.chinese(for: value)
        case .english: return ChineseLabelService.shared.english(for: value)
        }
    }

    /// 文件系统安全字符过滤：去掉 / : \ 及控制字符，压缩空白，限长
    static func sanitize(_ name: String) -> String {
        var s = name
        let invalid = CharacterSet(charactersIn: "/:\\\n\r\t")
        s = s.components(separatedBy: invalid).joined(separator: "-")
        s = s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        s = s.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        if s.count > 120 { s = String(s.prefix(120)) }
        return s
    }
}
