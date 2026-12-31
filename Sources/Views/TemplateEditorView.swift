import SwiftUI
import AppKit

/// 命名模板编辑器：模板名称、字段 chips、自定义提示词、输出设置、实时文件名预览。
/// 使用自绘模态层与显式回调（不依赖 sheet / dismiss），保存一定生效并给出校验提示。
struct TemplateEditorView: View {
    let context: TemplateEditorContext
    let onSave: (NamingTemplate, UUID?) -> Void
    let onDelete: (UUID) -> Void
    let onCancel: () -> Void

    @State private var template: NamingTemplate
    @State private var validationMessage: String?

    init(context: TemplateEditorContext,
         onSave: @escaping (NamingTemplate, UUID?) -> Void,
         onDelete: @escaping (UUID) -> Void,
         onCancel: @escaping () -> Void) {
        self.context = context
        self.onSave = onSave
        self.onDelete = onDelete
        self.onCancel = onCancel
        _template = State(initialValue: context.template)
    }

    private let sampleAnalysis = AnalysisResult(
        date: Date(),
        subject: "dance",
        scene: "stage",
        labels: ["dance", "stage", "performance"],
        confidence: 0.86,
        creator: "FX3",
        location: "黄浦区",
        mediaType: "视频",
        width: 1920,
        height: 1080,
        duration: 12,
        modelIdentifier: "preview"
    )

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(T.separator).frame(height: 1)
            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 20) {
                    nameSection
                    patternSection
                    promptSection
                    outputSection
                    previewSection
                }
                .padding(20)
            }
        }
        .onAppear {
            // 打开编辑器时自动聚焦名称（新建时方便直接输入）
            if template.name.isEmpty { validationMessage = nil }
        }
    }

    // MARK: - 顶部

    private var header: some View {
        HStack(spacing: 8) {
            Text(context.title).font(.system(size: 15).bold()).foregroundColor(T.text)
            if let message = validationMessage {
                Text(message).font(.system(size: 11)).foregroundColor(T.red).lineLimit(1)
            }
            Spacer()
            if context.canDelete, let originalID = context.originalID {
                TBButton(title: "删除模板", style: .quiet) { onDelete(originalID) }
            }
            TBButton(title: "取消", style: .secondary) { onCancel() }
            TBButton(title: "保存模板", icon: "checkmark", fallback: "✓", style: .blue) { save() }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(T.panelBG)
    }

    // MARK: - 模板名称

    private var nameSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionHeaderView(title: "模板名称", subtitle: "使用简洁、容易识别的名称，方便日后查找和复用。")
            TextField("例如：活动素材命名", text: $template.name)
                .textFieldStyle(RoundedBorderTextFieldStyle())
                .font(.system(size: 13))
                .frame(maxWidth: 380)
        }
    }

    // MARK: - 文件名模式

    private var patternSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeaderView(title: "文件名模式", subtitle: "点击字段添加到文件名，顺序即输出顺序；点击字段上的 × 移除。")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(template.tokens.enumerated()), id: \.offset) { pair in
                        HStack(spacing: 4) {
                            Text(pair.element.placeholder)
                                .font(.system(size: 12))
                                .foregroundColor(T.accent)
                            Button { removeToken(pair.element) } label: {
                                IconView(systemName: "xmark", fallback: "×", size: 8, color: T.accent)
                            }
                            .buttonStyle(PlainButtonStyle())
                        }
                        .padding(.leading, 8).padding(.trailing, 4).padding(.vertical, 4)
                        .background(RoundedRectangle(cornerRadius: 6).fill(T.accent.opacity(0.13)))
                    }
                    if template.tokens.isEmpty {
                        Text("尚未添加字段，请从下方选择")
                            .font(.system(size: 11)).foregroundColor(T.orange).padding(.vertical, 4)
                    }
                }
                .padding(.horizontal, 8).padding(.vertical, 6)
            }
            .frame(height: 38)
            .background(RoundedRectangle(cornerRadius: 8).fill(T.fill.opacity(0.12)))

            Text("可用字段").font(.system(size: 11)).foregroundColor(T.sub)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(tokenRows.enumerated()), id: \.offset) { rowPair in
                    HStack(spacing: 6) {
                        ForEach(rowPair.element, id: \.self) { token in
                            let added = template.tokens.contains(token)
                            TBButton(
                                title: token.displayName,
                                icon: added ? "checkmark" : "plus",
                                fallback: added ? "✓" : "+",
                                style: .secondary,
                                disabled: added
                            ) {
                                if !template.tokens.contains(token) {
                                    template.tokens.append(token)
                                    validationMessage = nil
                                }
                            }
                        }
                        Spacer(minLength: 0)
                    }
                }
            }
        }
    }

    private var tokenRows: [[NamingTemplate.Token]] {
        let all = NamingTemplate.Token.allCases
        var rows: [[NamingTemplate.Token]] = []
        var i = 0
        while i < all.count {
            let end = min(i + 6, all.count)
            rows.append(Array(all[i..<end]))
            i = end
        }
        return rows
    }

    // MARK: - 提示词

    private var promptSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                SectionHeaderView(title: "自定义提示词（可选）")
                Spacer()
                Text("\(template.customPrompt.count)/2000")
                    .font(.system(size: 10)).foregroundColor(T.faint)
            }
            Text("为本地模型提供额外指令：接入本地视觉大模型后，会影响「AI 深度描述」的措辞与关注点。")
                .font(.system(size: 11)).foregroundColor(T.sub)
            TextAreaView(text: promptBinding, maxLength: 2000)
                .frame(height: 76)
                .background(RoundedRectangle(cornerRadius: 6).fill(T.fieldBG))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(T.separator.opacity(0.7), lineWidth: 0.6))
        }
    }

    private var promptBinding: Binding<String> {
        Binding(
            get: { template.customPrompt },
            set: { template.customPrompt = String($0.prefix(2000)) }
        )
    }

    // MARK: - 输出设置

    private var outputSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeaderView(title: "输出设置")
            HStack(spacing: 16) {
                pickerCell("分隔符", selection: $template.separator, options: NamingTemplate.Separator.allCases) { $0.displayName }
                pickerCell("文件整理方式", selection: $template.organizeMode, options: NamingTemplate.OrganizeMode.allCases) { $0.displayName }
            }
            HStack(spacing: 16) {
                pickerCell("输出语言", selection: $template.outputLanguage, options: NamingTemplate.OutputLanguage.allCases) { $0.displayName }
                pickerCell("日期格式", selection: $template.dateFormat, options: NamingTemplate.DateFormatStyle.allCases) { $0.displayName }
            }
            HStack(spacing: 16) {
                pickerCell("地点格式", selection: $template.locationFormat, options: NamingTemplate.LocationFormat.allCases) { $0.displayName }
                Spacer(minLength: 0)
            }
            HStack {
                TextField("项目",text:Binding(get:{ template.project ?? "" },set:{ template.project = $0 }))
                TextField("机构",text:Binding(get:{ template.organization ?? "" },set:{ template.organization = $0 }))
                TextField("状态",text:Binding(get:{ template.statusLabel ?? "" },set:{ template.statusLabel = $0 }))
                TextField("自定义",text:Binding(get:{ template.customLabel ?? "" },set:{ template.customLabel = $0 }))
            }.textFieldStyle(RoundedBorderTextFieldStyle())
            Toggle("同步移动同名字幕、RAW 和 XMP", isOn:Binding(get:{ template.renameRelated ?? true }, set:{ template.renameRelated = $0 }))
            Toggle("重命名未识别的文件（保留原文件名）", isOn: $template.renameUnrecognized)
                .font(.system(size: 12))
                .foregroundColor(T.text)
        }
    }

    private func pickerCell<Value: Hashable>(_ title: String, selection: Binding<Value>, options: [Value], label: @escaping (Value) -> String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 11)).foregroundColor(T.sub)
            Picker(title, selection: selection) {
                ForEach(Array(options.enumerated()), id: \.offset) { pair in
                    Text(label(pair.element)).tag(pair.element)
                }
            }
            .labelsHidden()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - 实时预览

    private var sampleItem: AssetItem {
        AssetItem(
            id: UUID(),
            url: URL(fileURLWithPath: "/素材/A000C034.mp4"),
            kind: .video,
            fileSize: 1024,
            analysis: sampleAnalysis,
            status: .analyzed
        )
    }

    private var renderedPreview: String? {
        guard let name = TemplateEngine.render(item: sampleItem, template: template, sequence: 1) else { return nil }
        return name + ".mp4"
    }

    private var previewSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionHeaderView(title: "实时预览", subtitle: "使用示例数据（舞蹈/舞台、FX3、1920×1080 视频）实时渲染，随字段与设置变化。")
            HStack(spacing: 6) {
                IconView(systemName: "film", fallback: "▶", size: 11, color: T.sub)
                if let rendered = renderedPreview {
                    Text(rendered)
                        .font(T.mono)
                        .foregroundColor(T.accent)
                        .lineLimit(1)
                        .truncationMode(.middle)
                } else {
                    Text("当前字段没有可用值，无法生成文件名")
                        .font(.system(size: 12)).foregroundColor(T.orange)
                }
                Spacer(minLength: 0)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8).fill(T.fill.opacity(0.12)))

            if let folder = template.organizeMode.groupKey(for: sampleAnalysis, language: template.outputLanguage), !folder.isEmpty {
                Text("归档位置预览：素材所在目录 / \(TemplateEngine.sanitize(folder))/")
                    .font(.system(size: 11)).foregroundColor(T.sub)
            }
        }
    }

    // MARK: - 操作

    private func removeToken(_ token: NamingTemplate.Token) {
        if let idx = template.tokens.firstIndex(of: token) {
            template.tokens.remove(at: idx)
        }
    }

    private func save() {
        var t = template
        t.name = t.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.name.isEmpty else {
            validationMessage = "请填写模板名称"
            return
        }
        guard !t.tokens.isEmpty else {
            validationMessage = "请至少添加一个命名字段"
            return
        }
        t.customPrompt = String(t.customPrompt.prefix(2000))
        validationMessage = nil
        onSave(t, context.originalID)
    }
}
