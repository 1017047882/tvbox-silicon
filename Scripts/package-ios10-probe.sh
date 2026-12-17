#!/bin/bash
# 构建 iOS 10.3 验证/客户端包（未签名 IPA + 构建报告）。
# 用法：bash Scripts/package-ios10-probe.sh   （需 macOS + Xcode，iPhoneOS SDK）
#
# 设计依据（工具链探针结论，见 .github/workflows/ios10-toolchain-probe.yml）：
#   - clang -miphoneos-version-min=10.3 在新 SDK 下编译通过且产物 minOS
#     真实为 10.3，因此不走 xcodeproj（避免 Xcode 构建系统对低 deployment
#     target 的 clamp 行为），直接命令行编译并手工组装 .app 与 IPA。
#   - 客户端主体语言 = Objective-C（2026-12-08 拍板）：ObjC 运行时系统内置
#     零外部依赖；Swift 路线经 P0 真机对照验证后放弃，Swift 对照代码已移除
#     （历史实现见 git 提交 714246f8 前后）。

set -euo pipefail
cd "$(dirname "$0")/.."

ROOT="$(pwd)"
BUILD="$ROOT/build/ios10-probe"
REPORT="$BUILD/report.md"
MIN_OS="10.3"

rm -rf "$BUILD"
mkdir -p "$BUILD"

{
  echo '# iOS 10.3 验证包构建报告'
  echo
  # head 关管道会让 xcodebuild 偶发 SIGPIPE 崩溃（runner 噪音），|| true 兜底 pipefail
  echo "- Xcode: $(xcodebuild -version 2>/dev/null | head -1 || true)"
  echo "- iPhoneOS SDK: $(xcrun -sdk iphoneos --show-sdk-version)"
  echo "- 编译目标: arm64-apple-ios${MIN_OS}"
  echo
} > "$REPORT"

minos_block() {
  # 输出产物的 minOS 记录（LC_VERSION_MIN_IPHONEOS 或 LC_BUILD_VERSION.minos）
  vtool -show "$1" 2>&1 | grep -A4 -E 'LC_VERSION_MIN_IPHONEOS|LC_BUILD_VERSION' || echo '(未找到 minOS 记录)'
}

# ---------- ObjC 验证 App（无 Swift 运行时依赖） ----------
echo "==> 编译 ObjC 验证 App"
xcrun -sdk iphoneos clang -fobjc-arc -miphoneos-version-min="${MIN_OS}" \
  -framework UIKit -framework AVKit -framework AVFoundation -framework Foundation \
  Legacy/P0Probe/ObjC/main.m -o "$BUILD/YingxiaP0ObjC"

OBJC_APP="$BUILD/YingxiaP0ObjC.app"
mkdir -p "$OBJC_APP"
cp "$BUILD/YingxiaP0ObjC" "$OBJC_APP/YingxiaP0ObjC"
cp Legacy/P0Probe/ObjC/Info.plist "$OBJC_APP/Info.plist"
printf 'APPL????' > "$OBJC_APP/PkgInfo"
plutil -lint "$OBJC_APP/Info.plist" > /dev/null

{
  echo '## ObjC 验证 App（YingxiaP0ObjC）'
  echo '- 编译通过，产物 minOS 记录：'
  echo '```text'
  minos_block "$OBJC_APP/YingxiaP0ObjC"
  echo '```'
} >> "$REPORT"

# ---------- QuickJS 引擎（批次 11a：vendor 自上游 ef0c2bc，quickjs-ng v0.17.0） ----------
QJS_DIR="Vendor/QuickJS"
QJS_SOURCES="$QJS_DIR/quickjs.c $QJS_DIR/libregexp.c $QJS_DIR/libunicode.c $QJS_DIR/dtoa.c $QJS_DIR/TVScript.c"

# iOS 交叉链接进 P1 客户端（YGScriptRuntime 引用 TVScript C 桥）
# QuickJS 引擎冒烟（宿主原生编译运行，验证引擎与 C 桥端到端）
echo "==> QuickJS 引擎冒烟（host 原生）"
clang -IVendor/QuickJS Scripts/qjs_smoke_main.c $QJS_SOURCES -o "$BUILD/qjs_smoke"
"$BUILD/qjs_smoke" >> "$BUILD/qjs_smoke.log" 2>&1 || true
SMOKE_TAIL=$(tail -2 "$BUILD/qjs_smoke.log" | tr '\n' ' ')
echo "  $SMOKE_TAIL"
{
  echo '## QuickJS 引擎冒烟（宿主原生，quickjs-ng v0.17.0）'
  echo '```text'
  cat "$BUILD/qjs_smoke.log"
  echo '```'
} >> "$REPORT"

# ---------- ObjC 桥接冒烟（批次 11a-2：YGScriptRuntime + YGScriptBridge 端到端） ----------
echo "==> ObjC 桥接冒烟（宿主原生）"
clang -fobjc-arc -framework Foundation -framework Security -framework ImageIO -framework CoreGraphics -lz \
  -IVendor/QuickJS -IVendor/QuickJS/include -ILegacy/P1Client/ObjC \
  Scripts/yg_script_smoke_main.m \
  Legacy/P1Client/ObjC/YGScriptRuntime.m Legacy/P1Client/ObjC/YGScriptBridge.m \
  Legacy/P1Client/ObjC/YGModels.m Legacy/P1Client/ObjC/YGBilibili.m \
  Legacy/P1Client/ObjC/YGMediaProxy.m \
  $QJS_SOURCES -o "$BUILD/yg_script_smoke"
"$BUILD/yg_script_smoke" >> "$BUILD/yg_script_smoke.log" 2>&1 || true
echo "  SMOKE2 结果（完整日志）:"
sed 's/^/    /' "$BUILD/yg_script_smoke.log"
{
  echo '## ObjC 桥接冒烟（YGScriptRuntime + YGScriptBridge，端到端）'
  echo '```text'
  cat "$BUILD/yg_script_smoke.log"
  echo '```'
} >> "$REPORT"

# ---------- P1 客户端（ObjC 骨架：内置 CMS 解析器 + 直连） ----------
echo "==> 编译 P1 客户端"
# 多文件编译：glob 展开 Legacy/P1Client/ObjC/*.m（含 main.m）
P1_SOURCES=$(ls Legacy/P1Client/ObjC/*.m)
set +e  # 临时关闭 errexit：编译失败也要把错误写进 report 再退出
xcrun -sdk iphoneos clang -fobjc-arc -miphoneos-version-min="${MIN_OS}" \
  -framework UIKit -framework AVKit -framework AVFoundation -framework CoreMedia \
  -framework MediaPlayer -framework Foundation \
  -framework ImageIO -framework CoreGraphics -framework Security -framework QuartzCore -lz \
  -IVendor/QuickJS -IVendor/QuickJS/include \
  ${P1_SOURCES} $QJS_SOURCES -o "$BUILD/YingxiaP1" 2>&1 | tee "$BUILD/p1-clang.log"
P1_CLANG_RC=${PIPESTATUS[0]}
set -e
# 失败时把编译器错误并入 report（CI artifact 可据此定位，无需下载 job log）
if [ "$P1_CLANG_RC" -ne 0 ]; then
  { echo '## P1 编译失败（clang 输出）'; echo '```text'; cat "$BUILD/p1-clang.log"; echo '```'; } >> "$REPORT"
  exit 1
fi

P1_APP="$BUILD/YingxiaP1.app"
mkdir -p "$P1_APP"
cp "$BUILD/YingxiaP1" "$P1_APP/YingxiaP1"
cp Legacy/P1Client/ObjC/Info.plist "$P1_APP/Info.plist"
printf 'APPL????' > "$P1_APP/PkgInfo"
# 应用图标（cfbundleIcons 声明的扁平 PNG，系统自动圆角遮罩）
cp Legacy/P1Client/ObjC/Icons/*.png "$P1_APP/"
# 内置脚本资源（批次 11b：上游 LiteSites 站点脚本 + tvbox prelude + js/lib，运行时 assetsRoot 指向此处）
cp -R Legacy/P1Client/Resources/ScriptAssets "$P1_APP/ScriptAssets"
plutil -lint "$P1_APP/Info.plist" > /dev/null

{
  echo '## P1 客户端（YingxiaP1）'
  echo '- 编译通过，产物 minOS 记录：'
  echo '```text'
  minos_block "$P1_APP/YingxiaP1"
  echo '```'
  echo '- 动态链接依赖（otool -L，应全为系统库）：'
  echo '```text'
  otool -L "$P1_APP/YingxiaP1" | sed 's/^\t//' || echo '(读取失败)'
  echo '```'
} >> "$REPORT"

# ---------- 打包未签名 IPA ----------
echo "==> 打包未签名 IPA"
mkdir -p "$BUILD/ipa-objc/Payload"
cp -R "$OBJC_APP" "$BUILD/ipa-objc/Payload/"
( cd "$BUILD/ipa-objc" && zip -qry "$BUILD/Yingxia-P0-ObjC-ios10-unsigned.ipa" Payload )

mkdir -p "$BUILD/ipa-p1/Payload"
cp -R "$P1_APP" "$BUILD/ipa-p1/Payload/"
( cd "$BUILD/ipa-p1" && zip -qry "$BUILD/Yingxia-P1-ObjC-ios10-unsigned.ipa" Payload )

{
  echo
  echo '## 交付物'
  echo '- Yingxia-P0-ObjC-ios10-unsigned.ipa：P0 回归对照包（已验证通过）。'
  echo '- Yingxia-P1-ObjC-ios10-unsigned.ipa：P1 客户端骨架（内置 CMS XML/JSON 解析器 +'
  echo '  订阅导入 + 分类/详情/播放；Tier 0 直连，服务端关闭时可用）。'
  echo
  echo '## P0 回归验证步骤（iPad mini 2 / iOS 10.3.3）'
  echo '1. 用 AltStore / Sideloadly / 爱思助手等对 IPA 重签并安装。'
  echo '2. 启动 App，确认列表页出现（安装 + 启动门槛）。'
  echo '3. 点「播放 HLS 测试流」，确认画面与声音出现（H.264 硬解播放门槛）。'
  echo
  echo '## P1 真机验证步骤（YingxiaP1）'
  echo '1. 「订阅导入」粘贴 TVBox 点播配置 URL（或「添加源」手动填 type 0/1 + API 地址）。'
  echo '2. 进入源 → 分类 → 视频 → 详情，确认归一化数据展示正常。'
  echo '3. 点剧集播放，确认画面与声音（直连链路全通）。'
  echo '4. 「设置」填 AssistServer 地址测连接（可选，验证服务端部署）。'
} >> "$REPORT"

echo "==> 完成"
ls -la "$BUILD"/*.ipa
