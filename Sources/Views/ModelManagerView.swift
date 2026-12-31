import SwiftUI
import AppKit

/// 模型管理：内置 MobileNetV2（随应用打包，离线可用）、系统分类器、本地扫描导入、可选大模型状态、远程清单。
struct ModelManagerView: View {
    @ObservedObject private var manager = ModelManager.shared
    @ObservedObject private var vlm = VLMCaptionService.shared
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(T.separator).frame(height: 1)
            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 20) {
                    modelSection
                    scanSection
                    vlmSection
                    manifestSection
                    if let err = manager.lastError {
                        errorBox(err)
                    }
                }
                .padding(18)
            }
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 8) {
            IconView(systemName: "cpu", fallback: "◈", size: 14, color: T.accent)
            Text("模型管理").font(.system(size: 15).bold()).foregroundColor(T.text)
            BadgeView(text: "全部本地运行", color: T.green)
            Spacer()
            TBButton(title: "完成", style: .secondary) { onClose() }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(T.panelBG)
    }

    // MARK: - 识别模型

    private var modelSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeaderView(
                title: "识别模型",
                subtitle: "默认使用随应用打包的内置 MobileNetV2（1000 类物体识别，中文标签），无需下载、离线可用；可切换到系统分类器，或导入本地 CoreML 图像分类模型。"
            )
            if manager.preparingBundled {
                HStack(spacing: 8) {
                    Text("正在初始化内置模型（首次启动在本机编译，约几秒）…")
                        .font(.system(size: 11)).foregroundColor(T.orange)
                    ProgressBarView(value: 0.5, height: 4, color: T.orange).frame(width: 110)
                    Spacer()
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8).fill(T.orange.opacity(0.08)))
            }
            VStack(spacing: 8) {
                ForEach(manager.models) { model in
                    modelRow(model)
                }
            }
        }
    }

    @ViewBuilder
    private func modelRow(_ model: ModelInfo) -> some View {
        let isActive = model.id == manager.activeModelID
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 8).fill(T.accent.opacity(0.12))
                IconView(systemName: model.isBundled ? "shippingbox" : (model.id == manager.visionModelID ? "eye" : "cpu"),
                         fallback: "◈", size: 16, color: T.accent)
            }
            .frame(width: 34, height: 34)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(model.displayName).font(.system(size: 13).bold()).foregroundColor(T.text).lineLimit(1)
                    Text("v\(model.version)").font(.system(size: 10)).foregroundColor(T.faint)
                    if isActive { BadgeView(text: "当前使用", color: T.accent) }
                    if model.isBundled { BadgeView(text: "随应用内置", color: T.blue) }
                    if model.id == manager.visionModelID { BadgeView(text: "系统自带", color: T.blue) }
                    if model.id.hasPrefix("local-") { BadgeView(text: "本地导入", color: T.green) }
                    stateBadge(model)
                }
                Text(model.summary)
                    .font(.system(size: 11)).foregroundColor(T.sub)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                if let size = model.sizeBytes {
                    Text(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
                        .font(.system(size: 10)).foregroundColor(T.faint)
                }
            }
            Spacer(minLength: 6)
            VStack(alignment: .trailing, spacing: 6) {
                if !isActive {
                    TBButton(title: "设为当前", icon: "checkmark.circle", fallback: "✓", style: .secondary,
                             disabled: !canActivate(model)) {
                        manager.activate(modelID: model.id)
                    }
                }
                if model.downloadURL != nil {
                    if model.localState == .downloading {
                        ProgressBarView(value: manager.downloadProgress[model.id] ?? 0, height: 4).frame(width: 70)
                    } else if model.localState == .notDownloaded || model.localState == .failed {
                        TBButton(title: model.localState == .failed ? "重试下载" : "下载", style: .blue) {
                            Task { await manager.download(modelID: model.id) }
                        }
                    }
                }
                if model.id.hasPrefix("local-") {
                    TBButton(title: "删除", style: .quiet) { manager.delete(modelID: model.id) }
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(isActive ? T.accent.opacity(0.06) : T.fill.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(isActive ? T.accent.opacity(0.35) : T.separator.opacity(0.5), lineWidth: 0.8))
    }

    @ViewBuilder
    private func stateBadge(_ model: ModelInfo) -> some View {
        if model.id == manager.visionModelID {
            EmptyView()
        } else if model.localState == .downloaded {
            BadgeView(text: "已就绪", color: T.green)
        } else if model.localState == .downloading {
            BadgeView(text: "下载中", color: T.blue)
        } else if model.localState == .failed {
            BadgeView(text: "不可用", color: T.red)
        } else {
            BadgeView(text: model.id == manager.bundledModelID ? "待初始化" : "未下载", color: T.orange)
        }
    }

    private func canActivate(_ model: ModelInfo) -> Bool {
        if model.id == manager.visionModelID || model.id == manager.bundledModelID { return true }
        return manager.compiledURL(for: model) != nil
    }

    // MARK: - 扫描本地模型

    private var scanSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeaderView(
                title: "扫描本地模型",
                subtitle: "从本机目录导入可用的 CoreML 图像分类模型（.mlmodel / .mlpackage / .mlmodelc）。导入前自动校验是否兼容，非图像分类模型会被跳过并说明原因。"
            )
            HStack(spacing: 10) {
                TBButton(title: "选择文件夹并扫描…", icon: "folder", fallback: "…", style: .secondary) { chooseFolder() }
                if let progress = manager.scanProgress {
                    Text(progress).font(.system(size: 11)).foregroundColor(T.sub).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            if let msg = manager.lastMessage {
                Text(msg)
                    .font(.system(size: 11)).foregroundColor(T.sub)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - 可选大模型

    private var vlmSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeaderView(
                title: "本地视觉大模型（批量识别主通道）",
                subtitle: "用于批量分析语义识别与预览「AI 深度描述」：用 MLX 加载本机视觉语言大模型生成更自然的中文主体/场景/标签与描述。检测到后批量分析优先走大模型，不可用时自动回退内置模型。"
            )
            HStack(spacing: 8) {
                Circle().fill(vlm.isAvailable ? T.green : T.faint).frame(width: 8, height: 8)
                Text(vlm.isAvailable ? "已检测到：\(vlm.runtimeDescription)" : "未检测到本地大模型运行时（可用内置模型）")
                    .font(.system(size: 12)).foregroundColor(vlm.isAvailable ? T.text : T.sub)
                Spacer()
                TBButton(title: "重新检测", icon: "arrow.clockwise", fallback: "↻", style: .quiet) { vlm.recheck() }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 8).fill(T.fill.opacity(0.08)))

            // 多模型选择
            if vlm.isAvailable && vlm.availableModels.count > 1 {
                VStack(alignment: .leading, spacing: 6) {
                    Text("选择识别模型（切换后下次识别自动加载新模型）：")
                        .font(.system(size: 11)).foregroundColor(T.sub)
                    ForEach(vlm.availableModels) { model in
                        modelChoiceRow(model)
                    }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8).fill(T.accent.opacity(0.04)))
            }

            Text("模型目录：~/models/mlx/ 下的 Qwen3-VL 完整模型（4B / 8B / 32B 等）。ComfyUI 的 text_encoders 单文件为纯文本编码器，无法用于看图识别。")
                .font(.system(size: 10)).foregroundColor(T.faint)
                .fixedSize(horizontal: false, vertical: true)
            if !vlm.isAvailable, let err = vlm.lastError {
                Text(err).font(.system(size: 10)).foregroundColor(T.faint)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private func modelChoiceRow(_ model: VLMCaptionService.VLMModel) -> some View {
        let isSelected = model.path == vlm.selectedModelPath
        Button(action: { vlm.selectModel(model.path) }) {
            HStack(spacing: 8) {
                IconView(systemName: isSelected ? "largecircle.fill.circle" : "circle",
                         fallback: isSelected ? "●" : "○", size: 12,
                         color: isSelected ? T.accent : T.faint)
                Text(model.name).font(.system(size: 12)).foregroundColor(isSelected ? T.text : T.sub)
                Spacer()
                if isSelected { BadgeView(text: "当前使用", color: T.accent) }
            }
            .padding(.vertical, 6).padding(.horizontal, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle())
        .background(RoundedRectangle(cornerRadius: 6).fill(isSelected ? T.accent.opacity(0.08) : Color.clear))
    }

    // MARK: - 模型清单

    private var manifestSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeaderView(
                title: "模型清单（可选升级）",
                subtitle: "填写自建或企业内网的 manifest.json 地址，用于后续模型升级分发。仅在点击「检查更新」或「下载」时联网。"
            )
            HStack(spacing: 8) {
                TextField("远程清单地址（可选）", text: manifestBinding)
                    .textFieldStyle(RoundedBorderTextFieldStyle())
                    .font(.system(size: 12))
                TBButton(title: "检查更新", icon: "arrow.clockwise", fallback: "↻", style: .secondary,
                         disabled: manager.manifestURL == nil) {
                    Task { await manager.refreshRemoteManifest() }
                }
            }
        }
    }

    private var manifestBinding: Binding<String> {
        Binding(
            get: { manager.manifestURL?.absoluteString ?? "" },
            set: { manager.manifestURL = $0.isEmpty ? nil : URL(string: $0) }
        )
    }

    private func errorBox(_ message: String) -> some View {
        HStack(spacing: 6) {
            IconView(systemName: "exclamationmark.triangle.fill", fallback: "!", size: 11, color: T.red)
            Text(message).font(.system(size: 11)).foregroundColor(T.red)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(T.red.opacity(0.08)))
    }

    // MARK: - 动作

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.message = "选择包含 CoreML 模型的文件夹（会自动校验兼容性）"
        panel.prompt = "扫描"
        if panel.runModal() == .OK, let url = panel.url {
            Task { await manager.scanAndImportLocalModels(in: url) }
        }
    }
}
