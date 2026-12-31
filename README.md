# 镜序 Studio 3.29 · macOS

本地素材管理、批量重命名和短剧自动粗剪。可按对白匹配不同条次，生成多机位粗剪时间线，保留拍摄原声。相似台词不代表同步录制，跨条次切换仍需检查口型与表演连续性。

## 下载与安装

1. [下载整个仓库 ZIP](https://github.com/zaiganfanPro/zaiganfan_Data/archive/refs/heads/main.zip) 并解压。
2. 在仓库目录运行 `zsh 还原安装包.command`，或双击该脚本。它会合并 packages 下的安装包分卷，验证 SHA-256 并在 Finder 显示结果。
3. 解压 dist 中的 ZIP，将「镜序 Studio」拖入应用程序。支持 arm64 和 x86_64。此构建为本地 ad-hoc 签名，未经 Apple 公证，系统可能阻止打开。可自行从源码编译。

## 配置本机 AI

应用包含 MobileNetV2 基础识别模型。自动粗剪需另行配置 Apple Silicon 上的 Python 和模型权重。核心依赖包括 numpy、av、imageio-ffmpeg、mlx-whisper、mlx-vlm，部分音视频模块还需要 OpenCV、SciPy 等。请使用安装这些依赖的解释器。

将完整 Qwen3-VL 模型置于 ~/models/mlx/，在模型管理中选择。运行示例（请按实际位置修改路径）：

```sh
export RENAMEPRO_PYTHON="$HOME/venvs/jingxu/bin/python3"
export RENAMEPRO_WHISPER="$HOME/models/whisper-large-v3-turbo"
export RENAMEPRO_VLM_MODEL="$HOME/models/mlx/mlx-community--Qwen3-VL-4B-Instruct-8bit"
"/Applications/镜序 Studio.app/Contents/MacOS/镜序 Studio"
```

在素材库导入同场素材，按机位分目录，进入自动粗剪，设置时长和画幅，点击一键多机位粗剪。目标时长为参考值。发布包不含私人素材、工程缓存或外部大模型。

## 项目导航

- [Resources](Resources/README.md) — 应用图标、中文标签与内置识别模型
- [Sources](Sources/README.md) — macOS 客户端、剪辑工作区与时间线
- [Tests](Tests/README.md) — 时间线、音频同步与渲染缓存测试
- [docs](docs/导读.md) — 历版开发文档与短剧剪辑工作流
- [packages](packages/README.md) — macOS 安装包与模型分卷
- [tools](tools/README.md) — 本地语音识别、多机位匹配与自动粗剪

## 开发

在 macOS 安装 Xcode 命令行工具后运行 `zsh build.sh`。构建脚本自动还原和校验内置模型，输出到 build 和 dist。Sources 为 Swift 客户端，tools 为本地分析脚本，Tests 为测试，docs 保留早期 RenamePro 开发说明。内置 MobileNetV2 的原始作者与授权信息见模型元数据。

---

原仓库 zaiganfan_Data · 在干饭
