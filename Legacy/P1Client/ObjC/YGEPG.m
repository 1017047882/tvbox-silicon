// 直播节目单实现（13c）：XMLTV（可 gzip）+ DIYP 双源。
// 移植 Sources/TVCore/ProgramGuide.swift 核心规则；iOS 10 兼容（NSXMLParser/zlib/NSURLSession）。
#import "YGEPG.h"
#include <zlib.h>

static const NSUInteger kYGEPGMaxBytes = 32 * 1024 * 1024; // 1GB 设备：单个 EPG 文件上限 32MB
static NSInteger YGDateNumber(const char *digits, NSInteger count) {
    NSInteger n = 0;
    for (NSInteger i = 0; i < count; i++) n = n * 10 + (digits[i] - '0');
    return n;
}

#pragma mark - 节目

@implementation YGProgramme
- (BOOL)isOnAt:(NSDate *)date {
    return ([date compare:self.start] != NSOrderedAscending) && ([date compare:self.end] == NSOrderedAscending);
}
@end

#pragma mark - 节目单

@interface YGEPGGuide ()
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSArray<YGProgramme *> *> *byKey;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSArray<YGProgramme *> *> *byId;
@end

@implementation YGEPGGuide
- (instancetype)init {
    self = [super init];
    if (self) { _byKey = [NSMutableDictionary dictionary]; _byId = [NSMutableDictionary dictionary]; }
    return self;
}
- (BOOL)isEmpty { return self.byKey.count == 0 && self.byId.count == 0; }
- (nullable NSArray<YGProgramme *> *)scheduleForChannel:(YGLiveChannel *)channel {
    // tvg-id 精确命中优先（大小写不敏感）
    if (channel.tvgId.length) {
        NSArray *hit = self.byId[channel.tvgId.lowercaseString];
        if (hit.count) return hit;
    }
    for (NSString *name in @[channel.tvgId ?: @"", channel.name ?: @""]) {
        if (name.length == 0) continue;
        NSArray *hit = self.byKey[[YGEPG channelKey:name]];
        if (hit.count) return hit;
    }
    return nil;
}
@end

#pragma mark - EPG

@implementation YGEPG

+ (NSTimeZone *)chinaTime { return [NSTimeZone timeZoneWithName:@"Asia/Shanghai"]; }

+ (NSString *)dayString:(NSDate *)date {
    NSCalendar *cal = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
    cal.timeZone = [self chinaTime];
    NSDateComponents *c = [cal components:(NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay) fromDate:date];
    return [NSString stringWithFormat:@"%04ld-%02ld-%02ld", (long)c.year, (long)c.month, (long)c.day];
}

/// Howard Hinnant days_from_civil：1970-01-01 起的天数
+ (NSInteger)daysFromCivilYear:(NSInteger)y month:(NSInteger)m day:(NSInteger)d {
    if (m <= 2) y -= 1;
    NSInteger era = (y >= 0 ? y : y - 399) / 400;
    NSInteger yoe = y - era * 400;
    NSInteger mp = m + (m > 2 ? -3 : 9);
    NSInteger doy = (153 * mp + 2) / 5 + d - 1;
    return era * 146097 + yoe * 365 + yoe / 4 - yoe / 100 + doy - 719468;
}

/// XMLTV 时间 "20261114083000 +0800" / "20261114083000+0800" → NSDate
+ (NSDate *)xmltvDate:(NSString *)text {
    if (text.length < 12) return nil;
    NSString *s = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    NSRange plus = [s rangeOfString:@"+" options:0 range:NSMakeRange(12, s.length - 12)];
    if (plus.location == NSNotFound) plus = [s rangeOfString:@"-" options:0 range:NSMakeRange(12, s.length - 12)];
    NSString *stamp = s, *zone = nil;
    if (plus.location != NSNotFound) {
        stamp = [s substringToIndex:plus.location];
        zone = [s substringFromIndex:plus.location];
    }
    if (stamp.length < 12) return nil;
    const char *d = stamp.UTF8String;
    for (NSUInteger i = 0; i < 12; i++) if (d[i] < '0' || d[i] > '9') return nil;
    NSInteger year = YGDateNumber(d, 4), month = YGDateNumber(d + 4, 2), day = YGDateNumber(d + 6, 2);
    NSInteger hh = YGDateNumber(d + 8, 2), mm = YGDateNumber(d + 10, 2), ss = (stamp.length >= 14) ? YGDateNumber(d + 12, 2) : 0;
    NSInteger offset = 0;
    if (zone.length == 5) {
        const char *z = zone.UTF8String;
        if ((z[0] == '+' || z[0] == '-') && z[1] >= '0' && z[1] <= '9' && z[2] >= '0' && z[2] <= '9'
            && z[3] >= '0' && z[3] <= '9' && z[4] >= '0' && z[4] <= '9') {
            offset = (((z[1] - '0') * 10 + (z[2] - '0')) * 3600 + ((z[3] - '0') * 10 + (z[4] - '0')) * 60;
            if (z[0] == '-') offset = -offset;
        }
    }
    NSInteger days = [self daysFromCivilYear:year month:month day:day];
    NSTimeInterval secs = days * 86400 + hh * 3600 + mm * 60 + ss - offset;
    return [NSDate dateWithTimeIntervalSince1970:secs];
}

/// 频道名归一化：全角转半角 + 去 1080P/HD/高清等后缀 + 小写
+ (NSString *)channelKey:(NSString *)name {
    NSMutableString *m = [name mutableCopy];
    CFStringTransform((__bridge CFMutableStringRef)m, NULL, kCFStringTransformFullwidthHalfwidth, false);
    NSString *s = [m uppercaseString];
    // 去常见的画质/高清后缀与空白
    s = [s stringByReplacingOccurrencesOfString:@" " withString:@""];
    NSArray *suffixes = @[@"1080P", @"720P", @"4K", @"HD", "高清", @"-HD", @"_HD"];
    BOOL changed = YES;
    while (changed) {
        changed = NO;
        for (NSString *suf in suffixes) {
            if (s.length > suf.length && [s hasSuffix:suf]) {
                s = [s substringToIndex:s.length - suf.length];
                changed = YES;
                break;
            }
        }
    }
    return s;
}

#pragma mark 地址识别

/// 逗号/中文逗号/换行拆分；query 内逗号不拆（各片自身像地址才拆）
+ (NSArray<NSString *> *)addressPieces:(NSString *)text {
    NSArray *parts = [text componentsSeparatedByCharactersInSet:
        [NSCharacterSet characterSetWithCharactersInString:@",，\n\r"]];
    NSMutableArray *clean = [NSMutableArray array];
    for (NSString *p in parts) {
        NSString *t = [p stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if (t.length) [clean addObject:t];
    }
    // 每片都像 URL（含 ://）才认为多地址；否则整体单地址（保护 query 内逗号）
    if (clean.count <= 1) return clean.count ? clean : @[];
    BOOL allURL = YES;
    for (NSString *t in clean) if (![t containsString:@"://"]) { allURL = NO; break; }
    return allURL ? clean : @[[text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]];
}

/// DIYP 模板识别：含 {name} 直接认；diyp 路径补 ch={name}&date={date}；.xml/.gz 视为 XMLTV
+ (nullable NSString *)diypTemplateForAddress:(NSString *)text relativeTo:(nullable NSString *)origin {
    NSString *t = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([t containsString:@"{name}"]) {
        return ([t hasPrefix:@"http://"] || [t hasPrefix:@"https://"]) ? t : nil;
    }
    // 相对地址：相对 M3U 源补全
    if (![t containsString:@"://"] && origin.length) {
        NSURL *base = [NSURL URLWithString:origin];
        NSURL *abs = base ? [NSURL URLWithString:t relativeToURL:base] : nil;
        if (abs == nil) return nil;
        t = [abs absoluteString];
    }
    if (![t containsString:@"://"]) return nil;
    NSURL *url = [NSURL URLWithString:t];
    NSString *path = url.path.lowercaseString ?: @"";
    NSString *ext = path.pathExtension.lowercaseString;
    if ([@[@"xml", @"gz", @"xmltv"] containsObject:ext]) return nil;
    if (![path containsString:@"diyp"] && ![t containsString:@"ch="]) return nil;
    NSMutableString *result = [t mutableCopy];
    NSRange hash = [result rangeOfString:@"#"];
    if (hash.location != NSNotFound) [result deleteCharactersInRange:NSMakeRange(hash.location, result.length - hash.location)];
    // 空 ch= 补 {name}；无 ch= 则追加 ch={name}
    NSRange ch = [result rangeOfString:@"ch=" options:NSCaseInsensitiveSearch];
    if (ch.location != NSNotFound) {
        NSUInteger after = NSMaxRange(ch);
        if (after >= result.length || [result characterAtIndex:after] == '&') {
            [result insertString:@"{name}" atIndex:after];
        }
    } else {
        [result appendFormat:@"%@ch={name}", [result containsString:@"?"] ? @"&" : @"?"];
    }
    NSRange date = [result rangeOfString:@"date=" options:NSCaseInsensitiveSearch];
    if (date.location == NSNotFound) [result appendString:@"&date={date}"];
    else {
        NSUInteger after = NSMaxRange(date);
        if (after >= result.length || [result characterAtIndex:after] == '&') [result insertString:@"{date}" atIndex:after];
    }
    return result;
}

#pragma mark 加载：DIYP

/// 套 DIYP 模板：{name} → 频道名（URL 编码）、{date} → 北京时间当天
+ (nullable NSString *)diypURLForTemplate:(NSString *)template channel:(YGLiveChannel *)channel {
    NSString *name = channel.tvgName.length ? channel.tvgName : channel.name;
    if (name.length == 0) name = channel.name ?: @"";
    NSMutableCharacterSet *allowed = [NSMutableCharacterSet characterSetWithCharactersInString:@"&+=?#"];
    [allowed invert];
    NSString *encoded = [name stringByAddingPercentEncodingWithAllowedCharacters:allowed] ?: name;
    NSString *url = [template stringByReplacingOccurrencesOfString:@"{name}" withString:encoded];
    url = [url stringByReplacingOccurrencesOfString:@"{date}" withString:[self dayString:[NSDate date]]];
    return ([url hasPrefix:@"http://"] || [url hasPrefix:@"https://"]) ? url : nil;
}

/// 解析 DIYP JSON "epg_data":[{start,end,title}]，按北京时间当天
+ (nullable YGEPGGuide *)parseDIYPPayload:(NSData *)data channel:(YGLiveChannel *)channel error:(NSError **)error {
    id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:error];
    if (![json isKindOfClass:[NSDictionary class]]) return nil;
    NSArray *entries = json[@"epg_data"];
    if (![entries isKindOfClass:[NSArray class]]) {
        if (error) *error = [NSError errorWithDomain:@"YGEPG" code:7 userInfo:@{
            NSLocalizedDescriptionKey:@"DIYP 应答无 epg_data"}];
        return nil;
    }
    NSCalendar *cal = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
    cal.timeZone = [self chinaTime];
    NSDate *midnight = [cal startOfDayForDate:[NSDate date]];
    // "HH:mm" / "HH:mm:ss" → 当天 midnight + 时分秒（跨午夜 end<=start 则 +1 天）
    NSDate *(^clock)(NSString *) = ^NSDate *(NSString *text) {
        NSArray *parts = [text componentsSeparatedByString:@":"];
        if (parts.count < 2) return nil;
        NSInteger hh = [parts[0] integerValue], mm = [parts[1] integerValue];
        NSInteger ss = parts.count >= 3 ? [parts[2] integerValue] : 0;
        if (hh < 0 || hh > 24 || mm < 0 || mm >= 60 || ss < 0 || ss >= 60) return nil;
        NSDate *d = [cal dateByAddingUnit:NSCalendarUnitHour value:hh toDate:midnight options:0];
        d = [cal dateByAddingUnit:NSCalendarUnitMinute value:mm toDate:d options:0];
        d = [cal dateByAddingUnit:NSCalendarUnitSecond value:ss toDate:d options:0];
        return d;
    };
    NSMutableArray<YGProgramme *> *list = [NSMutableArray array];
    for (id raw in entries) {
        if (![raw isKindOfClass:[NSDictionary class]]) continue;
        NSString *t = raw[@"title"];
        t = [t stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (t.length == 0) continue;
        NSDate *start = clock(raw[@"start"] ?: @"");
        if (start == nil) continue;
        NSDate *end = raw[@"end"] ? clock(raw[@"end"]) : nil;
        if (end == nil || [end compare:start] != NSOrderedDescending) {
            end = [cal dateByAddingUnit:NSCalendarUnitDay value:1 toDate:(end ?: start) options:0];
        }
        YGProgramme *p = [[YGProgramme alloc] init];
        p.title = t; p.start = start; p.end = end;
        [list addObject:p];
    }
    if (list.count == 0) {
        if (error) *error = [NSError errorWithDomain:@"YGEPG" code:8 userInfo:@{
            NSLocalizedDescriptionKey:@"DIYP 当天无节目数据"}];
        return nil;
    }
    NSArray *sorted = [list sortedArrayUsingComparator:^NSComparisonResult(YGProgramme *a, YGProgramme *b) {
        return [a.start compare:b.start];
    }];
    YGEPGGuide *guide = [[YGEPGGuide alloc] init];
    guide.byKey[[self channelKey:channel.name]] = sorted;
    if (channel.tvgId.length) guide.byId[channel.tvgId.lowercaseString] = sorted;
    return guide;
}

/// DIYP 批量：逐频道请求（供全量加载分支；限制最多 12 个频道避免过多请求）
+ (nullable YGEPGGuide *)loadDIYPGuideForChannels:(NSArray<YGLiveChannel *> *)channels
                                         template:(NSString *)template error:(NSError **)error {
    YGEPGGuide *merged = [[YGEPGGuide alloc] init];
    NSUInteger limit = MIN(channels.count, 12);
    for (NSUInteger i = 0; i < limit; i++) {
        YGLiveChannel *ch = channels[i];
        NSString *url = [self diypURLForTemplate:template channel:ch];
        NSError *err = nil;
        NSData *data = url.length ? [self downloadURLString:url error:&err] : nil;
        YGEPGGuide *one = data.length ? [self parseDIYPPayload:data channel:ch error:&err] : nil;
        if (one == nil) continue;
        for (NSString *k in one.byKey) merged.byKey[k] = one.byKey[k];
        for (NSString *k in one.byId) merged.byId[k] = one.byId[k];
    }
    if ([merged isEmpty]) {
        if (error) *error = [NSError errorWithDomain:@"YGEPG" code:9 userInfo:@{
            NSLocalizedDescriptionKey:@"DIYP 各频道均无节目"}];
        return nil;
    }
    return merged;
}

+ (void)loadGuideForChannel:(YGLiveChannel *)channel
              diypTemplate:(NSString *)template
                completion:(void (^)(YGEPGGuide *, NSError *))completion {
    if (completion == nil) return;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSString *url = [self diypURLForTemplate:template channel:channel];
        NSError *err = nil;
        NSData *data = url.length ? [self downloadURLString:url error:&err] : nil;
        YGEPGGuide *guide = data.length ? [self parseDIYPPayload:data channel:channel error:&err] : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (guide != nil) completion(guide, nil);
            else completion(nil, err ?: [NSError errorWithDomain:@"YGEPG" code:10 userInfo:@{
                NSLocalizedDescriptionKey:@"DIYP 节目加载失败"}]);
        });
    });
}

#pragma mark 加载：XMLTV 全量

/// 解析已下载数据为 guide（wanted = 频道归一化 key）；可从任意队列调用
+ (nullable YGEPGGuide *)parseXMLTVData:(NSData *)data wanted:(NSSet<NSString *> *)wanted error:(NSError **)error {
    NSData *xml = [self maybeGunzip:data];
    if (xml.length == 0) {
        if (error) *error = [NSError errorWithDomain:@"YGEPG" code:4 userInfo:@{NSLocalizedDescriptionKey:@"EPG 解压失败"}];
        return nil;
    }
    NSDate *now = [NSDate date];
    NSDate *from = [now dateByAddingTimeInterval:-6 * 3600];
    NSDate *to = [now dateByAddingTimeInterval:30 * 3600];

    YGXMLTVReader *reader = [[YGXMLTVReader alloc] init];
    reader.wanted = wanted;
    reader.from = from;
    reader.to = to;
    NSXMLParser *parser = [[NSXMLParser alloc] initWithData:xml];
    parser.delegate = reader;
    parser.shouldResolveExternalEntities = NO;
    BOOL ok = [parser parse];
    if (!ok && reader.programmes.count == 0) {
        if (error) *error = parser.parserError;
        return nil;
    }

    // 组装：把每个 channel 的节目按开始时间排序，补空缺 end；写 byId / byKey
    YGEPGGuide *guide = [[YGEPGGuide alloc] init];
    for (NSString *cid in reader.programmes) {
        NSArray<YGProgramme *> *sorted = [[reader.programmes[cid] sortedArrayUsingComparator:^NSComparisonResult(YGProgramme *a, YGProgramme *b) {
            return [a.start compare:b.start];
        }] copy];
        // closingGaps：无 end（distantFuture）用下一条 start 或 +1h
        NSMutableArray *closed = [NSMutableArray array];
        for (NSUInteger i = 0; i < sorted.count; i++) {
            YGProgramme *p = sorted[i];
            if (![p.end isEqualToDate:[NSDate distantFuture]]) {
                if ([p.end compare:p.start] == NSOrderedDescending) [closed addObject:p];
                continue;
            }
            NSDate *end = (i + 1 < sorted.count) ? sorted[i + 1].start : [p.start dateByAddingTimeInterval:3600];
            if ([end compare:p.start] == NSOrderedDescending) {
                YGProgramme *q = [[YGProgramme alloc] init];
                q.title = p.title; q.start = p.start; q.end = end;
                [closed addObject:q];
            }
        }
        if (closed.count == 0) continue;
        guide.byId[cid.lowercaseString] = closed;
        NSArray *keys = reader.channelKeys[cid] ?: @[[self channelKey:cid]];
        for (NSString *k in keys) if (guide.byKey[k] == nil) guide.byKey[k] = closed;
        if (guide.byKey[[self channelKey:cid]] == nil) guide.byKey[[self channelKey:cid]] = closed;
    }
    return guide;
}

+ (void)loadGuideForChannels:(NSArray<YGLiveChannel *> *)channels
                  addressText:(NSString *)addressText
                  relativeTo:(NSString *)origin
                  completion:(void (^)(YGEPGGuide *, NSError *))completion {
    if (completion == nil) return;
    NSMutableSet *wanted = [NSMutableSet set];
    for (YGLiveChannel *ch in channels) {
        if (ch.tvgId.length) [wanted addObject:[self channelKey:ch.tvgId]];
        if (ch.tvgName.length) [wanted addObject:[self channelKey:ch.tvgName]];
        if (ch.name.length) [wanted addObject:[self channelKey:ch.name]];
    }
    NSArray *addresses = addressText.length ? [self addressPieces:addressText] : @[];
    if (addresses.count == 0) {
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(nil, [NSError errorWithDomain:@"YGEPG" code:5 userInfo:@{
                NSLocalizedDescriptionKey:@"直播源未提供 EPG 地址（x-tvg-url / epg）"}]);
        });
        return;
    }

    // 后台串行尝试各地址：XMLTV 地址下载解析；DIYP 地址逐频道套模板（此处先用频道名批量）
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSError *lastError = nil;
        for (NSString *addr in addresses) {
            NSString *diyp = [self diypTemplateForAddress:addr relativeTo:origin];
            YGEPGGuide *guide = nil;
            if (diyp.length) {
                guide = [self loadDIYPGuideForChannels:channels template:diyp error:&lastError];
            } else {
                NSData *data = [self downloadURLString:addr error:&lastError];
                if (data.length) guide = [self parseXMLTVData:data wanted:wanted error:&lastError];
            }
            if (guide != nil && ![guide isEmpty]) {
                dispatch_async(dispatch_get_main_queue(), ^{ completion(guide, nil); });
                return;
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(nil, lastError ?: [NSError errorWithDomain:@"YGEPG" code:6 userInfo:@{
                NSLocalizedDescriptionKey:@"所有 EPG 地址均无节目数据"}]);
        });
    });
}

#pragma mark 下载 / 解压

/// 同步下载（调用方保证在后台队列），返回 nil 表示失败；大小超上限拒绝
+ (NSData *)downloadURLString:(NSString *)urlString error:(NSError **)error {
    NSURL *url = [NSURL URLWithString:urlString];
    if (url == nil) {
        if (error) *error = [NSError errorWithDomain:@"YGEPG" code:1 userInfo:@{NSLocalizedDescriptionKey:@"EPG 地址无效"}];
        return nil;
    }
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:20.0];
    [req setValue:@"okhttp/3.15" forHTTPHeaderField:@"User-Agent"];
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    __block NSData *got = nil;
    __block NSURLResponse *gotResp = nil;
    __block NSError *gotErr = nil;
    NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithRequest:req
        completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
        got = d; gotResp = r; gotErr = e;
        dispatch_semaphore_signal(sem);
    }];
    [task resume];
    dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(25.0 * NSEC_PER_SEC)));
    if (gotErr != nil) {
        if (error) *error = gotErr;
        return nil;
    }
    NSInteger status = [(NSHTTPURLResponse *)gotResp statusCode];
    if (status / 100 != 2) {
        if (error) *error = [NSError errorWithDomain:@"YGEPG" code:2 userInfo:@{
            NSLocalizedDescriptionKey:[NSString stringWithFormat:@"EPG 上游 HTTP %ld", (long)status]}];
        return nil;
    }
    if (got.length == 0 || got.length > kYGEPGMaxBytes) {
        if (error) *error = [NSError errorWithDomain:@"YGEPG" code:3 userInfo:@{
            NSLocalizedDescriptionKey:[NSString stringWithFormat:@"EPG 数据为空或超过 %luMB", (unsigned long)(kYGEPGMaxBytes/1048576)]}];
        return nil;
    }
    return got;
}

/// gzip 魔数 1f 8b → zlib inflate；非 gzip 原样返回
+ (nullable NSData *)maybeGunzip:(NSData *)data {
    if (data.length < 2) return data;
    const uint8_t *bytes = data.bytes;
    if (bytes[0] != 0x1f || bytes[1] != 0x8b) return data; // 非 gzip

    z_stream strm;
    memset(&strm, 0, sizeof(strm));
    if (inflateInit2(&strm, 15 + 32) != Z_OK) return nil; // 15+32 = gzip window
    strm.next_in = (Bytef *)data.bytes;
    strm.avail_in = (uInt)data.length;

    NSMutableData *out = [NSMutableData data];
    uint8_t buf[16384];
    int status;
    do {
        strm.next_out = buf;
        strm.avail_out = sizeof(buf);
        status = inflate(&strm, Z_NO_FLUSH);
        if (status != Z_OK && status != Z_STREAM_END) { inflateEnd(&strm); return nil; }
        [out appendBytes:buf length:sizeof(buf) - strm.avail_out];
        if (out.length > kYGEPGMaxBytes) { inflateEnd(&strm); return nil; } // 解压炸弹防护
    } while (status != Z_STREAM_END);
    inflateEnd(&strm);
    return out;
}

@end

#pragma mark - XMLTV SAX 解析器

/// 移植上游 XMLTVReader：流式解析 <channel>/<programme>，只留 wanted 频道与 [from,to) 窗口节目
@interface YGXMLTVReader : NSObject <NSXMLParserDelegate>
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSMutableArray<YGProgramme *> *> *programmes;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSArray<NSString *> *> *channelKeys;
@property (nonatomic, strong) NSSet<NSString *> *wanted;   ///< 归一化频道 key 集合
@property (nonatomic, strong) NSDate *from;
@property (nonatomic, strong) NSDate *to;
@property (nonatomic, copy) NSString *channel;   ///< 当前 <channel id>
@property (nonatomic, strong) NSMutableArray<NSString *> *keys;
@property (nonatomic, copy) NSString *progChannel;
@property (nonatomic, strong) NSDate *progStart;
@property (nonatomic, strong) NSDate *progEnd;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, strong) NSMutableString *text;
@property (nonatomic, assign) BOOL reading;
@end

@implementation YGXMLTVReader

- (instancetype)init {
    self = [super init];
    if (self) {
        _programmes = [NSMutableDictionary dictionary];
        _channelKeys = [NSMutableDictionary dictionary];
        _keys = [NSMutableArray array];
    }
    return self;
}

- (BOOL)keeps:(NSString *)channelId {
    if (self.wanted.count == 0) return YES; // 无过滤条件 → 全收（UI 层再筛）
    if ([self.wanted containsObject:[YGEPG channelKey:channelId]]) return YES;
    NSArray *ks = self.channelKeys[channelId] ?: @[];
    for (NSString *k in ks) if ([self.wanted containsObject:k]) return YES;
    return NO;
}

- (void)parser:(NSXMLParser *)parser didStartElement:(NSString *)elementName
  namespaceURI:(NSString *)namespaceURI qualifiedName:(NSString *)qName attributes:(NSDictionary *)attrs {
    if ([elementName isEqualToString:@"channel"]) {
        self.channel = attrs[@"id"];
        [self.keys removeAllObjects];
        if (self.channel.length) [self.keys addObject:[YGEPG channelKey:self.channel]];
    } else if ([elementName isEqualToString:@"display-name"] && self.channel.length) {
        self.text = [NSMutableString string]; self.reading = YES;
    } else if ([elementName isEqualToString:@"programme"]) {
        NSString *cid = attrs[@"channel"];
        NSDate *start = [YGEPG xmltvDate:attrs[@"start"]];
        if (cid.length == 0 || start == nil) return;
        NSDate *end = [YGEPG xmltvDate:attrs[@"stop"]] ?: [NSDate distantFuture];
        // 无 end 且远在过去 → 忽略；end 早于窗口起点 → 忽略
        BOOL over = ([end isEqualToDate:[NSDate distantFuture]])
            ? [start timeIntervalSinceDate:[self.from dateByAddingTimeInterval:-43200]] < 0
            : [end compare:self.from] != NSOrderedDescending;
        if (over || [start compare:self.to] != NSOrderedAscending || ![self keeps:cid]) return;
        self.progChannel = cid; self.progStart = start; self.progEnd = end; self.title = nil;
    } else if ([elementName isEqualToString:@"title"] && self.progChannel.length && self.title == nil) {
        self.text = [NSMutableString string]; self.reading = YES;
    }
}

- (void)parser:(NSXMLParser *)parser foundCharacters:(NSString *)string {
    if (self.reading && self.text != nil) [self.text appendString:string];
}

- (void)parser:(NSXMLParser *)parser didEndElement:(NSString *)elementName
  namespaceURI:(NSString *)namespaceURI qualifiedName:(NSString *)qName {
    if ([elementName isEqualToString:@"display-name"] && self.channel.length) {
        NSString *name = [self.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (name.length) [self.keys addObject:[YGEPG channelKey:name]];
        self.reading = NO;
    } else if ([elementName isEqualToString:@"channel"]) {
        if (self.channel.length) self.channelKeys[self.channel] = [self.keys copy];
        self.channel = nil; [self.keys removeAllObjects];
    } else if ([elementName isEqualToString:@"title"] && self.progChannel.length && self.title == nil) {
        self.title = [self.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        self.reading = NO;
    } else if ([elementName isEqualToString:@"programme"]) {
        if (self.progChannel.length && self.title.length) {
            YGProgramme *p = [[YGProgramme alloc] init];
            p.title = self.title; p.start = self.progStart; p.end = self.progEnd;
            NSMutableArray *list = self.programmes[self.progChannel];
            if (list == nil) { list = [NSMutableArray array]; self.programmes[self.progChannel] = list; }
            [list addObject:p];
        }
        self.progChannel = nil; self.title = nil; self.reading = NO;
    }
}

@end

