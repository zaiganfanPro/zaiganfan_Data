import Foundation
import AppKit
import Darwin

/// 构建后无界面全流程测试（`--pipeline-test <素材目录> [选项]`）：
/// 在隔离的输出目录中按产品既有流程执行：
///   导入 → AI 分析与受控分类 → 六维评分与自动选片 → 分镜表生成/持久化/编辑/导出 → 重命名计划预览（不执行）。
/// 不修改源素材、不写入用户的 Application Support 数据。
///
/// 选项：
///   --engine builtin|vlm  分析引擎（默认 builtin）
///   --theme "文字"        一句话需求（默认空）
///   --target 30           目标时长（秒，默认 30）
///   --sample N            从导入素材中等间隔抽取 N 个（默认全部）
///   --limit N             只处理前 N 个（默认全部）
///   --out <目录>          输出目录（默认临时目录）
@MainActor
enum PipelineTest {

    private struct Options {
        var folder: String = ""
        var engine: String = "builtin"
        var theme: String = ""
        var target: Double = 30
        var sample: Int = 0
        var limit: Int = 0
        var out: String = ""
    }

    private static func parseOptions() -> Options? {
        let args = Array(CommandLine.arguments.drop(while: { $0 != "--pipeline-test" }).dropFirst())
        var opt = Options()
        var folderSet = false
        var i = 0
        while i < args.count {
            let a = args[i]
            switch a {
            case "--engine":
                if i + 1 < args.count { opt.engine = args[i + 1]; i += 1 }
            case "--theme":
                if i + 1 < args.count { opt.theme = args[i + 1]; i += 1 }
            case "--target":
                if i + 1 < args.count, let v = Double(args[i + 1]) { opt.target = max(1, v); i += 1 }
            case "--sample":
                if i + 1 < args.count, let v = Int(args[i + 1]) { opt.sample = max(0, v); i += 1 }
            case "--limit":
                if i + 1 < args.count, let v = Int(args[i + 1]) { opt.limit = max(0, v); i += 1 }
            case "--out":
                if i + 1 < args.count { opt.out = args[i + 1]; i += 1 }
            default:
                if !a.hasPrefix("--") && !folderSet { opt.folder = a; folderSet = true }
            }
            i += 1
        }
        return folderSet ? opt : nil
    }

    static func run() async -> Int32 {
        guard let opt = parseOptions() else {
            print("用法：--pipeline-test <素材目录> [--engine builtin|vlm] [--theme 需求] [--target 30] [--sample N] [--limit N] [--out 目录]")
            return 2
        }

        let fm = FileManager.default
        let folderURL = URL(fileURLWithPath: opt.folder)
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: folderURL.path, isDirectory: &isDir), isDir.boolValue else {
            print("✗ 素材目录不存在：\(opt.folder)")
            return 2
        }

        let outURL: URL
        if opt.out.isEmpty {
            outURL = fm.temporaryDirectory.appendingPathComponent("RenamePro-PipelineTest-\(UUID().uuidString)", isDirectory: true)
        } else {
            outURL = URL(fileURLWithPath: opt.out, isDirectory: true)
        }
        try? fm.createDirectory(at: outURL, withIntermediateDirectories: true)

        var logLines: [String] = []
        func out(_ s: String) {
            print(s)
            logLines.append(s)
            fflush(stdout)
        }

        func r1(_ v: Double) -> Double { (v * 10).rounded() / 10 }
        func r2(_ v: Double) -> Double { (v * 100).rounded() / 100 }
        func stamp(_ d: Date) -> String {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyy-MM-dd HH:mm:ss"
            return f.string(from: d)
        }
        func iso(_ d: Date?) -> String {
            guard let d = d else { return "" }
            let f = ISO8601DateFormatter()
            return f.string(from: d)
        }
        func percentile(_ arr: [Double], _ p: Double) -> Double {
            guard !arr.isEmpty else { return 0 }
            let s = arr.sorted()
            let idx = min(s.count - 1, max(0, Int(Double(s.count - 1) * p)))
            return s[idx]
        }
        let folderPrefix = folderURL.path.hasSuffix("/") ? folderURL.path : folderURL.path + "/"
        func relPath(_ url: URL) -> String {
            url.path.hasPrefix(folderPrefix) ? String(url.path.dropFirst(folderPrefix.count)) : url.path
        }

        var checkNames: [String] = []
        var checkPass: [Bool] = []
        var checkDetails: [String] = []
        func addCheck(_ name: String, pass: Bool, detail: String) {
            checkNames.append(name); checkPass.append(pass); checkDetails.append(detail)
            out("  \(pass ? "✓" : "✗") \(name)：\(detail)")
        }

        let tStart = Date()
        out("=== RenamePro 全流程测试 ===")
        out("开始时间：\(stamp(tStart))")
        out("素材目录：\(folderURL.path)")
        out("配置：引擎=\(opt.engine) · 目标时长=\(String(format: "%.1f", opt.target)) 秒 · 一句话需求=\(opt.theme.isEmpty ? "（未填写）" : opt.theme)")

        // MARK: ① 导入
        var diskFileCount = 0
        if let en = fm.enumerator(at: folderURL, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) {
            for case let u as URL in en {
                if (try? u.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true { diskFileCount += 1 }
            }
        }
        let tImport = Date()
        let imported = FileImportService.collect(urls: [folderURL])
        let importSec = Date().timeIntervalSince(tImport)
        var kindCounts: [String: Int] = [:]
        var totalBytes: Int64 = 0
        for it in imported {
            kindCounts[it.kind.rawValue, default: 0] += 1
            totalBytes += it.fileSize
        }
        out(String(format: "① 导入：目录内文件 %d 个，识别为支持媒体 %d 个（视频 %d / 图片 %d / 音频 %d / 其它 %d），共 %.2f GB，耗时 %.2fs",
                   diskFileCount, imported.count,
                   kindCounts["video"] ?? 0, kindCounts["image"] ?? 0, kindCounts["audio"] ?? 0, kindCounts["other"] ?? 0,
                   Double(totalBytes) / 1_073_741_824.0, importSec))

        // 选择测试集（抽样 / 截取）
        var selected = imported
        var sampled = false
        if opt.sample > 0 && opt.sample < imported.count {
            let n = opt.sample
            var idxs: [Int] = []
            for i in 0..<n {
                let idx = n == 1 ? 0 : Int((Double(i) * Double(imported.count - 1) / Double(n - 1)).rounded())
                if idxs.last != idx { idxs.append(idx) }
            }
            selected = idxs.map { imported[$0] }
            sampled = true
            out("   抽样：等间隔抽取 \(selected.count) / \(imported.count) 个素材（索引 \(idxs.prefix(12).map(String.init).joined(separator: ","))\(idxs.count > 12 ? "…" : "")）")
        } else if opt.limit > 0 && opt.limit < imported.count {
            selected = Array(imported.prefix(opt.limit))
            out("   截取：仅处理前 \(selected.count) / \(imported.count) 个素材")
        }
        addCheck("素材导入",
                 pass: imported.count > 0 && selected.count > 0,
                 detail: "目录内文件 \(diskFileCount) 个 → 支持媒体 \(imported.count) 个（视频 \(kindCounts["video"] ?? 0) / 图片 \(kindCounts["image"] ?? 0) / 音频 \(kindCounts["audio"] ?? 0)），本次处理 \(selected.count) 个；不支持或跳过 \(max(0, diskFileCount - imported.count)) 个")

        // MARK: ② 模型准备
        let mm = ModelManager.shared
        await mm.ensureBundledModelReady()
        mm.activate(modelID: mm.bundledModelID)
        let vlm = VLMCaptionService.shared
        let wantsVLM = opt.engine.lowercased() == "vlm"
        var primary: any AssetAnalyzer = mm.makeActiveAnalyzer()
        var fallback: (any AssetAnalyzer)? = nil
        var engineUsed = mm.activeModelDisplayName
        var fallbackAllowed = false
        var expectedModels: Set<String> = [mm.bundledModelID]
        if wantsVLM {
            if vlm.isAvailable {
                primary = VLMAnalyzer()
                fallback = mm.makeActiveAnalyzer()
                fallbackAllowed = true
                engineUsed = "Qwen 深度分析（\(vlm.activeModelDisplayName)）"
                expectedModels = ["vlm", mm.bundledModelID]
            } else {
                out("   ⚠ Qwen 深度分析不可用（\(vlm.lastError ?? "未检测到模型或运行时")），按产品逻辑回退内置模型")
                engineUsed = "\(mm.activeModelDisplayName)（Qwen 不可用回退）"
            }
        }
        out("② 分析引擎：\(engineUsed)")

        // MARK: ③ AI 分析与受控分类
        out("③ 开始分析 \(selected.count) 个素材…")
        var analyzedItems: [AssetItem] = []
        var records: [[String: Any]] = []
        var failedItems: [(String, String)] = []
        var fallbackCount = 0
        var latencies: [Double] = []
        let tAnalyze = Date()
        let progressEvery = wantsVLM ? 5 : 25

        for (i, original) in selected.enumerated() {
            var item = original
            let t0 = Date()
            var primaryError = ""
            var usedFallback = false
            do {
                let r = try await primary.analyze(url: item.url, kind: item.kind, prompt: nil)
                item.analysis = r
                item.status = .analyzed
            } catch {
                primaryError = error.localizedDescription
                var recovered = false
                if let fb = fallback {
                    do {
                        let r = try await fb.analyze(url: item.url, kind: item.kind, prompt: nil)
                        item.analysis = r
                        item.status = .analyzed
                        usedFallback = true
                        recovered = true
                    } catch { /* 下面按失败记录 */ }
                }
                if !recovered {
                    item.status = .failed
                    item.errorMessage = primaryError
                    failedItems.append((item.originalName, primaryError))
                }
            }

            if let a = item.analysis, item.status == .analyzed {
                let ms = Date().timeIntervalSince(t0) * 1000
                latencies.append(ms)
                if usedFallback { fallbackCount += 1 }
                item.suggestedName = TemplateEngine.render(item: item, template: .builtIn, sequence: analyzedItems.count + 1)
                analyzedItems.append(item)
                records.append([
                    "name": item.originalName,
                    "relativePath": relPath(item.url),
                    "size": item.fileSize,
                    "kind": item.kind.rawValue,
                    "analysisMs": r1(ms),
                    "model": a.modelIdentifier,
                    "fallback": usedFallback,
                    "subject": a.subject ?? "",
                    "scene": a.scene ?? "",
                    "labels": a.labels,
                    "category": a.category ?? "",
                    "shotSize": a.shotSize ?? "",
                    "cameraMovement": a.cameraMovement ?? "",
                    "summary": a.summary ?? "",
                    "confidence": r2(a.confidence),
                    "date": iso(a.date),
                    "duration": r2(a.duration ?? 0),
                    "width": a.width ?? 0,
                    "height": a.height ?? 0,
                    "suggestedName": item.suggestedName ?? ""
                ])
            }

            if (i + 1) % progressEvery == 0 || i + 1 == selected.count {
                let el = Date().timeIntervalSince(tAnalyze)
                let rate = Double(i + 1) / max(el, 0.001)
                let eta = Double(selected.count - i - 1) / max(rate, 0.001)
                out(String(format: "   进度 %d/%d · 已用 %.0fs · 均 %.2fs/条 · 预计剩余 %.0fs · 已失败 %d",
                           i + 1, selected.count, el, el / Double(i + 1), eta, failedItems.count))
            }
        }
        let analyzeSec = Date().timeIntervalSince(tAnalyze)
        let analyzedCount = analyzedItems.count
        let failedCount = failedItems.count

        // 分析统计
        var categoryDist: [String: Int] = [:]
        var subjectDist: [String: Int] = [:]
        var shotDist: [String: Int] = [:]
        var moveDist: [String: Int] = [:]
        var modelDist: [String: Int] = [:]
        var widthDist: [String: Int] = [:]
        var validFieldCount = 0
        var hanSummaryCount = 0
        var dateNonNil = 0
        var distinctDates = Set<Int>()
        var assetDurations: [Double] = []
        var confidenceSum = 0.0
        var labelTotal = 0
        var suggestionCount = 0
        for item in analyzedItems {
            guard let a = item.analysis else { continue }
            let cat = (a.category ?? "").isEmpty ? "（空）" : (a.category ?? "")
            categoryDist[cat, default: 0] += 1
            let subj = (a.subject ?? "").isEmpty ? "（空）" : (a.subject ?? "")
            subjectDist[subj, default: 0] += 1
            shotDist[a.shotSize ?? "（空）", default: 0] += 1
            moveDist[a.cameraMovement ?? "（空）", default: 0] += 1
            modelDist[a.modelIdentifier, default: 0] += 1
            let res = "\(a.width ?? 0)×\(a.height ?? 0)"
            widthDist[res, default: 0] += 1
            let summary = a.summary ?? ""
            if !summary.isEmpty { hanSummaryCount += 1 }
            if !summary.isEmpty && ChineseLabelService.containsHan(summary)
                && !cat.isEmpty && ShotMetadataService.shotSizes.contains(a.shotSize ?? "")
                && ShotMetadataService.cameraMovements.contains(a.cameraMovement ?? "")
                && a.confidence > 0 {
                validFieldCount += 1
            }
            if let d = a.date { dateNonNil += 1; distinctDates.insert(Int(d.timeIntervalSince1970)) }
            if let dur = a.duration, dur > 0 { assetDurations.append(dur) }
            confidenceSum += a.confidence
            labelTotal += a.labels.count
            if let s = item.suggestedName, !s.isEmpty { suggestionCount += 1 }
        }
        let sortedSubjects = subjectDist.sorted { $0.value > $1.value }
        let topSubjects = sortedSubjects.prefix(8).map { "\($0.key)×\($0.value)" }.joined(separator: "、")
        let avgLatency = latencies.isEmpty ? 0 : latencies.reduce(0, +) / Double(latencies.count)
        out("   分析完成：成功 \(analyzedCount) 个，失败 \(failedCount) 个，回退 \(fallbackCount) 个，耗时 \(String(format: "%.1f", analyzeSec))s（均 \(String(format: "%.2f", avgLatency / 1000))s/条，P95 \(String(format: "%.2f", percentile(latencies, 0.95) / 1000))s）")
        out("   分类分布：\(categoryDist.sorted { $0.value > $1.value }.map { "\($0.key)×\($0.value)" }.joined(separator: " · "))")
        out("   主题 Top：\(topSubjects)")
        out("   景别分布：\(shotDist.sorted { $0.value > $1.value }.map { "\($0.key)×\($0.value)" }.joined(separator: " · "))")
        out("   运镜分布：\(moveDist.sorted { $0.value > $1.value }.map { "\($0.key)×\($0.value)" }.joined(separator: " · "))")

        addCheck("AI 分析覆盖",
                 pass: failedCount == 0 && analyzedCount == selected.count && selected.count > 0,
                 detail: "\(selected.count) 条中成功 \(analyzedCount)、失败 \(failedCount)、Qwen 失败回退 \(fallbackCount)；耗时 \(String(format: "%.1f", analyzeSec))s，均 \(String(format: "%.2f", avgLatency / 1000))s/条")
        addCheck("识别字段完整性",
                 pass: analyzedCount > 0 && validFieldCount == analyzedCount,
                 detail: "\(validFieldCount)/\(analyzedCount) 条同时具备中文描述、分类、合法景别/运镜、置信度>0；建议文件名生成 \(suggestionCount)/\(analyzedCount)")
        addCheck("受控分类字段",
                 pass: analyzedCount > 0 && categoryDist["（空）"] == nil,
                 detail: "分类取值 \(categoryDist.count) 种：\(categoryDist.sorted { $0.value > $1.value }.map { "\($0.key)×\($0.value)" }.joined(separator: " · "))；主题取值 \(subjectDist.count) 种（Top：\(topSubjects)）")

        // MARK: ④ 六维评分与自动选片
        let weights = ScoringWeights.default
        let scores = ClipSelectionService.score(assets: analyzedItems, theme: opt.theme, weights: weights)
        let pickedScores = ClipSelectionService.pick(scores: scores, targetDuration: opt.target)
        var selState = ClipSelectionState()
        selState.weights = weights
        selState.targetDuration = opt.target
        selState.theme = opt.theme
        selState.scores = pickedScores
        selState.scoredAt = Date()
        let selSvc = ClipSelectionService(directory: outURL)
        selSvc.save(selState)
        let loadedState = selSvc.load()
        let picked = loadedState.picked

        let candidatesCount = analyzedItems.filter { $0.analysis != nil && ($0.kind == .image || $0.kind == .video) }.count
        let weightsOk = !scores.isEmpty && scores.allSatisfy { abs($0.effectiveWeights.values.reduce(0, +) - 1.0) <= 0.011 }
        let scoresRangeOk = scores.allSatisfy { $0.score >= 0 && $0.score <= 100.001 }
        let scoreValues = scores.map { $0.score }
        let avgScore = scoreValues.isEmpty ? 0 : scoreValues.reduce(0, +) / Double(scoreValues.count)
        let pickedTotal = loadedState.totalPickedDuration
        let shortfall = loadedState.shortfall
        let allCandidatesDuration = r1(scores.reduce(0.0) { $0 + $1.plannedDuration })
        let rolesOk = picked.allSatisfy { ["开场", "主体", "收尾"].contains($0.role) }
        let pickOrderOk = picked.enumerated().allSatisfy { $0.offset + 1 == $0.element.pickOrder }
        let pickedExistsOk = picked.allSatisfy { $0.assetExists }
        var datesOrdered = true
        var sawNilDate = false
        var prevDate: Date? = nil
        for p in picked {
            if let d = p.shotDate {
                if sawNilDate { datesOrdered = false }
                if let prev = prevDate, d < prev { datesOrdered = false }
                prevDate = d
            } else {
                sawNilDate = true
            }
        }
        var roleCounts: [String: Int] = [:]
        for p in picked { roleCounts[p.role, default: 0] += 1 }
        let durationRuleOk = shortfall <= 0.05 || abs(pickedTotal - allCandidatesDuration) <= 0.15
        let persistOk = loadedState.scores.count == scores.count
            && loadedState.picked.map { $0.assetPath } == picked.map { $0.assetPath }
            && loadedState.weights == weights
            && abs(loadedState.targetDuration - opt.target) < 0.001
            && loadedState.theme == opt.theme

        out("④ 自动选片：候选 \(scores.count) 条（图片/视频），总分均 \(String(format: "%.1f", avgScore))，范围 \(String(format: "%.1f", scoreValues.min() ?? 0))~\(String(format: "%.1f", scoreValues.max() ?? 0))")
        out(String(format: "   入选 %d 镜 / 共 %.1f 秒 / 目标 %.1f 秒 / 缺口 %.1f 秒 · 角色：开场%d 主体%d 收尾%d",
                   picked.count, pickedTotal, opt.target, shortfall,
                   roleCounts["开场"] ?? 0, roleCounts["主体"] ?? 0, roleCounts["收尾"] ?? 0))
        for p in picked.prefix(12) {
            out(String(format: "   #%d [%@] %@ · %.1f 分 · %.1f 秒 · %@ %@/%@",
                       p.pickOrder, p.role, p.assetName, p.score, p.plannedDuration,
                       p.assetExists ? "文件存在" : "文件缺失", p.shotSize, p.cameraMovement))
        }

        addCheck("六维评分",
                 pass: scores.count == candidatesCount && weightsOk && scoresRangeOk,
                 detail: "\(scores.count)/\(candidatesCount) 条参与评分；有效权重合计均为 1.0=\(weightsOk)；总分范围 \(String(format: "%.1f", scoreValues.min() ?? 0))~\(String(format: "%.1f", scoreValues.max() ?? 0))，均值 \(String(format: "%.1f", avgScore))")
        addCheck("自动选片",
                 pass: !picked.isEmpty && pickOrderOk && rolesOk && pickedExistsOk && datesOrdered && durationRuleOk,
                 detail: "入选 \(picked.count) 镜，共 \(String(format: "%.1f", pickedTotal)) 秒（目标 \(String(format: "%.1f", opt.target)) 秒，缺口 \(String(format: "%.1f", shortfall)) 秒）；角色 开场\(roleCounts["开场"] ?? 0)/主体\(roleCounts["主体"] ?? 0)/收尾\(roleCounts["收尾"] ?? 0)；叙事顺序=\(datesOrdered)；编号连续=\(pickOrderOk)；文件存在=\(pickedExistsOk)")
        addCheck("选片持久化",
                 pass: persistOk,
                 detail: "selection.json 重载后评分 \(loadedState.scores.count) 条、入选 \(picked.count) 镜、权重/目标时长/需求一致=\(persistOk)")

        // 附加：填写需求后的主题维度验证（仅内存，不覆盖已保存状态）
        let demoTheme = "人物 对话"
        let demoWeights = ScoringWeights.default
        let demoScored = ClipSelectionService.score(assets: analyzedItems, theme: demoTheme, weights: demoWeights)
        let demoPicked = ClipSelectionService.pick(scores: demoScored, targetDuration: opt.target).filter { $0.picked }
        let demoHasTopic = demoScored.contains { $0.isApplied(.topic) }
        let demoMaxTopic = demoScored.compactMap { $0.dimensionValue(.topic) }.max() ?? 0
        out("   附加验证（仅内存）：需求「\(demoTheme)」主题维度启用=\(demoHasTopic)，最高主题分 \(String(format: "%.2f", demoMaxTopic))，重算后入选 \(demoPicked.count) 镜 / \(String(format: "%.1f", (demoPicked.reduce(0.0) { $0 + $1.plannedDuration } * 10).rounded() / 10)) 秒")

        // MARK: ⑤ 分镜表
        let sbSvc = StoryboardService(directory: outURL)
        let outcome = sbSvc.generate(from: analyzedItems)
        let sbShots = outcome.shots
        let sbTotalDuration = StoryboardService.totalDuration(sbShots)
        var sbSourceDist: [String: Int] = [:]
        var sbCategoryDist: [String: Int] = [:]
        var sbValidCount = 0
        var sbTemplateLikeDesc = 0
        for s in sbShots {
            sbSourceDist[s.source, default: 0] += 1
            let c = s.category.isEmpty ? "（空）" : s.category
            sbCategoryDist[c, default: 0] += 1
            if ShotMetadataService.shotSizes.contains(s.shotSize),
               ShotMetadataService.cameraMovements.contains(s.cameraMovement),
               s.duration > 0, !s.description.isEmpty, !s.assetName.isEmpty, !s.assetPath.isEmpty {
                sbValidCount += 1
            }
            if s.description.hasPrefix("画面主体为") { sbTemplateLikeDesc += 1 }
        }
        // 叙事顺序：拍摄时间升序（无时间排后）
        var sbDateOrderOk = true
        var sbSawNil = false
        var sbPrev: Date? = nil
        let dateByPath = Dictionary(uniqueKeysWithValues: analyzedItems.map { ($0.url.path, $0.analysis?.date) })
        for s in sbShots {
            if let d = dateByPath[s.assetPath] ?? nil {
                if sbSawNil { sbDateOrderOk = false }
                if let prev = sbPrev, d < prev { sbDateOrderOk = false }
                sbPrev = d
            } else {
                sbSawNil = true
            }
        }
        // 持久化重载
        sbSvc.save(sbShots)
        let sbReloaded = sbSvc.load()
        let sbPersistOk = sbReloaded == sbShots && sbReloaded.count == sbShots.count
        // 编辑一条并验证
        var editOk = false
        if var first = sbShots.first {
            first.narration = "全流程测试：编辑后的旁白"
            first.shotSize = "特写"
            first.cameraMovement = "推"
            var edited = sbShots
            edited[0] = first
            sbSvc.save(edited)
            let reloadedEdit = sbSvc.load()
            editOk = reloadedEdit.first?.narration == "全流程测试：编辑后的旁白"
                && reloadedEdit.first?.shotSize == "特写"
                && reloadedEdit.first?.cameraMovement == "推"
            sbSvc.save(sbShots) // 恢复，避免测试编辑进入导出
        }
        // 导出 CSV / Markdown
        var csvOk = false
        var csvDetail = "未导出"
        var csvStablePath = ""
        if let csvURL = sbSvc.export(sbShots, format: .csv), let data = try? Data(contentsOf: csvURL) {
            let bom = data.prefix(3) == Data([0xEF, 0xBB, 0xBF])
            let text = String(data: data, encoding: .utf8) ?? ""
            let lines = text.components(separatedBy: "\r\n").filter { !$0.isEmpty }.count
            let headerOk = text.contains("序号") && text.contains("关联素材") && text.contains("画面描述")
                && text.contains("景别") && text.contains("运镜") && text.contains("时长(秒)")
                && text.contains("旁白") && text.contains("分类")
            csvOk = bom && headerOk && lines == sbShots.count + 1
            let dst = outURL.appendingPathComponent("storyboard.csv")
            try? fm.removeItem(at: dst)
            if (try? fm.copyItem(at: csvURL, to: dst)) != nil { csvStablePath = dst.path }
            csvDetail = "BOM=\(bom)，表头=\(headerOk)，行数 \(lines)（应为 \(sbShots.count + 1)），源文件 \(csvURL.lastPathComponent)"
        } else {
            csvDetail = "导出失败（分镜表为空或写入失败）"
        }
        var mdOk = false
        var mdDetail = "未导出"
        var mdStablePath = ""
        if let mdURL = sbSvc.export(sbShots, format: .markdown), let text = try? String(contentsOf: mdURL, encoding: .utf8) {
            let headerOk = text.contains("| 序号 | 关联素材 | 画面描述 | 景别 | 运镜 | 时长 | 旁白 | 分类 |")
            let tableLines = text.components(separatedBy: "\n").filter { $0.hasPrefix("|") && !$0.contains("---") }.count
            let rowsOk = tableLines == sbShots.count + 1
            let firstShotPresent = sbShots.first.map { text.contains($0.assetName) } ?? false
            mdOk = headerOk && rowsOk && firstShotPresent
            let dst = outURL.appendingPathComponent("storyboard.md")
            try? fm.removeItem(at: dst)
            if (try? fm.copyItem(at: mdURL, to: dst)) != nil { mdStablePath = dst.path }
            mdDetail = "表头=\(headerOk)，表格行数 \(tableLines)（应为 \(sbShots.count + 1)），首镜素材名存在=\(firstShotPresent)"
        } else {
            mdDetail = "导出失败（分镜表为空或写入失败）"
        }

        out("⑤ 分镜表：\(sbShots.count) 镜（跳过 \(outcome.skipped)），总时长 \(String(format: "%.1f", sbTotalDuration)) 秒，来源 \(sbSourceDist)，其中模板化描述 \(sbTemplateLikeDesc) 条")
        out("   导出 CSV：\(csvStablePath.isEmpty ? "—" : csvStablePath)")
        out("   导出 Markdown：\(mdStablePath.isEmpty ? "—" : mdStablePath)")

        addCheck("分镜表生成",
                 pass: sbShots.count == analyzedCount && outcome.skipped == selected.count - analyzedCount && sbValidCount == sbShots.count && sbShots.count > 0,
                 detail: "\(sbShots.count) 个镜头（已识别 \(analyzedCount)，跳过未识别 \(outcome.skipped)）；字段合法 \(sbValidCount)/\(sbShots.count)；总时长 \(String(format: "%.1f", sbTotalDuration)) 秒；来源 \(sbSourceDist.sorted { $0.value > $1.value }.map { "\($0.key)×\($0.value)" }.joined(separator: " · "))；分类 \(sbCategoryDist.sorted { $0.value > $1.value }.map { "\($0.key)×\($0.value)" }.joined(separator: " · "))")
        addCheck("分镜叙事顺序",
                 pass: sbDateOrderOk,
                 detail: "按拍摄时间升序（无时间排后）=\(sbDateOrderOk)；有用日期 \(dateNonNil)/\(analyzedCount) 条，不同时间值 \(distinctDates.count) 个")
        addCheck("分镜持久化与编辑",
                 pass: sbPersistOk && editOk,
                 detail: "storyboard.json 重载一致=\(sbPersistOk)；编辑（旁白/景别/运镜）写盘并重载生效=\(editOk)")
        addCheck("分镜导出",
                 pass: csvOk && mdOk,
                 detail: "CSV：\(csvDetail)；Markdown：\(mdDetail)")

        // MARK: ⑥ 重命名计划预览（不执行）
        let plan = RenameService.shared.makePlan(items: analyzedItems, template: .builtIn)
        var planConflict = 0
        var planUnchanged = 0
        for p in plan {
            switch p.conflict {
            case .some(.unchanged): planUnchanged += 1
            case .some(_): planConflict += 1
            case .none: break
            }
        }
        out("⑥ 重命名计划预览（未执行）：\(plan.count) 条，冲突 \(planConflict) 条，同名未变 \(planUnchanged) 条")
        addCheck("重命名计划预览（不执行）",
                 pass: plan.count == analyzedCount && analyzedCount > 0,
                 detail: "生成计划 \(plan.count)/\(analyzedCount) 条；批内/磁盘冲突 \(planConflict) 条，同名未变 \(planUnchanged) 条；未写入或重命名任何源文件")

        // MARK: 模型标注一致性
        let modelOk = analyzedCount > 0 && modelDist.keys.allSatisfy { expectedModels.contains($0) }
        addCheck("模型标注一致性",
                 pass: modelOk,
                 detail: "识别结果模型标注 \(modelDist.sorted { $0.value > $1.value }.map { "\($0.key)×\($0.value)" }.joined(separator: " · "))；期望 \(expectedModels.sorted().joined(separator: " / "))")

        // MARK: 汇总
        let totalSec = Date().timeIntervalSince(tStart)
        let passedCount = checkPass.filter { $0 }.count
        out("")
        out("=== 汇总 ===")
        out(String(format: "总耗时 %.1fs（导入 %.2fs + 分析 %.1fs）", totalSec, importSec, analyzeSec))
        out("检查项通过 \(passedCount)/\(checkPass.count)")
        for (i, name) in checkNames.enumerated() where !checkPass[i] {
            out("  ✗ \(name)：\(checkDetails[i])")
        }
        out("输出目录：\(outURL.path)")

        var pickedRows: [[String: Any]] = []
        for p in picked {
            pickedRows.append([
                "order": p.pickOrder,
                "assetName": p.assetName,
                "role": p.role,
                "score": r1(p.score),
                "duration": p.plannedDuration,
                "category": p.category,
                "shotSize": p.shotSize,
                "cameraMovement": p.cameraMovement,
                "description": p.description,
                "reason": p.reason,
                "shotDate": iso(p.shotDate)
            ])
        }
        var demoTop: [[String: Any]] = []
        for p in demoPicked.prefix(10) {
            demoTop.append([
                "order": p.pickOrder, "assetName": p.assetName, "score": r1(p.score),
                "duration": p.plannedDuration, "role": p.role,
                "topic": p.dimensionValue(.topic) ?? 0
            ])
        }
        var checksJSON: [[String: Any]] = []
        for (i, name) in checkNames.enumerated() {
            checksJSON.append(["name": name, "pass": checkPass[i], "detail": checkDetails[i]])
        }
        let summary: [String: Any] = [
            "generatedAt": iso(tStart),
            "folder": folderURL.path,
            "engineRequested": opt.engine,
            "engineUsed": engineUsed,
            "sampled": sampled,
            "diskFileCount": diskFileCount,
            "importedCount": imported.count,
            "importedByKind": kindCounts,
            "importSeconds": r2(importSec),
            "selectedCount": selected.count,
            "analyzedCount": analyzedCount,
            "failedCount": failedCount,
            "fallbackCount": fallbackCount,
            "analyzeSeconds": r1(analyzeSec),
            "totalSeconds": r1(totalSec),
            "latencyMs": [
                "avg": r1(avgLatency),
                "median": r1(percentile(latencies, 0.5)),
                "p95": r1(percentile(latencies, 0.95)),
                "max": r1(latencies.max() ?? 0)
            ],
            "categoryDist": categoryDist,
            "topSubjects": sortedSubjects.prefix(20).map { ["name": $0.key, "count": $0.value] },
            "shotSizeDist": shotDist,
            "cameraMovementDist": moveDist,
            "resolutionDist": widthDist,
            "modelDist": modelDist,
            "dateNonNil": dateNonNil,
            "distinctDates": distinctDates.count,
            "avgConfidence": analyzedCount > 0 ? r2(confidenceSum / Double(analyzedCount)) : 0,
            "avgLabels": analyzedCount > 0 ? r2(Double(labelTotal) / Double(analyzedCount)) : 0,
            "videoDurationTotal": r1(assetDurations.reduce(0, +)),
            "videoDurationAvg": assetDurations.isEmpty ? 0 : r2(assetDurations.reduce(0, +) / Double(assetDurations.count)),
            "failedItems": failedItems.map { ["name": $0.0, "error": $0.1] },
            "scores": [
                "count": scores.count,
                "avg": r1(avgScore),
                "min": r1(scoreValues.min() ?? 0),
                "max": r1(scoreValues.max() ?? 0)
            ],
            "selection": [
                "targetDuration": opt.target,
                "theme": opt.theme,
                "weights": ["topic": weights.topic, "quality": weights.quality, "composition": weights.composition,
                            "stability": weights.stability, "narrative": weights.narrative, "uniqueness": weights.uniqueness],
                "pickedCount": picked.count,
                "pickedTotalDuration": pickedTotal,
                "shortfall": shortfall,
                "roleCounts": roleCounts,
                "persistOk": persistOk,
                "picked": pickedRows
            ],
            "demoTheme": [
                "theme": demoTheme,
                "topicApplied": demoHasTopic,
                "maxTopicScore": r2(demoMaxTopic),
                "pickedCount": demoPicked.count,
                "picked": demoTop
            ],
            "storyboard": [
                "count": sbShots.count,
                "skipped": outcome.skipped,
                "totalDuration": sbTotalDuration,
                "sourceDist": sbSourceDist,
                "categoryDist": sbCategoryDist,
                "templateLikeDescCount": sbTemplateLikeDesc,
                "persistOk": sbPersistOk,
                "editOk": editOk,
                "csvOk": csvOk,
                "mdOk": mdOk,
                "csvPath": csvStablePath,
                "mdPath": mdStablePath
            ],
            "renamePlan": [
                "count": plan.count,
                "conflicts": planConflict,
                "unchanged": planUnchanged,
                "executed": false
            ],
            "checks": checksJSON,
            "passed": passedCount,
            "totalChecks": checkPass.count
        ]
        if let data = try? JSONSerialization.data(withJSONObject: summary, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: outURL.appendingPathComponent("pipeline-summary.json"), options: .atomic)
        }
        if let recData = try? JSONSerialization.data(withJSONObject: records, options: [.prettyPrinted, .sortedKeys]) {
            try? recData.write(to: outURL.appendingPathComponent("item-records.json"), options: .atomic)
        }
        try? (logLines.joined(separator: "\n") + "\n").write(to: outURL.appendingPathComponent("pipeline.log"), atomically: true, encoding: .utf8)

        let allPass = passedCount == checkPass.count
        out("=== PIPELINE TEST \(allPass ? "PASS" : "FAIL") ===")
        return allPass ? 0 : 1
    }
}
