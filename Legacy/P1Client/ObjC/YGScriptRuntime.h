// QuickJS 脚本运行时（ObjC 包装，批次 11a 阶段 1）
// 底层 = 上游同款 quickjs-ng v0.17.0 + TVScript.c C 桥（vendor 自 ef0c2bc，保有两处上游本地修改）。
// 桥接契约：JS 侧全局函数 __host(operation, argument) 同步回调宿主；
//   - 宿主返回 nil      → JS 得到 null
//   - 返回 "\x01..."    → JS 抛 Error（消息为余串）
//   - 其余返回值        → JS 得到该字符串
// 模块加载经 __host("resolve"/"module") 完成；tv_script_module/call 自动驱动 Promise 与定时器。
// 线程约束：一个实例绑定创建它的线程（与上游 ScriptSession 一致），不要跨线程调用。

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// 宿主回调：返回 nil = JS null；以 \x01 开头 = 向 JS 抛错
typedef NSString * _Nullable (^YGScriptHostBlock)(NSString *operation, NSString *argument);

@protocol YGScriptHostAnswer;
@class YGScriptBridge;

@interface YGScriptRuntime : NSObject

/// memoryLimitMB：QuickJS 堆上限（1GB 设备建议 96–128）；stackLimitKB：栈上限（建议 1024）
- (nullable instancetype)initWithHost:(YGScriptHostBlock)host
                        memoryLimitMB:(NSUInteger)memoryLimitMB
                          stackLimitKB:(NSUInteger)stackLimitKB
                                error:(NSString * _Nullable * _Nullable)error;

/// 桥接初始化（批次 11a-2）：宿主回调转交 id<YGScriptHostAnswer>（YGScriptBridge 等），
/// 行为契约与 initWithHost 完全一致。
- (nullable instancetype)initWithBridge:(id<YGScriptHostAnswer>)bridge
                          memoryLimitMB:(NSUInteger)memoryLimitMB
                            stackLimitKB:(NSUInteger)stackLimitKB
                                  error:(NSString * _Nullable * _Nullable)error;

/// 以模块形式执行 source（支持 import/export，模块加载经宿主 resolve/module 操作）。
/// 成功返回 YES；失败经 error 带回错误描述（含 JS 异常与栈）。
- (BOOL)evalModuleNamed:(NSString *)name
                 source:(NSString *)source
         timeoutSeconds:(double)seconds
                  error:(NSString * _Nullable * _Nullable)error;

/// 求值全局表达式（Promise 会等待至超时）。返回 C 桥的 JSON 包装：
/// {"value": <结果JSON>} 或 {"error": "<消息与栈>"}；失败返回 nil。
- (nullable NSString *)callExpression:(NSString *)expression
                       timeoutSeconds:(double)seconds;

@end

NS_ASSUME_NONNULL_END
