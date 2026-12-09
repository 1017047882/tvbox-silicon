// QuickJS 运行时 ObjC 包装实现
#import "YGScriptRuntime.h"
#import "YGScriptBridge.h"
#include "TVScript.h"

#import <stdio.h>
#import <stdlib.h>
#import <string.h>

@interface YGScriptRuntime ()
@property (nonatomic, assign) TVScript *script;
@property (nonatomic, copy) YGScriptHostBlock hostBlock;
@property (nonatomic, strong) id<YGScriptHostAnswer> bridge;
@end

/// C 回调蹦床：TVScriptHost → ObjC block / 桥对象
static char *yg_host_trampoline(void *opaque, const char *operation, const char *argument) {
    YGScriptRuntime *runtime = (__bridge YGScriptRuntime *)opaque;
    NSString *op = operation ? [NSString stringWithUTF8String:operation] : @"";
    NSString *arg = argument ? [NSString stringWithUTF8String:argument] : @"";
    NSString *answer = nil;
    if (runtime.bridge != nil) {
        answer = [runtime.bridge answerOperation:op argument:arg];
    } else if (runtime.hostBlock != nil) {
        answer = runtime.hostBlock(op, arg);
    }
    if (answer == nil) return NULL; // JS null
    const char *c = answer.UTF8String;
    if (c == NULL) return NULL;
    char *out = malloc(strlen(c) + 1);
    if (out) strcpy(out, c);
    return out; // TVScript.c 负责 free
}

@implementation YGScriptRuntime

- (nullable instancetype)initWithHost:(YGScriptHostBlock)host
                        memoryLimitMB:(NSUInteger)memoryLimitMB
                          stackLimitKB:(NSUInteger)stackLimitKB
                                error:(NSString **)error {
    return [self initWithAnswerBlock:host bridge:nil memoryLimitMB:memoryLimitMB stackLimitKB:stackLimitKB error:error];
}

- (nullable instancetype)initWithBridge:(id<YGScriptHostAnswer>)bridge
                          memoryLimitMB:(NSUInteger)memoryLimitMB
                            stackLimitKB:(NSUInteger)stackLimitKB
                                  error:(NSString **)error {
    return [self initWithAnswerBlock:nil bridge:bridge memoryLimitMB:memoryLimitMB stackLimitKB:stackLimitKB error:error];
}

- (nullable instancetype)initWithAnswerBlock:(YGScriptHostBlock)host
                                      bridge:(id<YGScriptHostAnswer>)bridge
                               memoryLimitMB:(NSUInteger)memoryLimitMB
                                stackLimitKB:(NSUInteger)stackLimitKB
                                       error:(NSString **)error {
    self = [super init];
    if (self) {
        _hostBlock = [host copy];
        _bridge = bridge;
        _script = tv_script_create((__bridge void *)self,
                                   yg_host_trampoline,
                                   memoryLimitMB * 1024 * 1024,
                                   stackLimitKB * 1024);
        if (_script == NULL) {
            if (error != NULL) *error = @"QuickJS 运行时创建失败";
            return nil;
        }
    }
    return self;
}

- (BOOL)evalModuleNamed:(NSString *)name
                 source:(NSString *)source
         timeoutSeconds:(double)seconds
                  error:(NSString **)error {
    char *err = tv_script_module(_script,
                                 name.UTF8String ?: "module",
                                 source.UTF8String ?: "",
                                 seconds);
    if (err != NULL) {
        if (error != NULL) *error = [NSString stringWithUTF8String:err];
        free(err);
        return NO;
    }
    return YES;
}

- (nullable NSString *)callExpression:(NSString *)expression
                       timeoutSeconds:(double)seconds {
    char *result = tv_script_call(_script, expression.UTF8String ?: "null", seconds);
    if (result == NULL) return nil;
    NSString *json = [NSString stringWithUTF8String:result];
    free(result);
    return json;
}

- (void)dealloc {
    if (_script != NULL) {
        tv_script_free(_script);
        _script = NULL;
    }
}

@end
