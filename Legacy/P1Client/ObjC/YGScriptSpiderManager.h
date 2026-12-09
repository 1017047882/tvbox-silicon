// LiteSites spider 会话（批次 11b-2）：上游 ScriptSession.start(api:key:ext:) + LiteSites.swift 的 ObjC 转写。
// 映射契约（与上游 ef0c2bc 一致）：站点 api = "csp_<Class>" → sites/index.json classes[Class].script
//   → "assets://sites/<script>"（或脚本字段为 https URL 时原样使用）；ext 以 .js/.py 结尾的
//   drpy 式加载器不适用（端口无法执行 ext 脚本，保持回退语义）。
// 会话契约：boot = evalModule("assets://tvbox/prelude.js")；init = __tvbox.init({api,key,ext})
//   （ready 才算启动成功）；调用 = __tvbox.call(params)（60s 默认，Promise 由 C 桥自动驱动）。
// 内存约束（iPad mini 2 / 1GB）：QuickJS 堆上限 96MB，栈 1MB；同一 api 复用同一会话。
// 线程约束：所有方法内部串行队列承载运行时；调用方不得在主线程调用（内部会同步阻塞）。
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// 一个 LiteSites spider 会话（一个 api ↔ 一个 QuickJS 运行时 + 脚本桥）
@interface YGScriptSpiderSession : NSObject

/// 启动会话：boot prelude + __tvbox.init，失败经 error 带回（含 JS 异常描述）。
- (nullable instancetype)initWithAPI:(NSString *)api
                                 key:(NSString *)key
                                 ext:(NSString *)ext
                               error:(NSString * _Nullable * _Nullable)error;

/// 生命周期调用（上游 __tvbox.call 分发契约）：
///   home     = {}
///   category = {"t": 分类ID, "pg": 页码, "filters": 可选 JSON}
///   detail   = {"ids": ID 或 ID 数组}
///   search   = {"wd": 关键词, "pg": 页码}
///   play     = {"flag": 线路, "play": 剧集标识}
/// 返回信封：{"result": "<CatVod JSON 字符串>"} 或 {"error": ..., "errorCode": ...}；nil = 运行时不可用。
- (nullable NSDictionary *)callWithParams:(NSDictionary *)params timeoutSeconds:(double)seconds;

/// 关闭会话（释放 QuickJS 运行时；调用后本对象不可再用）
- (void)close;

@end

/// LiteSites 会话池（单例）：csp_ 类 → 启用端口脚本 → 会话复用
@interface YGScriptSpiderManager : NSObject

+ (instancetype)shared;

/// 有无启用端口：api 以 csp_ 开头、index.json 启用该类、ext 不是 .js/.py 脚本
- (BOOL)canHandleAPI:(NSString *)api ext:(nullable NSString *)ext;

/// 该 api 的端口脚本地址（assets://sites/... 或 https://...）；无启用端口返回 nil
- (nullable NSString *)scriptAddressForAPI:(NSString *)api;

/// 取（或启动）会话；同一 api 复用已有会话；启动失败返回 nil 并带 error。
- (nullable YGScriptSpiderSession *)sessionForAPI:(NSString *)api
                                              key:(NSString *)key
                                              ext:(nullable NSString *)ext
                                            error:(NSString * _Nullable * _Nullable)error;

/// 关闭并丢弃会话（端口连续失败时的释放入口）
- (void)closeSessionForAPI:(NSString *)api;

@end

NS_ASSUME_NONNULL_END
