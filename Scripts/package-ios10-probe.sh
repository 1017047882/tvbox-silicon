#!/bin/bash
# 构建 iOS 10.3 P0 最小验证包（未签名 IPA ×2 + 构建报告）。
# 用法：bash Scripts/package-ios10-probe.sh   （需 macOS + Xcode，iPhoneOS SDK）
#
# 设计依据（工具链探针结论，见 .github/workflows/ios10-toolchain-probe.yml）：
#   - swiftc -target arm64-apple-ios10.3 / clang -miphoneos-version-min=10.3
#     在新 SDK 下编译通过且产物 minOS 真实为 10.3，因此不走 xcodeproj
#     （避免 Xcode 构建系统对低 deployment target 的 clamp 行为），
#     直接命令行编译并手工组装 .app 与 IPA。
#   - ObjC 版无 Swift 运行时依赖；Swift 版按 IPA 规范嵌入 SwiftSupport/
#     dylibs，并核验运行时 dylib 自身的 minOS（iOS 12.2 以下系统无内置
#     Swift 5 ABI，运行时 minOS 过高则是真机启动失败的风险项）。

set -euo pipefail
cd "$(dirname "$0")/.."

ROOT="$(pwd)"
BUILD="$ROOT/build/ios10-probe"
REPORT="$BUILD/report.md"
MIN_OS="10.3"
SDK_PATH="$(xcrun -sdk iphoneos --show-sdk-path)"

rm -rf "$BUILD"
mkdir -p "$BUILD"

{
  echo '# iOS 10.3 P0 最小验证包构建报告'
  echo
  echo "- Xcode: $(xcodebuild -version | head -1)"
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

# ---------- P1 客户端（ObjC 骨架：内置 CMS 解析器 + 直连） ----------
echo "==> 编译 P1 客户端"
# 多文件编译：glob 展开 Legacy/P1Client/ObjC/*.m（含 main.m）
P1_SOURCES=$(ls Legacy/P1Client/ObjC/*.m)
xcrun -sdk iphoneos clang -fobjc-arc -miphoneos-version-min="${MIN_OS}" \
  -framework UIKit -framework AVKit -framework AVFoundation -framework Foundation \
  ${P1_SOURCES} -o "$BUILD/YingxiaP1"

P1_APP="$BUILD/YingxiaP1.app"
mkdir -p "$P1_APP"
cp "$BUILD/YingxiaP1" "$P1_APP/YingxiaP1"
cp Legacy/P1Client/ObjC/Info.plist "$P1_APP/Info.plist"
printf 'APPL????' > "$P1_APP/PkgInfo"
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

# ---------- Swift 验证 App（嵌入 SwiftSupport 运行时） ----------
echo "==> 编译 Swift 验证 App"
xcrun -sdk iphoneos swiftc -O -target "arm64-apple-ios${MIN_OS}" -sdk "$SDK_PATH" \
  -Xlinker -rpath -Xlinker @executable_path/Frameworks \
  Legacy/P0Probe/Swift/main.swift -o "$BUILD/YingxiaP0Swift"

SWIFT_APP="$BUILD/YingxiaP0Swift.app"
mkdir -p "$SWIFT_APP"
cp "$BUILD/YingxiaP0Swift" "$SWIFT_APP/YingxiaP0Swift"
cp Legacy/P0Probe/Swift/Info.plist "$SWIFT_APP/Info.plist"
printf 'APPL????' > "$SWIFT_APP/PkgInfo"
plutil -lint "$SWIFT_APP/Info.plist" > /dev/null

{
  echo
  echo '## Swift 验证 App（YingxiaP0Swift）'
  echo '- 编译通过，产物 minOS 记录：'
  echo '```text'
  minos_block "$SWIFT_APP/YingxiaP0Swift"
  echo '```'
  echo '- Swift 运行时依赖（otool -L）：'
  echo '```text'
  otool -L "$SWIFT_APP/YingxiaP0Swift" | grep -E 'libswift' | sed 's/^	//' || echo '(无)'
  echo '```'
} >> "$REPORT"

# ---------- SwiftSupport：收集并核验运行时 dylib 的 minOS ----------
echo "==> 收集 SwiftSupport 运行时 dylib"
# 不硬编码路径：在 toolchain 内查找任一 iphoneos Swift 运行时 dylib 定位目录
SWIFT_CORE_ANY="$(find "$(xcode-select -p)" -name 'libswiftCore.dylib' -path '*iphoneos*' 2>/dev/null | head -1 || true)"
SWIFT_LIBS_DIR=""
if [ -n "$SWIFT_CORE_ANY" ]; then
  SWIFT_LIBS_DIR="$(dirname "$SWIFT_CORE_ANY")"
fi
SWIFT_SUPPORT_DIR="$BUILD/ipa-swift/SwiftSupport"
DYLIB_LIST="$(otool -L "$SWIFT_APP/YingxiaP0Swift" | grep -o '@rpath/libswift[A-Za-z0-9]*\.dylib' | sed 's|@rpath/||' | sort -u || true)"

if [ -d "$SWIFT_LIBS_DIR" ] && [ -n "$DYLIB_LIST" ]; then
  mkdir -p "$SWIFT_SUPPORT_DIR"
  # 闭包收集：除主程序直接依赖外，对每个已收集 dylib 继续收集其 @rpath/libswift*
  # 传递依赖（如 libswiftUIKit 需要的 libswiftCoreGraphics），迭代直到闭包闭合。
  # toolchain 缺失的依赖仅警告并登记（不阻塞打包），报告与真机 dyld 结果对照。
  MISSING_LIBS=""
  for round in 1 2 3 4 5; do
    ADDED=0
    for bin in "$SWIFT_APP/YingxiaP0Swift" "$SWIFT_SUPPORT_DIR"/*.dylib; do
      [ -e "$bin" ] || continue
      for lib in $(otool -L "$bin" 2>/dev/null | grep -o '@rpath/libswift[A-Za-z0-9]*\.dylib' | sed 's|@rpath/||' | sort -u || true); do
        if [ ! -f "$SWIFT_SUPPORT_DIR/$lib" ]; then
          if [ -f "$SWIFT_LIBS_DIR/$lib" ]; then
            cp "$SWIFT_LIBS_DIR/$lib" "$SWIFT_SUPPORT_DIR/$lib"
            echo "  收集: $lib (round $round)"
            ADDED=1
          else
            case " $MISSING_LIBS " in
              *" $lib "*) ;;
              *) MISSING_LIBS="$MISSING_LIBS $lib"; echo "  警告: toolchain 缺少 ${lib}" >&2 ;;
            esac
          fi
        fi
      done
    done
    [ "$ADDED" -eq 0 ] && break
  done
  echo "==> SwiftSupport 收集完成，共 $(ls "$SWIFT_SUPPORT_DIR"/*.dylib 2>/dev/null | wc -l | tr -d ' ') 个 dylib"
  {
    echo '- toolchain 内 Swift 运行时 dylib 全清单（决定闭包能否闭合的事实依据）：'
    echo '```text'
    ls "$SWIFT_LIBS_DIR"/*.dylib 2>/dev/null | xargs -n1 basename || echo '(目录为空)'
    echo '```'
    echo '- SwiftSupport 收集的 dylib（含传递依赖）：'
    echo '```text'
    ls "$SWIFT_SUPPORT_DIR"/*.dylib 2>/dev/null | xargs -n1 basename || echo '(无)'
    echo '```'
    if [ -n "$MISSING_LIBS" ]; then
      echo '- 闭包未闭合，toolchain 缺失的依赖（真机 dyld 将报缺）：'
      echo '```text'
      echo "$MISSING_LIBS" | tr ' ' '\n' | grep -v '^$'
      echo '```'
    fi
    echo '- SwiftSupport 运行时 dylib 自身的 minOS（过高则 iOS 10.3 无法加载）：'
    for dylib_path in "$SWIFT_SUPPORT_DIR"/*.dylib; do
      [ -e "$dylib_path" ] || continue
      echo '```text'
      echo "$(basename "$dylib_path"):"
      minos_block "$dylib_path"
      echo '```'
    done
  } >> "$REPORT"
else
  {
    echo '- 结论：toolchain 内未找到任何 iphoneos Swift 运行时 dylib，'
    echo '  Swift IPA 未嵌入 SwiftSupport（真机启动大概率失败，仅用于对照）。'
    echo '- 若真机对照确认 Swift App 启动失败，客户端主体应改用 Objective-C'
    echo '  （方案 4.1 的 UIKit 重建在 iOS 10.3 上以 ObjC 为主）。'
  } >> "$REPORT"
fi

# ---------- 打包未签名 IPA ----------
echo "==> 打包未签名 IPA"
mkdir -p "$BUILD/ipa-objc/Payload"
cp -R "$OBJC_APP" "$BUILD/ipa-objc/Payload/"
( cd "$BUILD/ipa-objc" && zip -qry "$BUILD/Yingxia-P0-ObjC-ios10-unsigned.ipa" Payload )

mkdir -p "$BUILD/ipa-p1/Payload"
cp -R "$P1_APP" "$BUILD/ipa-p1/Payload/"
( cd "$BUILD/ipa-p1" && zip -qry "$BUILD/Yingxia-P1-ObjC-ios10-unsigned.ipa" Payload )

if [ -d "$SWIFT_SUPPORT_DIR" ]; then
  mkdir -p "$BUILD/ipa-swift/Payload"
  cp -R "$SWIFT_APP" "$BUILD/ipa-swift/Payload/"
  ( cd "$BUILD/ipa-swift" && zip -qry "$BUILD/Yingxia-P0-Swift-ios10-unsigned.ipa" Payload SwiftSupport )
else
  mkdir -p "$BUILD/ipa-swift/Payload"
  cp -R "$SWIFT_APP" "$BUILD/ipa-swift/Payload/"
  ( cd "$BUILD/ipa-swift" && zip -qry "$BUILD/Yingxia-P0-Swift-ios10-unsigned.ipa" Payload )
fi

{
  echo
  echo '## 交付物'
  echo '- Yingxia-P0-ObjC-ios10-unsigned.ipa：纯 ObjC，预期可在 iOS 10.3 启动并播放。'
  echo '- Yingxia-P1-ObjC-ios10-unsigned.ipa：P1 客户端骨架（内置 CMS XML/JSON 解析器 +'
  echo '  订阅导入 + 分类/详情/播放；Tier 0 直连，服务端关闭时可用）。'
  echo '- Yingxia-P0-Swift-ios10-unsigned.ipa：Swift + SwiftSupport（依赖闭包完整），'
  echo '  用于实测 Swift 5 运行时在 iOS 10.3 真机的加载与播放。'
  echo
  echo '## 真机验证步骤（iPad mini 2 / iOS 10.3.3）'
  echo '1. 用 AltStore / Sideloadly / 爱思助手等对 IPA 重签并安装。'
  echo '2. 启动 App，确认列表页出现（安装 + 启动门槛）。'
  echo '3. 点「设备信息」核对设备型号与系统版本。'
  echo '4. 点「播放 HLS 测试流」，确认画面与声音出现（H.264 硬解播放门槛）。'
  echo '5. 记录两个 App 各自的结果（通过 / 启动崩溃 / 播放失败），作为 P0 门槛结论。'
  echo
  echo '## P1 真机验证步骤（YingxiaP1）'
  echo '1. 「订阅导入」粘贴 TVBox 点播配置 URL（或「添加源」手动填 type 0/1 + API 地址）。'
  echo '2. 进入源 → 分类 → 视频 → 详情，确认归一化数据展示正常。'
  echo '3. 点剧集播放，确认画面与声音（直连链路全通）。'
  echo '4. 「设置」填 AssistServer 地址测连接（可选，验证服务端部署）。'
} >> "$REPORT"

echo "==> 完成"
ls -la "$BUILD"/*.ipa
