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
2026-12-17 13:26:06.866 yg_script_smoke[1348:6746] [script]     at call (assets://tvbox/prelude.js:270:106)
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
## P1 编译失败（clang 输出）
```text
Legacy/P1Client/ObjC/YGDanmaku.m:215:10: warning: 'frameInterval' is deprecated: first deprecated in iOS 10.0 - preferredFramesPerSecond [-Wdeprecated-declarations]
  215 |     link.frameInterval = 2; // 30fps：A7 上足够顺滑且省电省 CPU
      |          ^
/Applications/Xcode_16.4.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS18.5.sdk/System/Library/Frameworks/QuartzCore.framework/Headers/CADisplayLink.h:78:32: note: 'frameInterval' has been explicitly marked deprecated here
   78 | @property(nonatomic) NSInteger frameInterval
      |                                ^
1 warning generated.
Legacy/P1Client/ObjC/YGDetailViewController.m:39:19: warning: designated initializer invoked a non-designated initializer [-Wobjc-designated-initializers]
   39 |     self = [super init];
      |                   ^
Legacy/P1Client/ObjC/YGDetailViewController.h:8:1: note: method marked as designated initializer of the class here
    8 | - (instancetype)initWithClient:(id<YGMediaClient>)client
      | ^
Legacy/P1Client/ObjC/YGDetailViewController.m:38:1: warning: designated initializer missing a 'super' call to a designated initializer of the super class [-Wobjc-designated-initializers]
   38 | - (instancetype)initWithClient:(id<YGMediaClient>)client itemId:(NSString *)itemId title:(NSString *)title {
      | ^
Legacy/P1Client/ObjC/YGDetailViewController.h:8:1: note: method marked as designated initializer of the class here
    8 | - (instancetype)initWithClient:(id<YGMediaClient>)client
      | ^
Legacy/P1Client/ObjC/YGDetailViewController.m:36:17: warning: method override for the designated initializer of the superclass '-initWithNibName:bundle:' not found [-Wobjc-designated-initializers]
   36 | @implementation YGDetailViewController
      |                 ^
/Applications/Xcode_16.4.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS18.5.sdk/System/Library/Frameworks/UIKit.framework/Headers/UIViewController.h:113:1: note: method marked as designated initializer of the class here
  113 | - (instancetype)initWithNibName:(nullable NSString *)nibNameOrNil bundle:(nullable NSBundle *)nibBundleOrNil NS_DESIGNATED_INITIALIZER;
      | ^
Legacy/P1Client/ObjC/YGDetailViewController.m:36:17: warning: method override for the designated initializer of the superclass '-initWithCoder:' not found [-Wobjc-designated-initializers]
   36 | @implementation YGDetailViewController
      |                 ^
/Applications/Xcode_16.4.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS18.5.sdk/System/Library/Frameworks/UIKit.framework/Headers/UIViewController.h:114:1: note: method marked as designated initializer of the class here
  114 | - (nullable instancetype)initWithCoder:(NSCoder *)coder NS_DESIGNATED_INITIALIZER;
      | ^
4 warnings generated.
Legacy/P1Client/ObjC/YGGlobalSearchViewController.m:100:19: warning: designated initializer invoked a non-designated initializer [-Wobjc-designated-initializers]
  100 |     self = [super init];
      |                   ^
Legacy/P1Client/ObjC/YGGlobalSearchViewController.h:8:1: note: method marked as designated initializer of the class here
    8 | - (instancetype)init NS_DESIGNATED_INITIALIZER;
      | ^
Legacy/P1Client/ObjC/YGGlobalSearchViewController.m:99:1: warning: designated initializer missing a 'super' call to a designated initializer of the super class [-Wobjc-designated-initializers]
   99 | - (instancetype)init {
      | ^
Legacy/P1Client/ObjC/YGGlobalSearchViewController.h:8:1: note: method marked as designated initializer of the class here
    8 | - (instancetype)init NS_DESIGNATED_INITIALIZER;
      | ^
Legacy/P1Client/ObjC/YGGlobalSearchViewController.m:97:17: warning: method override for the designated initializer of the superclass '-initWithNibName:bundle:' not found [-Wobjc-designated-initializers]
   97 | @implementation YGGlobalSearchViewController
      |                 ^
/Applications/Xcode_16.4.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS18.5.sdk/System/Library/Frameworks/UIKit.framework/Headers/UIViewController.h:113:1: note: method marked as designated initializer of the class here
  113 | - (instancetype)initWithNibName:(nullable NSString *)nibNameOrNil bundle:(nullable NSBundle *)nibBundleOrNil NS_DESIGNATED_INITIALIZER;
      | ^
3 warnings generated.
Legacy/P1Client/ObjC/YGLiveViewController.m:106:17: warning: method override for the designated initializer of the superclass '-initWithStyle:' not found [-Wobjc-designated-initializers]
  106 | @implementation YGLiveChannelsController
      |                 ^
/Applications/Xcode_16.4.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS18.5.sdk/System/Library/Frameworks/UIKit.framework/Headers/UITableViewController.h:23:1: note: method marked as designated initializer of the class here
   23 | - (instancetype)initWithStyle:(UITableViewStyle)style NS_DESIGNATED_INITIALIZER;
      | ^
Legacy/P1Client/ObjC/YGLiveViewController.m:106:17: warning: method override for the designated initializer of the superclass '-initWithNibName:bundle:' not found [-Wobjc-designated-initializers]
  106 | @implementation YGLiveChannelsController
      |                 ^
/Applications/Xcode_16.4.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS18.5.sdk/System/Library/Frameworks/UIKit.framework/Headers/UITableViewController.h:24:1: note: method marked as designated initializer of the class here
   24 | - (instancetype)initWithNibName:(nullable NSString *)nibNameOrNil bundle:(nullable NSBundle *)nibBundleOrNil NS_DESIGNATED_INITIALIZER;
      | ^
Legacy/P1Client/ObjC/YGLiveViewController.m:106:17: warning: method override for the designated initializer of the superclass '-initWithCoder:' not found [-Wobjc-designated-initializers]
  106 | @implementation YGLiveChannelsController
      |                 ^
/Applications/Xcode_16.4.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS18.5.sdk/System/Library/Frameworks/UIKit.framework/Headers/UITableViewController.h:25:1: note: method marked as designated initializer of the class here
   25 | - (nullable instancetype)initWithCoder:(NSCoder *)coder NS_DESIGNATED_INITIALIZER;
      | ^
3 warnings generated.
Legacy/P1Client/ObjC/YGProgramGuideViewController.m:16:17: warning: method override for the designated initializer of the superclass '-initWithStyle:' not found [-Wobjc-designated-initializers]
   16 | @implementation YGProgramGuideViewController
      |                 ^
/Applications/Xcode_16.4.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS18.5.sdk/System/Library/Frameworks/UIKit.framework/Headers/UITableViewController.h:23:1: note: method marked as designated initializer of the class here
   23 | - (instancetype)initWithStyle:(UITableViewStyle)style NS_DESIGNATED_INITIALIZER;
      | ^
Legacy/P1Client/ObjC/YGProgramGuideViewController.m:16:17: warning: method override for the designated initializer of the superclass '-initWithNibName:bundle:' not found [-Wobjc-designated-initializers]
   16 | @implementation YGProgramGuideViewController
      |                 ^
/Applications/Xcode_16.4.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS18.5.sdk/System/Library/Frameworks/UIKit.framework/Headers/UITableViewController.h:24:1: note: method marked as designated initializer of the class here
   24 | - (instancetype)initWithNibName:(nullable NSString *)nibNameOrNil bundle:(nullable NSBundle *)nibBundleOrNil NS_DESIGNATED_INITIALIZER;
      | ^
2 warnings generated.
Legacy/P1Client/ObjC/YGSourceViewController.m:417:19: warning: designated initializer invoked a non-designated initializer [-Wobjc-designated-initializers]
  417 |     self = [super init];
      |                   ^
Legacy/P1Client/ObjC/YGSourceViewController.h:14:1: note: method marked as designated initializer of the class here
   14 | - (instancetype)initWithSource:(YGSource *)source NS_DESIGNATED_INITIALIZER;
      | ^
Legacy/P1Client/ObjC/YGSourceViewController.m:416:1: warning: designated initializer missing a 'super' call to a designated initializer of the super class [-Wobjc-designated-initializers]
  416 | - (instancetype)initWithSource:(YGSource *)source {
      | ^
Legacy/P1Client/ObjC/YGSourceViewController.h:14:1: note: method marked as designated initializer of the class here
   14 | - (instancetype)initWithSource:(YGSource *)source NS_DESIGNATED_INITIALIZER;
      | ^
Legacy/P1Client/ObjC/YGSourceViewController.m:414:17: warning: method override for the designated initializer of the superclass '-initWithNibName:bundle:' not found [-Wobjc-designated-initializers]
  414 | @implementation YGBrowseViewController
      |                 ^
/Applications/Xcode_16.4.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS18.5.sdk/System/Library/Frameworks/UIKit.framework/Headers/UIViewController.h:113:1: note: method marked as designated initializer of the class here
  113 | - (instancetype)initWithNibName:(nullable NSString *)nibNameOrNil bundle:(nullable NSBundle *)nibBundleOrNil NS_DESIGNATED_INITIALIZER;
      | ^
Legacy/P1Client/ObjC/YGSourceViewController.m:414:17: warning: method override for the designated initializer of the superclass '-initWithCoder:' not found [-Wobjc-designated-initializers]
  414 | @implementation YGBrowseViewController
      |                 ^
/Applications/Xcode_16.4.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS18.5.sdk/System/Library/Frameworks/UIKit.framework/Headers/UIViewController.h:114:1: note: method marked as designated initializer of the class here
  114 | - (nullable instancetype)initWithCoder:(NSCoder *)coder NS_DESIGNATED_INITIALIZER;
      | ^
Legacy/P1Client/ObjC/YGSourceViewController.m:598:17: warning: method override for the designated initializer of the superclass '-initWithCollectionViewLayout:' not found [-Wobjc-designated-initializers]
  598 | @implementation YGVideoListViewController
      |                 ^
/Applications/Xcode_16.4.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS18.5.sdk/System/Library/Frameworks/UIKit.framework/Headers/UICollectionViewController.h:21:1: note: method marked as designated initializer of the class here
   21 | - (instancetype)initWithCollectionViewLayout:(UICollectionViewLayout *)layout NS_DESIGNATED_INITIALIZER;
      | ^
Legacy/P1Client/ObjC/YGSourceViewController.m:598:17: warning: method override for the designated initializer of the superclass '-initWithNibName:bundle:' not found [-Wobjc-designated-initializers]
  598 | @implementation YGVideoListViewController
      |                 ^
/Applications/Xcode_16.4.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS18.5.sdk/System/Library/Frameworks/UIKit.framework/Headers/UICollectionViewController.h:22:1: note: method marked as designated initializer of the class here
   22 | - (instancetype)initWithNibName:(nullable NSString *)nibNameOrNil bundle:(nullable NSBundle *)nibBundleOrNil NS_DESIGNATED_INITIALIZER;
      | ^
Legacy/P1Client/ObjC/YGSourceViewController.m:598:17: warning: method override for the designated initializer of the superclass '-initWithCoder:' not found [-Wobjc-designated-initializers]
  598 | @implementation YGVideoListViewController
      |                 ^
/Applications/Xcode_16.4.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS18.5.sdk/System/Library/Frameworks/UIKit.framework/Headers/UICollectionViewController.h:23:1: note: method marked as designated initializer of the class here
   23 | - (nullable instancetype)initWithCoder:(NSCoder *)coder NS_DESIGNATED_INITIALIZER;
      | ^
7 warnings generated.
Legacy/P1Client/ObjC/YGTheme.m:70:15: warning: 'appearanceWhenContainedIn:' is deprecated: first deprecated in iOS 9.0 [-Wdeprecated-declarations]
   70 |     [[UILabel appearanceWhenContainedIn:[UITableViewCell class], nil]
      |               ^~~~~~~~~~~~~~~~~~~~~~~~~
      |               appearanceWhenContainedInInstancesOfClasses
/Applications/Xcode_16.4.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS18.5.sdk/System/Library/Frameworks/UIKit.framework/Headers/UIAppearance.h:46:1: note: 'appearanceWhenContainedIn:' has been explicitly marked deprecated here
   46 | + (instancetype)appearanceWhenContainedIn:(nullable Class <UIAppearanceContainer>)ContainerClass, ... NS_REQUIRES_NIL_TERMINATION API_DEPRECATED_WITH_REPLACEMENT("appearanceWhenContainedInInstancesOfClasses:", ios(5.0, 9.0)) API_UNAVAILABLE(tvos) API_UNAVAILABLE(visionos, watchos);
      | ^
Legacy/P1Client/ObjC/YGTheme.m:72:15: warning: 'appearanceWhenContainedIn:' is deprecated: first deprecated in iOS 9.0 [-Wdeprecated-declarations]
   72 |     [[UILabel appearanceWhenContainedIn:[UITableViewHeaderFooterView class], nil]
      |               ^~~~~~~~~~~~~~~~~~~~~~~~~
      |               appearanceWhenContainedInInstancesOfClasses
/Applications/Xcode_16.4.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS18.5.sdk/System/Library/Frameworks/UIKit.framework/Headers/UIAppearance.h:46:1: note: 'appearanceWhenContainedIn:' has been explicitly marked deprecated here
   46 | + (instancetype)appearanceWhenContainedIn:(nullable Class <UIAppearanceContainer>)ContainerClass, ... NS_REQUIRES_NIL_TERMINATION API_DEPRECATED_WITH_REPLACEMENT("appearanceWhenContainedInInstancesOfClasses:", ios(5.0, 9.0)) API_UNAVAILABLE(tvos) API_UNAVAILABLE(visionos, watchos);
      | ^
2 warnings generated.
Undefined symbols for architecture arm64:
  "_CACurrentMediaTime", referenced from:
      -[YGDanmakuEngine startDisplayLinkIfNeeded] in YGDanmaku-36d230.o
  "_OBJC_CLASS_$_CADisplayLink", referenced from:
       in YGDanmaku-36d230.o
ld: symbol(s) not found for architecture arm64
clang: error: linker command failed with exit code 1 (use -v to see invocation)
```
