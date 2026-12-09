// CMS 直连客户端实现
#import "YGCmsClient.h"

static const NSTimeInterval kYGRequestTimeout = 15.0;

@interface YGCmsClient ()
@property (nonatomic, strong) YGSource *source;
@property (nonatomic, strong) NSURLSession *session;
@end

@implementation YGCmsClient

- (instancetype)initWithSource:(YGSource *)source {
    NSParameterAssert(source != nil);
    self = [super init];
    if (self) {
        _source = source;
        NSURLSessionConfiguration *config = [NSURLSessionConfiguration defaultSessionConfiguration];
        config.timeoutIntervalForRequest = kYGRequestTimeout;
        config.timeoutIntervalForResource = kYGRequestTimeout * 2;
        _session = [NSURLSession sessionWithConfiguration:config];
    }
    return self;
}

#pragma mark - URL 构造

/// 拼 CMS API 请求地址：
///   - XML 源若路径缺 at/xml 段则自动补全（maccms XML 接口约定）
///   - 查询参数统一走 NSURLComponents（自动 URL 编码）
///   - 注意：若 api 地址自带查询串会被覆盖（直连源约定为纯路径，极少见）
- (NSURL *)buildURLWithParams:(NSDictionary<NSString *, NSString *> *)params {
    NSString *api = self.source.api;
    if (self.source.type == 0) {
        NSString *lower = api.lowercaseString;
        if (![lower containsString:@"at/xml"]) {
            api = [api hasSuffix:@"/"]
                ? [api stringByAppendingString:@"at/xml/"]
                : [api stringByAppendingString:@"/at/xml/"];
        }
    }
    NSURLComponents *components = [NSURLComponents componentsWithString:api];
    NSMutableArray<NSURLQueryItem *> *items = [NSMutableArray array];
    [params enumerateKeysAndObjectsUsingBlock:^(NSString *key, NSString *value, BOOL *stop) {
        if (key.length && value.length) {
            [items addObject:[NSURLQueryItem queryItemWithName:key value:value]];
        }
    }];
    components.queryItems = items;
    return components.URL;
}

#pragma mark - 通用列表请求

- (void)fetchListWithParams:(NSDictionary<NSString *, NSString *> *)params handler:(YGListHandler)handler {
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[self buildURLWithParams:params]];
    request.timeoutInterval = kYGRequestTimeout;
    // 部分 CMS 站点按 UA 分流，统一带 TVBox 特征 UA
    [request setValue:@"okhttp/3.15" forHTTPHeaderField:@"User-Agent"];

    [[self.session dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *netError) {
        NSError *error = nil;
        YGListResult *result = nil;
        if (netError != nil) {
            error = YGError(YGErrorCodeNetwork, [NSString stringWithFormat:@"请求失败: %@", netError.localizedDescription]);
        } else {
            NSInteger status = [(NSHTTPURLResponse *)response statusCode];
            if (status < 200 || status >= 300) {
                error = YGError(YGErrorCodeUpstream, [NSString stringWithFormat:@"上游返回 HTTP %ld", (long)status]);
            } else if (self.source.type == 0) {
                result = [YGCmsParser parseListFromXMLData:data error:&error];
            } else {
                result = [YGCmsParser parseListFromJSONData:data error:&error];
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            handler(result, error);
        });
    }] resume];
}

#pragma mark - 业务接口

- (void)fetchHome:(YGListHandler)handler {
    [self fetchListWithParams:@{@"ac": @"videolist"} handler:^(YGListResult *result, NSError *error) {
        if (error != nil || result == nil || result.classes.count > 0) {
            handler(result, error);
            return;
        }
        // 部分站点 ac=videolist 不带分类，补一次 ac=class
        [self fetchListWithParams:@{@"ac": @"class"} handler:^(YGListResult *classResult, NSError *classError) {
            if (classResult.classes.count > 0) result.classes = classResult.classes;
            handler(result, error);
        }];
    }];
}

- (void)fetchCategory:(NSString *)typeId page:(NSInteger)page handler:(YGListHandler)handler {
    [self fetchListWithParams:@{
        @"ac": @"videolist",
        @"t":  typeId ?: @"",
        @"pg": [NSString stringWithFormat:@"%ld", (long)page],
    } handler:handler];
}

- (void)search:(NSString *)keyword handler:(YGListHandler)handler {
    [self fetchListWithParams:@{
        @"ac": @"videolist",
        @"wd": keyword ?: @"",
    } handler:handler];
}

- (void)fetchDetail:(NSString *)itemId handler:(YGDetailHandler)handler {
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:
        [self buildURLWithParams:@{@"ac": @"videolist", @"ids": itemId ?: @""}]];
    request.timeoutInterval = kYGRequestTimeout;
    [request setValue:@"okhttp/3.15" forHTTPHeaderField:@"User-Agent"];

    [[self.session dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *netError) {
        NSError *error = nil;
        YGVideoDetail *detail = nil;
        if (netError != nil) {
            error = YGError(YGErrorCodeNetwork, [NSString stringWithFormat:@"请求失败: %@", netError.localizedDescription]);
        } else {
            NSInteger status = [(NSHTTPURLResponse *)response statusCode];
            if (status < 200 || status >= 300) {
                error = YGError(YGErrorCodeUpstream, [NSString stringWithFormat:@"上游返回 HTTP %ld", (long)status]);
            } else if (self.source.type == 0) {
                detail = [YGCmsParser parseDetailFromXMLData:data error:&error];
            } else {
                detail = [YGCmsParser parseDetailFromJSONData:data error:&error];
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            handler(detail, error);
        });
    }] resume];
}

@end
