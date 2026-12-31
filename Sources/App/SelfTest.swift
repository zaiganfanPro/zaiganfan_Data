import Foundation
import AppKit
import Vision

/// 构建后无界面自检（`--selftest [图片...]`）：
/// 验证中文标签映射、内置 MobileNetV2 编译、分析器与建议名输出，以及系统 Vision 兜底链路。
@MainActor
enum SelfTest {
    static func run() async -> Int32 {
        var ok = true
        print("=== RenamePro SelfTest ===")
        print("macOS:", ProcessInfo.processInfo.operatingSystemVersionString, "| arch:", archName())

        // 1) 中文标签映射
        let zh = ChineseLabelService.shared
        for probe in ["modem", "great white shark, white shark, man-eater, man-eating shark, Carcharodon carcharias",
                      "tench, Tinca tinca", "structureSign", "peopleAdult", "circuit_board"] {
            let t = zh.chinese(for: probe)
            let han = ChineseLabelService.containsHan(t)
            print("label [\(probe.prefix(40))] -> \(t) \(han ? "✓" : "✗")")
            if !han { ok = false }
        }

        // 2) 内置模型准备
        let mm = ModelManager.shared
        await mm.ensureBundledModelReady()
        let bundled = mm.models.first(where: { $0.id == mm.bundledModelID })
        print("bundled state:", bundled?.localState.rawValue ?? "nil",
              "| compiled exists:", FileManager.default.fileExists(atPath: mm.bundledCompiledURL().path))
        if let err = mm.lastError { print("lastError:", err); ok = false }
        if bundled?.localState != .downloaded { print("✗ 内置模型中未就绪"); ok = false }

        // 2.5) 模型展示名与引擎切换同步（顶栏按钮 / 底部状态栏 / 识别结果标注）
        let vm = AppViewModel.shared
        let vlmService = VLMCaptionService.shared
        let prevEngine = vm.analysisEngine
        vm.analysisEngine = .builtin
        let builtinActive = vm.activeModelDisplayName
        if builtinActive != mm.activeModelDisplayName {
            print("✗ 内置引擎展示名不一致：\(builtinActive) != \(mm.activeModelDisplayName)"); ok = false
        }
        vm.analysisEngine = .vlm
        let vlmActive = vm.activeModelDisplayName
        vm.analysisEngine = prevEngine
        print("模型同步：内置 →", builtinActive, "| Qwen →", vlmActive)
        if vlmService.isAvailable {
            if !vlmActive.contains("Qwen") || vlmActive.contains("不可用") {
                print("✗ Qwen 展示名异常：\(vlmActive)"); ok = false
            }
            if let p = vlmService.selectedModelPath, !p.isEmpty {
                let expect = VLMCaptionService.displayName(forModelPath: p)
                if !vlmActive.contains(expect) { print("✗ Qwen 展示名未包含当前模型 \(expect)"); ok = false }
                if mm.displayName(for: "vlm") != expect { print("✗ 识别结果模型标注未同步 Qwen 模型名"); ok = false }
            }
        } else if !vlmActive.contains("不可用") {
            print("✗ Qwen 不可用时未提示回退：\(vlmActive)"); ok = false
        }
        if vm.activeModelDisplayName != vm.modelDisplayName(for: prevEngine) {
            print("✗ 恢复引擎后展示名未同步"); ok = false
        }

        // 3) 样本分析
        let args = Array(CommandLine.arguments.drop(while: { $0 != "--selftest" }).dropFirst())
        let useVLM = args.contains("--vlm")
        let files = args.filter { !$0.hasPrefix("--") }
        if files.isEmpty {
            print("（未提供样本图片，跳过分析测试；用法：--selftest [--vlm] 图片路径...）")
        } else {
            mm.activate(modelID: mm.bundledModelID)
            let analyzer: any AssetAnalyzer
            if useVLM {
                let vlm = VLMCaptionService.shared
                print("VLM 可用:", vlm.isAvailable, "|", vlm.runtimeDescription)
                if !vlm.isAvailable { print("✗ Qwen 深度分析不可用"); ok = false }
                analyzer = VLMAnalyzer()
            } else {
                analyzer = mm.makeActiveAnalyzer()
            }
            print("active analyzer:", type(of: analyzer), "|", useVLM ? "Qwen 深度分析" : mm.activeModelDisplayName)
            let template = NamingTemplate.builtIn
            var analyzedItems: [AssetItem] = []
            for f in files {
                let url = URL(fileURLWithPath: f)
                guard FileManager.default.fileExists(atPath: f) else { print("skip missing:", f); continue }
                let kind = AssetItem.AssetKind(url: url)
                var item = AssetItem(id: UUID(), url: url, kind: kind, fileSize: 0)
                do {
                    let t0 = Date()
                    let r = try await analyzer.analyze(url: url, kind: kind, prompt: nil)
                    let ms = Date().timeIntervalSince(t0) * 1000
                    item.analysis = r
                    item.status = .analyzed
                    analyzedItems.append(item)
                    let name = TemplateEngine.render(item: item, template: template, sequence: 1) ?? "（无建议名）"
                    print(String(format: "✓ %@ [%.0f ms] conf=%.2f labels=%@", url.lastPathComponent, ms, r.confidence, r.labels.prefix(3).description))
                    print("   中文描述:", r.summary ?? "（空）")
                    print("   建议文件名:", name + (item.ext.isEmpty ? "" : "." + item.ext))
                    print("   分镜字段: 景别=\(r.shotSize ?? "空") 运镜=\(r.cameraMovement ?? "空") 分类=\(r.category ?? "空")")
                    if r.labels.isEmpty || r.confidence <= 0 { print("   ✗ 未识别出标签"); ok = false }
                    if !ChineseLabelService.containsHan(r.summary ?? "") { print("   ✗ 描述不含中文"); ok = false }
                    if TemplateEngine.render(item: item, template: template, sequence: 1) == nil { print("   ✗ 未生成建议名"); ok = false }
                    if ShotMetadataService.normalizeShotSize(r.shotSize) == nil { print("   ✗ 景别字段无效"); ok = false }
                    if ShotMetadataService.normalizeCameraMovement(r.cameraMovement) == nil { print("   ✗ 运镜字段无效"); ok = false }
                } catch {
                    print("✗ \(url.lastPathComponent) 分析失败：\(error.localizedDescription)")
                    ok = false
                }
            }
            // 分镜表端到端：生成 → 字段校验 → 持久化 → 导出 CSV/Markdown
            if !analyzedItems.isEmpty {
                if !(await storyboardCheck(items: analyzedItems)) { ok = false }
                if !selectionCheck(items: analyzedItems) { ok = false }
            }
            // 4) 系统 Vision 兜底链路
            if let first = files.first, FileManager.default.fileExists(atPath: first) {
                let url = URL(fileURLWithPath: first)
                do {
                    let r = try await VisionAnalyzer().analyze(url: url, kind: AssetItem.AssetKind(url: url), prompt: nil)
                    print("系统视觉兜底: labels=\(r.labels.prefix(3))")
                    print("   中文描述:", r.summary ?? "")
                } catch {
                    print("系统视觉兜底失败：\(error.localizedDescription)")
                }
            }
        }

        print(ok ? "=== SELFTEST PASS ===" : "=== SELFTEST FAIL ===")
        return ok ? 0 : 1
    }

    /// 分镜表端到端自检：生成 → 字段完整性 → 排序 → 编辑保存 → 持久化重载 → CSV/Markdown 导出
    @MainActor
    private static func storyboardCheck(items: [AssetItem]) async -> Bool {
        var ok = true
        print("--- 分镜表自检 ---")
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("RenameProSelfTest-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let svc = StoryboardService(directory: tmp)

        let outcome = svc.generate(from: items)
        print("生成分镜表：\(outcome.shots.count) 个镜头，跳过 \(outcome.skipped) 个，来源：\(outcome.usedVLM ? "Qwen 深度分析" : "内置模型")")
        if outcome.shots.count != items.count { print("✗ 分镜镜头数与已识别素材数不一致"); ok = false }
        if outcome.skipped != 0 { print("✗ 跳过数量异常：\(outcome.skipped)"); ok = false }

        for (i, s) in outcome.shots.enumerated() {
            print(String(format: "  #%d %@ | 景别=%@ 运镜=%@ 时长=%@ | %@",
                         i + 1, s.assetName, s.shotSize, s.cameraMovement, s.durationText, s.description))
            if !ShotMetadataService.shotSizes.contains(s.shotSize) { print("   ✗ 景别不在标准枚举内"); ok = false }
            if !ShotMetadataService.cameraMovements.contains(s.cameraMovement) { print("   ✗ 运镜不在标准枚举内"); ok = false }
            if s.duration <= 0 { print("   ✗ 时长无效"); ok = false }
            if s.description.isEmpty { print("   ✗ 画面描述为空"); ok = false }
            if s.assetPath.isEmpty || s.assetName.isEmpty { print("   ✗ 关联素材缺失"); ok = false }
            if s.category.isEmpty { print("   ⚠ 分类为空（不影响分镜表字段）") }
        }

        // 编辑一条镜头并持久化 → 重新加载校验
        if var first = outcome.shots.first {
            first.description = "自检编辑后的画面描述"
            first.shotSize = "特写"
            first.cameraMovement = "推"
            first.duration = 5.5
            first.narration = "自检旁白"
            var edited = outcome.shots
            edited[0] = first
            svc.save(edited)
            let loaded = svc.load()
            if loaded.count != edited.count { print("✗ 分镜表持久化数量不一致"); ok = false }
            if let l = loaded.first {
                if l.description != "自检编辑后的画面描述" || l.shotSize != "特写"
                    || l.cameraMovement != "推" || abs(l.duration - 5.5) > 0.001
                    || l.narration != "自检旁白" {
                    print("✗ 分镜表持久化字段不一致"); ok = false
                }
            } else { print("✗ 分镜表重新加载为空"); ok = false }

            // 导出 CSV
            if let csv = svc.export(edited, format: .csv),
               let data = try? Data(contentsOf: csv) {
                let bom = data.prefix(3) == Data([0xEF, 0xBB, 0xBF])
                let text = String(data: data, encoding: .utf8) ?? ""
                let hasHeader = text.contains("序号") && text.contains("关联素材") && text.contains("画面描述")
                    && text.contains("景别") && text.contains("运镜") && text.contains("时长(秒)") && text.contains("旁白")
                let lines = text.components(separatedBy: "\r\n").filter { !$0.isEmpty }.count
                print("CSV 导出：\(csv.lastPathComponent) · BOM=\(bom) · 表头=\(hasHeader) · 行数=\(lines)")
                if !bom || !hasHeader || lines < edited.count + 1 { print("✗ CSV 导出内容异常"); ok = false }
            } else { print("✗ CSV 导出失败"); ok = false }

            // 导出 Markdown
            if let md = svc.export(edited, format: .markdown),
               let text = try? String(contentsOf: md, encoding: .utf8) {
                let hasTable = text.contains("| 序号 |") && text.contains("| 景别 |") && text.contains("| 运镜 |")
                let hasShot = text.contains("自检编辑后的画面描述") && text.contains("自检旁白")
                print("Markdown 导出：\(md.lastPathComponent) · 表头=\(hasTable) · 含编辑内容=\(hasShot)")
                if !hasTable || !hasShot { print("✗ Markdown 导出内容异常"); ok = false }
            } else { print("✗ Markdown 导出失败"); ok = false }
        }
        return ok
    }

    /// 自动选片自检：六维评分 → 权重重归一化 → 按目标时长挑片 → 叙事排序与角色 → 持久化重载
    @MainActor
    private static func selectionCheck(items: [AssetItem]) -> Bool {
        var ok = true
        print("--- 自动选片自检 ---")
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("RenameProSelection-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let svc = ClipSelectionService(directory: tmp)

        func dimText(_ s: ClipScore, _ d: ScoreDimension) -> String {
            guard let v = s.dimensionValue(d) else { return "—" }
            return String(format: "%.0f", v * 100)
        }
        func effectiveSum(_ s: ClipScore) -> Double {
            s.effectiveWeights.values.reduce(0, +)
        }

        let weights = ScoringWeights.default
        let candidateCount = items.filter {
            $0.analysis != nil && ($0.kind == .image || $0.kind == .video)
        }.count

        // 1) 不填需求（无主题）+ 静态图片（无稳定性）：缺失维度按有效权重重新归一化
        let scores = ClipSelectionService.score(assets: items, theme: "", weights: weights)
        print("默认权重 主题30 质量20 构图15 稳定10 叙事15 独特10")
        if scores.count != candidateCount { print("✗ 评分数量异常：\(scores.count) != \(candidateCount)"); ok = false }
        for s in scores {
            print(String(format: "  %@ 总分 %.1f | 主%@ 质%@ 构%@ 稳%@ 叙%@ 独%@ | 有效维度 %@ | %@",
                         s.assetName, s.score,
                         dimText(s, .topic), dimText(s, .quality), dimText(s, .composition),
                         dimText(s, .stability), dimText(s, .narrative), dimText(s, .uniqueness),
                         s.appliedDimensions.joined(separator: ","), s.reason))
            if abs(effectiveSum(s) - 1.0) > 0.01 { print("✗ 有效权重未归一化：\(effectiveSum(s))"); ok = false }
            if s.isApplied(.topic) { print("✗ 未填需求却计入主题维度"); ok = false }
            if s.assetKind == "image" && s.isApplied(.stability) { print("✗ 图片不应计入稳定性维度"); ok = false }
            if s.assetKind == "video" && !s.isApplied(.stability) { print("✗ 视频缺少稳定性维度"); ok = false }
            let appliedWeightSum = ScoreDimension.allCases.reduce(0.0) { $0 + (s.isApplied($1) ? weights[$1] : 0) }
            let expectedQuality = appliedWeightSum > 0 ? weights.quality / appliedWeightSum : 0.25
            if let q = s.weightValue(.quality), abs(q - expectedQuality) > 0.001 {
                print("✗ 权重重归一化错误：质量权重 \(q) != \(String(format: "%.4f", expectedQuality))")
                ok = false
            }
            if s.score < 0 || s.score > 100 { print("✗ 总分越界：\(s.score)"); ok = false }
        }

        // 2) 填一句话需求：主题维度参与，且命中素材的主题得分应 > 45
        let baseTheme = items.filter { $0.kind == .image || $0.kind == .video }
            .compactMap { $0.analysis?.subject }
            .first(where: { !$0.isEmpty }) ?? "城市"
        let theme = baseTheme + " 夜景"
        let themed = ClipSelectionService.score(assets: items, theme: theme, weights: weights)
        if let first = themed.first {
            if !first.isApplied(.topic) { print("✗ 填了需求但主题维度未参与"); ok = false }
            let hit = themed.contains { ($0.dimensionValue(.topic) ?? 0) > 0.45 }
            if !hit { print("✗ 需求词「\(theme)」未命中任何素材的主题文本"); ok = false }
            let appliedWeightSum = ScoreDimension.allCases.reduce(0.0) { $0 + (first.isApplied($1) ? weights[$1] : 0) }
            let expectedTopic = appliedWeightSum > 0 ? weights.topic / appliedWeightSum : 0
            if let t = first.weightValue(.topic), abs(t - expectedTopic) > 0.001 {
                print("✗ 主题权重未按有效权重重归一化"); ok = false
            }
            print("需求「\(theme)」：主题维度已启用并参与归一化")
        }

        // 3) 权重全为 0：退化为等权，不产生 NaN
        let zeroWeights = ScoringWeights(topic: 0, quality: 0, composition: 0, stability: 0, narrative: 0, uniqueness: 0)
        let zeroScores = ClipSelectionService.score(assets: items, theme: "", weights: zeroWeights)
        if let z = zeroScores.first {
            if abs(effectiveSum(z) - 1.0) > 0.01 || z.score.isNaN || z.score <= 0 {
                print("✗ 全零权重未正确退化为等权"); ok = false
            } else {
                print(String(format: "全零权重 → 等权归一化：有效权重合计 %.2f，总分 %.1f", effectiveSum(z), z.score))
            }
        }

        // 4) 独特性：同主题素材重复出现时降权
        if let first = items.first {
            let dup = AssetItem(id: UUID(), url: first.url, kind: first.kind, fileSize: first.fileSize,
                                analysis: first.analysis, suggestedName: nil, status: .analyzed, errorMessage: nil)
            let dupScores = ClipSelectionService.score(assets: [first, dup], theme: "", weights: weights)
            let same = dupScores.filter { $0.assetPath == first.url.path }
            if same.count == 2 {
                let values = same.compactMap { $0.dimensionValue(.uniqueness) }
                if values.contains(where: { $0 >= 0.999 }) {
                    print("✗ 同主题重复素材未降权"); ok = false
                } else {
                    print(String(format: "同主题降权：独特性 %.2f（2 个同主题素材）", values.first ?? 0))
                }
            }
        }

        // 5) 视频合成样本：稳定性维度参与；文件缺失的素材在挑片时被过滤
        let missingURL = tmp.appendingPathComponent("missing-clip.mp4")
        let videoAnalysis = AnalysisResult(
            date: Date().addingTimeInterval(-3600),
            subject: "夜景", scene: "城市", labels: ["城市", "夜景", "灯光", "建筑"], confidence: 0.9,
            creator: nil, location: nil, mediaType: "视频", width: 3840, height: 2160, duration: 60,
            modelIdentifier: "vlm", analyzedAt: Date(),
            summary: "城市夜景航拍，灯火通明的街道与建筑群，镜头缓缓推近",
            category: "视频", shotSize: "全景", cameraMovement: "固定"
        )
        let fakeVideo = AssetItem(id: UUID(), url: missingURL, kind: .video, fileSize: 0,
                                  analysis: videoAnalysis, suggestedName: nil, status: .analyzed, errorMessage: nil)
        let mixedScores = ClipSelectionService.score(assets: items + [fakeVideo], theme: theme, weights: weights)
        if let v = mixedScores.first(where: { $0.assetPath == missingURL.path }) {
            if !v.isApplied(.stability) { print("✗ 视频未计入稳定性维度"); ok = false }
            if let sv = v.dimensionValue(.stability), abs(sv - 1.0) > 0.001 {
                print("✗ 固定运镜稳定性得分应为 1.0，实际 \(sv)"); ok = false
            }
            if abs(effectiveSum(v) - 1.0) > 0.01 { print("✗ 视频有效权重未归一化"); ok = false }
            print(String(format: "视频样本：稳定 %@ 构图 %@ 叙事 %@ | 总分 %.1f",
                         dimText(v, .stability), dimText(v, .composition), dimText(v, .narrative), v.score))
        } else {
            print("✗ 视频素材未参与评分"); ok = false
        }
        let mixedPicked = ClipSelectionService.pick(scores: mixedScores, targetDuration: 30).filter { $0.picked }
        if mixedPicked.contains(where: { $0.assetPath == missingURL.path }) {
            print("✗ 文件缺失的素材不应入选"); ok = false
        } else {
            print("缺失素材过滤：已跳过不存在的视频文件")
        }

        // 6) 自动挑片：目标 30 秒 → 按总分选入 → 按拍摄时间还原叙事顺序 → 分配 开场/主体/收尾
        let target = 30.0
        let pickedScores = ClipSelectionService.pick(scores: scores, targetDuration: target)
        let picked = pickedScores.filter { $0.picked }.sorted { $0.pickOrder < $1.pickOrder }
        if picked.isEmpty { print("✗ 挑片结果为空"); ok = false }
        for (i, s) in picked.enumerated() {
            print(String(format: "  #%d %@ [%@] %.1f 分 · %.1f→%.1f 秒",
                         s.pickOrder, s.assetName, s.role, s.score, s.sourceIn, s.sourceOut))
            if s.pickOrder != i + 1 { print("✗ 入选顺序编号不连续"); ok = false }
            if !["开场", "主体", "收尾"].contains(s.role) { print("✗ 叙事角色无效：\(s.role)"); ok = false }
            if i > 0, let prev = picked[i - 1].shotDate, let cur = s.shotDate, prev > cur {
                print("✗ 入选镜头未按拍摄时间升序"); ok = false
            }
        }

        // 7) 持久化重载
        var state = ClipSelectionState()
        state.weights = weights
        state.targetDuration = target
        state.theme = ""
        state.scores = pickedScores
        state.scoredAt = Date()
        svc.save(state)
        let loaded = svc.load()
        if loaded.scores.count != pickedScores.count { print("✗ 选片状态持久化数量不一致"); ok = false }
        if abs(loaded.targetDuration - target) > 0.001 || loaded.weights != weights {
            print("✗ 选片配置持久化不一致"); ok = false
        }
        if loaded.picked.map({ $0.assetPath }) != picked.map({ $0.assetPath }) {
            print("✗ 选片持久化后入选顺序不一致"); ok = false
        }
        print(String(format: "持久化：%d 个评分 · 入选 %d 镜 · 共 %.1f 秒 · 目标 %.1f 秒 · 缺口 %.1f 秒",
                     loaded.scores.count, loaded.picked.count, loaded.totalPickedDuration,
                     loaded.targetDuration, loaded.shortfall))
        return ok
    }

    static func archName() -> String {
        #if arch(x86_64)
        return "x86_64"
        #elseif arch(arm64)
        return "arm64"
        #else
        return "unknown"
        #endif
    }
}
