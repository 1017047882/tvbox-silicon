# iOS 10.3 验证包构建报告

- Xcode: Xcode 16.4
- iPhoneOS SDK: 18.5
- 编译目标: arm64-apple-ios10.3

## ObjC 验证 App（YingxiaP0ObjC）
- 编译通过，产物 minOS 记录：
```text
      cmd LC_VERSION_MIN_IPHONEOS
  cmdsize 16
  version 10.3
      sdk 18.5
Load command 10
```
## QuickJS 引擎冒烟（宿主原生，quickjs-ng v0.17.0）
```text
SMOKE RESULT: {"value":"{\"ok\":42,\"r\":\"echo:kp-yingxia-quickjs-smoke\"}"}
SMOKE PASS
```
## ObjC 桥接冒烟（YGScriptRuntime + YGScriptBridge，端到端）
```text
2026-12-17 15:09:13.522 yg_script_smoke[1244:6420] [script]     at call (assets://tvbox/prelude.js:270:106)
    at <eval> (<call>:1:8)
PASS  evalModule(main + import test://lib.js)
PASS  callExpression 返回 {"value":...} 包装
PASS  结果 JSON 可解析
PASS  模块 import（add(42, 8) = 50）
PASS  encode('你好') = 5L2g5aW9
PASS  decode 还原 '你好'
PASS  md5('abc')
PASS  crypto sha256('abc')
PASS  crypto aes 加解密往返
PASS  url host 含端口
PASS  url pathname
PASS  url search
PASS  url hash
PASS  local set/get
PASS  http 应答含 code 字段（形状契约，网络失败不判失败）
PASS  evalModule 真实 prelude.js（TVBox 脚本环境）
PASS  __tvbox.call({}) 未 init 返回错误信封（prelude 生命周期契约）
PASS  循环引用对象序列化断环（JSON 输出含 [Circular] 且无 error）
PASS  BigInt 序列化转字符串（不再抛 TypeError）
PASS  undefined 返回显式报错（不再静默吞成空对象）
PASS  getter 递归属性被跳过（不再 Maximum call stack size exceeded）
PASS  toJSON 自递归被忽略（直接序列化自有数据属性）
PASS  深度嵌套被有界截断（MaxDepth 而非栈溢出）
PASS  evalModule 真站点 Auete.js（import ./_lite.js + 内置 lib 链路）
PASS  WBI 签名（wts + w_rid，共 105 字符）
PASS  B 站热门形状（list 条目 5）
PASS  测试服务器启动
PASS  代理 baseURL 启动且幂等
PASS  proxyURLFor 无效目标返回 nil + error
PASS  proxyURLFor 生成 t/h/s 签名 URL
PASS  代理 GET 200：256 字节逐字节保真
PASS  自定义头（UA）转发到上游
PASS  代理 Range 206：bytes=100-109 切片保真
PASS  篡改签名被拒（403）

0 failure(s)
```
## P1 客户端（YingxiaP1）
- 编译通过，产物 minOS 记录：
```text
      cmd LC_VERSION_MIN_IPHONEOS
  cmdsize 16
  version 10.3
      sdk 18.5
Load command 10
```
- 动态链接依赖（otool -L，应全为系统库）：
```text
/Users/runner/work/tvbox-silicon/tvbox-silicon/build/ios10-probe/YingxiaP1.app/YingxiaP1:
/System/Library/Frameworks/UIKit.framework/UIKit (compatibility version 1.0.0, current version 8506.1.101)
/System/Library/Frameworks/AVKit.framework/AVKit (compatibility version 1.0.0, current version 1.0.0)
/System/Library/Frameworks/AVFoundation.framework/AVFoundation (compatibility version 1.0.0, current version 2.0.0)
/System/Library/Frameworks/CoreMedia.framework/CoreMedia (compatibility version 1.0.0, current version 3225.7.1)
/System/Library/Frameworks/MediaPlayer.framework/MediaPlayer (compatibility version 1.0.0, current version 1.0.0)
/System/Library/Frameworks/Foundation.framework/Foundation (compatibility version 300.0.0, current version 3502.0.0)
/System/Library/Frameworks/ImageIO.framework/ImageIO (compatibility version 1.0.0, current version 1.0.0)
/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics (compatibility version 64.0.0, current version 1889.5.3)
/System/Library/Frameworks/Security.framework/Security (compatibility version 1.0.0, current version 61439.122.1)
/System/Library/Frameworks/QuartzCore.framework/QuartzCore (compatibility version 1.2.0, current version 1.11.0)
/usr/lib/libz.1.dylib (compatibility version 1.0.0, current version 1.2.12)
/usr/lib/libobjc.A.dylib (compatibility version 1.0.0, current version 228.0.0)
/usr/lib/libSystem.B.dylib (compatibility version 1.0.0, current version 1351.0.0)
/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation (compatibility version 150.0.0, current version 3502.0.0)
```

## 交付物
- Yingxia-P0-ObjC-ios10-unsigned.ipa：P0 回归对照包（已验证通过）。
- Yingxia-P1-ObjC-ios10-unsigned.ipa：P1 客户端骨架（内置 CMS XML/JSON 解析器 +
  订阅导入 + 分类/详情/播放；Tier 0 直连，服务端关闭时可用）。

## P0 回归验证步骤（iPad mini 2 / iOS 10.3.3）
1. 用 AltStore / Sideloadly / 爱思助手等对 IPA 重签并安装。
2. 启动 App，确认列表页出现（安装 + 启动门槛）。
3. 点「播放 HLS 测试流」，确认画面与声音出现（H.264 硬解播放门槛）。

## P1 真机验证步骤（YingxiaP1）
1. 「订阅导入」粘贴 TVBox 点播配置 URL（或「添加源」手动填 type 0/1 + API 地址）。
2. 进入源 → 分类 → 视频 → 详情，确认归一化数据展示正常。
3. 点剧集播放，确认画面与声音（直连链路全通）。
4. 「设置」填 AssistServer 地址测连接（可选，验证服务端部署）。
