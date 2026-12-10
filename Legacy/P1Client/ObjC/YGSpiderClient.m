// Spider 源客户端实现（CatVod JSON → 归一化模型；上游 Catalog/PluginAnswers 契约的 ObjC 转写）
#import "YGSpiderClient.h"
#import "YGScriptSpiderManager.h"
#import "YGCmsClient.h"
#import "YGBilibili.h"
#import "YGMediaProxy.h"

#pragma mark - CatVod JSON 字段工具

/// 宽容取字符串（NSString/NSNumber，NSNull → 空）
static NSString *CatStr(id v) {
    if ([v isKindOfClass:[NSString class]]) return v;
    if ([v isKindOfClass:[NSNumber class]]) return [(NSNumber *)v stringValue];
    return @"";
}

#pragma mark - 实现

@interface YGSpiderClient ()
@property (nonatomic, strong) YGSource *sourceRef;
@end

@implementation YGSpiderClient

+ (BOOL)supportsSource:(YGSource *)source {
    if (source.type != 3) return NO;
    return [[YGScriptSpiderManager shared] canHandleAPI:source.api ?: @"" ext:source.ext ?: @""];
}

- (instancetype)initWithSource:(YGSource *)source {
    self = [super init];
    if (self) {
        _sourceRef = source;
    }
    return self;
}

- (YGSource *)source {
    return self.sourceRef;
}

/// 后台执行会话调用并回调主线程；error: 启动/调用失败
- (void)performCall:(NSDictionary *)params
           timeout:(double)seconds
            finish:(void (^)(NSDictionary *result, NSError *error))finish {
    YGSource *source = self.sourceRef;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *startError = nil;
        YGScriptSpiderSession *session =
            [[YGScriptSpiderManager shared] sessionForAPI:source.api ?: @""
                                                      key:source.key ?: @""
                                                      ext:source.ext ?: @""
                                                    error:&startError];
        if (session == nil) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (finish) finish(nil, YGError(YGErrorCodeUnsupported, startError ?: @"脚本端口启动失败"));
            });
            return;
        }
        NSDictionary *answer = [session callWithParams:params timeoutSeconds:seconds];
        if (answer == nil) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (finish) finish(nil, YGError(YGErrorCodeNetwork, @"脚本运行时无应答"));
            });
            return;
        }
        if (answer[@"error"] != nil) {
            NSString *message = CatStr(answer[@"error"]);
            dispatch_async(dispatch_get_main_queue(), ^{
                if (finish) finish(nil, YGError(YGErrorCodeUpstream, [NSString stringWithFormat:@"脚本源错误：%@", message]));
            });
            return;
        }
        // answer.result = CatVod JSON 字符串
        NSString *resultText = CatStr(answer[@"result"]);
        NSDictionary *result = nil;
        if (resultText.length) {
            result = [NSJSONSerialization JSONObjectWithData:[resultText dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (finish) finish(result ?: @{}, nil);
        });
    });
}

#pragma mark - CatVod → 归一化模型

/// {list:[...]} → YGVideoItem 数组
static NSArray<YGVideoItem *> *CatVideos(NSDictionary *result) {
    NSArray *list = [result isKindOfClass:[NSDictionary class]] ? result[@"list"] : nil;
    if (![list isKindOfClass:[NSArray class]]) return @[];
    NSMutableArray<YGVideoItem *> *videos = [NSMutableArray array];
    for (id raw in list) {
        if (![raw isKindOfClass:[NSDictionary class]]) continue;
        YGVideoItem *item = [[YGVideoItem alloc] init];
        item.itemId = CatStr(raw[@"vod_id"]);
        item.name   = CatStr(raw[@"vod_name"]);
        item.pic    = CatStr(raw[@"vod_pic"]);
        item.remark = CatStr(raw[@"vod_remarks"]);
        if (item.itemId.length || item.name.length) [videos addObject:item];
    }
    return videos;
}

/// {class:[...]} → YGCategory 数组
static NSArray<YGCategory *> *CatClasses(NSDictionary *result) {
    NSArray *classes = [result isKindOfClass:[NSDictionary class]] ? result[@"class"] : nil;
    if (![classes isKindOfClass:[NSArray class]]) return @[];
    NSMutableArray<YGCategory *> *out = [NSMutableArray array];
    for (id raw in classes) {
        if (![raw isKindOfClass:[NSDictionary class]]) continue;
        YGCategory *cat = [[YGCategory alloc] init];
        cat.typeId = CatStr(raw[@"type_id"]);
        cat.name   = CatStr(raw[@"type_name"]);
        if (cat.typeId.length || cat.name.length) [out addObject:cat];
    }
    return out;
}

- (void)fetchHome:(YGListHandler)handler {
    [self performCall:@{} timeout:60 finish:^(NSDictionary *result, NSError *error) {
        if (error != nil) { if (handler) handler(nil, error); return; }
        YGListResult *list = [[YGListResult alloc] init];
        list.classes = CatClasses(result);
        list.videos  = @[]; // lite 端口首页不含推荐位（homeVod 属可选扩展）
        list.page = 1;
        list.pageCount = 1;
        if (handler) handler(list, nil);
    }];
}

- (void)fetchCategory:(NSString *)typeId page:(NSInteger)page handler:(YGListHandler)handler {
    NSDictionary *params = @{ @"t": typeId ?: @"", @"pg": @(page) };
    [self performCall:params timeout:60 finish:^(NSDictionary *result, NSError *error) {
        if (error != nil) { if (handler) handler(nil, error); return; }
        YGListResult *list = [[YGListResult alloc] init];
        list.classes = @[];
        list.videos = CatVideos(result);
        list.page = page;
        id pc = result[@"pagecount"];
        list.pageCount = [pc isKindOfClass:[NSNumber class]] ? [pc integerValue] : 1;
        if (handler) handler(list, nil);
    }];
}

- (void)search:(NSString *)keyword handler:(YGListHandler)handler {
    NSDictionary *params = @{ @"wd": keyword ?: @"", @"pg": @1 };
    [self performCall:params timeout:60 finish:^(NSDictionary *result, NSError *error) {
        if (error != nil) { if (handler) handler(nil, error); return; }
        YGListResult *list = [[YGListResult alloc] init];
        list.classes = @[];
        list.videos = CatVideos(result);
        list.page = 1;
        list.pageCount = 1;
        if (handler) handler(list, nil);
    }];
}

- (void)fetchDetail:(NSString *)itemId handler:(YGDetailHandler)handler {
    NSDictionary *params = @{ @"ids": itemId ?: @"" };
    [self performCall:params timeout:60 finish:^(NSDictionary *result, NSError *error) {
        if (error != nil) { if (handler) handler(nil, error); return; }
        NSArray *list = result[@"list"];
        NSDictionary *raw = [list isKindOfClass:[NSArray class]] && list.count ? list.firstObject : nil;
        if (![raw isKindOfClass:[NSDictionary class]]) {
            if (handler) handler(nil, YGError(YGErrorCodeParse, @"脚本源未返回详情"));
            return;
        }
        YGVideoDetail *detail = [[YGVideoDetail alloc] init];
        detail.itemId   = CatStr(raw[@"vod_id"]);
        detail.name     = CatStr(raw[@"vod_name"]);
        detail.pic      = CatStr(raw[@"vod_pic"]);
        detail.remark   = CatStr(raw[@"vod_remarks"]);
        detail.summary  = CatStr(raw[@"vod_content"]);
        detail.actor    = CatStr(raw[@"vod_actor"]);
        detail.director = CatStr(raw[@"vod_director"]);
        detail.year     = CatStr(raw[@"vod_year"]);
        detail.playGroups = [self playGroupsFrom:CatStr(raw[@"vod_play_from"]) urls:CatStr(raw[@"vod_play_url"])];
        if (handler) handler(detail, nil);
    }];
}

/// vod_play_from（$$$ 分组）与 vod_play_url（$$$ 分组，组内 # 分集，集内 名称$地址）→ 播放分组
- (NSArray<YGPlayGroup *> *)playGroupsFrom:(NSString *)fromString urls:(NSString *)urlString {
    NSArray<NSString *> *names = [fromString componentsSeparatedByString:@"$$$"];
    NSArray<NSString *> *groups = [urlString componentsSeparatedByString:@"$$$"];
    NSMutableArray<YGPlayGroup *> *out = [NSMutableArray array];
    for (NSUInteger i = 0; i < groups.count; i++) {
        YGPlayGroup *group = [[YGPlayGroup alloc] init];
        group.name = (i < names.count && names[i].length) ? names[i] : [NSString stringWithFormat:@"线路 %lu", (unsigned long)(i + 1)];
        NSMutableArray<NSArray<NSString *> *> *episodes = [NSMutableArray array];
        for (NSString *episode in [groups[i] componentsSeparatedByString:@"#"]) {
            NSRange split = [episode rangeOfString:@"$"];
            if (split.location == NSNotFound || split.location == 0) continue;
            NSString *name = [episode substringToIndex:split.location];
            NSString *url = [episode substringFromIndex:split.location + 1];
            if (url.length) [episodes addObject:@[name, url]];
        }
        group.episodes = episodes;
        if (episodes.count) [out addObject:group];
    }
    return out;
}

#pragma mark - 播放解析

+ (void)resolvePlayForSource:(YGSource *)source
                        flag:(NSString *)flag
                        play:(NSString *)play
                     handler:(YGPlayHandler)handler {
    if (![self supportsSource:source]) {
        if (handler) handler(nil, NO, nil, YGError(YGErrorCodeUnsupported, @"该源无内置脚本端口"));
        return;
    }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *startError = nil;
        YGScriptSpiderSession *session =
            [[YGScriptSpiderManager shared] sessionForAPI:source.api ?: @""
                                                      key:source.key ?: @""
                                                      ext:source.ext ?: @""
                                                    error:&startError];
        if (session == nil) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (handler) handler(nil, NO, nil, YGError(YGErrorCodeUnsupported, startError ?: @"脚本端口启动失败"));
            });
            return;
        }
        NSDictionary *answer = [session callWithParams:@{ @"flag": flag ?: @"", @"play": play ?: @"" }
                                        timeoutSeconds:60];
        if (answer == nil) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (handler) handler(nil, NO, nil, YGError(YGErrorCodeNetwork, @"脚本运行时无应答"));
            });
            return;
        }
        if (answer[@"error"] != nil) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (handler) handler(nil, NO, nil, YGError(YGErrorCodeUpstream, [NSString stringWithFormat:@"脚本源错误：%@", CatStr(answer[@"error"])]));
            });
            return;
        }
        NSString *resultText = CatStr(answer[@"result"]);
        NSDictionary *result = resultText.length
            ? [NSJSONSerialization JSONObjectWithData:[resultText dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL]
            : nil;
        NSString *url = CatStr(result[@"url"]);
        BOOL needsParse = [result[@"parse"] isKindOfClass:[NSNumber class]] && [result[@"parse"] boolValue];
        NSDictionary *headers = [result[@"header"] isKindOfClass:[NSDictionary class]] ? result[@"header"] : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            // 自定义头非空 → 源要求带鉴权头拉流（Referer/UA/Cookie），AVPlayer 无法携带，
            // 经本地回环代理包装；包装失败回退原始地址+头（调用方可诊断）
            NSString *playURL = url;
            NSDictionary *outHeaders = headers;
            if (url.length && headers.count) {
                NSString *proxied = [[YGMediaProxy shared] proxyURLFor:url headers:headers error:NULL];
                if (proxied.length) { playURL = proxied; outHeaders = nil; }
            }
            if (handler) handler(playURL, needsParse, outHeaders, nil);
        });
    });
}

@end

#pragma mark - 客户端工厂

id<YGMediaClient> YGClientForSource(YGSource *source) {
    if (source == nil) return nil;
    if (source.type == 0 || source.type == 1) return [[YGCmsClient alloc] initWithSource:source];
    if ([YGSpiderClient supportsSource:source]) return [[YGSpiderClient alloc] initWithSource:source];
    if ([YGBilibiliClient supportsSource:source]) return [[YGBilibiliClient alloc] initWithSource:source];
    return nil; // Tier 1 源（无端口的 type 3 等）暂不支持直连
}
