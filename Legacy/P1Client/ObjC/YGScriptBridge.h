// 脚本宿主桥（批次 11a-2）：上游 ScriptBridge.answer 的 ObjC 转写。
// 操作面（与上游 ef0c2bc 对齐，JS 侧经全局 __host(operation, argument) 调用）：
//   log                 → NSLog
//   resolve / module    → 模块地址解析与源码加载（supplied / assets:// / http 下载+内存缓存）
//   http                → 同步 HTTP（options: url/method/headers/body/bodyBase64/timeout/
//                         redirect/cookies/binary/encoding），应答 {url,host,code,headers,content|base64,failed}
//   encode / decode     → base64 编解码（decode 支持 encoding，含 GBK 系）
//   md5                 → 十六进制 MD5
//   crypto              → {op: aes|hash|hmac|random|inflate}（pow/rsaRaw 暂不支持）
//   url                 → WHATWG 风格 URL 分解（href/protocol/host/pathname/search/hash/origin）
//   local               → 脚本持久化键值（UserDefaults）
// httpStart/httpPoll/httpCancel（异步流）与 jar cookie 隔离暂缓，脚本回退同步 http。
// 契约：answer 返回 nil（JS null）或字符串（以 \x01 开头表示向 JS 抛错）。

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// YGScriptRuntime 的宿主应答协议
@protocol YGScriptHostAnswer <NSObject>
/// 返回 nil = JS null；"\x01..." = 向 JS 抛 Error；其余 = 返回给 JS 的字符串
- (nullable NSString *)answerOperation:(NSString *)operation argument:(NSString *)argument;
@end

@interface YGScriptBridge : NSObject <YGScriptHostAnswer>

/// assets:// 模块的磁盘根目录（iOS 用 main bundle 内 ScriptAssets；原生测试用仓库相对路径）
@property (nonatomic, copy) NSString *assetsRoot;

/// 预置模块源（spider 本体等）：address → source
- (void)supplyModuleSource:(NSString *)source forAddress:(NSString *)address;

@end

NS_ASSUME_NONNULL_END
