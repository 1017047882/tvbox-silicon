// ObjC 桥接冒烟（批次 11a-2）：YGScriptRuntime + YGScriptBridge 端到端验证。
// 覆盖：模块 supply/resolve/import、encode/decode、md5、crypto(hash/aes 往返)、
//       url 分解、local 存取、http 应答形状（网络失败不判失败，只验契约形状）。
// 在 macOS 宿主原生编译运行（与 qjs_smoke 同层），退出码 0 = 全部断言通过。
#import <Foundation/Foundation.h>
#import "YGScriptBridge.h"
#import "YGScriptRuntime.h"
#import "YGBilibili.h"
#import "YGModels.h"
#import "YGMediaProxy.h"

#import <stdio.h>
#import <stdlib.h>
#import <string.h>
#import <errno.h>
#import <unistd.h>
#import <pthread.h>
#import <sys/socket.h>
#import <netinet/in.h>
#import <arpa/inet.h>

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

/// call 信封的 value 可能是对象（如 __tvbox.call 的错误信封）或字符串，统一为 NSDictionary
static NSDictionary *unwrapObject(NSString *callJSON) {
    if (callJSON.length == 0) return nil;
    NSDictionary *outer = [NSJSONSerialization JSONObjectWithData:[callJSON dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL];
    id value = outer[@"value"];
    if ([value isKindOfClass:[NSDictionary class]]) return value;
    if ([value isKindOfClass:[NSString class]]) {
        return [NSJSONSerialization JSONObjectWithData:[value dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL];
    }
    return nil;
}

#pragma mark - 第五阶段辅助：本地测试服务器（256 字节确定性载荷 + Range 切片）

#define kTestPayloadLen 256
static uint8_t g_payload[kTestPayloadLen];
static int g_testServerFD = -1;
static NSString *g_testServerPort = nil;
static NSString *g_lastRequestUA = nil;

/// 同步取回（冒烟专用）：返回 body，respOut 带状态码
static NSData *SyncFetch(NSURLRequest *request, NSHTTPURLResponse **respOut) {
    __block NSData *out = nil;
    __block NSHTTPURLResponse *resp = nil;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    NSURLSession *session = [NSURLSession sessionWithConfiguration:
        [NSURLSessionConfiguration defaultSessionConfiguration]];
    NSURLSessionDataTask *task = [session dataTaskWithRequest:request
        completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
            out = d; resp = (NSHTTPURLResponse *)r;
            dispatch_semaphore_signal(sem);
        }];
    [task resume];
    dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 15LL * NSEC_PER_SEC));
    [session finishTasksAndInvalidate];
    if (respOut) *respOut = resp;
    return out;
}

/// 载荷比对：data[j] 应等于 (base + j) & 0xFF
static BOOL PayloadMatches(NSData *data, NSUInteger base) {
    const uint8_t *p = data.bytes;
    if (data.length == 0) return NO;
    for (NSUInteger j = 0; j < data.length; j++) {
        if (p[j] != (uint8_t)((base + j) & 0xFF)) return NO;
    }
    return YES;
}

static void *TestServerThread(void *arg) {
    for (;;) {
        int fd = accept(g_testServerFD, NULL, NULL);
        if (fd < 0) { if (errno == EINTR) continue; break; }
        int nosig = 1;
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &nosig, sizeof(nosig));
        char buf[4096];
        size_t total = 0;
        while (total < sizeof(buf) - 1) {
            ssize_t n = recv(fd, buf + total, sizeof(buf) - 1 - total, 0);
            if (n <= 0) { if (n < 0 && errno == EINTR) continue; break; }
            total += (size_t)n;
            buf[total] = '\0';
            if (strstr(buf, "\r\n\r\n")) break;
        }
        buf[total] = '\0';
        // 记录 UA（顺序请求，无并发）
        NSString *req = [[NSString alloc] initWithBytes:buf length:total encoding:NSUTF8StringEncoding];
        g_lastRequestUA = nil;
        for (NSString *line in [req componentsSeparatedByString:@"\r\n"]) {
            NSRange colon = [line rangeOfString:@":"];
            if (colon.location == NSNotFound) continue;
            NSString *name = [[line substringToIndex:colon.location]
                stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
            if ([name caseInsensitiveCompare:@"User-Agent"] == NSOrderedSame) {
                g_lastRequestUA = [[line substringFromIndex:colon.location + 1]
                    stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
            }
        }
        // Range: bytes=A-B（单段）
        NSRange rb = [req rangeOfString:@"bytes="];
        long a = -1, b = -1;
        if (rb.location != NSNotFound && sscanf(req.UTF8String + rb.location, "bytes=%ld-%ld", &a, &b) == 2
            && a >= 0 && b >= a && b < kTestPayloadLen) {
            long len = b - a + 1;
            NSString *head = [NSString stringWithFormat:
                @"HTTP/1.1 206 Partial Content\r\nContent-Type: application/octet-stream\r\n"
                 "Content-Range: bytes %ld-%ld/%d\r\nContent-Length: %ld\r\nConnection: close\r\n\r\n",
                a, b, kTestPayloadLen, len];
            NSData *hd = [head dataUsingEncoding:NSUTF8StringEncoding];
            send(fd, hd.bytes, hd.length, 0);
            send(fd, g_payload + a, (size_t)len, 0);
        } else {
            NSString *head = [NSString stringWithFormat:
                @"HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\n"
                 "Content-Length: %d\r\nAccept-Ranges: bytes\r\nConnection: close\r\n\r\n",
                kTestPayloadLen];
            NSData *hd = [head dataUsingEncoding:NSUTF8StringEncoding];
            send(fd, hd.bytes, hd.length, 0);
            send(fd, g_payload, kTestPayloadLen, 0);
        }
        close(fd);
    }
    return NULL;
}

static void StartTestServer(void) {
    for (NSUInteger i = 0; i < kTestPayloadLen; i++) g_payload[i] = (uint8_t)i;
    g_testServerFD = socket(AF_INET, SOCK_STREAM, 0);
    int reuse = 1;
    setsockopt(g_testServerFD, SOL_SOCKET, SO_REUSEADDR, &reuse, sizeof(reuse));
    struct sockaddr_in addr;
    memset(&addr, 0, sizeof(addr));
    addr.sin_family = AF_INET;
    addr.sin_addr.s_addr = inet_addr("127.0.0.1");
    addr.sin_port = 0;
    if (bind(g_testServerFD, (struct sockaddr *)&addr, sizeof(addr)) != 0) return;
    listen(g_testServerFD, 16);
    struct sockaddr_in bound;
    socklen_t blen = sizeof(bound);
    getsockname(g_testServerFD, (struct sockaddr *)&bound, &blen);
    g_testServerPort = [NSString stringWithFormat:@"%u", ntohs(bound.sin_port)];
    pthread_t thread;
    pthread_create(&thread, NULL, TestServerThread, NULL);
    pthread_detach(thread);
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
            @"const sha = JSON.parse(__host('crypto', JSON.stringify({ op: 'hash', alg: 'sha256', dataText: 'abc' })));\n"
            @"const aesEnc = JSON.parse(__host('crypto', JSON.stringify({ op: 'aes', encrypt: true, keyText: '0123456789abcdef', ivText: '0123456789abcdef', dataText: 'hello world' })));\n"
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

        NSString *initError = nil;
        YGScriptRuntime *runtime = [[YGScriptRuntime alloc] initWithBridge:bridge
                                                             memoryLimitMB:64
                                                              stackLimitKB:1024
                                                                     error:&initError];
        if (runtime == nil) {
            printf("FAIL  runtime init: %s\n", initError.UTF8String);
            return 1;
        }

        NSString *evalError = nil;
        BOOL evaluated = [runtime evalModuleNamed:@"main"
                                           source:mainModule
                                   timeoutSeconds:30
                                            error:&evalError];
        check(evaluated, @"evalModule(main + import test://lib.js)",
              evaluated ? @"" : (evalError ?: @"(无错误描述)"));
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

        // ---------- 第二阶段：真内置资源（批次 11b）----------
        // assetsRoot 指向仓库内置 ScriptAssets：加载 prelude + 带 import 链的真站点模块。
        // 全部确定性断言（不发起真实站点请求；spider 生命周期真机验证）。
        bridge.assetsRoot = @"Legacy/P1Client/Resources/ScriptAssets";

        BOOL preludeOK = [runtime evalModuleNamed:@"assets://tvbox/prelude.js"
                                           source:[NSString stringWithContentsOfFile:@"Legacy/P1Client/Resources/ScriptAssets/tvbox/prelude.js"
                                                                            encoding:NSUTF8StringEncoding error:NULL]
                                   timeoutSeconds:60
                                            error:&evalError];
        check(preludeOK, @"evalModule 真实 prelude.js（TVBox 脚本环境）",
              preludeOK ? @"" : (evalError ?: @"(无错误描述)"));

        if (preludeOK) {
            NSString *callJSON2 = [runtime callExpression:@"__tvbox.call({})"
                                           timeoutSeconds:15];
            NSDictionary *envelope = unwrapObject(callJSON2);
            // spider 未 init → prelude 错误信封 {error, errorCode:'script_error'}
            check(envelope[@"error"] != nil,
                  @"__tvbox.call({}) 未 init 返回错误信封（prelude 生命周期契约）",
                  callJSON2 ?: @"(nil)");
        }

        // ---------- 2b：循环安全序列化（TVScript.call_result 回归，批次 12h）----------
        // 真实 spider 返回对象带环时 JSON.stringify 栈溢出（Maximum call stack size exceeded），
        // call_result 应走 __tvJsonSafe 断环输出 "[Circular]" 而非整次调用报废。
        {
            NSString *cycJSON = [runtime callExpression:
                @"(function(){ const a = {ok: 1, deep: {n: 2}}; a.self = a; a.deep.back = a.deep; return a; })()"
                                 timeoutSeconds:15];
            check(cycJSON != nil && [cycJSON containsString:@"\"ok\":1"]
                  && [cycJSON containsString:@"[Circular]"]
                  && ![cycJSON containsString:@"error"],
                  @"循环引用对象序列化断环（JSON 输出含 [Circular] 且无 error）",
                  cycJSON ?: @"(nil)");
            NSString *bigintJSON = [runtime callExpression:
                @"(function(){ return {big: 9007199254740993n, list: [1n, 2n]}; })()"
                                 timeoutSeconds:15];
            check(bigintJSON != nil && [bigintJSON containsString:@"9007199254740993"]
                  && ![bigintJSON containsString:@"error"],
                  @"BigInt 序列化转字符串（不再抛 TypeError）",
                  bigintJSON ?: @"(nil)");
            NSString *undefJSON = [runtime callExpression:@"(function(){ return; })()"
                                  timeoutSeconds:15];
            check(undefJSON != nil && [undefJSON containsString:@"returned undefined"],
                  @"undefined 返回显式报错（不再静默吞成空对象）",
                  undefJSON ?: @"(nil)");

            // WeakSet replacer 挡不住 getter/toJSON 每次返回新对象造成的递归，
            // 新版 __tvJsonSafe 用属性描述符跳过 accessor，不再触发它们。
            NSString *getterJSON = [runtime callExpression:
                @"(function(){ const o={ok:1}; Object.defineProperty(o,'trap',"
                @"{enumerable:true,get(){ return {again:{again:o}}; }}); return o; })()"
                                 timeoutSeconds:15];
            check(getterJSON != nil && [getterJSON containsString:@"\"ok\":1"]
                  && ![getterJSON containsString:@"trap"]
                  && ![getterJSON containsString:@"error"],
                  @"getter 递归属性被跳过（不再 Maximum call stack size exceeded）",
                  getterJSON ?: @"(nil)");
            NSString *toJSONString = [runtime callExpression:
                @"(function(){ const o={ok:1}; o.toJSON=function(){ return {again:o}; }; return o; })()"
                                 timeoutSeconds:15];
            check(toJSONString != nil && [toJSONString containsString:@"\"ok\":1"]
                  && ![toJSONString containsString:@"error"],
                  @"toJSON 自递归被忽略（直接序列化自有数据属性）",
                  toJSONString ?: @"(nil)");
            NSString *deepJSON = [runtime callExpression:
                @"(function(){ let o={leaf:1}; for(let i=0;i<40;i++) o={child:o}; return o; })()"
                                 timeoutSeconds:15];
            check(deepJSON != nil && [deepJSON containsString:@"[MaxDepth]"]
                  && ![deepJSON containsString:@"error"],
                  @"深度嵌套被有界截断（MaxDepth 而非栈溢出）",
                  deepJSON ?: @"(nil)");
        }

        BOOL siteOK = [runtime evalModuleNamed:@"assets://sites/Auete.js"
                                        source:[NSString stringWithContentsOfFile:@"Legacy/P1Client/Resources/ScriptAssets/sites/Auete.js"
                                                                         encoding:NSUTF8StringEncoding error:NULL]
                                timeoutSeconds:60
                                         error:&evalError];
        check(siteOK, @"evalModule 真站点 Auete.js（import ./_lite.js + 内置 lib 链路）",
              siteOK ? @"" : (evalError ?: @"(无错误描述)"));

        // ---------- 第四阶段：Bilibili 签名器（批次 11c）----------
        // 在线请求（nav/popular）视 CI 对 B 站可达性做软检查（失败仅 WARN 不计 failure）；
        // 签名确定性由真机验证覆盖，此处验证 w_rid 形状与热门列表形状。
        {
            NSError *biliError = nil;
            NSString *query = [[YGBilibiliSigner shared] signParameters:
                @{ @"keyword": @"测试", @"page": @"1", @"search_type": @"video" } cookie:@"" error:&biliError];
            if (query != nil && [query rangeOfString:@"w_rid="].location != NSNotFound &&
                [query rangeOfString:@"wts="].location != NSNotFound) {
                printf("PASS  WBI 签名（wts + w_rid，共 %lu 字符）\n", (unsigned long)query.length);
            } else {
                printf("WARN  WBI 签名不可用（CI 网络对 B 站受限？）%s\n", (biliError.localizedDescription ?: @"").UTF8String);
            }
            NSDictionary *popular = [[YGBilibiliSigner shared] jsonWithURLString:
                @"https://api.bilibili.com/x/web-interface/popular?ps=5&pn=1" cookie:@"" error:&biliError];
            // BiliDict 是 YGBilibili.m 私有 static，冒烟端自行判型
            NSDictionary *pData = [popular[@"data"] isKindOfClass:[NSDictionary class]]
                ? (NSDictionary *)popular[@"data"] : nil;
            NSArray *plist = [pData[@"list"] isKindOfClass:[NSArray class]]
                ? (NSArray *)pData[@"list"] : nil;
            if (plist != nil) {
                printf("PASS  B 站热门形状（list 条目 %lu）\n", (unsigned long)plist.count);
            } else {
                printf("WARN  B 站热门不可达（CI 网络）：%s\n", (biliError.localizedDescription ?: @"").UTF8String);
            }
        }

        // ---------- 第五阶段：YGMediaProxy 本地回环代理（批次 11c-2）----------
        // 全确定性：代理目标是本进程起的测试服务器（256 字节载荷 + Range 切片），
        // 不依赖外网。断言：URL 签名生成 / 200 全量字节保真 / Range 206 切片 /
        // 签名篡改拒绝（403）/ 自定义头转发 / 无效目标拒绝。
        {
            StartTestServer();
            check(g_testServerPort != nil, @"测试服务器启动", g_testServerPort ? @"" : @"bind 失败");

            YGMediaProxy *proxy = [YGMediaProxy shared];
            NSString *base1 = [proxy baseURL];
            NSString *base2 = [proxy baseURL];
            check(base1.length > 0 && [base1 isEqualToString:base2],
                  @"代理 baseURL 启动且幂等", base1 ?: @"(nil)");

            NSError *proxyErr = nil;
            NSString *badTarget = [proxy proxyURLFor:@"not a url" headers:nil error:&proxyErr];
            check(badTarget == nil && proxyErr != nil,
                  @"proxyURLFor 无效目标返回 nil + error", proxyErr.localizedDescription ?: @"(无错误)");

            NSString *target = [NSString stringWithFormat:@"http://127.0.0.1:%@/payload.bin", g_testServerPort];
            NSString *proxyURL = [proxy proxyURLFor:target
                                           headers:@{ @"User-Agent": @"YingxiaSmoke/1.0" }
                                             error:NULL];
            BOOL shaped = proxyURL.length > 0 &&
                [proxyURL rangeOfString:@"t="].location != NSNotFound &&
                [proxyURL rangeOfString:@"h="].location != NSNotFound &&
                [proxyURL rangeOfString:@"s="].location != NSNotFound;
            check(shaped, @"proxyURLFor 生成 t/h/s 签名 URL", proxyURL ?: @"(nil)");

            if (shaped) {
                // 200 全量透传（含 UA 转发）
                NSHTTPURLResponse *resp = nil;
                NSData *data = SyncFetch([NSURLRequest requestWithURL:[NSURL URLWithString:proxyURL]], &resp);
                BOOL ok200 = resp.statusCode == 200 && data.length == kTestPayloadLen && PayloadMatches(data, 0);
                check(ok200, @"代理 GET 200：256 字节逐字节保真",
                      [NSString stringWithFormat:@"status=%ld len=%lu",
                       (long)resp.statusCode, (unsigned long)data.length]);
                check([g_lastRequestUA isEqualToString:@"YingxiaSmoke/1.0"],
                      @"自定义头（UA）转发到上游", g_lastRequestUA ?: @"(未收到 UA)");

                // Range 206 切片（AVPlayer seek 依赖）
                NSMutableURLRequest *rangeReq = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:proxyURL]];
                [rangeReq setValue:@"bytes=100-109" forHTTPHeaderField:@"Range"];
                NSData *rangeData = SyncFetch(rangeReq, &resp);
                BOOL ok206 = resp.statusCode == 206 && rangeData.length == 10 && PayloadMatches(rangeData, 100);
                check(ok206, @"代理 Range 206：bytes=100-109 切片保真",
                      [NSString stringWithFormat:@"status=%ld len=%lu",
                       (long)resp.statusCode, (unsigned long)rangeData.length]);

                // 篡改签名 → 403
                NSString *tampered = [NSString stringWithFormat:@"%@00", proxyURL]; // s 变 66 字符
                NSData *badData = SyncFetch([NSURLRequest requestWithURL:[NSURL URLWithString:tampered]], &resp);
                check(resp.statusCode == 403, @"篡改签名被拒（403）",
                      [NSString stringWithFormat:@"status=%ld", (long)resp.statusCode]);
            }
        }

        printf("\n%d failure(s)\n", g_failures);
        return g_failures == 0 ? 0 : 1;
    }
}
