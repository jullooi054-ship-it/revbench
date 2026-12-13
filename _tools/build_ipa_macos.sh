#!/usr/bin/env bash
# 在 macOS 上构建「未签名 ipa」，可直接喂给 AltStore / Sideloadly / iloader 用你的 Apple ID 重签。
#
# 用法：
#   chmod +x _tools/build_ipa_macos.sh
#   ./_tools/build_ipa_macos.sh
#
# 前置：macOS + Xcode（App Store 装）+ `xcode-select --install` + Flutter 3.50.3
# 产物：build/revbench-unsigned.ipa
set -euo pipefail

cd "$(dirname "$0")/.."

APP_NAME="revbench"
FLUTTER="${FLUTTER:-flutter}"
APP_PATH="build/ios/iphoneos/Runner.app"
OUT_IPA="build/${APP_NAME}-unsigned.ipa"

if [ "$(uname -s)" != "Darwin" ]; then
  echo "这个脚本只能在 macOS 上跑（当前：$(uname -s)）。iOS 构建依赖 Xcode 的 clang 与 iphoneos SDK。" >&2
  exit 1
fi

if ! command -v "$FLUTTER" >/dev/null 2>&1; then
  echo "找不到 flutter，请把 Flutter SDK 的 bin 加进 PATH，或用 FLUTTER=/path/to/flutter 指定。" >&2
  exit 1
fi

echo "==> flutter --version"
"$FLUTTER" --version

echo "==> flutter pub get"
"$FLUTTER" pub get

echo "==> flutter build ios --release --no-codesign"
"$FLUTTER" build ios --release --no-codesign

if [ ! -d "$APP_PATH" ]; then
  echo "构建产物不存在：$APP_PATH" >&2
  exit 1
fi

echo "==> 打包成 ipa"
rm -rf build/ipa
mkdir -p build/ipa/Payload
cp -R "$APP_PATH" build/ipa/Payload/
rm -f "$OUT_IPA"
( cd build/ipa && zip -qry "../$(basename "$OUT_IPA")" Payload )

echo "==> 完成"
ls -lh "$OUT_IPA"
echo
echo "下一步：把 $OUT_IPA 拖进 AltStore / Sideloadly，用你的 Apple ID 重签后装到手机。"
echo "未签名 ipa 不能直接双击安装，必须过一遍重签（这是 iOS 的签名机制，不是包的问题）。"
