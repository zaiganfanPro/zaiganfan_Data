import Foundation

/// 本地视觉大模型（Qwen）分析器：作为批量识别的主通道。
/// 通过 VLMCaptionService 的 structured 模式，对图片/视频帧产出语义化的
/// 主体 / 场景 / 标签 / 一句话描述，从而显著提升识别、分类与标签提取的准确度。
///
/// 设计要点：
/// - 仅处理图片与视频（音频/其它类型直接返回元数据结果，由调用方兜底）；
/// - 识别失败或超时抛出错误，由 AppViewModel 回退到内置 MobileNetV2 / Vision。
struct VLMAnalyzer: AssetAnalyzer {
    let identifier = "vlm"

    func analyze(url: URL, kind: AssetItem.AssetKind, prompt: String?) async throws -> AnalysisResult {
        var result = MetadataExtractor.extract(url: url, kind: kind)
        result.modelIdentifier = identifier

        guard kind == .image || kind == .video else {
            result.summary = SummaryGenerator.summary(for: result, kind: kind)
            ShotMetadataService.fill(on: &result)
            return result
        }

        guard let path = await AppViewModel.frameImagePath(for: AssetItem(id: UUID(), url: url, kind: kind, fileSize: 0)) else {
            throw AnalyzerError.cannotReadFile
        }

        defer { if kind == .video { try? FileManager.default.removeItem(atPath:path) } }
        let instruction = kind == .video ? "这是视频，可能是同一镜头由左至右的连续采样。描述主体动作变化，忽略拼图布局、水印和时间码。 " + (prompt ?? "") : prompt
        let structured = try await VLMCaptionService.shared.structuredResult(forImagePath: path, prompt: instruction)

        var subject = (structured.subject ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let scene = (structured.scene ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let labels = structured.labels
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .uniqued()
        var summary = (structured.summary ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let rawCategory = (structured.category ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let rawShotSize = (structured.shotSize ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let rawCamera = (structured.cameraMovement ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        // 结构化结果整体为空：视为识别失败，交由调用方回退内置模型
        if subject.isEmpty && labels.isEmpty && summary.isEmpty {
            throw AnalyzerError.emptyResult("本地大模型未返回有效的识别内容")
        }

        // Qwen 常直接输出一句话描述而不给 subject：从描述中提取主体短语作为命名主体
        if subject.isEmpty && !summary.isEmpty {
            subject = Self.extractSubject(from: summary)
        }
        if summary.isEmpty {
            summary = SummaryGenerator.summary(for: result, kind: kind)
        }

        // 受控词表归一化：主体映射到规范主题词，标签提取受控分类
        let vocab = ControlledVocabularyService.shared
        let normalizedSubject = vocab.subjectTerm(subject)
        // 分类：模型给的 category > 从标签推断 > 按媒体类型兜底（图片→照片、视频→视频、音频→音频）
        var category = vocab.typeTerm(rawCategory) ?? vocab.inferType(from: labels, fallback: subject)
        if category == nil {
            category = Self.categoryFallback(for: kind)
        }

        result.subject = normalizedSubject ?? (subject.isEmpty ? nil : subject)
        result.scene = scene.isEmpty ? nil : scene
        result.labels = labels
        result.category = category
        // 分镜字段：优先采用模型给出的景别/运镜，缺失时按内容启发式推断
        result.shotSize = ShotMetadataService.normalizeShotSize(rawShotSize)
            ?? ShotMetadataService.inferShotSize(subject: result.subject, scene: result.scene,
                                                 labels: labels, category: category)
        result.cameraMovement = ShotMetadataService.normalizeCameraMovement(rawCamera)
            ?? ShotMetadataService.inferCameraMovement(subject: result.subject, scene: result.scene,
                                                      labels: labels, category: category)
        // Qwen 语义识别没有传统分类置信度，用 1.0 表示"由大模型直接给出语义标签"
        result.confidence = 1.0
        result.summary = summary
        return result
    }

    /// 按媒体类型兜底为受控分类（图片→照片、视频→视频、音频→音频、其它→文件）
    static func categoryFallback(for kind: AssetItem.AssetKind) -> String {
        switch kind {
        case .image: return "照片"
        case .video: return "视频"
        case .audio: return "音频"
        case .other: return "文件"
        }
    }

    /// 从一句话描述中提取主体短语：取第一个逗号/顿号前的内容，去掉常见语气词/介词前缀，限长。
    private static func extractSubject(from summary: String) -> String {
        var head = summary
        for sep in ["，", ",", "。", "、", ";", "；"] {
            if let r = head.range(of: sep) {
                head = String(head[..<r.lowerBound])
                break
            }
        }
        // 去掉"一位/一名/一个/一只/一幅/一座/一"等量词前缀，使主体更名词化
        let prefixes = ["一位", "一名", "一个", "一只", "一幅", "一张", "一座", "一辆", "一台", "一把", "一群", "一"]
        for p in prefixes {
            if head.hasPrefix(p) {
                head = String(head.dropFirst(p.count))
                break
            }
        }
        head = head.trimmingCharacters(in: .whitespacesAndNewlines)
        // 去掉介词/方位前缀（"在...上/里/中/内" 等伪主体）
        if head.hasPrefix("在") {
            head = String(head.dropFirst())
            head = head.trimmingCharacters(in: CharacterSet(charactersIn: "上里中内下前后"))
        }
        // 主体限长（文件名友好）
        if head.count > 16 { head = String(head.prefix(16)) }
        return head
    }
}

private extension Array where Element: Hashable {
    func uniqued() -> [Element] {
        var seen = Set<Element>()
        return filter { seen.insert($0).inserted }
    }
}
