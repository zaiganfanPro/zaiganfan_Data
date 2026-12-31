#!/bin/zsh
# RenamePro 构建脚本：无需 Xcode，直接用 swiftc 编译为通用二进制（arm64 + x86_64）的 .app。
# 全部资源（图标、中文标签表、内置 MobileNetV2 模型、可选大模型脚本）打包进 bundle，
# 可直接拷贝到其他 Mac 的「应用程序」运行；最低支持 macOS 10.15.7，最高支持最新 macOS。
set -euo pipefail
cd "$(dirname "$0")"

if [[ ! -f Resources/MobileNetV2.mlmodel ]]; then
  cat packages/model.?? > Resources/MobileNetV2.mlmodel.tmp
  mv Resources/MobileNetV2.mlmodel.tmp Resources/MobileNetV2.mlmodel
fi
shasum -a 256 -c model.sha256
APP_NAME="镜序 Studio"
BUILD_DIR="build"
DIST_DIR="dist"
APP_DIR="${BUILD_DIR}/${APP_NAME}.app"
SDK="$(xcrun --show-sdk-path)"
SWIFT_FILES=(${(f)"$(find Sources -name '*.swift' | sort)"})
FRAMEWORKS=(-framework SwiftUI -framework AppKit -framework Vision -framework CoreML -framework AVFoundation -framework ImageIO -framework CryptoKit -framework QuartzCore)

rm -rf "$BUILD_DIR"
mkdir -p "${APP_DIR}/Contents/MacOS" "${APP_DIR}/Contents/Resources"

compile_arch() {
  local arch="$1"
  echo "==> 编译 ${arch}（deployment target macOS 10.15）…"
  swiftc \
    -O -j 6 \
    -target "${arch}-apple-macos10.15" \
    -sdk "$SDK" \
    -swift-version 5 \
    "${FRAMEWORKS[@]}" \
    "${SWIFT_FILES[@]}" \
    -o "${BUILD_DIR}/${APP_NAME}-${arch}"
}

compile_arch arm64 &
arm_pid=$!
compile_arch x86_64
wait "$arm_pid"

echo "==> 合并通用二进制…"
lipo -create -output "${APP_DIR}/Contents/MacOS/${APP_NAME}" \
  "${BUILD_DIR}/${APP_NAME}-arm64" "${BUILD_DIR}/${APP_NAME}-x86_64"
rm -f "${BUILD_DIR}/${APP_NAME}-arm64" "${BUILD_DIR}/${APP_NAME}-x86_64"

echo "==> 打包资源…"
cp Sources/App/Info.plist "${APP_DIR}/Contents/Info.plist"
cp Resources/labels_zh.json "${APP_DIR}/Contents/Resources/labels_zh.json"
cp Resources/Studio.icns "${APP_DIR}/Contents/Resources/Studio.icns"
cp Resources/MobileNetV2.mlmodel "${APP_DIR}/Contents/Resources/MobileNetV2.mlmodel"
cp tools/dialogue_preview.py "${APP_DIR}/Contents/Resources/dialogue_preview.py"
for arch in arm64 x86_64; do
  swiftc -O -target "${arch}-apple-macos10.15" -sdk "$SDK" tools/FaceTrack.swift -o "$BUILD_DIR/faces-$arch"
done
lipo -create "$BUILD_DIR/faces-arm64" "$BUILD_DIR/faces-x86_64" -output "$APP_DIR/Contents/Resources/FaceTrack"
cp tools/multi329.py tools/joint326.py tools/neural325.py tools/dialogue324.py tools/fusion323.py tools/identity322.py tools/continuity321.py tools/takes319.py tools/director318.py tools/review317.py tools/independent_voice.py tools/scene_voice.py tools/turn_repair.py tools/voice_audit.py tools/versions.py tools/memory32.py tools/review32.py tools/watchback.py tools/dialogue_repair.py tools/line_rescue.py tools/story_director.py tools/target_voice.py tools/coverage_edit.py tools/voice_mask.py tools/speaker.py tools/fcpx.py tools/location_sound.py tools/dialogue.py tools/rhythm.py tools/performance.py tools/episode.py tools/han.txt "${APP_DIR}/Contents/Resources/"
cp tools/drama.py "${APP_DIR}/Contents/Resources/drama.py"
cp tools/vision_caption.py "${APP_DIR}/Contents/Resources/vision_caption.py"
printf 'APPL????' > "${APP_DIR}/Contents/PkgInfo"

echo "==> 签名（ad-hoc）…"
xattr -cr "${APP_DIR}" || true
codesign --force --deep --sign - "${APP_DIR}" >/dev/null

echo "==> 生成便携压缩包…"
rm -rf "$DIST_DIR" && mkdir -p "$DIST_DIR"
ditto -c -k --keepParent "${APP_DIR}" "${DIST_DIR}/${APP_NAME}-macOS-universal.zip"

echo "==> 完成: ${APP_DIR}"
lipo -info "${APP_DIR}/Contents/MacOS/${APP_NAME}"
echo "    运行: open ${APP_DIR}"
