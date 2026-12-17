#include "include/TVScript.h"
#include "quickjs.h"
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include <stdatomic.h>
#include <stdbool.h>

struct TVScriptCancellation { atomic_bool cancelled; atomic_uint owners; };
TVScriptCancellation *tv_script_cancellation_create(void) {
    TVScriptCancellation *token = calloc(1, sizeof(TVScriptCancellation));
    if (token) {
        atomic_init(&token->cancelled, false);
        atomic_init(&token->owners, 1);
    }
    return token;
}
void tv_script_cancellation_cancel(TVScriptCancellation *token) { if (token) atomic_store(&token->cancelled, true); }
bool tv_script_cancellation_is_cancelled(const TVScriptCancellation *token) { return token && atomic_load(&token->cancelled); }
void tv_script_cancellation_free(TVScriptCancellation *token) {
    if (token && atomic_fetch_sub(&token->owners, 1) == 1) free(token);
}

struct TVScript {
    JSRuntime *runtime;
    JSContext *context;
    void *opaque;
    TVScriptHost host;
    double deadline;
    TVScriptCancellation *cancellation;
    uint64_t job_scope;
    JSValue timer_scope;
};

static double now_seconds(void) {
    struct timespec time;
    clock_gettime(CLOCK_MONOTONIC, &time);
    return (double)time.tv_sec + (double)time.tv_nsec / 1e9;
}

static int interrupt(JSRuntime *runtime, void *opaque) {
    TVScript *script = opaque;
    return tv_script_cancellation_is_cancelled(script->cancellation) || (script->deadline > 0 && now_seconds() >= script->deadline);
}

static JSValue current_timer_scope(JSContext *context, JSValueConst self, int argc, JSValueConst *argv) {
    TVScript *script = JS_GetContextOpaque(context);
    if (JS_IsUndefined(script->timer_scope)) {
        JSValue scope = JS_NewObjectProto(context, JS_NULL);
        if (JS_IsException(scope)) return scope;
        if (JS_DefinePropertyValueStr(context, scope, "cancelled", JS_FALSE, JS_PROP_WRITABLE) < 0) {
            JS_FreeValue(context, scope);
            return JS_EXCEPTION;
        }
        script->timer_scope = scope;
    }
    return JS_DupValue(context, script->timer_scope);
}

static char *copy(const char *text) {
    if (!text) return NULL;
    size_t length = strlen(text);
    char *result = malloc(length + 1);
    if (result) memcpy(result, text, length + 1);
    return result;
}

/// Gives the error just thrown its whole message. QuickJS formats a thrown error's message into 256 bytes, which cut a
/// long module address and the host's reason after it mid-character, so a source's error page ended in replacement
/// marks (#4153). Without a message (out of memory) the short one stays.
static JSValue whole_message(JSContext *context, const char *message) {
    JSValue error = JS_GetException(context);
    if (message && JS_IsObject(error)) {
        JS_DefinePropertyValueStr(context, error, "message", JS_NewString(context, message), JS_PROP_WRITABLE | JS_PROP_CONFIGURABLE);
    }
    return JS_Throw(context, error);
}

/// "<what> <name>: <reason>", malloc'd.
static char *joined(const char *what, const char *name, const char *reason) {
    size_t length = strlen(what) + strlen(name) + strlen(reason) + 4;
    char *result = malloc(length);
    if (result) snprintf(result, length, "%s %s: %s", what, name, reason);
    return result;
}

/// "message\nstack" of the pending exception, malloc'd.
static char *exception_text(TVScript *script) {
    JSContext *context = script->context;
    JSValue exception = JS_GetException(context);
    const char *message = !interrupt(script->runtime, script) ? JS_ToCString(context, exception) : NULL;
    JSValue stack = message && JS_IsObject(exception) && !interrupt(script->runtime, script)
        ? JS_GetPropertyStr(context, exception, "stack") : JS_UNDEFINED;
    const char *trace = !JS_IsUndefined(stack) && !JS_IsException(stack) && !interrupt(script->runtime, script)
        ? JS_ToCString(context, stack) : NULL;
    size_t length = (message ? strlen(message) : 9) + (trace ? strlen(trace) : 0) + 2;
    char *result = malloc(length);
    if (result) snprintf(result, length, "%s%s%s", message ? message : "exception", trace ? "\n" : "", trace ? trace : "");
    if (message) JS_FreeCString(context, message);
    if (trace) JS_FreeCString(context, trace);
    JS_FreeValue(context, stack);
    JS_FreeValue(context, exception);
    if (JS_HasException(context)) JS_FreeValue(context, JS_GetException(context));
    return result;
}

static JSValue host_call(JSContext *context, JSValueConst self, int argc, JSValueConst *argv) {
    TVScript *script = JS_GetContextOpaque(context);
    const char *operation = argc > 0 ? JS_ToCString(context, argv[0]) : NULL;
    const char *argument = argc > 1 && !JS_IsUndefined(argv[1]) && !JS_IsNull(argv[1]) ? JS_ToCString(context, argv[1]) : NULL;
    if (!operation) return JS_ThrowTypeError(context, "__host needs an operation");
    char *answer = script->host(script->opaque, operation, argument ? argument : "");
    JS_FreeCString(context, operation);
    if (argument) JS_FreeCString(context, argument);
    if (!answer) return JS_NULL;
    JSValue result;
    if (answer[0] == '\x01') { JS_ThrowInternalError(context, "host error"); result = whole_message(context, answer + 1); }
    else result = JS_NewString(context, answer);
    free(answer);
    return result;
}

static char *normalize(JSContext *context, const char *base, const char *name, void *opaque) {
    TVScript *script = opaque;
    size_t length = strlen(base) + strlen(name) + 2;
    char *request = malloc(length);
    if (!request) return NULL;
    snprintf(request, length, "%s\n%s", base, name);
    char *resolved = script->host(script->opaque, "resolve", request);
    free(request);
    if (!resolved || resolved[0] == '\x01') {
        char *message = joined("cannot resolve module", name, resolved ? resolved + 1 : "");
        JS_ThrowReferenceError(context, "cannot resolve module %s", name);
        whole_message(context, message);
        free(message);
        free(resolved);
        return NULL;
    }
    char *result = js_strdup(context, resolved);
    free(resolved);
    return result;
}

static JSModuleDef *load(JSContext *context, const char *name, void *opaque) {
    TVScript *script = opaque;
    char *source = script->host(script->opaque, "module", name);
    if (!source || source[0] == '\x01') {
        char *message = joined("cannot load module", name, source ? source + 1 : "");
        JS_ThrowReferenceError(context, "cannot load module %s", name);
        whole_message(context, message);
        free(message);
        free(source);
        return NULL;
    }
    JSValue compiled = JS_Eval(context, source, strlen(source), name, JS_EVAL_TYPE_MODULE | JS_EVAL_FLAG_COMPILE_ONLY);
    free(source);
    if (JS_IsException(compiled)) return NULL;
    JSModuleDef *module = JS_VALUE_GET_PTR(compiled);
    JS_FreeValue(context, compiled);
    return module;
}

TVScript *tv_script_create(void *opaque, TVScriptHost host, size_t memory_limit, size_t stack_limit) {
    TVScript *script = calloc(1, sizeof(TVScript));
    if (!script) return NULL;
    script->opaque = opaque;
    script->host = host;
    script->timer_scope = JS_UNDEFINED;
    script->runtime = JS_NewRuntime();
    if (!script->runtime) { free(script); return NULL; }
    if (memory_limit) JS_SetMemoryLimit(script->runtime, memory_limit);
    if (stack_limit) JS_SetMaxStackSize(script->runtime, stack_limit);
    JS_SetInterruptHandler(script->runtime, interrupt, script);
    JS_SetModuleLoaderFunc(script->runtime, normalize, load, script);
    script->context = JS_NewContext(script->runtime);
    if (!script->context) { JS_FreeRuntime(script->runtime); free(script); return NULL; }
    JS_SetContextOpaque(script->context, script);
    JSValue global = JS_GetGlobalObject(script->context);
    JS_SetPropertyStr(script->context, global, "__host", JS_NewCFunction(script->context, host_call, "__host", 2));
    JS_SetPropertyStr(script->context, global, "__tvboxTimerScope", JS_NewCFunction(script->context, current_timer_scope, "__tvboxTimerScope", 0));
    JS_FreeValue(script->context, global);
    // 安全序列化：spider 返回对象可能带环、深层嵌套、getter 或 toJSON（真实源踩过
    // → RangeError "Maximum call stack size exceeded"，整次调用报废）。
    // 不再让 JSON.stringify 递归遍历原对象（replacer 里的 WeakSet 挡不住 getter/toJSON
    // 每次返回新对象造成的无限递归），改为有界结构化复制：
    //   * 自有属性用 getOwnPropertyDescriptor 取 value，跳过 accessor（不触发 getter）
    //   * 显式深度/节点数上限，环替换为 "[Circular]"
    //   * 复制产物是纯 JSON 结构，最后才 stringify，故不会栈溢出
    static const char *json_safe_source =
        "(function(){"
        "var MAX_DEPTH=24, MAX_NODES=8000, MAX_ARRAY=2000, count=0;"
        "function clean(x,depth,seen){"
        " if(x===null) return null;"
        " var t=typeof x;"
        " if(t==='string'||t==='boolean') return x;"
        " if(t==='number') return isFinite(x)?x:null;"
        " if(t==='bigint') return x.toString();"
        " if(t!=='object') return undefined;"
        " if(depth>=MAX_DEPTH) return '[MaxDepth]';"
        " if(seen.has(x)) return '[Circular]';"
        " if(++count>MAX_NODES) return '[MaxNodes]';"
        " seen.add(x);"
        " var d,v,out,i,k,keys;"
        " if(Array.isArray(x)){"
        "  out=[];"
        "  var n=x.length<MAX_ARRAY?x.length:MAX_ARRAY;"
        "  for(i=0;i<n;i++){"
        "   d=Object.getOwnPropertyDescriptor(x,String(i));"
        "   v=(d&&'value' in d)?clean(d.value,depth+1,seen):null;"
        "   out.push(v===undefined?null:v);"
        "  }"
        "  return out;"
        " }"
        " out={}; keys=Object.keys(x);"
        " for(i=0;i<keys.length;i++){"
        "  k=keys[i]; d=Object.getOwnPropertyDescriptor(x,k);"
        "  if(!d||!('value' in d)) continue;"
        "  v=clean(d.value,depth+1,seen);"
        "  if(v!==undefined) Object.defineProperty(out,k,"
        "   {value:v,enumerable:true,writable:true,configurable:true});"
        " }"
        " return out;"
        "}"
        "globalThis.__tvJsonSafe=function(v){"
        " count=0;"
        " var c;"
        " try{ c=clean(v,0,new WeakSet()); }catch(e){ return null; }"
        " if(c===undefined) return null;"
        " try{ return JSON.stringify(c); }catch(e){ return null; }"
        "};"
        "})()";
    JSValue json_safe = JS_Eval(script->context, json_safe_source, strlen(json_safe_source), "<jsonSafe>", JS_EVAL_TYPE_GLOBAL);
    if (JS_IsException(json_safe)) JS_FreeValue(script->context, JS_GetException(script->context));
    JS_FreeValue(script->context, json_safe);
    return script;
}

void tv_script_free(TVScript *script) {
    if (!script) return;
    JS_FreeValue(script->context, script->timer_scope);
    tv_script_cancellation_free(script->cancellation);
    JS_FreeContext(script->context);
    JS_FreeRuntime(script->runtime);
    free(script);
}

/// Runs jobs and the prelude's timers until `value` (if a promise) settles. Takes ownership of
/// `value`; returns the settled value or JS_EXCEPTION.
static JSValue settle(TVScript *script, JSValue value) {
    JSContext *context = script->context;
    for (;;) {
        if (interrupt(script->runtime, script)) {
            JS_FreeValue(context, value);
            return JS_ThrowInternalError(context, "interrupted: the script operation stopped");
        }
        if (JS_IsException(value)) return value;
        JSPromiseStateEnum state = JS_PromiseState(context, value);
        if (state == JS_PROMISE_FULFILLED || state == JS_PROMISE_REJECTED) {
            JSValue result = JS_PromiseResult(context, value);
            JS_FreeValue(context, value);
            if (state == JS_PROMISE_REJECTED) return JS_Throw(context, result);
            return result;
        }
        if (state != JS_PROMISE_PENDING) return value;
        JSContext *job;
        int ran = JS_ExecutePendingJob(script->runtime, &job);
        if (ran < 0) { JS_FreeValue(context, value); return JS_EXCEPTION; }
        if (ran > 0) continue;
        // No queued jobs: fire due timers through the prelude, or wait for the next one.
        JSValue global = JS_GetGlobalObject(context);
        JSValue tvbox = JS_GetPropertyStr(context, global, "__tvbox");
        JSValue tick = JS_IsObject(tvbox) ? JS_GetPropertyStr(context, tvbox, "tick") : JS_UNDEFINED;
        double wait = -1;
        if (JS_IsFunction(context, tick)) {
            JSValue next = JS_Call(context, tick, tvbox, 0, NULL);
            if (JS_IsException(next)) { JS_FreeValue(context, tick); JS_FreeValue(context, tvbox); JS_FreeValue(context, global); JS_FreeValue(context, value); return JS_EXCEPTION; }
            JS_ToFloat64(context, &wait, next);
            JS_FreeValue(context, next);
        }
        JS_FreeValue(context, tick); JS_FreeValue(context, tvbox); JS_FreeValue(context, global);
        // A timer may settle this promise directly without queuing another job.
        if (JS_IsJobPending(script->runtime) || JS_PromiseState(context, value) != JS_PROMISE_PENDING) continue;
        if (wait < 0) {
            JS_FreeValue(context, value);
            return JS_ThrowInternalError(context, "the script is waiting for something that never happens");
        }
        // Waiting for a timer that falls past the deadline would only hold the VM until then.
        if (script->deadline > 0 && now_seconds() + wait / 1000 > script->deadline) {
            JS_FreeValue(context, value);
            return JS_ThrowInternalError(context, "interrupted: the script did not finish in time");
        }
        if (wait > 0) usleep((useconds_t)(wait > 50 ? 50000 : wait * 1000));
    }
}

static void finish_operation(TVScript *script, bool stopped) {
    if (!JS_IsUndefined(script->timer_scope)) {
        if (stopped) JS_SetPropertyStr(script->context, script->timer_scope, "cancelled", JS_TRUE);
        JS_FreeValue(script->context, script->timer_scope);
        script->timer_scope = JS_UNDEFINED;
    }
    JS_EndJobScope(script->runtime, script->job_scope, stopped);
    script->job_scope = 0;
    tv_script_cancellation_free(script->cancellation);
    script->cancellation = NULL;
}

static bool begin_operation(TVScript *script, double seconds, TVScriptCancellation *cancellation) {
    if (script->job_scope && script->cancellation != cancellation)
        finish_operation(script, tv_script_cancellation_is_cancelled(script->cancellation));
    if (!script->job_scope) {
        script->job_scope = JS_BeginJobScope(script->runtime);
        script->cancellation = cancellation;
        if (cancellation) atomic_fetch_add(&cancellation->owners, 1);
    }
    script->deadline = seconds > 0 ? now_seconds() + seconds : 0;
    return !interrupt(script->runtime, script);
}

void tv_script_operation_finish(TVScript *script, TVScriptCancellation *cancellation) {
    if (script->job_scope && script->cancellation == cancellation)
        finish_operation(script, tv_script_cancellation_is_cancelled(cancellation));
}

static bool end_call(TVScript *script) {
    bool stopped = interrupt(script->runtime, script);
    if (stopped) tv_script_cancellation_cancel(script->cancellation);
    if (stopped || !script->cancellation) finish_operation(script, stopped);
    script->deadline = 0;
    return stopped;
}

/// JSON.stringify replacer：BigInt 直接抛 TypeError（真实 spider 源踩过），序列化前转字符串。
static JSValue json_bigint_replacer(JSContext *context, JSValueConst self, int argc, JSValueConst *argv) {
    if (argc >= 2 && JS_IsBigInt(argv[1])) {
        int64_t value = 0;
        JS_ToBigInt64(context, &value, argv[1]);
        char text[24];
        snprintf(text, sizeof(text), "%lld", (long long)value);
        return JS_NewString(context, text);
    }
    return JS_DupValue(context, argv[argc >= 2 ? 1 : 0]);
}

/// 把文本安全嵌入 JSON 字符串字面量：转义引号、反斜杠、控制字符（stack 换行会破坏信封 JSON）
static char *json_escape(const char *text) {
    if (!text) return NULL;
    size_t length = strlen(text);
    char *out = malloc(length * 2 + 1);
    if (!out) return NULL;
    size_t o = 0;
    for (size_t i = 0; i < length && o + 2 < length * 2 + 1; i++) {
        unsigned char c = (unsigned char)text[i];
        if (c == '"' || c == '\\') { out[o++] = '\\'; out[o++] = (char)c; }
        else if (c == '\n') { out[o++] = '\\'; out[o++] = 'n'; }
        else if (c == '\r') { out[o++] = '\\'; out[o++] = 'r'; }
        else if (c == '\t') { out[o++] = '\\'; out[o++] = 't'; }
        else if (c < 0x20) { out[o++] = ' '; }
        else out[o++] = (char)c;
    }
    out[o] = '\0';
    return out;
}

static char *call_result(TVScript *script, const char *expression) {
    JSContext *context = script->context;
    JSValue result = settle(script, JS_Eval(context, expression, strlen(expression), "<call>", JS_EVAL_TYPE_GLOBAL));
    JSValue envelope = JS_NewObjectProto(context, JS_NULL);
    if (JS_IsException(result)) {
        char *error = exception_text(script);
        JS_SetPropertyStr(context, envelope, "error", JS_NewString(context, error ? error : "exception"));
        free(error);
    } else {
        bool is_function = JS_IsFunction(context, result) > 0;
        if (JS_IsUndefined(result) || is_function) {
            // undefined（方法缺失/提前 return）与函数返回都会被 JSON.stringify 静默吞掉变成 {}，
            // 客户端只会看到缺字段；这里显式报错保留根因。
            JS_FreeValue(context, result);
            JS_SetPropertyStr(context, envelope, "error", JS_NewString(context, is_function
                ? "the script returned a function instead of a value"
                : "the script returned undefined (missing method or early return?)"));
        } else {
            // 所有权随 JS_SetPropertyStr 转移，不再单独释放
            JS_SetPropertyStr(context, envelope, "value", result);
        }
    }
    // 安全序列化：__tvJsonSafe 做有界结构化复制后再 stringify，不会递归原对象。
    // 注意：helper 已经尝试过却失败时，不能回退 C 端 stringify —— 同一份对象只会再炸一次栈。
    char *answer = NULL;
    bool safe_attempted = false;
    JSValue global = JS_GetGlobalObject(context);
    JSValue safe_fn = JS_GetPropertyStr(context, global, "__tvJsonSafe");
    if (JS_IsFunction(context, safe_fn) > 0) {
        safe_attempted = true;
        JSValue text = JS_Call(context, safe_fn, JS_UNDEFINED, 1, (JSValueConst *)&envelope);
        if (JS_IsException(text)) { JS_FreeValue(context, JS_GetException(context)); }
        else if (JS_IsString(text)) {
            const char *s = JS_ToCString(context, text);
            answer = copy(s);
            JS_FreeCString(context, s);
        }
        JS_FreeValue(context, text);
    }
    JS_FreeValue(context, safe_fn);
    JS_FreeValue(context, global);
    if (answer) { JS_FreeValue(context, envelope); return answer; }
    if (safe_attempted) {
        JS_FreeValue(context, envelope);
        return copy("{\"error\":\"script result could not be serialized safely\"}");
    }

    JSValue replacer = JS_NewCFunction(context, json_bigint_replacer, "bigintReplacer", 2);
    JSValue json = JS_JSONStringify(context, envelope, replacer, JS_UNDEFINED);
    JS_FreeValue(context, replacer);
    JS_FreeValue(context, envelope);
    if (JS_IsException(json)) {
        // 序列化失败（循环引用/toJSON 抛异常等）：透传真实异常文本，不再用笼统提示掩盖根因
        char *error = exception_text(script);
        char *safe = json_escape(error ? error : "exception");
        size_t length = strlen(safe ? safe : "exception") + 64;
        char *answer = malloc(length);
        if (answer) snprintf(answer, length, "{\"error\":\"script result not serializable: %.400s\"}", safe ? safe : "exception");
        free(safe);
        free(error);
        return answer;
    }
    const char *text = JS_ToCString(context, json);
    answer = copy(text);
    JS_FreeCString(context, text);
    JS_FreeValue(context, json);
    return answer;
}

char *tv_script_call_cancellable(TVScript *script, const char *expression, double seconds, TVScriptCancellation *cancellation) {
    char *answer = begin_operation(script, seconds, cancellation) ? call_result(script, expression) : NULL;
    if (end_call(script)) {
        free(answer);
        return copy("{\"error\":\"interrupted: the script operation stopped\"}");
    }
    return answer;
}

char *tv_script_module_cancellable(TVScript *script, const char *name, const char *source, double seconds, TVScriptCancellation *cancellation) {
    char *error = NULL;
    if (begin_operation(script, seconds, cancellation)) {
        JSContext *context = script->context;
        JSValue result = settle(script, JS_Eval(context, source, strlen(source), name, JS_EVAL_TYPE_MODULE));
        if (JS_IsException(result)) error = exception_text(script);
        JS_FreeValue(context, result);
    }
    if (end_call(script)) {
        free(error);
        return copy("interrupted: the script operation stopped");
    }
    return error;
}

char *tv_script_call(TVScript *script, const char *expression, double seconds) {
    return tv_script_call_cancellable(script, expression, seconds, NULL);
}

char *tv_script_module(TVScript *script, const char *name, const char *source, double seconds) {
    return tv_script_module_cancellable(script, name, source, seconds, NULL);
}
