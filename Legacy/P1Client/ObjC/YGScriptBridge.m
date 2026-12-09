// 脚本宿主桥实现（上游 ScriptBridge / ScriptHTTP / ScriptURL / ScriptCrypto 的 ObjC 转写）
#import "YGScriptBridge.h"
// macOS 主机编译（原生冒烟）时 CommonCrypto umbrella 不完整，显式引子头（iOS SDK 两者皆可）
#include <CommonCrypto/CommonDigest.h>
#include <CommonCrypto/CommonCryptor.h>
#include <CommonCrypto/CommonHMAC.h>
// macOS SDK 的 CommonDigest.h 无 iOS 的 kCC*DigestLength 枚举，此处统一兼容（数字=摘要字节长度）
#ifndef kCCMD5DigestLength
#define kCCMD5DigestLength 16
#endif
#ifndef kCCSHA1DigestLength
#define kCCSHA1DigestLength 20
#endif
#ifndef kCCSHA256DigestLength
#define kCCSHA256DigestLength 32
#endif
#ifndef kCCSHA512DigestLength
#define kCCSHA512DigestLength 64
#endif
#import <zlib.h>
#import <Security/Security.h>

#pragma mark - 会话（重定向控制）

@interface YGStopRedirects : NSObject <NSURLSessionDataDelegate>
@end
@implementation YGStopRedirects
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request completionHandler:(void (^)(NSURLRequest *))completionHandler {
    completionHandler(nil); // redirect:false 语义：停在 3xx 应答
}
@end

#pragma mark - 桥实现

@interface YGScriptBridge ()
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSString *> *supplied;   ///< 预置模块
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSString *> *moduleCache;///< 下载缓存
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSString *> *prefs;      ///< local 存储
@property (nonatomic, strong) NSURLSession *followingSession;
@property (nonatomic, strong) NSURLSession *stoppingSession;
@end

@implementation YGScriptBridge

- (instancetype)init {
    self = [super init];
    if (self) {
        _supplied = [NSMutableDictionary dictionary];
        _moduleCache = [NSMutableDictionary dictionary];
        _prefs = [NSMutableDictionary dictionary];
        _assetsRoot = @"";
        NSURLSessionConfiguration *config = [NSURLSessionConfiguration defaultSessionConfiguration];
        _followingSession = [NSURLSession sessionWithConfiguration:config];
        _stoppingSession = [NSURLSession sessionWithConfiguration:config delegate:[[YGStopRedirects alloc] init] delegateQueue:nil];
    }
    return self;
}

- (void)supplyModuleSource:(NSString *)source forAddress:(NSString *)address {
    if (address.length && source != nil) self.supplied[address] = source;
}

/// 错误统一为 \x01 前缀（向 JS 抛 Error）
static NSString *YGScriptError(NSString *message) {
    return [NSString stringWithFormat:@"\x01%@", message];
}

static NSString *YGJSONString(id object) {
    NSData *data = [NSJSONSerialization dataWithJSONObject:object options:0 error:NULL];
    return data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
}

- (nullable NSString *)answerOperation:(NSString *)operation argument:(NSString *)argument {
    @try {
        NSDictionary *o = argument.length ? [NSJSONSerialization JSONObjectWithData:[argument dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL] : nil;
        if ([operation isEqualToString:@"log"]) {
            NSLog(@"[script] %@", argument ?: @"");
            return nil;
        }
        if ([operation isEqualToString:@"resolve"]) return [self opResolve:argument];
        if ([operation isEqualToString:@"module"])  return [self opModule:argument];
        if ([operation isEqualToString:@"http"])    return [self opHTTP:argument];
        if ([operation isEqualToString:@"encode"])  return [[argument dataUsingEncoding:NSUTF8StringEncoding] base64EncodedStringWithOptions:0];
        if ([operation isEqualToString:@"decode"])  return [self opDecode:o];
        if ([operation isEqualToString:@"md5"])     return [self md5Hex:[argument dataUsingEncoding:NSUTF8StringEncoding]];
        if ([operation isEqualToString:@"crypto"])  return [self opCrypto:o];
        if ([operation isEqualToString:@"url"])     return [self opURL:o];
        if ([operation isEqualToString:@"local"])   return [self opLocal:argument];
        return YGScriptError([NSString stringWithFormat:@"unsupported host operation %@", operation]);
    } @catch (NSException *exception) {
        return YGScriptError(exception.reason ?: exception.name);
    }
}

#pragma mark - 模块解析与加载

/// drpy2 遗留库重定向（上游 ScriptAssets.retired：qu.ax 镜像已失效，映射到内置 lib 副本）
static NSString *YGRetiredRedirect(NSString *address) {
    static NSDictionary<NSString *, NSString *> *map;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        map = @{ @"cLFE.js": @"jsencrypt.js",
                 @"kOUW.js": @"node-rsa.js",
                 @"ucoN.js": @"pako.min.js",
                 @"XUKQ.js": @"模板.js",
                 @"wYCz.js": @"gbk.js" };
    });
    NSRange range = [address rangeOfString:@"/qu\\.ax/(\\w+\\.js)$" options:NSRegularExpressionSearch];
    if (range.location == NSNotFound) return nil;
    NSString *prefix = @"/qu.ax/";
    NSString *name = [address substringWithRange:NSMakeRange(range.location + prefix.length, range.length - prefix.length)];
    NSString *retired = map[name];
    return retired ? [@"assets://js/lib/" stringByAppendingString:retired] : nil;
}

/// "base\nname" → 绝对地址（assets:// 目录内做相对路径归一化，其余 URL 拼接）
- (NSString *)opResolve:(NSString *)argument {
    NSArray<NSString *> *parts = [argument componentsSeparatedByString:@"\n"];
    if (parts.count != 2) return YGScriptError(@"invalid module specifier");
    NSString *base = parts[0], *name = parts[1];
    if ([name hasPrefix:@"lib/"]) return [@"assets://js/" stringByAppendingString:name]; // drpy2 内置库
    if ([name hasPrefix:@"assets://"] || [name hasPrefix:@"http://"] ||
        [name hasPrefix:@"https://"] || [name hasPrefix:@"data:"]) return YGRetiredRedirect(name) ?: name;
    if ([base hasPrefix:@"assets://"]) {
        // 相对路径归一化（支持 ./ 与 ../）：先剥 scheme 取目录段，逐段合并后拼回
        NSString *path = [base substringFromIndex:@"assets://".length];
        NSMutableArray<NSString *> *segs = [NSMutableArray array];
        for (NSString *seg in [path componentsSeparatedByString:@"/"]) {
            if (seg.length == 0) continue;
            if ([segs count] > 0 || [seg isEqualToString:@"assets:"] == NO) [segs addObject:seg];
        }
        if (segs.count) [segs removeLastObject]; // 去掉文件名，留目录
        for (NSString *seg in [name componentsSeparatedByString:@"/"]) {
            if (seg.length == 0 || [seg isEqualToString:@"."]) continue;
            if ([seg isEqualToString:@".."]) { if (segs.count) [segs removeLastObject]; continue; }
            [segs addObject:seg];
        }
        return [@"assets://" stringByAppendingString:[segs componentsJoinedByString:@"/"]];
    }
    NSURL *resolved = [NSURL URLWithString:name relativeToURL:[NSURL URLWithString:base]];
    if (resolved == nil) return YGScriptError(@"invalid module specifier");
    return YGRetiredRedirect(resolved.absoluteString) ?: resolved.absoluteString;
}

/// 模块源码：预置 → assets:// → http 下载（内存缓存）
- (NSString *)opModule:(NSString *)address {
    NSString *supplied = self.supplied[address];
    if (supplied != nil) return supplied;
    if ([address hasPrefix:@"assets://"]) {
        NSString *relative = [address substringFromIndex:@"assets://".length];
        NSString *path = [self.assetsRoot stringByAppendingPathComponent:relative];
        NSString *source = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:NULL];
        return source ?: YGScriptError([NSString stringWithFormat:@"no bundled module %@", address]);
    }
    NSString *cached = self.moduleCache[address];
    if (cached != nil) return cached;
    NSString *answer = [self performHTTPJSON:@{ @"url": address ?: @"", @"timeout": @20000 } error:NULL];
    NSDictionary *parsed = answer.length ? [NSJSONSerialization JSONObjectWithData:[answer dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL] : nil;
    NSInteger code = [parsed[@"code"] integerValue];
    NSString *content = parsed[@"content"];
    if (code >= 200 && code < 300 && content.length > 0) {
        self.moduleCache[address] = content;
        return content;
    }
    return YGScriptError([NSString stringWithFormat:@"cannot download module %@ (HTTP %ld)", address, (long)code]);
}

#pragma mark - HTTP

/// 同步执行 HTTP（信号量阻塞 VM 线程，与上游一致）；argument 为 JSON 请求字符串
- (NSString *)opHTTP:(NSString *)argument {
    NSDictionary *o = argument.length ? [NSJSONSerialization JSONObjectWithData:[argument dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL] : nil;
    return [self performHTTPJSON:o error:NULL] ?: YGScriptError(@"invalid http request");
}

- (nullable NSString *)performHTTPJSON:(id)optionsRef error:(NSError **)outError {
    if (![optionsRef isKindOfClass:[NSDictionary class]]) return nil;
    NSDictionary *o = optionsRef;
    NSString *urlString = o[@"url"];
    if (![urlString isKindOfClass:[NSString class]] || urlString.length == 0) return nil;
    NSURL *url = [NSURL URLWithString:urlString];
    if (url.scheme == nil || (![url.scheme.lowercaseString isEqualToString:@"http"] && ![url.scheme.lowercaseString isEqualToString:@"https"])) return nil;

    double timeoutMs = [o[@"timeout"] isKindOfClass:[NSNumber class]] ? [o[@"timeout"] doubleValue] : 20000;
    NSTimeInterval timeout = MIN(30.0, MAX(1.0, timeoutMs / 1000.0));
    NSMutableURLRequest *request = [[NSMutableURLRequest alloc] initWithURL:url cachePolicy:NSURLRequestUseProtocolCachePolicy timeoutInterval:timeout];
    NSString *method = ([o[@"method"] isKindOfClass:[NSString class]] ? [(NSString *)o[@"method"] uppercaseString] : @"GET");
    if ([method isEqualToString:@"HEADER"]) method = @"HEAD";
    request.HTTPMethod = method;

    NSMutableDictionary<NSString *, NSString *> *headers = [NSMutableDictionary dictionary];
    if ([o[@"headers"] isKindOfClass:[NSDictionary class]]) {
        for (NSString *field in o[@"headers"]) {
            id value = o[@"headers"][field];
            if ([value isKindOfClass:[NSString class]]) headers[field] = value;
        }
    }
    BOOL hasUserAgent = NO;
    for (NSString *field in headers.allKeys) {
        if ([field.lowercaseString isEqualToString:@"user-agent"]) { hasUserAgent = YES; break; }
    }
    if (!hasUserAgent) headers[@"User-Agent"] = @"Mozilla/5.0";
    for (NSString *field in headers) {
        NSString *value = headers[field];
        if ([field rangeOfString:@"\n"].location == NSNotFound && [value rangeOfString:@"\n"].location == NSNotFound) {
            [request setValue:value forHTTPHeaderField:field];
        }
    }
    BOOL isBodyMethod = ![method isEqualToString:@"GET"] && ![method isEqualToString:@"HEAD"];
    if (isBodyMethod) {
        NSString *bodyBase64 = [o[@"bodyBase64"] isKindOfClass:[NSString class]] ? o[@"bodyBase64"] : nil;
        if (bodyBase64.length) {
            request.HTTPBody = [[NSData alloc] initWithBase64EncodedString:bodyBase64 options:NSDataBase64DecodingIgnoreUnknownCharacters] ?: [NSData data];
        } else if ([o[@"body"] isKindOfClass:[NSString class]]) {
            request.HTTPBody = [o[@"body"] dataUsingEncoding:NSUTF8StringEncoding];
        }
    }
    if ([o[@"cookies"] isKindOfClass:[NSNumber class]] && [(NSNumber *)o[@"cookies"] boolValue] == NO) {
        request.HTTPShouldHandleCookies = NO;
    }
    BOOL stopsRedirects = [o[@"redirect"] isKindOfClass:[NSNumber class]] && [(NSNumber *)o[@"redirect"] boolValue] == NO;

    __block NSData *data = nil;
    __block NSURLResponse *response = nil;
    __block NSError *error = nil;
    dispatch_semaphore_t semaphore = dispatch_semaphore_create(0);
    NSURLSessionTask *task = [stopsRedirects ? self.stoppingSession : self.followingSession
        dataTaskWithRequest:request
          completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
        data = d; response = r; error = e;
        dispatch_semaphore_signal(semaphore);
    }];
    [task resume];
    dispatch_semaphore_wait(semaphore, DISPATCH_TIME_FOREVER);

    NSMutableDictionary *answer = [NSMutableDictionary dictionary];
    NSURL *finalURL = response.URL ?: url;
    answer[@"url"] = finalURL.absoluteString ?: @"";
    answer[@"host"] = finalURL.host ?: @"";
    NSHTTPURLResponse *http = (NSHTTPURLResponse *)response;
    if (error != nil) {
        answer[@"code"] = @0;
        answer[@"content"] = @"";
        answer[@"failed"] = [NSString stringWithFormat:@"Network request to %@ failed: %@", finalURL.host ?: @"", error.localizedDescription];
    } else {
        answer[@"code"] = @(http.statusCode);
        NSMutableDictionary<NSString *, NSString *> *fields = [NSMutableDictionary dictionary];
        for (NSString *field in http.allHeaderFields) {
            fields[field.lowercaseString] = [NSString stringWithFormat:@"%@", http.allHeaderFields[field]];
        }
        answer[@"headers"] = fields;
        NSData *body = data ?: [NSData data];
        BOOL binary = [o[@"binary"] isKindOfClass:[NSNumber class]] && [(NSNumber *)o[@"binary"] boolValue];
        if (binary) {
            answer[@"base64"] = [body base64EncodedStringWithOptions:0];
        } else {
            NSString *encodingName = [o[@"encoding"] isKindOfClass:[NSString class]] ? o[@"encoding"] : @"utf-8";
            answer[@"content"] = [self textOfData:body encodingName:encodingName] ?: @"";
        }
    }
    return YGJSONString(answer);
}

/// 按编码名解文本（UTF-8 默认；GBK/GB2312/GB18030/Big5 经 IANA 名解析）
- (nullable NSString *)textOfData:(NSData *)data encodingName:(NSString *)name {
    NSString *label = name.lowercaseString;
    if (label.length == 0 || [label isEqualToString:@"utf-8"] || [label isEqualToString:@"utf8"]) {
        return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding]
            ?: [[NSString alloc] initWithData:data encoding:CFStringConvertEncodingToNSStringEncoding(kCFStringEncodingGB_18030_2000)];
    }
    CFStringEncoding cf = CFStringConvertIANACharSetNameToEncoding((__bridge CFStringRef)label);
    if (cf != kCFStringEncodingInvalidId) {
        NSStringEncoding ns = CFStringConvertEncodingToNSStringEncoding(cf);
        NSString *text = [[NSString alloc] initWithData:data encoding:ns];
        if (text != nil) return text;
    }
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
}

/// base64(UTF-8 文本) → 文本（decode：{base64, encoding}）
- (nullable NSString *)opDecode:(NSDictionary *)o {
    if (![o isKindOfClass:[NSDictionary class]]) return YGScriptError(@"invalid decode request");
    NSString *base64 = [o[@"base64"] isKindOfClass:[NSString class]] ? o[@"base64"] : @"";
    NSData *data = [[NSData alloc] initWithBase64EncodedString:base64 options:NSDataBase64DecodingIgnoreUnknownCharacters] ?: [NSData data];
    NSString *encodingName = [o[@"encoding"] isKindOfClass:[NSString class]] ? o[@"encoding"] : @"utf-8";
    return [self textOfData:data encodingName:encodingName] ?: @"";
}

#pragma mark - crypto

/// 二进制字段：XText(UTF-8) / XHex / X(base64)
- (nullable NSData *)bytesNamed:(NSString *)name from:(NSDictionary *)o {
    id text = o[[NSString stringWithFormat:@"%@Text", name]];
    if ([text isKindOfClass:[NSString class]]) return [text dataUsingEncoding:NSUTF8StringEncoding];
    id hex = o[[NSString stringWithFormat:@"%@Hex", name]];
    if ([hex isKindOfClass:[NSString class]]) return [self dataFromHex:hex];
    id raw = o[name];
    if ([raw isKindOfClass:[NSString class]]) {
        NSData *data = [[NSData alloc] initWithBase64EncodedString:raw options:NSDataBase64DecodingIgnoreUnknownCharacters];
        return data ?: [NSData data];
    }
    return [NSData data];
}

- (NSData *)dataFromHex:(NSString *)hex {
    NSMutableData *data = [NSMutableData data];
    NSUInteger length = hex.length / 2;
    char buffer[3] = {0};
    for (NSUInteger i = 0; i < length; i++) {
        buffer[0] = [hex characterAtIndex:i * 2];
        buffer[1] = [hex characterAtIndex:i * 2 + 1];
        unsigned byte = 0;
        sscanf(buffer, "%02x", &byte);
        [data appendBytes:&byte length:1];
    }
    return data;
}

- (NSString *)hexOfData:(NSData *)data {
    NSMutableString *hex = [NSMutableString string];
    const unsigned char *bytes = data.bytes;
    for (NSUInteger i = 0; i < data.length; i++) [hex appendFormat:@"%02x", bytes[i]];
    return hex;
}

- (NSString *)opCrypto:(NSDictionary *)o {
    if (![o isKindOfClass:[NSDictionary class]]) return YGScriptError(@"invalid crypto request");
    NSString *op = [o[@"op"] isKindOfClass:[NSString class]] ? o[@"op"] : @"";
    NSString *error = nil;
    if ([op isEqualToString:@"aes"]) return [self cryptoAES:o error:&error];
    if ([op isEqualToString:@"hash"]) return [self cryptoHash:o error:&error];
    if ([op isEqualToString:@"hmac"]) return [self cryptoHMAC:o error:&error];
    if ([op isEqualToString:@"random"]) return [self cryptoRandom:o error:&error];
    if ([op isEqualToString:@"inflate"]) return [self cryptoInflate:o error:&error];
    return YGScriptError([NSString stringWithFormat:@"unsupported crypto op %@", op]);
}

- (NSString *)cryptoAES:(NSDictionary *)o error:(NSString **)error {
    NSData *key = [self bytesNamed:@"key" from:o];
    NSData *iv = [self bytesNamed:@"iv" from:o];
    NSData *data = [self bytesNamed:@"data" from:o];
    BOOL encrypt = [o[@"encrypt"] isKindOfClass:[NSNumber class]] && [(NSNumber *)o[@"encrypt"] boolValue];
    BOOL ecb = [[o[@"mode"] isKindOfClass:[NSString class]] ? [(NSString *)o[@"mode"] uppercaseString] : @"" isEqualToString:@"ECB"];
    BOOL padding = ![o[@"padding"] isKindOfClass:[NSNumber class]] || [(NSNumber *)o[@"padding"] boolValue];
    size_t keySize = key.length;
    if (keySize != kCCKeySizeAES128 && keySize != kCCKeySizeAES192 && keySize != kCCKeySizeAES256) {
        return YGScriptError(@"crypto aes key size invalid");
    }
    CCOperation ccOp = encrypt ? kCCEncrypt : kCCDecrypt;
    CCOptions ccOptions = (padding ? kCCOptionPKCS7Padding : 0) | (ecb ? kCCOptionECBMode : 0);
    NSMutableData *output = [NSMutableData dataWithLength:data.length + kCCBlockSizeAES128];
    size_t moved = 0;
    CCCryptorStatus status = CCCrypt(ccOp, kCCAlgorithmAES, ccOptions,
                                     key.bytes, keySize,
                                     ecb ? NULL : iv.bytes,
                                     data.bytes, data.length,
                                     output.mutableBytes, output.length, &moved);
    if (status != kCCSuccess) {
        if (error) *error = YGScriptError(@"crypto aes failed");
        return YGScriptError(@"crypto aes failed");
    }
    output.length = moved;
    NSString *outputMode = [o[@"output"] isKindOfClass:[NSString class]] ? o[@"output"] : @"base64";
    if ([outputMode isEqualToString:@"hex"]) return YGJSONString(@{ @"hex": [self hexOfData:output] });
    if ([outputMode isEqualToString:@"text"]) return YGJSONString(@{ @"text": [[NSString alloc] initWithData:output encoding:NSUTF8StringEncoding] ?: @"" });
    return YGJSONString(@{ @"data": [output base64EncodedStringWithOptions:0] });
}

- (NSString *)cryptoHash:(NSDictionary *)o error:(NSString **)error {
    NSData *data = [self bytesNamed:@"data" from:o];
    NSString *alg = [o[@"alg"] isKindOfClass:[NSString class]] ? [(NSString *)o[@"alg"] lowercaseString] : @"";
    unsigned char digest[kCCSHA512DigestLength];
    NSUInteger length = 0;
    if ([alg isEqualToString:@"md5"])    { CC_MD5(data.bytes, (CC_LONG)data.length, digest); length = kCCMD5DigestLength; }
    else if ([alg isEqualToString:@"sha1"])   { CC_SHA1(data.bytes, (CC_LONG)data.length, digest); length = kCCSHA1DigestLength; }
    else if ([alg isEqualToString:@"sha256"]) { CC_SHA256(data.bytes, (CC_LONG)data.length, digest); length = kCCSHA256DigestLength; }
    else if ([alg isEqualToString:@"sha512"]) { CC_SHA512(data.bytes, (CC_LONG)data.length, digest); length = kCCSHA512DigestLength; }
    else return YGScriptError(@"unsupported hash");
    NSData *digestData = [NSData dataWithBytes:digest length:length];
    return YGJSONString(@{ @"hex": [self hexOfData:digestData] });
}

- (NSString *)cryptoHMAC:(NSDictionary *)o error:(NSString **)error {
    NSData *key = [self bytesNamed:@"key" from:o];
    NSData *data = [self bytesNamed:@"data" from:o];
    NSString *alg = [o[@"alg"] isKindOfClass:[NSString class]] ? [(NSString *)o[@"alg"] lowercaseString] : @"";
    CCHmacAlgorithm ccAlg;
    NSUInteger digestLength = 0;
    if ([alg isEqualToString:@"md5"])    { ccAlg = kCCHmacAlgMD5;    digestLength = kCCMD5DigestLength; }
    else if ([alg isEqualToString:@"sha1"])   { ccAlg = kCCHmacAlgSHA1;   digestLength = kCCSHA1DigestLength; }
    else if ([alg isEqualToString:@"sha256"]) { ccAlg = kCCHmacAlgSHA256; digestLength = kCCSHA256DigestLength; }
    else if ([alg isEqualToString:@"sha512"]) { ccAlg = kCCHmacAlgSHA512; digestLength = kCCSHA512DigestLength; }
    else return YGScriptError(@"unsupported hmac");
    unsigned char digest[kCCSHA512DigestLength];
    CCHmac(ccAlg, key.bytes, key.length, data.bytes, data.length, digest);
    NSData *digestData = [NSData dataWithBytes:digest length:digestLength];
    return YGJSONString(@{ @"hex": [self hexOfData:digestData] });
}

- (NSString *)cryptoRandom:(NSDictionary *)o error:(NSString **)error {
    NSInteger count = [o[@"count"] isKindOfClass:[NSNumber class]] ? [(NSNumber *)o[@"count"] integerValue] : 0;
    if (count < 1 || count > 1024) return YGScriptError(@"invalid random byte count");
    NSMutableData *data = [NSMutableData dataWithLength:count];
    if (SecRandomCopyBytes(kSecRandomDefault, count, data.mutableBytes) != errSecSuccess) {
        return YGScriptError(@"random bytes unavailable");
    }
    return YGJSONString(@{ @"data": [data base64EncodedStringWithOptions:0] });
}

/// zlib（默认）或 raw deflate 解压
- (NSString *)cryptoInflate:(NSDictionary *)o error:(NSString **)error {
    NSData *input = [self bytesNamed:@"data" from:o];
    BOOL raw = [o[@"raw"] isKindOfClass:[NSNumber class]] && [(NSNumber *)o[@"raw"] boolValue];
    if (input.length == 0) return YGJSONString(@{ @"data": @"" });
    z_stream stream = {0};
    // raw=true: -15（raw deflate）；false: 15（zlib 包头）——上游是去 2 字节包头后裸解码，等价
    if (inflateInit2(&stream, raw ? -15 : 15) != Z_OK) return YGScriptError(@"inflate init failed");
    NSMutableData *output = [NSMutableData dataWithLength:MAX(64 * 1024, input.length * 8)];
    stream.next_in = (Bytef *)input.bytes;
    stream.avail_in = (uInt)input.length;
    int status = Z_BUF_ERROR;
    NSUInteger total = 0;
    while (YES) {
        stream.next_out = (Bytef *)output.mutableBytes + total;
        stream.avail_out = (uInt)(output.length - total);
        status = inflate(&stream, Z_NO_FLUSH);
        total = output.length - stream.avail_out;
        if (status == Z_STREAM_END) break;
        if (status == Z_OK || status == Z_BUF_ERROR) {
            if (stream.avail_out > 0) { if (status == Z_BUF_ERROR && stream.avail_in == 0) break; continue; }
            if (output.length > 256 * 1024 * 1024) { inflateEnd(&stream); return YGScriptError(@"inflate output too large"); }
            [output increaseLengthBy:output.length]; // 容量翻倍
            continue;
        }
        break; // Z_DATA_ERROR 等
    }
    inflateEnd(&stream);
    if (status != Z_STREAM_END && !(status == Z_BUF_ERROR && stream.avail_in == 0)) {
        return YGScriptError(@"inflate failed");
    }
    output.length = total;
    NSString *outputMode = [o[@"output"] isKindOfClass:[NSString class]] ? o[@"output"] : @"base64";
    if ([outputMode isEqualToString:@"hex"]) return YGJSONString(@{ @"hex": [self hexOfData:output] });
    return YGJSONString(@{ @"data": [output base64EncodedStringWithOptions:0] });
}

#pragma mark - url

/// WHATWG 风格 URL 分解（上游 ScriptURL.parse 转写）
- (NSString *)opURL:(NSDictionary *)o {
    if (![o isKindOfClass:[NSDictionary class]]) return YGScriptError(@"invalid url request");
    NSString *href = [o[@"href"] isKindOfClass:[NSString class]] ? o[@"href"] : @"";
    NSString *baseString = [o[@"base"] isKindOfClass:[NSString class]] ? o[@"base"] : nil;
    NSURL *base = baseString.length ? [NSURL URLWithString:baseString] : nil;
    NSURL *url = baseString.length ? [NSURL URLWithString:href relativeToURL:base] : [NSURL URLWithString:href];
    url = url.absoluteURL ?: url;
    if (url == nil || url.scheme.length == 0) return YGScriptError([NSString stringWithFormat:@"Invalid URL: %@", href]);
    NSURLComponents *components = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:YES];
    NSString *hostname = components.host ?: @"";
    NSString *port = components.port ? components.port.stringValue : @"";
    NSString *host = port.length ? [NSString stringWithFormat:@"%@:%@", hostname, port] : hostname;
    NSString *path = components.percentEncodedPath ?: @"";
    NSString *pathname = (path.length == 0 && ([url.scheme isEqualToString:@"http"] || [url.scheme isEqualToString:@"https"])) ? @"/" : path;
    NSString *search = components.percentEncodedQuery.length ? [NSString stringWithFormat:@"?%@", components.percentEncodedQuery] : @"";
    NSString *hash = components.percentEncodedFragment.length ? [NSString stringWithFormat:@"#%@", components.percentEncodedFragment] : @"";
    NSString *credentials = components.percentEncodedUser.length
        ? [NSString stringWithFormat:@"%@%@@", components.percentEncodedUser,
           components.percentEncodedPassword.length ? [NSString stringWithFormat:@":%@", components.percentEncodedPassword] : @""]
        : @"";
    NSString *normalized = (hostname.length == 0 && ![url.scheme isEqualToString:@"http"] && ![url.scheme isEqualToString:@"https"])
        ? url.absoluteString
        : [NSString stringWithFormat:@"%@://%@%@%@%@%@", url.scheme, credentials, host, pathname, search, hash];
    NSDictionary *parts = @{
        @"href": normalized,
        @"protocol": [url.scheme stringByAppendingString:@":"],
        @"username": components.percentEncodedUser ?: @"",
        @"password": components.percentEncodedPassword ?: @"",
        @"host": host,
        @"hostname": hostname,
        @"port": port,
        @"pathname": pathname,
        @"search": search,
        @"hash": hash,
        @"origin": hostname.length ? [NSString stringWithFormat:@"%@://%@", url.scheme, host] : @"null",
    };
    return YGJSONString(parts);
}

#pragma mark - local

/// 脚本持久化：[op, key1, key2, value?]（op: get/set/del）
- (NSString *)opLocal:(NSString *)argument {
    NSArray *parts = argument.length ? [NSJSONSerialization JSONObjectWithData:[argument dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL] : nil;
    if (![parts isKindOfClass:[NSArray class]] || parts.count < 3) return YGScriptError(@"invalid storage request");
    NSString *op = parts[0], *k1 = parts[1], *k2 = parts[2];
    NSData *keyData = [NSJSONSerialization dataWithJSONObject:@[k1, k2] options:0 error:NULL];
    NSString *key = keyData ? [[NSString alloc] initWithData:keyData encoding:NSUTF8StringEncoding] : @"";
    static NSMutableDictionary *storage = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        storage = [[NSMutableDictionary alloc] initWithDictionary:
                   [[NSUserDefaults standardUserDefaults] dictionaryForKey:@"yg.script.preferences"] ?: @{}];
    });
    NSString *answer = nil;
    if ([op isEqualToString:@"get"]) {
        answer = storage[key] ?: @"";
    } else if ([op isEqualToString:@"set"]) {
        @synchronized (storage) {
            storage[key] = parts.count > 3 && [parts[3] isKindOfClass:[NSString class]] ? parts[3] : @"";
            [[NSUserDefaults standardUserDefaults] setObject:[storage copy] forKey:@"yg.script.preferences"];
        }
    } else {
        @synchronized (storage) {
            [storage removeObjectForKey:key];
            [[NSUserDefaults standardUserDefaults] setObject:[storage copy] forKey:@"yg.script.preferences"];
        }
    }
    return answer;
}

- (NSString *)md5Hex:(NSData *)data {
    unsigned char digest[kCCMD5DigestLength];
    CC_MD5(data.bytes, (CC_LONG)data.length, digest);
    return [self hexOfData:[NSData dataWithBytes:digest length:kCCMD5DigestLength]];
}

@end
