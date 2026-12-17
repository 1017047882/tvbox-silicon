// 本地回环媒体代理实现（批次 11c-2）
// BSD socket 只读请求行+头（≤16KB），转发由每连接 NSURLSession 流式代理回写。
// 签名：HMAC-SHA256(key, t + "." + h)，key 进程启动随机 32 字节，外部不可伪造。
#import "YGMediaProxy.h"
#import "YGModels.h"
#include <CommonCrypto/CommonHMAC.h>
#include <CommonCrypto/CommonDigest.h>
#include <Security/SecRandom.h>
#include <sys/socket.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <unistd.h>
#include <errno.h>
#include <string.h>
#include <fcntl.h>

#pragma mark - base64url（无填充，URL 安全）

static NSString *YGB64URLEncode(NSData *data) {
    NSString *b64 = [data base64EncodedStringWithOptions:0];
    b64 = [(NSString *)b64 stringByReplacingOccurrencesOfString:@"+" withString:@"-"];
    b64 = [(NSString *)b64 stringByReplacingOccurrencesOfString:@"/" withString:@"_"];
    while (b64.length && [b64 hasSuffix:@"="]) b64 = [(NSString *)b64 substringToIndex:b64.length - 1];
    return b64;
}

static NSData *YGB64URLDecode(NSString *s) {
    NSString *t = [(NSString *)s stringByReplacingOccurrencesOfString:@"-" withString:@"+"];
    t = [(NSString *)t stringByReplacingOccurrencesOfString:@"_" withString:@"/"];
    while (t.length % 4 != 0) t = [(NSString *)t stringByAppendingString:@"="];
    return [[NSData alloc] initWithBase64EncodedString:t options:0];
}

#pragma mark - socket 写工具

/// 写满全部字节（SO_NOSIGPIPE 已在连接上设置）；失败返回 NO
static BOOL YGWriteAll(int fd, const void *bytes, size_t len) {
    const char *p = (const char *)bytes;
    while (len > 0) {
        ssize_t n = send(fd, p, len, 0);
        if (n <= 0) {
            if (n < 0 && (errno == EINTR)) continue;
            return NO;
        }
        p += n; len -= (size_t)n;
    }
    return YES;
}

static BOOL YGWriteText(int fd, NSString *text) {
    NSData *d = [text dataUsingEncoding:NSUTF8StringEncoding];
    return YGWriteAll(fd, d.bytes, d.length);
}

/// 简单错误响应（签名失败/参数缺失等本地错误，不转发上游）
static void YGWriteLocalError(int fd, int status, NSString *reason) {
    NSData *body = [(reason ?: @"") dataUsingEncoding:NSUTF8StringEncoding];
    NSString *head = [NSString stringWithFormat:
        @"HTTP/1.1 %d Error\r\nContent-Type: text/plain; charset=utf-8\r\n"
         "Content-Length: %lu\r\nConnection: close\r\n\r\n",
        status, (unsigned long)body.length];
    if (!YGWriteText(fd, head)) return;
    YGWriteAll(fd, body.bytes, body.length);
}

/// 常数时间比较（避免时序侧信道）
static BOOL YGConstTimeEqual(const uint8_t *a, const uint8_t *b, size_t len) {
    uint8_t diff = 0;
    for (size_t i = 0; i < len; i++) diff |= a[i] ^ b[i];
    return diff == 0;
}

#pragma mark - 每连接代理对象

@interface YGProxyConnection : NSObject <NSURLSessionDataDelegate>
@property (nonatomic, assign) int fd;
@property (nonatomic, strong) NSURLSession *session;
@property (nonatomic, strong) NSMutableURLRequest *upstreamRequest;
@property (nonatomic, assign) BOOL headOnly;      ///< HEAD：只回头不回体
@property (nonatomic, assign) BOOL wroteAnything; ///< 已回写响应（含头）
@property (nonatomic, assign) BOOL failed;
@end

@implementation YGProxyConnection

- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task
    didReceiveResponse:(NSURLResponse *)response
     completionHandler:(void (^)(NSURLSessionResponseDisposition))completionHandler {
    NSHTTPURLResponse *resp = (NSHTTPURLResponse *)response;
    // 上游拒绝（403 风控/防盗链/失效链接）：终止转发并回写可读错误，播放器侧才看得见原因
    if (resp.statusCode >= 400) {
        self.failed = YES;
        completionHandler(NSURLSessionResponseCancel);
        YGWriteLocalError(self.fd, resp.statusCode,
            [NSString stringWithFormat:@"上游返回 HTTP %ld（可能被 CDN 拒绝）", (long)resp.statusCode]);
        if (self.fd >= 0) close(self.fd);
        self.fd = -1;
        [self.session finishTasksAndInvalidate];
        return;
    }
    // 逐字节保真：转发上游状态码与实体头；剥 hop-by-hop / 传输编码 / 内容编码
    // （NSURLSession 已自动解压 gzip，保留 Content-Encoding 会让播放器二次解压失败）
    NSMutableString *head = [NSMutableString stringWithFormat:
        @"HTTP/1.1 %ld %@\r\n", (long)resp.statusCode,
        [[NSHTTPURLResponse localizedStringForStatusCode:resp.statusCode] ?: @"" uppercaseString]];
    [head appendFormat:@"Connection: close\r\n"];
    for (NSString *key in resp.allHeaderFields) {
        NSString *lk = [(NSString *)key lowercaseString];
        if ([lk isEqualToString:@"transfer-encoding"] ||
            [lk isEqualToString:@"connection"] ||
            [lk isEqualToString:@"keep-alive"] ||
            [lk isEqualToString:@"content-encoding"] ||
            [lk isEqualToString:@"proxy-connection"]) continue;
        id v = resp.allHeaderFields[key];
        if (![v isKindOfClass:[NSString class]]) continue;
        [head appendFormat:@"%@: %@\r\n", key, v];
    }
    [head appendString:@"\r\n"];
    self.wroteAnything = YES;
    if (!YGWriteText(self.fd, head)) { self.failed = YES; [self.session invalidateAndCancel]; }
    completionHandler(NSURLSessionResponseAllow);
}

- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task
        didReceiveData:(NSData *)data {
    if (self.failed || self.headOnly) return;
    if (!YGWriteAll(self.fd, data.bytes, data.length)) {
        self.failed = YES;
        [self.session invalidateAndCancel];
    }
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
        didCompleteWithError:(NSError *)error {
    if (!self.wroteAnything) {
        // 上游连接都没建立成功：回 502，AVPlayer 才能报告明确错误
        YGWriteLocalError(self.fd, 502, error.localizedDescription ?: @"upstream connect failed");
    }
    // 已开流后出错：直接关连接，播放器读到 EOF 视为截断（Range 重试由播放器负责）
    if (self.fd >= 0) close(self.fd);
    self.fd = -1;
    // 打破 session↔delegate 保留环（session 保留 delegate 直至 invalidate）
    [self.session finishTasksAndInvalidate];
}

@end

#pragma mark - 代理主体

static const NSUInteger YGProxyMaxConns = 8; ///< 并发上限（1GB 设备红线）
#define YGProxyMaxHeaderBytes 16384          ///< 请求头读取上限

@interface YGMediaProxy ()
@property (nonatomic, strong) NSLock *stateLock; ///< 保护 port/started（避免 block 捕获 out-parameter）
@property (nonatomic, assign) BOOL started;
@property (nonatomic, assign) NSUInteger port;
@property (nonatomic, assign) int listenFD;
@property (nonatomic, strong) NSData *hmacKey;
@property (nonatomic, strong) dispatch_semaphore_t connSlots; ///< 并发闸门
@property (nonatomic, strong) NSURLSessionConfiguration *sessionCfg;
@end

@implementation YGMediaProxy

+ (instancetype)shared {
    static YGMediaProxy *instance;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ instance = [[YGMediaProxy alloc] init]; });
    return instance;
}

- (instancetype)init {
    if (self = [super init]) {
        _stateLock = [[NSLock alloc] init];
        _listenFD = -1;
        uint8_t key[32];
        // 进程内 HMAC 密钥：SecRandomCopyBytes 取系统安全随机池
        (void)SecRandomCopyBytes(kSecRandomDefault, sizeof(key), key);
        _hmacKey = [NSData dataWithBytes:key length:sizeof(key)];
        _connSlots = dispatch_semaphore_create((long)YGProxyMaxConns);
        _sessionCfg = [NSURLSessionConfiguration defaultSessionConfiguration];
        _sessionCfg.timeoutIntervalForRequest = 60.0;
        _sessionCfg.timeoutIntervalForResource = 600.0;
        _sessionCfg.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
    }
    return self;
}

#pragma mark 启动监听

- (NSString *)baseURL {
    [self ensureStarted:NULL];
    [self.stateLock lock];
    NSString *base = [NSString stringWithFormat:@"http://127.0.0.1:%lu", (unsigned long)self.port];
    [self.stateLock unlock];
    return base;
}

- (BOOL)startOnPort:(NSUInteger)port error:(NSError **)error {
    [self.stateLock lock];
    BOOL ok = [self startWithPort:port error:error];
    [self.stateLock unlock];
    return ok;
}

/// 幂等启动（生产路径 port 0 = 系统分配）；顺序代码直接传 out-parameter，无 block 捕获
- (BOOL)ensureStarted:(NSError **)error {
    [self.stateLock lock];
    BOOL ok = YES;
    if (!self.started) ok = [self startWithPort:0 error:error];
    [self.stateLock unlock];
    return ok;
}

/// 内部启动（须持 stateLock 调用；started 置位后 socket 生命周期交给 accept 线程）
- (BOOL)startWithPort:(NSUInteger)port error:(NSError **)error {
    if (self.started) return YES;
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0) { if (error) *error = YGError(YGErrorCodeNetwork, @"socket 创建失败"); return NO; }
    int reuse = 1;
    setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, sizeof(reuse));
    struct sockaddr_in addr;
    memset(&addr, 0, sizeof(addr));
    addr.sin_family = AF_INET;
    addr.sin_addr.s_addr = inet_addr("127.0.0.1"); // 只绑回环：外部进程/设备不可达
    addr.sin_port = htons((uint16_t)port);
    if (bind(fd, (struct sockaddr *)&addr, sizeof(addr)) != 0) {
        close(fd);
        if (error) *error = YGError(YGErrorCodeNetwork, @"绑定 127.0.0.1 失败（端口占用？）");
        return NO;
    }
    if (listen(fd, 16) != 0) {
        close(fd);
        if (error) *error = YGError(YGErrorCodeNetwork, @"listen 失败");
        return NO;
    }
    if (port == 0) {
        struct sockaddr_in bound;
        socklen_t blen = sizeof(bound);
        getsockname(fd, (struct sockaddr *)&bound, &blen);
        self.port = ntohs(bound.sin_port);
    } else {
        self.port = port;
    }
    self.listenFD = fd;
    self.started = YES;
    NSThread *t = [[NSThread alloc] initWithTarget:self selector:@selector(acceptLoop) object:nil];
    t.name = @"yg-mediaproxy-accept";
    [t start];
    return YES;
}

/// accept 循环（常驻线程；单例进程生命周期内不退出）
- (void)acceptLoop {
    for (;;) {
        int fd = accept(self.listenFD, NULL, NULL);
        if (fd < 0) {
            if (errno == EINTR) continue;
            break; // 监听 socket 关闭
        }
        int nosig = 1;
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &nosig, sizeof(nosig));
        struct timeval tv = { 15, 0 }; // 读写超时：防播放器异常退出后连接悬挂
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            [self handleConnection:fd];
        });
    }
}

#pragma mark 请求处理

- (void)handleConnection:(int)fd {
    // 并发闸门：满员直接 503（播放器会重试）
    if (dispatch_semaphore_wait(self.connSlots, DISPATCH_TIME_NOW) != 0) {
        YGWriteLocalError(fd, 503, @"proxy busy");
        close(fd);
        return;
    }
    @try {
        [self serveConnection:fd];
    } @finally {
        dispatch_semaphore_signal(self.connSlots);
    }
}

- (void)serveConnection:(int)fd {
    // 1. 读到 \r\n\r\n（上限 16KB）
    char buf[YGProxyMaxHeaderBytes];
    size_t total = 0;
    while (total < YGProxyMaxHeaderBytes - 1) {
        ssize_t n = recv(fd, buf + total, YGProxyMaxHeaderBytes - 1 - total, 0);
        if (n <= 0) { if (n < 0 && errno == EINTR) continue; close(fd); return; }
        total += (size_t)n;
        buf[total] = '\0';
        if (strstr(buf, "\r\n\r\n")) break;
    }
    buf[total] = '\0';
    NSString *requestText = [[NSString alloc] initWithBytes:buf length:total encoding:NSUTF8StringEncoding];
    if (requestText == nil) { YGWriteLocalError(fd, 400, @"bad request"); close(fd); return; }

    // 2. 请求行 + Range 头
    NSArray *lines = [requestText componentsSeparatedByString:@"\r\n"];
    NSArray *parts = [lines.firstObject componentsSeparatedByString:@" "];
    if (parts.count < 2) { YGWriteLocalError(fd, 400, @"bad request line"); close(fd); return; }
    NSString *method = parts[0];
    NSString *target = parts[1];
    BOOL isGet = [method caseInsensitiveCompare:@"GET"] == NSOrderedSame;
    BOOL headOnly = [method caseInsensitiveCompare:@"HEAD"] == NSOrderedSame;
    if (!isGet && !headOnly) {
        YGWriteLocalError(fd, 405, @"method not allowed");
        close(fd);
        return;
    }
    NSString *rangeHeader = nil;
    for (NSUInteger i = 1; i < lines.count; i++) {
        NSRange colon = [lines[i] rangeOfString:@":"];
        if (colon.location == NSNotFound) continue;
        NSString *name = [[(NSString *)lines[i] substringToIndex:colon.location]
                          stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if ([name caseInsensitiveCompare:@"Range"] == NSOrderedSame) {
            rangeHeader = [[(NSString *)lines[i] substringFromIndex:colon.location + 1]
                           stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
            break;
        }
    }

    // 3. 解析 query（t=目标 b64url，h=头 JSON b64url，s=HMAC hex）
    NSRange qmark = [target rangeOfString:@"?"];
    NSString *query = qmark.location == NSNotFound ? @"" : [(NSString *)target substringFromIndex:qmark.location + 1];
    NSString *pt = nil, *ph = nil, *ps = nil;
    for (NSString *pair in [query componentsSeparatedByString:@"&"]) {
        NSRange eq = [pair rangeOfString:@"="];
        if (eq.location == NSNotFound) continue;
        NSString *k = [(NSString *)pair substringToIndex:eq.location];
        NSString *v = [(NSString *)pair substringFromIndex:eq.location + 1];
        if ([k isEqualToString:@"t"]) pt = v;
        else if ([k isEqualToString:@"h"]) ph = v;
        else if ([k isEqualToString:@"s"]) ps = v;
    }
    if (![target hasPrefix:@"/m?"] || pt == nil || ps == nil) {
        YGWriteLocalError(fd, 404, @"not found");
        close(fd);
        return;
    }

    // 4. 签名校验（对原始 t/h 串计算；先验签再解码，防注入）
    if (![self verifySignatureForTarget:pt headers:ph ?: @"" signature:ps]) {
        YGWriteLocalError(fd, 403, @"bad signature");
        close(fd);
        return;
    }
    NSData *urlData = YGB64URLDecode(pt);
    NSString *targetURL = urlData ? [[NSString alloc] initWithData:urlData encoding:NSUTF8StringEncoding] : nil;
    NSDictionary *forwardHeaders = nil;
    if (ph.length) {
        NSData *hData = YGB64URLDecode(ph);
        if (hData) forwardHeaders = [NSJSONSerialization JSONObjectWithData:hData options:0 error:NULL];
        if (![forwardHeaders isKindOfClass:[NSDictionary class]]) forwardHeaders = nil;
    }
    NSURL *upstream = targetURL ? [NSURL URLWithString:targetURL] : nil;
    BOOL schemeOK = upstream != nil &&
        ([upstream.scheme caseInsensitiveCompare:@"http"] == NSOrderedSame ||
         [upstream.scheme caseInsensitiveCompare:@"https"] == NSOrderedSame);
    if (!schemeOK) {
        YGWriteLocalError(fd, 400, @"invalid target url");
        close(fd);
        return;
    }

    // 5. 构造上游请求（Range 原样透传：AVPlayer seek 全靠它）
    NSMutableURLRequest *req = [[NSMutableURLRequest alloc] initWithURL:upstream
        cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:60.0];
    [req setHTTPMethod:headOnly ? @"HEAD" : @"GET"];
    for (NSString *k in forwardHeaders) {
        if (![forwardHeaders[k] isKindOfClass:[NSString class]]) continue;
        [req setValue:forwardHeaders[k] forHTTPHeaderField:k];
    }
    if (rangeHeader.length) [req setValue:rangeHeader forHTTPHeaderField:@"Range"];
    // 嗅探器注册的全局 NSURLProtocol 在嗅探窗口内会拦截所有 .mp4/.m3u8；
    // 给代理上游请求打豁免标记，避免正在播放的媒体流被误判为嗅探候选而取消。
    [NSURLProtocol setProperty:@YES forKey:@"YGMediaProxyRequest" inRequest:req];

    // 6. 流式转发
    YGProxyConnection *conn = [[YGProxyConnection alloc] init];
    conn.fd = fd;
    conn.headOnly = headOnly;
    conn.upstreamRequest = req;
    conn.session = [NSURLSession sessionWithConfiguration:self.sessionCfg
                                                 delegate:conn delegateQueue:nil];
    NSURLSessionDataTask *task = [conn.session dataTaskWithRequest:req];
    [task resume];
    // conn 生命周期：session 保留 delegate 至 finishTasksAndInvalidate
    //（didCompleteWithError 中触发），无需外部持有
}

- (BOOL)verifySignatureForTarget:(NSString *)t headers:(NSString *)h signature:(NSString *)hexSig {
    if (hexSig.length != 64) return NO;
    NSData *message = [[NSString stringWithFormat:@"%@.%@", t, h] dataUsingEncoding:NSUTF8StringEncoding];
    uint8_t mac[CC_SHA256_DIGEST_LENGTH];
    CCHmac(kCCHmacAlgSHA256, self.hmacKey.bytes, self.hmacKey.length,
           message.bytes, message.length, mac);
    // hex 串转 32 字节后常数时间比较
    uint8_t given[32];
    const char *c = hexSig.UTF8String;
    for (int i = 0; i < 32; i++) {
        unsigned int byte = 0;
        if (sscanf(c + i * 2, "%2x", &byte) != 1) return NO;
        given[i] = (uint8_t)byte;
    }
    return YGConstTimeEqual(mac, given, 32);
}

#pragma mark URL 生成

- (nullable NSString *)proxyURLFor:(NSString *)targetURL
                           headers:(nullable NSDictionary<NSString *, NSString *> *)headers
                             error:(NSError **)error {
    if (!self.started && ![self ensureStarted:error]) return nil;
    NSURL *target = [NSURL URLWithString:targetURL ?: @""];
    BOOL schemeOK = target != nil && target.host.length > 0 &&
        ([target.scheme caseInsensitiveCompare:@"http"] == NSOrderedSame ||
         [target.scheme caseInsensitiveCompare:@"https"] == NSOrderedSame);
    if (!schemeOK) {
        if (error) *error = YGError(YGErrorCodeParse, @"媒体地址无效");
        return nil;
    }
    NSData *tData = [(targetURL ?: @"") dataUsingEncoding:NSUTF8StringEncoding];
    NSString *t = YGB64URLEncode(tData);
    NSString *h = @"";
    if (headers.count) {
        NSData *hData = [NSJSONSerialization dataWithJSONObject:headers options:0 error:NULL];
        if (hData) h = YGB64URLEncode(hData);
    }
    NSString *sig = [self signatureForTarget:t headers:h];
    [self.stateLock lock];
    NSString *base = [NSString stringWithFormat:@"http://127.0.0.1:%lu", (unsigned long)self.port];
    [self.stateLock unlock];
    return [NSString stringWithFormat:@"%@/m?t=%@&h=%@&s=%@", base, t, h, sig];
}

- (NSString *)signatureForTarget:(NSString *)t headers:(NSString *)h {
    NSData *message = [[NSString stringWithFormat:@"%@.%@", t, h] dataUsingEncoding:NSUTF8StringEncoding];
    uint8_t mac[CC_SHA256_DIGEST_LENGTH];
    CCHmac(kCCHmacAlgSHA256, self.hmacKey.bytes, self.hmacKey.length,
           message.bytes, message.length, mac);
    NSMutableString *hex = [NSMutableString stringWithCapacity:64];
    for (NSUInteger i = 0; i < sizeof(mac); i++) [hex appendFormat:@"%02x", mac[i]];
    return hex;
}

@end
