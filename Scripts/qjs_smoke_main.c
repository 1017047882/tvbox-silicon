// QuickJS 引擎冒烟测试（CI 上以宿主原生架构编译运行）
// 验证：运行时创建 / __host 同步桥接 / Promise 驱动 / 模块求值 / 表达式求值。
// 通过标准：模块执行无错误，且 call 返回的 JSON 里 ok=42、echo 原样回传。

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "include/TVScript.h"

static char *host(void *opaque, const char *operation, const char *argument) {
    (void)opaque;
    if (strcmp(operation, "echo") == 0 && argument != NULL) {
        size_t n = strlen(argument);
        char *r = malloc(n + 32);
        if (r) snprintf(r, n + 32, "echo:%s", argument);
        return r;
    }
    char *r = malloc(24);
    if (r) snprintf(r, 24, "\x01unknown op: %s", operation);
    return r;
}

int main(void) {
    TVScript *script = tv_script_create(NULL, host, 256 * 1024 * 1024, 1024 * 1024);
    if (script == NULL) { printf("SMOKE FAIL: runtime create\n"); return 1; }

    const char *module_source =
        "globalThis.result = null;\n"
        "(async () => {\n"
        "    const answer = __host('echo', 'kp-yingxia-quickjs-smoke');\n"
        "    globalThis.result = answer;\n"
        "})();\n";
    char *err = tv_script_module(script, "smoke", module_source, 10.0);
    if (err != NULL) {
        printf("SMOKE FAIL: module error: %s\n", err);
        free(err);
        tv_script_free(script);
        return 1;
    }

    char *json = tv_script_call(script,
        "JSON.stringify({ok: 40 + 2, r: globalThis.result})", 10.0);
    if (json == NULL) { printf("SMOKE FAIL: call returned null\n"); tv_script_free(script); return 1; }
    printf("SMOKE RESULT: %s\n", json);

    // call 返回的 JSON 会把内层结果作为字符串嵌入（引号转义为 \"），按转义形态匹配
    int pass = strstr(json, "\\\"ok\\\":42") != NULL &&
               strstr(json, "kp-yingxia-quickjs-smoke") != NULL;
    free(json);
    tv_script_free(script);
    printf(pass ? "SMOKE PASS\n" : "SMOKE FAIL: unexpected result\n");
    return pass ? 0 : 1;
}
