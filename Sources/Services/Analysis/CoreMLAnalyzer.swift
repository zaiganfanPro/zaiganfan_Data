import Foundation
import CoreML
import Vision

/// 可插拔 CoreML 分析器：加载由 ModelManager 准备/编译/导入的 .mlmodelc（或 .mlmodel/.mlpackage）。
/// 仅接受「图像输入 + 分类输出」的模型；不兼容的模型会抛出明确错误而不是静默失败。
final class CoreMLAnalyzer: AssetAnalyzer, @unchecked Sendable {
    let identifier: String
    private let vnModel: VNCoreMLModel

    init(modelInfo: ModelInfo, compiledURL: URL) throws {
        let mlModel = try MLModel(contentsOf: compiledURL)
        let desc = mlModel.modelDescription
        let hasImageInput = desc.inputDescriptionsByName.values.contains { $0.type == .image }
        guard hasImageInput else {
            throw AnalyzerError.unsupportedModel("模型「\(modelInfo.displayName)」的输入不是图像，无法用于素材识别")
        }
        self.vnModel = try VNCoreMLModel(for: mlModel)
        self.identifier = modelInfo.id
    }

    func analyze(url: URL, kind: AssetItem.AssetKind, prompt: String?) async throws -> AnalysisResult {
        var result = MetadataExtractor.extract(url: url, kind: kind)

        guard let cgImage = try await VisionAnalyzer.representativeImage(url: url, kind: kind) else {
            result.modelIdentifier = identifier
            result.summary = SummaryGenerator.summary(for: result, kind: kind)
            return result
        }

        let labels: [(String, Double)] = try await Task.detached(priority: .userInitiated) { [vnModel] in
            try autoreleasepool {
                let request = VNCoreMLRequest(model: vnModel)
                request.imageCropAndScaleOption = .centerCrop
                let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
                try handler.perform([request])
                guard let classifications = request.results as? [VNClassificationObservation] else {
                    throw AnalyzerError.unsupportedModel("当前模型没有输出分类标签，无法用于素材识别，请换用图像分类模型")
                }
                return classifications
                    .filter { $0.confidence > 0.02 }
                    .prefix(6)
                    .map { ($0.identifier, Double($0.confidence)) }
            }
        }.value

        guard let best = labels.first else {
            throw AnalyzerError.emptyResult("模型未返回可用的识别结果")
        }
        result.labels = labels.map(\.0)
        result.confidence = best.1

        // 受控词表归一化：主体映射到规范主题词。
        // 内置 MobileNet 标签噪声较大（如「笔记本电脑」含「笔记」、「录音机」含「录音」），
        // 分类仅按媒体类型给出稳定结果（图片→照片、视频→视频、音频→音频）；语义分类由 Qwen 深度分析提供。
        let vocab = ControlledVocabularyService.shared
        let zhSubject = ChineseLabelService.shared.chinese(for: best.0)
        result.subject = vocab.subjectTerm(zhSubject) ?? zhSubject
        result.category = VLMAnalyzer.categoryFallback(for: kind)
        if labels.count > 1 { result.scene = ChineseLabelService.shared.chinese(for: labels[1].0) }
        ShotMetadataService.fill(on: &result)
        result.modelIdentifier = identifier
        result.summary = SummaryGenerator.summary(for: result, kind: kind)
        return result
    }
}
