import SwiftUI
import AppKit

/// 素材分析表导出弹窗：选择导出格式（CSV / TXT），确认后导出并在访达中定位。
/// 导出内容汇总所有素材的标识、基础信息、识别结果与全部识别标签。
struct ExportAnalysisView: View {
    @EnvironmentObject var vm: AppViewModel
    let onClose: () -> Void
    @State private var format: AssetExportService.Format = .csv

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(T.separator).frame(height: 1)

            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    SectionHeaderView(title: "导出内容", subtitle: "汇总全部素材的标识、基础信息、识别结果与全部识别标签。")
                    infoRow("checkmark.circle", "✓", "序号、原始文件名、类型、大小、分辨率、时长、拍摄/创建时间")
                    infoRow("checkmark.circle", "✓", "识别状态、主体、场景、置信度、识别模型、中文描述、文件路径")
                    infoRow("tag", "▸", "全部识别标签展开为「标签1…标签N」多列，中文已翻译、去重")
                }

                VStack(alignment: .leading, spacing: 8) {
                    SectionHeaderView(title: "导出格式")
                    HStack(spacing: 10) {
                        ForEach(AssetExportService.Format.allCases) { f in
                            formatOption(f)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    SectionHeaderView(title: "兼容说明")
                    infoRow("square.grid.2x2", "▦", "CSV 采用 UTF-8（带 BOM），字段按标准转义，中文不乱码、列不错位")
                    infoRow("square.grid.2x2", "▦", "可直接导入 WPS 表格 / 飞书在线表格，导入后即可筛选、复用")
                    infoRow("shield.lefthalf.fill", "◧", "导出完全本地完成，素材与分析结果不会上传")
                }

                Spacer(minLength: 0)
            }
            .padding(18)

            Rectangle().fill(T.separator).frame(height: 1)
            HStack {
                Text("共 \(vm.assets.count) 个素材")
                    .font(.system(size: 11)).foregroundColor(T.sub)
                Spacer()
                TBButton(title: "取消", style: .secondary) { onClose() }
                TBButton(title: "导出", icon: "square.and.arrow.up", fallback: "↗", style: .blue) {
                    vm.exportAnalysis(format: format)
                    onClose()
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .background(T.panelBG)
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            IconView(systemName: "tablecells", fallback: "▤", size: 14, color: T.accent)
            VStack(alignment: .leading, spacing: 1) {
                Text("导出素材分析表").font(.system(size: 15).bold()).foregroundColor(T.text)
                Text("汇总标识、基础信息、识别结果与全部识别标签")
                    .font(.system(size: 11)).foregroundColor(T.sub)
            }
            Spacer()
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(T.panelBG)
    }

    private func formatOption(_ f: AssetExportService.Format) -> some View {
        let selected = format == f
        return Button {
            format = f
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    IconView(systemName: selected ? "largecircle.fill.circle" : "circle",
                             fallback: selected ? "●" : "○", size: 11,
                             color: selected ? T.accent : T.sub)
                    Text(f.displayName).font(.system(size: 12).bold())
                        .foregroundColor(selected ? T.text : T.sub)
                }
                Text(f == .csv ? "逗号分隔，推荐表格软件使用" : "制表符分隔，纯文本查看")
                    .font(.system(size: 10)).foregroundColor(T.faint)
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8)
                .fill(selected ? T.accent.opacity(0.12) : T.fill.opacity(0.08)))
            .overlay(RoundedRectangle(cornerRadius: 8)
                .stroke(selected ? T.accent.opacity(0.6) : T.separator.opacity(0.6), lineWidth: 0.8))
        }
        .buttonStyle(PlainButtonStyle())
    }

    private func infoRow(_ icon: String, _ fallback: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            IconView(systemName: icon, fallback: fallback, size: 11, color: T.sub)
            Text(text).font(.system(size: 11)).foregroundColor(T.sub)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }
}
