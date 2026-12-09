// ObjC 桥接冒烟（批次 11a-2）：YGScriptRuntime + YGScriptBridge 端到端验证。
// 覆盖：模块 supply/resolve/import、encode/decode、md5、crypto(hash/aes 往返)、
//       url 分解、local 存取、http 应答形状（网络失败不判失败，只验契约形状）。
// 在 macOS 宿主原生编译运行（与 qjs_smoke 同层），退出码 0 = 全部断言通过。
#import <Foundation/Foundation.h>
#import "YGScriptBridge.h"
#import "YGScriptRuntime.h"

#import <stdio.h>
#import <stdlib.h>

static int g_failures = 0;

static void check(BOOL ok, NSString *label, NSString *detail) {
    if (ok) {
        printf("PASS  %s\n", label.UTF8String);
    } else {
        g_failures++;
        printf("FAIL  %s  %s\n", label.UTF8String, detail.UTF8String);
    }
}

static NSString *unwrapValue(NSString *callJSON) {
    if (callJSON.length == 0) return nil;
    NSDictionary *outer = [NSJSONSerialization JSONObjectWithData:[callJSON dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL];
    NSString *value = outer[@"value"];
    return [value isKindOfClass:[NSString class]] ? value : nil;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        YGScriptBridge *bridge = [[YGScriptBridge alloc] init];

        // 1) 预置模块（resolve/module 链路：主模块 import 'test://lib.js'）
        [bridge supplyModuleSource:
         @"export function add(a, b) { return a + b; }\nexport const MAGIC = 42;\n"
         forAddress:@"test://lib.js"];

        // 2) 主模块：跑全部 host 操作面，结果挂 globalThis.__result
        NSString *mainModule =
            @"import { add, MAGIC } from 'test://lib.js';\n"
            @"const enc = __host('encode', '你好');\n"
            @"const dec = __host('decode', JSON.stringify({ base64: enc, encoding: 'utf-8' }));\n"
            @"const md5hex = __host('md5', 'abc');\n"
            @"const sha = JSON.parse(__host('crypto', JSON.stringify({ op: 'hash', alg: 'sha256', data: 'abc' })));\n"
            @"const aesEnc = JSON.parse(__host('crypto', JSON.stringify({ op: 'aes', encrypt: true, keyText: '0123456789abcdef', ivText: '0123456789abcdef', data: 'hello world' })));\n"
            @"const aesDec = JSON.parse(__host('crypto', JSON.stringify({ op: 'aes', encrypt: false, keyText: '0123456789abcdef', ivText: '0123456789abcdef', data: aesEnc.data, output: 'text' })));\n"
            @"const u = JSON.parse(__host('url', JSON.stringify({ href: 'https://example.com:8443/a/b?q=1#f' })));\n"
            @"__host('local', JSON.stringify(['set', 'smoke', 'k1', 'v1']));\n"
            @"const localGet = __host('local', JSON.stringify(['get', 'smoke', 'k1']));\n"
            @"const http = JSON.parse(__host('http', JSON.stringify({ url: 'http://example.com/', timeout: 15000 })));\n"
            @"globalThis.__result = {\n"
            @"  sum: add(MAGIC, 8),\n"
            @"  enc: enc,\n"
            @"  dec: dec,\n"
            @"  md5: md5hex,\n"
            @"  sha256: sha.hex,\n"
            @"  aesRoundTrip: aesDec.text,\n"
            @"  urlHost: u.host,\n"
            @"  urlPath: u.pathname,\n"
            @"  urlSearch: u.search,\n"
            @"  urlHash: u.hash,\n"
            @"  localGet: localGet,\n"
            @"  httpCode: http.code,\n"
            @"  httpHasKey: ('code' in http),\n"
            @"};\n";

        NSError *initError = nil;
        YGScriptRuntime *runtime = [[YGScriptRuntime alloc] initWithBridge:bridge
                                                             memoryLimitMB:64
                                                              stackLimitKB:1024
                                                                     error:&initError];
        if (runtime == nil) {
            printf("FAIL  runtime init: %s\n", initError.localizedDescription.UTF8String);
            return 1;
        }

        NSError *evalError = nil;
        BOOL evaluated = [runtime evalModuleNamed:@"main"
                                           source:mainModule
                                   timeoutSeconds:30
                                            error:&evalError];
        check(evaluated, @"evalModule(main + import test://lib.js)",
              evaluated ? @"" : (evalError.localizedDescription ?: @"(无错误描述)"));
        if (!evaluated) return 1;

        NSString *callJSON = [runtime callExpression:@"JSON.stringify(globalThis.__result)"
                                      timeoutSeconds:30];
        NSString *inner = unwrapValue(callJSON);
        check(inner != nil, @"callExpression 返回 {" "\"value\"" ":...} 包装",
              callJSON ?: @"(nil)");
        if (inner == nil) return 1;

        NSDictionary *r = [NSJSONSerialization JSONObjectWithData:[inner dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL];
        check(r != nil, @"结果 JSON 可解析", inner);

        // 3) 断言（与上游 ef0c2bc 契约对齐）
        check([r[@"sum"] integerValue] == 50, @"模块 import（add(42, 8) = 50）", inner);
        check([r[@"enc"] isEqualToString:@"5L2g5aW9"], @"encode('你好') = 5L2g5aW9", r[@"enc"]);
        check([r[@"dec"] isEqualToString:@"你好"], @"decode 还原 '你好'", r[@"dec"]);
        check([r[@"md5"] isEqualToString:@"900150983cd24fb0d6963f7d28e17f72"], @"md5('abc')", r[@"md5"]);
        check([r[@"sha256"] isEqualToString:@"ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"],
              @"crypto sha256('abc')", r[@"sha256"]);
        check([r[@"aesRoundTrip"] isEqualToString:@"hello world"], @"crypto aes 加解密往返", r[@"aesRoundTrip"]);
        check([r[@"urlHost"] isEqualToString:@"example.com:8443"], @"url host 含端口", r[@"urlHost"]);
        check([r[@"urlPath"] isEqualToString:@"/a/b"], @"url pathname", r[@"urlPath"]);
        check([r[@"urlSearch"] isEqualToString:@"?q=1"], @"url search", r[@"urlSearch"]);
        check([r[@"urlHash"] isEqualToString:@"#f"], @"url hash", r[@"urlHash"]);
        check([r[@"localGet"] isEqualToString:@"v1"], @"local set/get", r[@"localGet"]);
        check([r[@"httpHasKey"] boolValue], @"http 应答含 code 字段（形状契约，网络失败不判失败）", inner);

        printf("\n%d failure(s)\n", g_failures);
        return g_failures == 0 ? 0 : 1;
    }
}
