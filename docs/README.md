# 镜序 Studio 2.9

[磁性剪辑、J/L 切点与 FCPXML](2.9-磁性剪辑与FCP.md)

# 镜序 Studio 2.8

[剪辑台与声纹角色使用说明](2.8-镜序Studio.md)

# RenamePro 2.7.0

[同期录音、演员声纹库与性能监控](2.7-同期录音与监控.md)

# RenamePro 2.6.0

[现场对白与声纹复核](2.6-现场对白.md)

# RenamePro 2.5.0

[剧本节奏、视线与动作衔接](2.5-节奏与衔接.md)

# RenamePro 2.4.0

[口型、代念风险与正反打](2.4-口型与正反打.md)

# RenamePro 2.3.0

[导入剧本与整集素材，在本机自动粗剪](2.3-整集粗剪.md)

# RenamePro 2.2.0

[短剧原声粗剪使用说明、需求示例和复测](2.2-短剧原声粗剪.md)

# RenamePro 2.1.0

[本地粗剪使用方法、实测和功能对照](2.1-本地粗剪.md)

以下为继承的重命名模块说明。

# RenamePro

本地素材智能重命名工具（macOS 通用二进制）。导入素材 → 本地模型识别内容 → 生成并预览中文命名建议 → 按自定义规则批量重命名，并输出附带素材内容中文描述的重命名日志。**所有识别 100% 本地完成，素材不上传任何服务器。**

## 打包与运行

无需 Xcode 工程文件，一条命令完成 arm64 + x86_64 通用编译并打包：

```bash
./build.sh
open build/RenamePro.app
```

- **便携分发**：`dist/RenamePro-macOS-universal.zip`，解压得到 `RenamePro.app`，直接拖进新电脑的「应用程序」即可运行。
- **全部内置**：可执行文件、SwiftUI 界面、中文标签表、MobileNetV2 模型、可选 VLM 脚本、应用图标全部在 `RenamePro.app/Contents/` 内，无需安装依赖或联网下载模型。
- **系统兼容**：Intel（x86_64）+ Apple 芯片（arm64），最低 macOS 10.15.7，兼容至最新 macOS 27。
- **签名**：ad-hoc 签名（本机及拷贝后首次打开如被 Gatekeeper 拦截，右键 → 打开，或 `xattr -dr com.apple.quarantine /Applications/RenamePro.app`）。
- 首次启动时会把内置 `MobileNetV2.mlmodel` 在本机编译为 CoreML 缓存（`~/Library/Application Support/RenamePro/Models/`），随后秒级加载。
- 编译环境：macOS + Xcode Command Line Tools（`xcode-select --install`，`swiftc` 与 `iconutil`）。

## 主要功能

1. **导入素材**：拖入 / 添加文件 / 添加文件夹；后台收集 + 合并刷新，列表分页显示
2. **本地 AI 识别（可切换分析引擎）**：顶部工具栏可一键切换「内置模型 / Qwen 深度分析」批量分析引擎；Qwen 深度分析由本地视觉大模型产出语义化主体/场景/标签/描述（检测到 VLM 时默认启用），失败自动回退内置 MobileNetV2 + 系统 Vision；无需逐个进素材手动点深度描述
3. **中文命名**：内置 1008 条英文/同义词 → 中文标签映射，并兼容系统 Vision 新分类体系（如 `circuit_board` → 电路板）；重命名建议直接显示中文
4. **中文内容描述**：画面主体 + 相关元素 + 分辨率/时长/拍摄设备/地点 + 识别置信度
5. **素材预览**：点击文件弹出大图 + 中文描述 + 识别标签 + 元数据；可选「AI 深度描述」（接入本地 VLM 时可用）
6. **自定义模板**：字段增删排序、自定义提示词（2000 字）、分隔符/整理方式/输出语言/日期格式/地点格式、实时预览、内置模板副本另存
7. **批量重命名**：先审阅再执行；冲突自动追加 `-2` 并标记；单条跳过/恢复；支持按主题/类型/日期/作者归档到子目录；执行后可撤销
8. **中文日志**：重命名后自动记录「原名 → 新名 + 素材内容中文描述」，可查看与导出 TXT
9. **模型管理**：查看内置模型状态、重置为内置模型、扫描并校验本地 CoreML 模型（仅导入带图像输入 + 分类输出的模型，避免脏模型导致识别失败）、远程 manifest 清单更新
10. **监控文件夹**：新增素材自动入列并分析（inode 去重 + 防抖）
11. **本地视觉大模型（多规格可切换）**：包内 `vision_caption.py --serve` + 常驻 Python 子进程协议，自动扫描 `~/models/mlx/` 下所有 Qwen3-VL 完整模型（4B / 8B / 32B 等），在「模型管理」中一键切换；既可用于预览「AI 深度描述」，也作为批量识别主通道（结构化识别：主体/场景/标签/一句话描述）；未检测到运行时则自动回退内置模型，不影响内置能力
12. **素材分析表导出**：一键导出全部素材的标识、基础信息、识别结果与全部识别标签为 CSV / TXT；UTF-8（带 BOM）+ 标准转义，中文正常、列顺序稳定、标签展开多列，可直接导入 WPS 表格与飞书在线表格筛选复用
13. **受控词表与内容分类**：识别结果经受控主题词表（人物/动物/美食/风景/建筑/机房/设备/交通/文档/屏幕…）与类型分类（照片/视频/截图/录屏/海报/文档/表格/发票/笔记…）归一；归档方式可选「按内容分类归档」
14. **分镜表（自「本地素材工坊」迁移）**：素材分类完成后一键根据内容生成分镜表，按真实拍摄时间排序还原叙事顺序，清晰呈现**镜头顺序 / 画面描述 / 景别 / 运镜 / 时长 / 关联素材 / 旁白 / 分类**；景别与运镜优先取 Qwen 结构化输出（远景/全景/中景/近景/特写；固定/推/拉/摇/移/跟/升降/环绕），缺失或内置模型时按内容规则推断；支持逐条编辑、按素材重新生成、添加/删除镜头、上移/下移调整顺序；分镜表持久化保存（`Application Support/RenamePro/storyboard.json`），并可导出 CSV（UTF-8 BOM）/ Markdown 表格
15. **关联文件同步**：同名关联的 RAW / XMP / 字幕等伴随文件随主文件一并重命名，并纳入撤销
16. **自动选片与评分权重（迁移自「本地素材工坊」自动挑片 + ClipSelector）**：按《AI 自动剪辑开发方案》六维权重对已识别图片 / 视频评分：主题匹配 30% / 质量 20% / 构图 15% / 稳定性 10% / 叙事价值 15% / 独特性 10%（权重可在「评分权重」面板调整），缺失维度（未填需求不计主题、静态图片不计稳定性）按有效权重重新归一化；设置目标时长与可选「一句话需求」后一键「评分并挑片」，按总分选入镜头直到目标时长，再按拍摄时间还原叙事顺序并分配开场 / 主体 / 收尾；展示每个候选的总分、六维得分、入出点与评分理由，素材不足时显示时长缺口；结果持久化（`selection.json`），并可一键把入选镜头生成分镜表
17. **iOS 风格动效与流畅度**：统一动效参数（`Motion.swift`：弹簧 / 缓动曲线）——侧边栏选中态滑块弹簧滑动、页面切换带方向感的滑入淡出、模态层遮罩淡入 + 卡片缩放上浮回弹、Toast 底部轻弹升起并下沉淡出、分段控件（入选镜头 / 全部候选评分）选中块滑动、按钮按压回弹、列表增删与排序弹簧过渡、行悬浮高亮、勾选回弹、缩略图异步淡入、进度条平滑推进；全部使用 macOS 10.15 兼容 API
18. **模型状态实时同步**：切换「内置模型 / Qwen 深度分析」引擎或在模型管理页切换 Qwen 规格后，顶栏模型按钮（图标随引擎变化为 ✦ / ◈）与底部状态栏「当前模型」即时同步（如 `Qwen3-VL-4B-Instruct（Qwen 深度分析）` / `内置 MobileNetV2（中文）`），识别结果的模型标注同样显示实际 Qwen 型号；素材统计（全部 / 已识别 / 失败）移至底部状态栏，顶栏按钮不再拥挤换行

## 项目结构

```
RenamePro/
├── build.sh                        # 通用二进制构建 + 资源打包 + 签名 + zip
├── Resources/
│   ├── RenamePro.icns              # 应用图标（1024 标准圆角玻璃图标）
│   ├── MobileNetV2.mlmodel         # 内置 CoreML 图像分类模型（Apple 官方）
│   ├── labels_zh.json              # 1008 条中文标签映射
│   └── vision_caption.py           # 可选 VLM 常驻脚本
├── tools/                          # 开发辅助工具
└── Sources/
    ├── App/
    │   ├── main.swift / AppDelegate.swift / SelfTest.swift
    │   └── Info.plist
    ├── Models/                     # AssetItem / StoryboardShot / ClipSelection / NamingTemplate / ModelInfo
    ├── Services/
    │   ├── Analysis/               # AssetAnalyzer / VisionAnalyzer / CoreMLAnalyzer / VLMAnalyzer / MetadataExtractor
    │   ├── ModelManager.swift      # 内置模型 / 扫描校验 / 远程清单 / 激活回退
    │   ├── ControlledVocabularyService.swift  # 受控主题词表 + 类型分类归一
    │   ├── ShotMetadataService.swift          # 景别/运镜规范化 + 启发式推断 + 分镜默认时长
    │   ├── StoryboardService.swift            # 分镜表生成/持久化/CSV·Markdown 导出
    │   ├── ClipSelectionService.swift         # 自动选片：六维评分/权重归一化/挑片/selection.json
    │   ├── ChineseLabelService.swift / SummaryGenerator.swift / TemplateEngine.swift
    │   ├── MediaImageService.swift # 缩略图/预览异步缓存（ImageIO 降采样 + NSCache）
    │   ├── RenameService.swift / RenameLogService.swift / RelatedFileService.swift
    │   ├── AssetExportService.swift # 素材分析表导出（CSV / TXT，UTF-8 + BOM）
    │   ├── FileImportService.swift / WatchFolderService.swift
    │   ├── VLMCaptionService.swift / VLMStructuredResult.swift / NetworkCompat.swift
    ├── ViewModels/AppViewModel.swift
    └── Views/                      # 自绘侧边栏/列表/自动选片(Selection*)/分镜表(Storyboard*)/模态/模板编辑/模型管理/预览/日志/监控/设置
                                    # Motion.swift：统一动效参数 + 悬停高亮 + iOS 风格分段控件
```

## 自检

```bash
# 内置模型链路（含分镜表生成 → 编辑 → 持久化 → CSV/Markdown 导出）
./build/RenamePro.app/Contents/MacOS/RenamePro --selftest 图片1.jpg 图片2.png

# Qwen 深度分析链路（需指定 python 运行时与 VLM 模型）
RENAMEPRO_PYTHON=/path/to/python3 \
RENAMEPRO_VLM_MODEL=$HOME/models/mlx/mlx-community--Qwen3-VL-4B-Instruct-8bit \
./build/RenamePro.app/Contents/MacOS/RenamePro --selftest --vlm 图片1.jpg 图片2.png
```

检查中文标签映射、内置 MobileNetV2 编译与识别、模型展示名与引擎切换同步（内置 / Qwen / 不可用回退）、中文描述/建议文件名、景别/运镜/分类字段合法性、分镜表端到端流程、自动选片（六维评分 / 权重重归一化 / 挑片排序 / 持久化）与系统 Vision 兜底。

### 全流程测试（整目录素材）

```bash
# 对素材目录执行：导入 → 识别分类 → 自动选片 → 分镜表（生成/编辑/持久化/导出）→ 重命名计划预览（不执行改名）
# 输出写入隔离的 --out 目录（summary / item-records / storyboard / selection / log），不写用户数据、不改源素材
./build/RenamePro.app/Contents/MacOS/RenamePro --pipeline-test "/path/to/素材目录" --engine builtin --target 30 --out ./test-output/builtin

# Qwen 深度分析引擎（可加 --theme "一句话需求"、--sample N 等间隔抽样、--limit N 只测前 N 条）
RENAMEPRO_PYTHON=/path/to/python3 \
RENAMEPRO_VLM_MODEL=$HOME/models/mlx/mlx-community--Qwen3-VL-4B-Instruct-8bit \
./build/RenamePro.app/Contents/MacOS/RenamePro --pipeline-test "/path/to/素材目录" --engine vlm --target 30 --out ./test-output/vlm
```

## 隐私设计

- 推理（CoreML / Vision）全部在本地，不发起网络请求
- 仅在用户主动检查更新/下载模型时联网
- EXIF GPS 坐标只保留两位小数（约 1km 精度），不做联网逆地理编码
- 撤销日志与重命名日志仅存于本机 `~/Library/Application Support/RenamePro/`

## 已知限制

- 内置 MobileNetV2 为通用 1000 类物体识别，细粒度场景/人物语义有限；可扫描导入自己的 Create ML 分类模型增强
- 接入本地视觉大模型（Qwen3-VL 4B/8B/32B）后批量识别准确度显著提升；模型权重不随包分发，需放到 `~/models/mlx/`（如 `mlx-community--Qwen3-VL-8B-Instruct-8bit`），由软件自动扫描并可在「模型管理」切换；未接入时回退内置模型，中文描述为识别标签 + 元数据的本地生成
- 撤销仅支持最近一批
