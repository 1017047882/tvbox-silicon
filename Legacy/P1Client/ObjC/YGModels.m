// 归一化模型与 CMS 解析器实现。
// 解析策略：
//   - JSON：NSJSONSerialization + 宽容字段名（vod_id/id、type_id/typeId 等并存）
//   - XML：NSXMLParser 流式解析（1GB 设备内存友好，避免 DOM 全量展开）
//   - 播放串按 TVBox 约定拆分：组之间 $$$，集之间 #，集内 名称$地址

#import "YGModels.h"

NSString * const YGErrorDomain = @"YingxiaError";

NSError *YGError(YGErrorCode code, NSString *message) {
    return [NSError errorWithDomain:YGErrorDomain code:code
                           userInfo:@{NSLocalizedDescriptionKey: message ?: @"未知错误"}];
}

void YGStyleDarkCell(UITableViewCell *cell) {
    cell.backgroundColor = [UIColor colorWithWhite:0.055 alpha:1.0];
    cell.tintColor = [UIColor whiteColor];
    cell.textLabel.textColor = [UIColor colorWithWhite:0.92 alpha:1.0];
    cell.detailTextLabel.textColor = [UIColor colorWithWhite:0.6 alpha:1.0];
}

#pragma mark - 模型实现

// 属性自动合成（Auto-synthesis）：默认生成 iVar 与存取器，无需手写。
@implementation YGSource
@end

@implementation YGCategory
@end

@implementation YGVideoItem
@end

@implementation YGPlayGroup
@end

@implementation YGVideoDetail
@end

@implementation YGListResult
@end

@implementation YGRefItem
@end

#pragma mark - 工具函数

/// 去除首尾空白
static NSString *Trim(NSString *s) {
    return [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

/// 宽容取字符串值（兼容 NSString / NSNumber / NSNull）
static NSString *StrVal(id v) {
    if ([v isKindOfClass:[NSString class]]) return Trim(v);
    if ([v isKindOfClass:[NSNumber class]]) return [(NSNumber *)v stringValue];
    return @"";
}

/// 依次尝试多个键名，取第一个非空字符串（兼容各 CMS 站点字段命名差异）
static NSString *DictStr(NSDictionary *d, NSArray<NSString *> *keys) {
    for (NSString *k in keys) {
        id v = d[k];
        if (v != nil && ![v isKindOfClass:[NSNull class]]) {
            NSString *s = StrVal(v);
            if (s.length) return s;
        }
    }
    return @"";
}

/// 字典 → 列表条目
static YGVideoItem *ItemFromDict(NSDictionary *d) {
    YGVideoItem *item = [[YGVideoItem alloc] init];
    item.itemId = DictStr(d, @[@"vod_id", @"id", @"vodId"]);
    item.name   = DictStr(d, @[@"vod_name", @"name"]);
    item.pic    = DictStr(d, @[@"vod_pic", @"pic"]);
    item.remark = DictStr(d, @[@"vod_remarks", @"note", @"remark"]);
    return item;
}

/// 播放串 → 播放分组（from: "ffm3u8$$$ffhd"；url: "ep1$url#ep2$url$$$ep1$url"）
static NSArray<YGPlayGroup *> *PlayGroupsFrom(NSString *from, NSString *url) {
    NSMutableArray<YGPlayGroup *> *groups = [NSMutableArray array];
    NSArray<NSString *> *flags  = [from componentsSeparatedByString:@"$$$"];
    NSArray<NSString *> *blocks = [url componentsSeparatedByString:@"$$$"];
    for (NSUInteger i = 0; i < flags.count && i < blocks.count; i++) {
        YGPlayGroup *group = [[YGPlayGroup alloc] init];
        group.name = Trim(flags[i]);
        NSMutableArray<NSArray<NSString *> *> *eps = [NSMutableArray array];
        for (NSString *ep in [blocks[i] componentsSeparatedByString:@"#"]) {
            NSString *t = Trim(ep);
            if (!t.length) continue;
            NSRange r = [t rangeOfString:@"$"];
            NSString *epName = (r.location == NSNotFound) ? t : [t substringWithRange:NSMakeRange(0, r.location)];
            NSString *epUrl  = (r.location == NSNotFound) ? @"" : [t substringWithRange:NSMakeRange(r.location + 1, t.length - r.location - 1)];
            epUrl = Trim(epUrl);
            if (epUrl.length) [eps addObject:@[Trim(epName) ?: @"", epUrl]];
        }
        group.episodes = eps;
        if (eps.count) [groups addObject:group];
    }
    return groups;
}

/// 字典 → 详情（含播放分组）
static YGVideoDetail *DetailFromDict(NSDictionary *d) {
    YGVideoDetail *det = [[YGVideoDetail alloc] init];
    det.itemId   = DictStr(d, @[@"vod_id", @"id", @"vodId"]);
    det.name     = DictStr(d, @[@"vod_name", @"name"]);
    det.pic      = DictStr(d, @[@"vod_pic", @"pic"]);
    det.remark   = DictStr(d, @[@"vod_remarks", @"note", @"remark"]);
    det.summary  = DictStr(d, @[@"vod_content", @"desc", @"content"]);
    det.actor    = DictStr(d, @[@"vod_actor", @"actor"]);
    det.director = DictStr(d, @[@"vod_director", @"director"]);
    det.year     = DictStr(d, @[@"vod_year", @"year"]);
    det.playGroups = PlayGroupsFrom(DictStr(d, @[@"vod_play_from"]),
                                    DictStr(d, @[@"vod_play_url"]));
    return det;
}

#pragma mark - XML 流式解析委托

/// NSXMLParser 委托：把 maccms XML 逐步归并为与 JSON 同形的字典，
/// 之后复用同一套 字典→模型 转换，保证两种源类型产出一致。
@interface YGXmlDelegate : NSObject <NSXMLParserDelegate>
@property (nonatomic, strong) NSMutableArray<YGCategory *> *classes;
@property (nonatomic, strong) NSMutableArray<NSMutableDictionary *> *videoDicts;
@property (nonatomic, assign) NSInteger page;
@property (nonatomic, assign) NSInteger pageCount;
@property (nonatomic, strong, nullable) NSMutableDictionary *currentVideo;
@property (nonatomic, strong, nullable) YGCategory *pendingClass;
@property (nonatomic, copy, nullable) NSString *currentFlag;
@property (nonatomic, strong) NSMutableArray<NSString *> *ddFlags;
@property (nonatomic, strong) NSMutableArray<NSString *> *ddUrls;
@property (nonatomic, strong) NSMutableString *buffer;
@property (nonatomic, assign) BOOL collecting;
@end

@implementation YGXmlDelegate

- (instancetype)init {
    self = [super init];
    if (self) {
        _classes   = [NSMutableArray array];
        _videoDicts = [NSMutableArray array];
        _ddFlags   = [NSMutableArray array];
        _ddUrls    = [NSMutableArray array];
    }
    return self;
}

/// 视频节点内的叶子字段
- (BOOL)isVideoLeaf:(NSString *)name {
    static NSArray<NSString *> *leaves;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        leaves = @[@"id", @"tid", @"name", @"type", @"pic", @"note", @"state",
                   @"year", @"actor", @"director", @"desc", @"content", @"last"];
    });
    return [leaves containsObject:name];
}

- (void)parser:(NSXMLParser *)parser didStartElement:(NSString *)elementName namespaceURI:(NSString *)namespaceURI qualifiedName:(NSString *)qualifiedName attributes:(NSDictionary<NSString *, NSString *> *)attributeDict {
    if ([elementName isEqualToString:@"list"]) {
        self.page      = [attributeDict[@"page"] integerValue];
        self.pageCount = [attributeDict[@"pagecount"] integerValue];
    } else if ([elementName isEqualToString:@"ty"]) {
        self.pendingClass = [[YGCategory alloc] init];
        self.pendingClass.typeId = attributeDict[@"id"] ?: @"";
        self.buffer = [NSMutableString string];
        self.collecting = YES;
    } else if ([elementName isEqualToString:@"video"]) {
        self.currentVideo = [NSMutableDictionary dictionary];
        [self.ddFlags removeAllObjects];
        [self.ddUrls removeAllObjects];
        self.collecting = NO;
    } else if ([elementName isEqualToString:@"dd"]) {
        self.currentFlag = attributeDict[@"flag"] ?: @"";
        self.buffer = [NSMutableString string];
        self.collecting = YES;
    } else if (self.currentVideo != nil && [self isVideoLeaf:elementName]) {
        self.buffer = [NSMutableString string];
        self.collecting = YES;
    }
}

- (void)parser:(NSXMLParser *)parser foundCharacters:(NSString *)string {
    if (self.collecting && self.buffer != nil) [self.buffer appendString:string];
}

- (void)parser:(NSXMLParser *)parser foundCDATA:(NSData *)CDATABlock {
    // 简介常用 CDATA 包裹
    if (self.collecting && self.buffer != nil) {
        NSString *s = [[NSString alloc] initWithData:CDATABlock encoding:NSUTF8StringEncoding];
        if (s) [self.buffer appendString:s];
    }
}

- (void)parser:(NSXMLParser *)parser didEndElement:(NSString *)elementName namespaceURI:(NSString *)namespaceURI qualifiedName:(NSString *)qName {
    if ([elementName isEqualToString:@"ty"]) {
        if (self.pendingClass != nil) {
            self.pendingClass.name = Trim(self.buffer ?: @"");
            if (self.pendingClass.typeId.length) [self.classes addObject:self.pendingClass];
        }
        self.pendingClass = nil;
        self.collecting = NO;
    } else if ([elementName isEqualToString:@"dd"]) {
        if (self.currentVideo != nil) {
            [self.ddFlags addObject:self.currentFlag ?: @""];
            [self.ddUrls addObject:Trim(self.buffer ?: @"")];
        }
        self.collecting = NO;
    } else if ([elementName isEqualToString:@"video"]) {
        if (self.currentVideo != nil) {
            self.currentVideo[@"vod_play_from"] = [self.ddFlags componentsJoinedByString:@"$$$"];
            self.currentVideo[@"vod_play_url"]  = [self.ddUrls componentsJoinedByString:@"$$$"];
            [self.videoDicts addObject:self.currentVideo];
        }
        self.currentVideo = nil;
        self.collecting = NO;
    } else if (self.currentVideo != nil && [self isVideoLeaf:elementName]) {
        self.currentVideo[elementName] = Trim(self.buffer ?: @"");
        self.collecting = NO;
    }
}

@end

#pragma mark - 解析器实现

@implementation YGCmsParser

/// 通用：解析分类与列表（JSON root["class"] / root["list"]）
static YGListResult *ListFromJSONRoot(NSDictionary *root, NSError **error) {
    if (root == nil) {
        if (error) *error = YGError(YGErrorCodeParse, @"JSON 根不是对象，不符合 CMS 约定");
        return nil;
    }
    YGListResult *result = [[YGListResult alloc] init];
    NSMutableArray<YGCategory *> *classes = [NSMutableArray array];
    id rawClasses = root[@"class"];
    if ([rawClasses isKindOfClass:[NSArray class]]) {
        for (id c in rawClasses) {
            if (![c isKindOfClass:[NSDictionary class]]) continue;
            YGCategory *cat = [[YGCategory alloc] init];
            cat.typeId = DictStr(c, @[@"type_id", @"typeId", @"id"]);
            cat.name   = DictStr(c, @[@"type_name", @"name"]);
            if (cat.typeId.length) [classes addObject:cat];
        }
    }
    NSMutableArray<YGVideoItem *> *videos = [NSMutableArray array];
    id rawList = root[@"list"];
    if ([rawList isKindOfClass:[NSArray class]]) {
        for (id v in rawList) {
            if (![v isKindOfClass:[NSDictionary class]]) continue;
            [videos addObject:ItemFromDict(v)];
        }
    }
    result.classes = classes;
    result.videos  = videos;
    result.page      = [DictStr(root, @[@"page"]) integerValue];
    result.pageCount = [DictStr(root, @[@"pagecount", @"page_count"]) integerValue];
    return result;
}

+ (YGListResult *)parseListFromJSONData:(NSData *)data error:(NSError **)error {
    NSError *perr = nil;
    id root = [NSJSONSerialization JSONObjectWithData:data options:0 error:&perr];
    if (perr != nil && error != nil) {
        *error = YGError(YGErrorCodeParse, [NSString stringWithFormat:@"JSON 解析失败: %@", perr.localizedDescription]);
        return nil;
    }
    if (![root isKindOfClass:[NSDictionary class]]) {
        if (error) *error = YGError(YGErrorCodeParse, @"JSON 结构不符合 CMS 约定");
        return nil;
    }
    return ListFromJSONRoot(root, error);
}

+ (YGListResult *)parseListFromXMLData:(NSData *)data error:(NSError **)error {
    NSXMLParser *xml = [[NSXMLParser alloc] initWithData:data];
    YGXmlDelegate *delegate = [[YGXmlDelegate alloc] init];
    xml.delegate = delegate;
    if (![xml parse]) {
        if (error) *error = YGError(YGErrorCodeParse, @"XML 解析失败，不符合 maccms 约定");
        return nil;
    }
    YGListResult *result = [[YGListResult alloc] init];
    result.classes = [delegate.classes copy];
    NSMutableArray<YGVideoItem *> *videos = [NSMutableArray array];
    for (NSDictionary *d in delegate.videoDicts) [videos addObject:ItemFromDict(d)];
    result.videos    = videos;
    result.page      = delegate.page;
    result.pageCount = delegate.pageCount;
    return result;
}

+ (YGVideoDetail *)parseDetailFromJSONData:(NSData *)data error:(NSError **)error {
    NSError *perr = nil;
    id root = [NSJSONSerialization JSONObjectWithData:data options:0 error:&perr];
    if (perr != nil && error != nil) {
        *error = YGError(YGErrorCodeParse, [NSString stringWithFormat:@"JSON 解析失败: %@", perr.localizedDescription]);
        return nil;
    }
    if (![root isKindOfClass:[NSDictionary class]]) {
        if (error) *error = YGError(YGErrorCodeParse, @"JSON 结构不符合 CMS 约定");
        return nil;
    }
    id rawList = root[@"list"];
    NSDictionary *first = nil;
    if ([rawList isKindOfClass:[NSArray class]] && [(NSArray *)rawList count] > 0) {
        id v = rawList[0];
        if ([v isKindOfClass:[NSDictionary class]]) first = v;
    }
    if (first == nil) {
        if (error) *error = YGError(YGErrorCodeParse, @"详情列表为空");
        return nil;
    }
    return DetailFromDict(first);
}

+ (YGVideoDetail *)parseDetailFromXMLData:(NSData *)data error:(NSError **)error {
    NSXMLParser *xml = [[NSXMLParser alloc] initWithData:data];
    YGXmlDelegate *delegate = [[YGXmlDelegate alloc] init];
    xml.delegate = delegate;
    if (![xml parse]) {
        if (error) *error = YGError(YGErrorCodeParse, @"XML 解析失败，不符合 maccms 约定");
        return nil;
    }
    if (delegate.videoDicts.count == 0) {
        if (error) *error = YGError(YGErrorCodeParse, @"详情列表为空");
        return nil;
    }
    return DetailFromDict(delegate.videoDicts.firstObject);
}

@end
