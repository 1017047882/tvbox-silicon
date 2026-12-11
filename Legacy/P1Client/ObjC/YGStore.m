// 本地存储实现
#import "YGStore.h"
#import "YGLiveSource.h"

static NSString * const kConfigFileName = @"yingxia-config.json";

const NSUInteger kYGHistoryLimit = 50;

@interface YGStore ()
@property (nonatomic, assign) BOOL loaded; ///< 防止「源为空」被误判为未加载
@end

@implementation YGStore

+ (instancetype)sharedStore {
    static YGStore *store;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        store = [[YGStore alloc] init];
    });
    return store;
}

#pragma mark - 持久化

- (NSString *)configFilePath {
    NSString *docs = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) firstObject];
    return [docs stringByAppendingPathComponent:kConfigFileName];
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _sources = [NSMutableArray array];
        _lives = [NSMutableArray array];
        _favorites = [NSMutableArray array];
        _history = [NSMutableArray array];
        _liveFavs = [NSMutableArray array];
    }
    return self;
}

- (void)loadIfNeeded {
    if (self.loaded) return;
    self.loaded = YES;

    NSData *data = [NSData dataWithContentsOfFile:self.configFilePath];
    if (data == nil) return;
    id root = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
    if (![root isKindOfClass:[NSDictionary class]]) return;

    id rawSources = root[@"sources"];
    if ([rawSources isKindOfClass:[NSArray class]]) {
        for (id s in rawSources) {
            if (![s isKindOfClass:[NSDictionary class]]) continue;
            YGSource *src = [[YGSource alloc] init];
            src.key  = [s[@"key"] isKindOfClass:[NSString class]] ? s[@"key"] : @"";
            src.name = [s[@"name"] isKindOfClass:[NSString class]] ? s[@"name"] : @"";
            src.type = [s[@"type"] isKindOfClass:[NSNumber class]] ? [s[@"type"] integerValue] : -1;
            src.api  = [s[@"api"] isKindOfClass:[NSString class]] ? s[@"api"] : @"";
            src.ext  = [s[@"ext"] isKindOfClass:[NSString class]] ? s[@"ext"] : @"";
            src.icon = [s[@"icon"] isKindOfClass:[NSString class]] ? s[@"icon"] : @"";
            if (src.api.length) [self.sources addObject:src];
        }
    }
    id server = root[@"server"];
    if ([server isKindOfClass:[NSString class]]) self.serverBaseURL = server;

    id rawLives = root[@"lives"];
    if ([rawLives isKindOfClass:[NSArray class]]) {
        for (id l in rawLives) {
            if (![l isKindOfClass:[NSDictionary class]]) continue;
            YGLiveSource *ls = [[YGLiveSource alloc] init];
            ls.name = [l[@"name"] isKindOfClass:[NSString class]] ? l[@"name"] : @"";
            ls.url  = [l[@"url"] isKindOfClass:[NSString class]] ? l[@"url"] : @"";
            if (ls.url.length) [self.lives addObject:ls];
        }
    }

    id rawFav = root[@"favorites"];
    if ([rawFav isKindOfClass:[NSArray class]]) {
        for (id r in rawFav) {
            YGRefItem *item = RefFromDict(r);
            if (item != nil) [self.favorites addObject:item];
        }
    }
    id rawHist = root[@"history"];
    if ([rawHist isKindOfClass:[NSArray class]]) {
        for (id r in rawHist) {
            YGRefItem *item = RefFromDict(r);
            if (item != nil) [self.history addObject:item];
        }
    }

    id rawLiveFav = root[@"liveFav"];
    if ([rawLiveFav isKindOfClass:[NSArray class]]) {
        for (id c in rawLiveFav) {
            if (![c isKindOfClass:[NSDictionary class]]) continue;
            YGLiveChannel *ch = [[YGLiveChannel alloc] init];
            ch.name = [c[@"name"] isKindOfClass:[NSString class]] ? c[@"name"] : @"";
            id urls = c[@"urls"];
            if ([urls isKindOfClass:[NSArray class]]) {
                ch.urls = [urls isKindOfClass:[NSArray class]] ? urls : @[];
            }
            if (ch.name.length && ch.urls.count) [self.liveFavs addObject:ch];
        }
    }

    // 内置源（批次 11c）：Bilibili 原生适配，无订阅也可用（同 key 不重复）
    BOOL hasBili = NO;
    for (YGSource *s in self.sources) {
        if ([s.key isEqualToString:@"builtin.bilibili"]) { hasBili = YES; break; }
    }
    if (!hasBili) {
        YGSource *bili = [[YGSource alloc] init];
        bili.key  = @"builtin.bilibili";
        bili.name = @"哔哩哔哩";
        bili.type = 4;
        bili.api  = @"builtin.bilibili";
        bili.ext  = @"";
        [self.sources insertObject:bili atIndex:0]; // 置顶便于发现
        [self save];
    }
}

- (void)save {
    NSMutableArray<NSDictionary *> *arr = [NSMutableArray array];
    for (YGSource *s in self.sources) {
        [arr addObject:@{
            @"key":  s.key ?: @"",
            @"name": s.name ?: @"",
            @"type": @(s.type),
            @"api":  s.api ?: @"",
            @"ext":  s.ext ?: @"",
            @"icon": s.icon ?: @"",
        }];
    }
    NSMutableArray<NSDictionary *> *liveArr = [NSMutableArray array];
    for (YGLiveSource *l in self.lives) {
        [liveArr addObject:@{ @"name": l.name ?: @"", @"url": l.url ?: @"" }];
    }
    NSMutableDictionary *root = [NSMutableDictionary dictionary];
    if (self.serverBaseURL.length) root[@"server"] = self.serverBaseURL;
    root[@"sources"] = arr;
    root[@"lives"] = liveArr;
    root[@"favorites"] = [self refsToArrays:self.favorites];
    root[@"history"] = [self refsToArrays:self.history];

    NSMutableArray<NSDictionary *> *liveFavArr = [NSMutableArray array];
    for (YGLiveChannel *ch in self.liveFavs) {
        [liveFavArr addObject:@{ @"name": ch.name ?: @"", @"urls": ch.urls ?: @[] }];
    }
    root[@"liveFav"] = liveFavArr;
    NSData *data = [NSJSONSerialization dataWithJSONObject:root options:NSJSONWritingPrettyPrinted error:NULL];
    if (data != nil) [data writeToFile:self.configFilePath atomically:YES];
}

/// YGRefItem → 字典（时间戳取 epoch 秒）
- (NSArray<NSDictionary *> *)refsToArrays:(NSArray<YGRefItem *> *)refs {
    NSMutableArray<NSDictionary *> *arr = [NSMutableArray array];
    for (YGRefItem *r in refs) {
        [arr addObject:@{
            @"sourceKey":  r.sourceKey ?: @"",
            @"sourceName": r.sourceName ?: @"",
            @"api":        r.api ?: @"",
            @"type":       @(r.type),
            @"itemId":     r.itemId ?: @"",
            @"name":       r.name ?: @"",
            @"detail":     r.detail ?: @"",
            @"url":        r.url ?: @"",
            @"flag":       r.flag ?: @"",
            @"pic":        r.pic ?: @"",
            @"pos":        @(r.position),
            @"ts":         @([r.updatedAt timeIntervalSince1970]),
        }];
    }
    return arr;
}

#pragma mark - 收藏 / 历史

/// 字典 → YGRefItem（字段缺失返回 nil）
static YGRefItem *RefFromDict(id raw) {
    if (![raw isKindOfClass:[NSDictionary class]]) return nil;
    YGRefItem *r = [[YGRefItem alloc] init];
    r.sourceKey  = [raw[@"sourceKey"] isKindOfClass:[NSString class]] ? raw[@"sourceKey"] : @"";
    r.sourceName = [raw[@"sourceName"] isKindOfClass:[NSString class]] ? raw[@"sourceName"] : @"";
    r.api        = [raw[@"api"] isKindOfClass:[NSString class]] ? raw[@"api"] : @"";
    r.type       = [raw[@"type"] isKindOfClass:[NSNumber class]] ? [raw[@"type"] integerValue] : -1;
    r.itemId     = [raw[@"itemId"] isKindOfClass:[NSString class]] ? raw[@"itemId"] : @"";
    r.name       = [raw[@"name"] isKindOfClass:[NSString class]] ? raw[@"name"] : @"";
    r.detail     = [raw[@"detail"] isKindOfClass:[NSString class]] ? raw[@"detail"] : @"";
    r.url        = [raw[@"url"] isKindOfClass:[NSString class]] ? raw[@"url"] : @"";
    r.flag       = [raw[@"flag"] isKindOfClass:[NSString class]] ? raw[@"flag"] : @"";
    r.pic        = [raw[@"pic"] isKindOfClass:[NSString class]] ? raw[@"pic"] : @"";
    NSNumber *ts = [raw[@"ts"] isKindOfClass:[NSNumber class]] ? raw[@"ts"] : nil;
    r.updatedAt  = ts != nil ? [NSDate dateWithTimeIntervalSince1970:ts.doubleValue] : [NSDate date];
    r.position   = [raw[@"pos"] isKindOfClass:[NSNumber class]] ? [raw[@"pos"] doubleValue] : 0;
    if (r.api.length == 0 || r.itemId.length == 0) return nil;
    return r;
}

- (BOOL)isFavoritedSourceKey:(NSString *)sourceKey itemId:(NSString *)itemId {
    for (YGRefItem *r in self.favorites) {
        if ([r.itemId isEqualToString:itemId] && [r.sourceKey isEqualToString:sourceKey]) return YES;
    }
    return NO;
}

- (BOOL)toggleFavoriteForSourceKey:(NSString *)sourceKey
                        sourceName:(NSString *)sourceName
                               api:(NSString *)api
                              type:(NSInteger)type
                            itemId:(NSString *)itemId
                              name:(NSString *)name
                               pic:(NSString *)pic {
    BOOL found = NO;
    for (NSUInteger i = 0; i < self.favorites.count; i++) {
        YGRefItem *r = self.favorites[i];
        if ([r.itemId isEqualToString:itemId] && [r.sourceKey isEqualToString:sourceKey]) {
            [self.favorites removeObjectAtIndex:i];
            found = YES;
            break;
        }
    }
    if (!found) {
        YGRefItem *r = [[YGRefItem alloc] init];
        r.sourceKey = sourceKey ?: @"";
        r.sourceName = sourceName ?: @"";
        r.api = api ?: @"";
        r.type = type;
        r.itemId = itemId ?: @"";
        r.name = name ?: @"";
        r.pic = pic ?: @"";
        r.updatedAt = [NSDate date];
        [self.favorites insertObject:r atIndex:0];
    }
    [self save];
    return !found;
}

- (void)addHistoryForSourceKey:(NSString *)sourceKey
                    sourceName:(NSString *)sourceName
                           api:(NSString *)api
                          type:(NSInteger)type
                        itemId:(NSString *)itemId
                          name:(NSString *)name
                          flag:(NSString *)flag
                       episode:(NSString *)episode
                           url:(NSString *)url
                           pic:(NSString *)pic {
    // 按 源key+itemId 去重：已存在则上移更新；同集重录保留观看进度，换集从零计
    NSTimeInterval preserved = 0;
    for (NSUInteger i = 0; i < self.history.count; i++) {
        YGRefItem *r = self.history[i];
        if ([r.itemId isEqualToString:itemId] && [r.sourceKey isEqualToString:sourceKey]) {
            if ([r.detail isEqualToString:episode ?: @""]) preserved = r.position;
            [self.history removeObjectAtIndex:i];
            break;
        }
    }
    YGRefItem *r = [[YGRefItem alloc] init];
    r.sourceKey = sourceKey ?: @"";
    r.sourceName = sourceName ?: @"";
    r.api = api ?: @"";
    r.type = type;
    r.itemId = itemId ?: @"";
    r.name = name ?: @"";
    r.flag = flag ?: @"";
    r.detail = episode ?: @"";
    r.url = url ?: @"";
    r.pic = pic ?: @"";
    r.position = preserved;
    r.updatedAt = [NSDate date];
    [self.history insertObject:r atIndex:0];
    if (self.history.count > kYGHistoryLimit) {
        [self.history removeObjectsInRange:NSMakeRange(kYGHistoryLimit, self.history.count - kYGHistoryLimit)];
    }
    [self save];
}

- (YGRefItem *)historyForSourceKey:(NSString *)sourceKey itemId:(NSString *)itemId {
    for (YGRefItem *r in self.history) {
        if ([r.itemId isEqualToString:itemId] && [r.sourceKey isEqualToString:sourceKey]) return r;
    }
    return nil;
}

/// 播放器周期性回写观看进度；仅同集写入（换集后进度从零计）
- (void)updateHistoryPositionForSourceKey:(NSString *)sourceKey
                                   itemId:(NSString *)itemId
                                  episode:(NSString *)episode
                                 position:(NSTimeInterval)position {
    for (YGRefItem *r in self.history) {
        if ([r.itemId isEqualToString:itemId] && [r.sourceKey isEqualToString:sourceKey]) {
            r.position = ([r.detail isEqualToString:episode ?: @""]) ? position : 0;
            [self save];
            return;
        }
    }
}

- (NSString *)extForSourceKey:(NSString *)sourceKey {
    for (YGSource *s in self.sources) {
        if ([s.key isEqualToString:sourceKey]) return s.ext ?: @"";
    }
    return @"";
}

- (BOOL)isLiveFavoritedChannel:(YGLiveChannel *)channel {
    for (YGLiveChannel *c in self.liveFavs) {
        if ([c.name isEqualToString:channel.name] &&
            [c.urls.firstObject isEqualToString:channel.urls.firstObject]) return YES;
    }
    return NO;
}

- (BOOL)toggleLiveFavorite:(YGLiveChannel *)channel {
    BOOL found = NO;
    for (NSUInteger i = 0; i < self.liveFavs.count; i++) {
        YGLiveChannel *c = self.liveFavs[i];
        if ([c.name isEqualToString:channel.name] &&
            [c.urls.firstObject isEqualToString:channel.urls.firstObject]) {
            [self.liveFavs removeObjectAtIndex:i];
            found = YES;
            break;
        }
    }
    if (!found) {
        [self.liveFavs addObject:channel];
    }
    [self save];
    return !found;
}

#pragma mark - 订阅导入

- (NSInteger)importConfigData:(NSData *)data directCount:(NSInteger *)directCount error:(NSError **)error {
    if (directCount != NULL) *directCount = 0;
    id root = [NSJSONSerialization JSONObjectWithData:data options:0 error:error];
    if (error != nil && *error != nil) return 0;

    NSArray *sites = nil;
    if ([root isKindOfClass:[NSDictionary class]]) {
        sites = root[@"sites"];
        if (![sites isKindOfClass:[NSArray class]]) {
            // 兼容 {"sites": {...}} 对象形态（key → 站点定义）
            id raw = root[@"sites"];
            if ([raw isKindOfClass:[NSDictionary class]]) {
                NSMutableArray *converted = [NSMutableArray array];
                [(NSDictionary *)raw enumerateKeysAndObjectsUsingBlock:^(NSString *k, id v, BOOL *stop) {
                    if ([v isKindOfClass:[NSDictionary class]]) {
                        NSMutableDictionary *m = [v mutableCopy];
                        if (![m objectForKey:@"key"]) m[@"key"] = k;
                        [converted addObject:m];
                    }
                }];
                sites = converted;
            }
        }
    } else if ([root isKindOfClass:[NSArray class]]) {
        sites = (NSArray *)root;
    }

    if (![sites isKindOfClass:[NSArray class]]) {
        if (error != nil && *error == nil) {
            *error = YGError(YGErrorCodeParse, @"订阅结构不符合约定：缺少 sites 数组");
        }
        return 0;
    }

    NSInteger imported = 0;
    NSInteger direct = 0;
    for (id raw in sites) {
        if (![raw isKindOfClass:[NSDictionary class]]) continue;
        YGSource *src = [[YGSource alloc] init];
        src.key  = [raw[@"key"] isKindOfClass:[NSString class]] ? raw[@"key"] : @"";
        src.name = [raw[@"name"] isKindOfClass:[NSString class]] ? raw[@"name"] : @"";
        src.type = [raw[@"type"] isKindOfClass:[NSNumber class]] ? [raw[@"type"] integerValue] : -1;
        src.api  = [raw[@"api"] isKindOfClass:[NSString class]] ? raw[@"api"] : @"";
        src.icon = [raw[@"icon"] isKindOfClass:[NSString class]] ? raw[@"icon"] : @"";
        // ext：字符串原样；对象（部分订阅给 JSON 对象）→ 序列化为 JSON 字符串
        id rawExt = raw[@"ext"];
        if ([rawExt isKindOfClass:[NSString class]]) {
            src.ext = rawExt;
        } else if ([rawExt isKindOfClass:[NSDictionary class]]) {
            NSData *extData = [NSJSONSerialization dataWithJSONObject:rawExt options:0 error:NULL];
            src.ext = extData ? [[NSString alloc] initWithData:extData encoding:NSUTF8StringEncoding] : @"";
        } else {
            src.ext = @"";
        }
        if (!src.api.length || !src.name.length) continue;

        // 同 key 覆盖，否则追加（重复导入订阅即刷新）
        YGSource *existing = nil;
        for (YGSource *s in self.sources) {
            if (s.key.length && [s.key isEqualToString:src.key]) { existing = s; break; }
        }
        if (existing != nil) {
            NSUInteger idx = [self.sources indexOfObject:existing];
            [self.sources replaceObjectAtIndex:idx withObject:src];
        } else {
            [self.sources addObject:src];
        }
        imported++;
        if (src.type == 0 || src.type == 1) direct++;
    }

    // 直播源导入：config["lives"] = [{"name","type","url"}]；同 name+url 去重
    self.lastImportedLives = 0;
    id rawLives = [root isKindOfClass:[NSDictionary class]] ? root[@"lives"] : nil;
    if ([rawLives isKindOfClass:[NSArray class]]) {
        for (id l in rawLives) {
            if (![l isKindOfClass:[NSDictionary class]]) continue;
            YGLiveSource *ls = [[YGLiveSource alloc] init];
            ls.name = [l[@"name"] isKindOfClass:[NSString class]] ? l[@"name"] : @"直播";
            ls.url  = [l[@"url"] isKindOfClass:[NSString class]] ? l[@"url"] : @"";
            if (!ls.url.length) continue;
            BOOL exists = NO;
            for (YGLiveSource *e in self.lives) {
                if ([e.url isEqualToString:ls.url]) { exists = YES; break; }
            }
            if (!exists) {
                [self.lives addObject:ls];
                self.lastImportedLives++;
            }
        }
    }

    if (directCount != NULL) *directCount = direct;
    [self save];
    return imported;
}

@end
