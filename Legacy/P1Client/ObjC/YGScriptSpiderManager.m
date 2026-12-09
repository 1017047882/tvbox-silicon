// LiteSites spider 会话实现（上游 ScriptSession / ScriptRuntime.evaluate / LiteSites.swift 转写）
#import "YGScriptSpiderManager.h"
#import "YGScriptRuntime.h"
#import "YGScriptBridge.h"

#import <dlfcn.h>

#pragma mark - 会话

@interface YGScriptSpiderSession ()
@property (nonatomic, copy) NSString *api;
@property (nonatomic, strong) dispatch_queue_t queue;      ///< 运行时承载队列（串行）
@property (nonatomic, strong) YGScriptBridge *bridge;
@property (nonatomic, strong) YGScriptRuntime *runtime;
@property (nonatomic, assign, getter=isClosed) BOOL closed;
@end

@implementation YGScriptSpiderSession

/// bundle 内置脚本资源根（打包脚本把 ScriptAssets 拷入 .app 根）
static NSString *YGScriptAssetsRoot(void) {
    static NSString *root;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        root = [[[NSBundle mainBundle] resourcePath] stringByAppendingPathComponent:@"ScriptAssets"];
    });
    return root;
}

- (nullable instancetype)initWithAPI:(NSString *)api
                                 key:(NSString *)key
                                 ext:(NSString *)ext
                               error:(NSString **)error {
    self = [super init];
    if (self) {
        _api = [api copy];
        _queue = dispatch_queue_create("yg.spider.session", DISPATCH_QUEUE_SERIAL);
        __weak typeof(self) weakSelf = self;
        NSString *startError = [self runOnQueue:^NSString *{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (strongSelf == nil) return @"会话已失效";
            return [strongSelf bootWithAPI:api key:key ext:ext];
        }];
        if (startError != nil) {
            if (error != NULL) *error = startError;
            return nil;
        }
    }
    return self;
}

/// 队列内执行；返回 nil = 成功，否则为错误描述
- (NSString *)runOnQueue:(NSString *(^)(void))work {
    if (self.isClosed) return @"会话已关闭";
    __block NSString *failure = nil;
    dispatch_sync(self.queue, ^{
        failure = work();
    });
    return failure;
}

/// boot：创建桥 + 运行时 + evalModule prelude + __tvbox.init（上游 boot + start 组装）
- (NSString *)bootWithAPI:(NSString *)api key:(NSString *)key ext:(NSString *)ext {
    self.bridge = [[YGScriptBridge alloc] init];
    self.bridge.assetsRoot = YGScriptAssetsRoot();

    NSError *initError = nil;
    self.runtime = [[YGScriptRuntime alloc] initWithBridge:self.bridge
                                             memoryLimitMB:96   // 1GB 设备上限（堆 96MB）
                                              stackLimitKB:1024
                                                     error:&initError];
    if (self.runtime == nil) return initError.localizedDescription ?: @"QuickJS 运行时创建失败";

    // prelude（与上游一致：模块名 assets://tvbox/prelude.js，60s 上限）
    NSString *preludePath = [YGScriptAssetsRoot() stringByAppendingPathComponent:@"tvbox/prelude.js"];
    NSString *prelude = [NSString stringWithContentsOfFile:preludePath encoding:NSUTF8StringEncoding error:NULL];
    if (prelude.length == 0) return @"内置脚本环境缺失（tvbox/prelude.js）";
    NSError *evalError = nil;
    if (![self.runtime evalModuleNamed:@"assets://tvbox/prelude.js" source:prelude
                        timeoutSeconds:60 error:&evalError]) {
        return [NSString stringWithFormat:@"脚本环境启动失败：%@", evalError.localizedDescription ?: @""];
    }

    // __tvbox.init({api, key, ext}) → {ready:true} 或 {error}
    NSDictionary *input = @{ @"api": api ?: @"", @"key": key ?: @"", @"ext": ext ?: @"" };
    NSData *data = [NSJSONSerialization dataWithJSONObject:input options:0 error:NULL];
    NSString *json = data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : @"{}";
    NSDictionary *envelope = [self evaluateExpression:[NSString stringWithFormat:@"__tvbox.init(%@)", json]
                                       timeoutSeconds:60];
    if (envelope == nil) return @"脚本运行时不可用";
    if (envelope[@"ready"] != nil) return nil; // 成功
    return envelope[@"error"] ?: @"脚本未就绪";
}

/// 队列内求值：callExpression → {"value": ...} / {"error": ...} 包装
- (NSDictionary *)evaluateExpression:(NSString *)expression timeoutSeconds:(double)seconds {
    NSString *callJSON = [self.runtime callExpression:expression timeoutSeconds:seconds];
    if (callJSON.length == 0) return nil;
    NSDictionary *outer = [NSJSONSerialization JSONObjectWithData:[callJSON dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL];
    id value = outer[@"value"];
    if ([value isKindOfClass:[NSDictionary class]]) return value;
    if ([value isKindOfClass:[NSString class]]) {
        return [NSJSONSerialization JSONObjectWithData:[value dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL];
    }
    return outer[@"error"] != nil ? @{ @"error": outer[@"error"] } : nil;
}

- (nullable NSDictionary *)callWithParams:(NSDictionary *)params timeoutSeconds:(double)seconds {
    if (self.isClosed) return nil;
    NSData *data = [NSJSONSerialization dataWithJSONObject:params ?: @{} options:0 error:NULL];
    NSString *json = data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : @"{}";
    __block NSDictionary *answer = nil;
    dispatch_sync(self.queue, ^{
        if (self.isClosed) return;
        answer = [self evaluateExpression:[NSString stringWithFormat:@"__tvbox.call(%@)", json]
                           timeoutSeconds:seconds];
    });
    return answer;
}

- (void)close {
    dispatch_sync(self.queue, ^{
        self.closed = YES;
        self.runtime = nil; // dealloc → tv_script_free（队列线程，与创建线程一致）
        self.bridge = nil;
    });
}

@end

#pragma mark - 会话池

@interface YGScriptSpiderManager ()
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSDictionary *> *classes; ///< 类名 → {script}
@property (nonatomic, strong) NSMutableDictionary<NSString *, YGScriptSpiderSession *> *sessions;
@end

@implementation YGScriptSpiderManager

+ (instancetype)shared {
    static YGScriptSpiderManager *manager;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ manager = [[YGScriptSpiderManager alloc] init]; });
    return manager;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _classes = [NSMutableDictionary dictionary];
        _sessions = [NSMutableDictionary dictionary];
        // sites/index.json：{classes: {类名: {script}}}
        NSString *root = [[[NSBundle mainBundle] resourcePath] stringByAppendingPathComponent:@"ScriptAssets"];
        NSString *indexPath = [root stringByAppendingPathComponent:@"sites/index.json"];
        NSData *data = [NSData dataWithContentsOfFile:indexPath];
        NSDictionary *index = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
        NSDictionary *classes = [index isKindOfClass:[NSDictionary class]] ? index[@"classes"] : nil;
        if ([classes isKindOfClass:[NSDictionary class]]) {
            self.classes = [NSMutableDictionary dictionaryWithDictionary:classes];
        }
    }
    return self;
}

- (BOOL)canHandleAPI:(NSString *)api ext:(NSString * _Nullable)ext {
    if (![api hasPrefix:@"csp_"]) return NO;
    // ext 为脚本（drpy 式 csp_ 加载器）不适用端口（上游 extIsScript）
    NSString *trimmed = [ext stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] ?: @"";
    if (trimmed.length && ![trimmed hasPrefix:@"{"]) {
        NSString *path = [[trimmed componentsSeparatedByString:@"?"] firstObject] ?: trimmed;
        if ([path.lowercaseString hasSuffix:@".js"] || [path.lowercaseString hasSuffix:@".py"]) return NO;
    }
    return [self scriptAddressForAPI:api] != nil;
}

- (nullable NSString *)scriptAddressForAPI:(NSString *)api {
    if (![api isKindOfClass:[NSString class]] || ![api hasPrefix:@"csp_"]) return nil;
    NSDictionary *entry = self.classes[[api substringFromIndex:4]];
    NSString *script = [entry isKindOfClass:[NSDictionary class]] ? entry[@"script"] : nil;
    if (![script isKindOfClass:[NSString class]] || script.length == 0) return nil;
    if ([script hasPrefix:@"https://"]) return script;
    return [@"assets://sites/" stringByAppendingString:script];
}

- (nullable YGScriptSpiderSession *)sessionForAPI:(NSString *)api
                                              key:(NSString *)key
                                              ext:(NSString * _Nullable)ext
                                            error:(NSString **)error {
    if (![self canHandleAPI:api ext:ext]) {
        if (error != NULL) *error = @"该源无内置端口";
        return nil;
    }
    YGScriptSpiderSession *existing = self.sessions[api];
    if (existing != nil) return existing;
    NSString *script = [self scriptAddressForAPI:api];
    YGScriptSpiderSession *session = [[YGScriptSpiderSession alloc] initWithAPI:script key:key ext:ext ?: @"" error:error];
    if (session != nil) self.sessions[api] = session;
    return session;
}

- (void)closeSessionForAPI:(NSString *)api {
    YGScriptSpiderSession *session = self.sessions[api];
    if (session != nil) {
        [self.sessions removeObjectForKey:api];
        [session close];
    }
}

@end
