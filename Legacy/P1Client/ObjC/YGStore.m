// 本地存储实现
#import "YGStore.h"
#import "YGLiveSource.h"

static NSString * const kConfigFileName = @"yingxia-config.json";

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
}

- (void)save {
    NSMutableArray<NSDictionary *> *arr = [NSMutableArray array];
    for (YGSource *s in self.sources) {
        [arr addObject:@{
            @"key":  s.key ?: @"",
            @"name": s.name ?: @"",
            @"type": @(s.type),
            @"api":  s.api ?: @"",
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
    NSData *data = [NSJSONSerialization dataWithJSONObject:root options:NSJSONWritingPrettyPrinted error:NULL];
    if (data != nil) [data writeToFile:self.configFilePath atomically:YES];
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
