// Bilibili 原生适配实现（上游 Bilibili.swift + BilibiliAPI.swift 的 ObjC 转写）
#import "YGBilibili.h"
#import "YGModels.h"
#import "YGMediaProxy.h"

#include <CommonCrypto/CommonDigest.h>

NSString * const YGBiliSiteKey = @"builtin.bilibili";

#pragma mark - 常量与工具

/// B 站 CDN 对 AVPlayer 默认 UA 与无 Referer 请求回 403
static NSString *YGBiliReferer(void) { return @"https://www.bilibili.com"; }
static NSString *YGBiliUserAgent(void) {
    return @"Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.2 Safari/605.1.15";
}
static NSDictionary *YGBiliMediaHeaders(void) {
    return @{ @"Referer": YGBiliReferer(), @"User-Agent": YGBiliUserAgent() };
}

/// 宽容取字符串
static NSString *BiliStr(id v) {
    return [v isKindOfClass:[NSString class]] ? v : @"";
}
/// 宽容取整数
static NSInteger BiliInt(id v) {
    return [v isKindOfClass:[NSNumber class]] ? [(NSNumber *)v integerValue] : 0;
}
/// 宽容取字典/数组
static NSDictionary *BiliDict(id v) { return [v isKindOfClass:[NSDictionary class]] ? v : @{}; }
static NSArray *BiliArray(id v) { return [v isKindOfClass:[NSArray class]] ? v : @[]; }

/// B 站计数格式：2.1万、1.3亿（上游 BilibiliAPI.count）
static NSString *BiliCount(NSInteger value) {
    if (value >= 100000000) return [NSString stringWithFormat:@"%.1f亿", value / 100000000.0];
    if (value >= 10000) {
        NSString *text = [NSString stringWithFormat:@"%.1f", value / 10000.0];
        if ([text hasSuffix:@".0"]) text = [text substringToIndex:text.length - 2];
        return [text stringByAppendingString:@"万"];
    }
    return [NSString stringWithFormat:@"%ld", (long)value];
}

/// 秒 → h:mm:ss / m:ss
static NSString *BiliClock(NSInteger seconds) {
    if (seconds <= 0) return @"";
    if (seconds >= 3600) return [NSString stringWithFormat:@"%ld:%02ld:%02ld", (long)(seconds / 3600), (long)(seconds / 60 % 60), (long)(seconds % 60)];
    return [NSString stringWithFormat:@"%ld:%02ld", (long)(seconds / 60), (long)(seconds % 60)];
}

/// B 站图链协议补全（// → https://，http → https）
static NSString *BiliPictureURL(id v) {
    NSString *text = BiliStr(v);
    if (text.length == 0) return @"";
    if ([text hasPrefix:@"//"]) text = [@"https:" stringByAppendingString:text];
    else if ([text hasPrefix:@"http:"]) text = [@"https:" stringByAppendingString:[text substringFromIndex:5]];
    return text;
}

#pragma mark - 签名器

@interface YGBilibiliSigner ()
@property (nonatomic, strong) dispatch_queue_t queue;   ///< mixinKey / buvid 状态保护
@property (nonatomic, copy) NSString *mixinKey;
@property (nonatomic, assign) NSTimeInterval mixinDate;
@property (nonatomic, copy) NSString *buvid;
@end

/// WBI mixin 混淆表（上游 mixinOrder）
static const int kBiliMixinOrder[64] = {
    46, 47, 18, 2, 53, 8, 23, 32, 15, 50, 10, 31, 58, 3, 45, 35, 27, 43, 5, 49,
    33, 9, 42, 19, 29, 28, 14, 39, 12, 38, 41, 13, 37, 48, 7, 16, 24, 55, 40, 61,
    26, 17, 0, 1, 60, 51, 30, 4, 22, 25, 54, 21, 56, 59, 6, 63, 57, 62, 11, 36,
    20, 34, 44, 52
};

/// MD5 十六进制
static NSString *BiliMD5Hex(NSString *text) {
    unsigned char digest[16];
    CC_MD5(text.UTF8String, (CC_LONG)strlen(text.UTF8String), digest);
    NSMutableString *hex = [NSMutableString stringWithCapacity:32];
    for (int i = 0; i < 16; i++) [hex appendFormat:@"%02x", digest[i]];
    return hex;
}

@implementation YGBilibiliSigner

+ (instancetype)shared {
    static YGBilibiliSigner *signer;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ signer = [[YGBilibiliSigner alloc] init]; });
    return signer;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _queue = dispatch_queue_create("yg.bilibili.signer", DISPATCH_QUEUE_SERIAL);
        _mixinDate = -DBL_MAX;
    }
    return self;
}

/// 同步 GET JSON（15s 超时，mediaHeaders + Referer/ + Cookie）
- (nullable NSDictionary *)jsonWithURLString:(NSString *)urlString
                                      cookie:(NSString *)cookie
                                       error:(NSError **)error {
    NSURL *url = [NSURL URLWithString:urlString];
    if (url == nil) {
        if (error != NULL) *error = YGError(YGErrorCodeParse, @"地址无效");
        return nil;
    }
    NSMutableURLRequest *request = [[NSMutableURLRequest alloc] initWithURL:url
        cachePolicy:NSURLRequestUseProtocolCachePolicy timeoutInterval:15.0];
    NSDictionary *headers = YGBiliMediaHeaders();
    [request setValue:[NSString stringWithFormat:@"%@/", headers[@"Referer"]] forHTTPHeaderField:@"Referer"];
    [request setValue:headers[@"User-Agent"] forHTTPHeaderField:@"User-Agent"];
    if (cookie.length) [request setValue:cookie forHTTPHeaderField:@"Cookie"];

    __block NSData *data = nil;
    __block NSInteger status = 0;
    __block NSError *netError = nil;
    dispatch_semaphore_t semaphore = dispatch_semaphore_create(0);
    NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithRequest:request
        completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
        data = d;
        status = [(NSHTTPURLResponse *)r statusCode];
        netError = e;
        dispatch_semaphore_signal(semaphore);
    }];
    [task resume];
    dispatch_semaphore_wait(semaphore, DISPATCH_TIME_FOREVER);

    if (netError != nil) {
        if (error != NULL) *error = YGError(YGErrorCodeNetwork, netError.localizedDescription);
        return nil;
    }
    if (status >= 400) {
        if (error != NULL) *error = YGError(YGErrorCodeUpstream, [NSString stringWithFormat:@"HTTP %ld", (long)status]);
        return nil;
    }
    NSDictionary *reply = [NSJSONSerialization JSONObjectWithData:(data ?: [NSData data]) options:0 error:NULL];
    if (reply == nil) {
        // 非 JSON（如 -352 风控 HTML 挑战页）：附状态码与响应开头片段，真机可直接看到原因
        NSString *snippet = @"";
        if (data.length > 0) {
            NSData *head = [data subdataWithRange:NSMakeRange(0, MIN(120, data.length))];
            NSString *raw = [[NSString alloc] initWithData:head encoding:NSUTF8StringEncoding];
            raw = raw ?: @"(非 UTF-8)";
            // 折叠空白，弹窗里保持一行可读
            raw = [raw stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
            snippet = [NSString stringWithFormat:@"\n响应开头: %@", raw];
        }
        if (error != NULL) *error = YGError(YGErrorCodeParse,
            [NSString stringWithFormat:@"应答不是 JSON (HTTP %ld)%@", (long)status, snippet]);
        return nil;
    }
    return reply;
}

/// 设备 buvid： finger/spi 取 b_3/b_4（匿名请求常被拒）；持久化避免每次冷启动串行 15s
- (NSString *)cookieWithAccount:(NSString *)account {
    __block NSString *result = nil;
    dispatch_sync(self.queue, ^{
        if (self.buvid.length == 0) {
            // 先取上次持久化的 buvid（跨进程复用，省一次 finger/spi 往返）
            NSString *saved = [[NSUserDefaults standardUserDefaults] stringForKey:@"yg.bili.buvid"];
            if (saved.length) self.buvid = saved;
        }
        if (self.buvid.length == 0) {
            NSDictionary *reply = [self jsonWithURLString:@"https://api.bilibili.com/x/frontend/finger/spi" cookie:@"" error:NULL];
            NSDictionary *data = BiliDict(reply[@"data"]);
            NSString *b3 = BiliStr(data[@"b_3"]);
            if (b3.length) {
                NSString *cookie = [NSString stringWithFormat:@"buvid3=%@", b3];
                NSString *b4 = BiliStr(data[@"b_4"]);
                if (b4.length) cookie = [cookie stringByAppendingFormat:@"; buvid4=%@", b4];
                self.buvid = cookie;
                [[NSUserDefaults standardUserDefaults] setObject:cookie forKey:@"yg.bili.buvid"];
            }
        }
        NSMutableArray<NSString *> *parts = [NSMutableArray array];
        if (account.length) [parts addObject:account];
        if (self.buvid.length) [parts addObject:self.buvid];
        result = [parts componentsJoinedByString:@"; "];
    });
    return result ?: @"";
}

/// 启动预热：后台提前拿 buvid + mixinKey（用户进 B 站源时无需再串行等待）
- (void)prewarm {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_BACKGROUND, 0), ^{
        [self cookieWithAccount:@""];
        NSError *error = nil;
        [self signParameters:@{ @"ps": @"5" } cookie:[[NSUserDefaults standardUserDefaults] stringForKey:@"yg.bili.buvid"] ?: @"" error:&error];
    });
}

/// encodeURIComponent（unreserved 字符集 + 去 !'()*）
static NSString *BiliEncode(NSString *text) {
    static NSCharacterSet *unreserved;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        unreserved = [NSCharacterSet characterSetWithCharactersInString:
            @"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.~"];
    });
    NSMutableString *filtered = [NSMutableString stringWithCapacity:text.length];
    for (NSUInteger i = 0; i < text.length; i++) {
        unichar c = [text characterAtIndex:i];
        if (c == '!' || c == '\'' || c == '(' || c == ')' || c == '*') continue;
        [filtered appendFormat:@"%C", c];
    }
    return [filtered stringByAddingPercentEncodingWithAllowedCharacters:unreserved] ?: @"";
}

/// WBI 签名：query 加 wts 与 w_rid（mixinKey 每小时刷新一次）
- (nullable NSString *)signParameters:(NSDictionary<NSString *, NSString *> *)parameters
                               cookie:(NSString *)cookie
                                error:(NSError **)error {
    __block NSString *query = nil;
    __block NSError *failure = nil;
    dispatch_sync(self.queue, ^{
        if (self.mixinKey.length == 0) {
            // 先取持久化的 mixinKey（1 小时内有效）
            NSString *saved = [[NSUserDefaults standardUserDefaults] stringForKey:@"yg.bili.mixinKey"];
            double savedDate = [[NSUserDefaults standardUserDefaults] doubleForKey:@"yg.bili.mixinDate"];
            if (saved.length && [NSDate date].timeIntervalSince1970 - savedDate < 3600) {
                self.mixinKey = saved;
                self.mixinDate = savedDate;
            }
        }
        if (self.mixinKey.length == 0 || [NSDate date].timeIntervalSince1970 - self.mixinDate > 3600) {
            NSDictionary *nav = [self jsonWithURLString:@"https://api.bilibili.com/x/web-interface/nav" cookie:cookie error:&failure];
            NSDictionary *image = BiliDict(BiliDict(nav[@"data"])[@"wbi_img"]);
            NSString *imgName = [[BiliStr(image[@"img_url"]) componentsSeparatedByString:@"/"].lastObject componentsSeparatedByString:@"."].firstObject ?: @"";
            NSString *subName = [[BiliStr(image[@"sub_url"]) componentsSeparatedByString:@"/"].lastObject componentsSeparatedByString:@"."].firstObject ?: @"";
            NSString *raw = [imgName stringByAppendingString:subName];
            if (raw.length < 64) {
                failure = failure ?: YGError(YGErrorCodeUpstream, @"B 站拒绝了请求，请稍后再试");
                return;
            }
            NSMutableString *key = [NSMutableString stringWithCapacity:32];
            for (int i = 0; i < 32; i++) {
                unichar c = [raw characterAtIndex:kBiliMixinOrder[i]];
                [key appendFormat:@"%C", c];
            }
            self.mixinKey = key;
            self.mixinDate = [NSDate date].timeIntervalSince1970;
            // 持久化（冷启动免一次 nav 往返；每小时自动刷新）
            [[NSUserDefaults standardUserDefaults] setObject:key forKey:@"yg.bili.mixinKey"];
            [[NSUserDefaults standardUserDefaults] setDouble:self.mixinDate forKey:@"yg.bili.mixinDate"];
        }
        NSMutableDictionary *all = [parameters ?: @{} mutableCopy];
        all[@"wts"] = [NSString stringWithFormat:@"%ld", (long)[NSDate date].timeIntervalSince1970];
        NSMutableArray<NSString *> *pairs = [NSMutableArray array];
        for (NSString *field in [all.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
            [pairs addObject:[NSString stringWithFormat:@"%@=%@", BiliEncode(field), BiliEncode([NSString stringWithFormat:@"%@", all[field] ?: @""])]];
        }
        NSString *sorted = [pairs componentsJoinedByString:@"&"];
        query = [sorted stringByAppendingFormat:@"&w_rid=%@", BiliMD5Hex([sorted stringByAppendingString:self.mixinKey])];
    });
    if (error != NULL) *error = failure;
    return query;
}

@end

#pragma mark - 原生源客户端

static NSString * const kBiliDetailHeadersKey = @"bilibili.headers"; ///< 详情上下文：播放图片头（备用）

@interface YGBilibiliClient ()
@property (nonatomic, strong) YGSource *sourceRef;
@end

@implementation YGBilibiliClient

+ (BOOL)supportsSource:(YGSource *)source {
    return source.type == 4 && [source.api isEqualToString:YGBiliSiteKey];
}

- (instancetype)initWithSource:(YGSource *)source {
    self = [super init];
    if (self) _sourceRef = source;
    return self;
}

- (YGSource *)source { return self.sourceRef; }

/// 统一 GET（带 buvid cookie）；B 站业务码非 0 报错（上游 check）
- (nullable NSDictionary *)get:(NSString *)address error:(NSError **)error {
    NSString *cookie = [[YGBilibiliSigner shared] cookieWithAccount:@""];
    NSDictionary *reply = [[YGBilibiliSigner shared] jsonWithURLString:address cookie:cookie error:error];
    if (reply == nil) return nil;
    NSInteger code = BiliInt(reply[@"code"]);
    if (code != 0) {
        NSString *message = BiliStr(reply[@"message"]);
        if (code == -101) message = @"B 站登录已过期（本版未登录访问，请稍后再试）";
        if (message.length == 0 || [message isEqualToString:[NSString stringWithFormat:@"%ld", (long)code]]) {
            message = @"B 站拒绝了请求，请稍后再试";
        }
        if (error != NULL) *error = YGError(YGErrorCodeUpstream, message);
        return nil;
    }
    return reply;
}

/// 热门视频列表项 → YGVideoItem（itemId = bvid）
static YGVideoItem *BiliVideo(id raw) {
    if (![raw isKindOfClass:[NSDictionary class]]) return nil;
    NSString *bvid = BiliStr(raw[@"bvid"]);
    if (bvid.length == 0) return nil;
    NSString *title = BiliStr(raw[@"title"]);
    NSInteger seconds = BiliInt(raw[@"duration"]);
    NSString *owner = BiliStr(BiliDict(raw[@"owner"])[@"name"]);
    NSMutableArray<NSString *> *remarks = [NSMutableArray array];
    NSString *clock = BiliClock(seconds);
    if (clock.length) [remarks addObject:clock];
    if (owner.length) [remarks addObject:owner];
    YGVideoItem *item = [[YGVideoItem alloc] init];
    item.itemId = bvid;
    item.name = title.length ? title : bvid;
    item.pic = BiliPictureURL(raw[@"pic"]);
    item.remark = [remarks componentsJoinedByString:@" · "];
    return item;
}

- (void)fetchHome:(YGListHandler)handler {
    // 固定分类：热门（popular 分页）；详情/搜索直出列表
    YGCategory *hot = [[YGCategory alloc] init];
    hot.typeId = @"hot";
    hot.name = @"热门";
    YGListResult *result = [[YGListResult alloc] init];
    result.classes = @[ hot ];
    result.videos = @[];
    result.page = 1;
    result.pageCount = 1;
    if (handler) handler(result, nil);
}

/// 热门分页 → 列表（handler 统一回调主线程；UI reloadData 须在主线程）
- (void)fetchHotPage:(NSInteger)page handler:(YGListHandler)handler {
    NSString *address = [NSString stringWithFormat:@"https://api.bilibili.com/x/web-interface/popular?ps=20&pn=%ld", (long)MAX(1, page)];
    NSError *error = nil;
    NSDictionary *reply = [self get:address error:&error];
    if (reply == nil) {
        dispatch_async(dispatch_get_main_queue(), ^{ if (handler) handler(nil, error); });
        return;
    }
    YGListResult *result = [[YGListResult alloc] init];
    result.classes = @[];
    NSMutableArray<YGVideoItem *> *videos = [NSMutableArray array];
    for (id raw in BiliArray(BiliDict(reply[@"data"])[@"list"])) {
        YGVideoItem *item = BiliVideo(raw);
        if (item != nil) [videos addObject:item];
    }
    result.videos = videos;
    result.page = MAX(1, page);
    result.pageCount = page + (videos.count >= 20 ? 1 : 0); // 满页才提示可继续
    dispatch_async(dispatch_get_main_queue(), ^{ if (handler) handler(result, nil); });
}

- (void)fetchCategory:(NSString *)typeId page:(NSInteger)page handler:(YGListHandler)handler {
    if ([typeId isEqualToString:@"hot"]) {
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            [self fetchHotPage:page handler:handler]; // fetchHotPage 内部已回调主线程
        });
        return;
    }
    YGListResult *result = [[YGListResult alloc] init];
    result.classes = @[];
    result.videos = @[];
    result.page = page;
    result.pageCount = page;
    if (handler) handler(result, nil);
}

- (void)search:(NSString *)keyword handler:(YGListHandler)handler {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *error = nil;
        NSString *query = [[YGBilibiliSigner shared] signParameters:
            @{ @"search_type": @"video", @"keyword": keyword ?: @"", @"page": @"1" }
            cookie:[[YGBilibiliSigner shared] cookieWithAccount:@""] error:&error];
        if (query == nil) {
            dispatch_async(dispatch_get_main_queue(), ^{ if (handler) handler(nil, error); });
            return;
        }
        NSDictionary *reply = [self get:[NSString stringWithFormat:@"https://api.bilibili.com/x/web-interface/wbi/search/type?%@", query] error:&error];
        if (reply == nil) {
            dispatch_async(dispatch_get_main_queue(), ^{ if (handler) handler(nil, error); });
            return;
        }
        YGListResult *result = [[YGListResult alloc] init];
        result.classes = @[];
        NSMutableArray<YGVideoItem *> *videos = [NSMutableArray array];
        for (id raw in BiliArray(BiliDict(reply[@"data"])[@"result"])) {
            YGVideoItem *item = BiliVideo(raw);
            if (item != nil) [videos addObject:item];
        }
        result.videos = videos;
        result.page = 1;
        result.pageCount = 1;
        dispatch_async(dispatch_get_main_queue(), ^{ if (handler) handler(result, nil); });
    });
}

- (void)fetchDetail:(NSString *)itemId handler:(YGDetailHandler)handler {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *error = nil;
        NSString *bvid = [itemId stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet alphanumericCharacterSet]] ?: itemId;
        NSDictionary *reply = [self get:[NSString stringWithFormat:@"https://api.bilibili.com/x/web-interface/view?bvid=%@", bvid] error:&error];
        if (reply == nil) {
            dispatch_async(dispatch_get_main_queue(), ^{ if (handler) handler(nil, error); });
            return;
        }
        NSDictionary *data = BiliDict(reply[@"data"]);
        if (BiliInt(data[@"aid"]) <= 0) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (handler) handler(nil, YGError(YGErrorCodeParse, @"B 站未返回视频详情"));
            });
            return;
        }
        YGVideoDetail *detail = [[YGVideoDetail alloc] init];
        detail.itemId = itemId;
        detail.name = BiliStr(data[@"title"]);
        detail.pic = BiliPictureURL(data[@"pic"]);
        NSString *summary = [BiliStr(data[@"desc"]) stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        detail.summary = [summary isEqualToString:@"-"] ? @"" : summary;
        detail.year = @"";
        // 播放分组：分 P 全列为一组，集地址 = "<aid>_<cid>"
        long long aid = (long long)BiliInt(data[@"aid"]);
        NSMutableArray<NSArray<NSString *> *> *episodes = [NSMutableArray array];
        NSArray *pages = BiliArray(data[@"pages"]);
        for (id raw in pages) {
            NSDictionary *part = BiliDict(raw);
            long long cid = (long long)BiliInt(part[@"cid"]);
            if (cid <= 0) continue;
            NSString *partName = BiliStr(part[@"part"]);
            NSString *mark = [NSString stringWithFormat:@"%lld_%lld", aid, cid];
            [episodes addObject:@[partName.length ? partName : mark, mark]];
        }
        YGPlayGroup *group = [[YGPlayGroup alloc] init];
        group.name = @"视频";
        group.episodes = episodes;
        detail.playGroups = episodes.count ? @[ group ] : @[];
        dispatch_async(dispatch_get_main_queue(), ^{ if (handler) handler(detail, nil); });
    });
}

#pragma mark - 播放解析

+ (void)resolvePlayForSource:(YGSource *)source
                     address:(NSString *)address
                     handler:(YGBiliPlayHandler)handler {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        // 分 P 地址 "<aid>_<cid>"
        NSArray<NSString *> *fields = [address componentsSeparatedByString:@"_"];
        if (fields.count < 2) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (handler) handler(nil, nil, YGError(YGErrorCodeParse, @"播放地址格式无效"));
            });
            return;
        }
        long long aid = [fields[0] longLongValue];
        long long cid = [fields[1] longLongValue];
        if (aid <= 0 || cid <= 0) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (handler) handler(nil, nil, YGError(YGErrorCodeParse, @"播放地址格式无效"));
            });
            return;
        }
        NSString *cookie = [[YGBilibiliSigner shared] cookieWithAccount:@""];
        // 参数实测（2026-12）：`bvid=&aid=`（空 bvid）与裸 `aid=` 均被 B 站拒绝（-400）；
        // `avid=` 或 `bvid=BV..` 可用。
        // qn=64 虽能拿到 720P，但 A7/iPad mini 2 解码吃力且可能是 HEVC，真机黑屏/加载慢；
        // 回退到真机验证出画面的 qn=32（360P/480P），流畅优先。
        NSString *api = [NSString stringWithFormat:
            @"https://api.bilibili.com/x/player/playurl?avid=%lld&cid=%lld&qn=32&platform=html5&high_quality=1",
            aid, cid];
        NSDictionary *reply = [[YGBilibiliSigner shared] jsonWithURLString:api cookie:cookie error:NULL];
        // 业务码检查（此前缺失：风控 -352 等会被静默当作空数据）
        NSInteger code = BiliInt(reply[@"code"]);
        if (code != 0) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (handler) handler(nil, YGBiliMediaHeaders(), YGError(YGErrorCodeUpstream,
                    [NSString stringWithFormat:@"B 站拒绝播放请求（code %ld，可能风控/需登录）", (long)code]));
            });
            return;
        }
        NSDictionary *data = BiliDict(reply[@"data"]);
        // 只选 MP4 流（FLV 容器 AVPlayer 不支持，会永久缓冲黑屏）
        // 注意：MP4 判断必须取路径部分（"?" 之前）——durl 地址带长 query，整串 hasSuffix 恒假会误报 FLV；
        // 存地址时保留完整 URL（签名/过期 token 都在 query 里，剥掉会 403）
        NSString *url = @"";
        NSArray *durl = BiliArray(data[@"durl"]);
        for (id raw in durl) {
            NSDictionary *d = BiliDict(raw);
            NSString *full = BiliStr(d[@"url"]);
            NSString *path = [[full componentsSeparatedByString:@"?"] firstObject];
            if (![path.lowercaseString hasSuffix:@".mp4"]) {
                // backup_url 是数组（同格式分段）；仅当元素路径为 .mp4 才取
                for (id bk in BiliArray(d[@"backup_url"])) {
                    NSString *bkFull = BiliStr(bk);
                    NSString *bkPath = [[bkFull componentsSeparatedByString:@"?"] firstObject];
                    if ([bkPath.lowercaseString hasSuffix:@".mp4"]) { full = bkFull; path = bkPath; break; }
                }
            }
            if ([path.lowercaseString hasSuffix:@".mp4"]) { url = full; break; }
        }
        if (url.length == 0) {
            NSString *reason = durl.count
                ? @"B 站返回的是 FLV/DASH 流，无可播放的 MP4 分段"
                : @"未取得播放地址（可能需要登录或地区受限）";
            dispatch_async(dispatch_get_main_queue(), ^{
                if (handler) handler(nil, YGBiliMediaHeaders(), YGError(YGErrorCodeUpstream, reason));
            });
            return;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            // 经本地回环代理：AVPlayer 无法携带 Referer/UA，B 站 CDN 直连会 403；
            // 包装失败则回退原始地址（此时播放大概率 403，但保留可诊断性）
            NSString *playURL = [[YGMediaProxy shared] proxyURLFor:url headers:YGBiliMediaHeaders() error:NULL];
            if (handler) handler(playURL ?: url, playURL ? nil : YGBiliMediaHeaders(), nil);
        });
    });
}

@end
