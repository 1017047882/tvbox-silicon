// 直播源解析实现
#import "YGLiveSource.h"

@implementation YGLiveChannel
@end
@implementation YGLiveGroup
@end
@implementation YGLiveSource
@end

@implementation YGLiveParser

+ (NSNumber *)looksLikeM3U:(NSString *)text {
    NSString *t = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (t.length == 0) return nil;
    if ([t.uppercaseString hasPrefix:@"#EXTM3U"]) return @YES;
    if ([t containsString:@"#genre#"]) return @NO;
    return nil;
}

/// 从一行属性串里取 key="value"（13c）：key 后可跟 = 加引号或裸值
+ (NSString *)attribute:(NSString *)key inLine:(NSString *)line {
    NSString *pattern = [NSString stringWithFormat:@"%@\\s*=\\s*\"([^\"]*)\"", key];
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:pattern
        options:NSRegularExpressionCaseInsensitive error:NULL];
    NSTextCheckingResult *m = [re firstMatchInString:line options:0 range:NSMakeRange(0, line.length)];
    if (m != nil && m.numberOfRanges > 1) return [line substringWithRange:[m rangeAtIndex:1]];
    // 裸值（无引号）：key=value 直到空格或逗号
    NSString *bare = [NSString stringWithFormat:@"%@\\s*=\\s*([^\\s,]+)", key];
    re = [NSRegularExpression regularExpressionWithPattern:bare options:NSRegularExpressionCaseInsensitive error:NULL];
    m = [re firstMatchInString:line options:0 range:NSMakeRange(0, line.length)];
    if (m != nil && m.numberOfRanges > 1) return [line substringWithRange:[m rangeAtIndex:1]];
    return nil;
}

+ (NSString *)parseEPGURLFromText:(NSString *)text {
    if (text.length == 0) return nil;
    __block NSString *found = nil;
    [text enumerateSubstringsInRange:NSMakeRange(0, text.length)
        options:NSStringEnumerationByLines
        usingBlock:^(NSString *line, NSRange sr, NSRange er, BOOL *stop) {
        NSString *t = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        // #EXTM3U x-tvg-url="a.xml,b.xml.gz" 或独立 #EXTINF 外的 #KITIP:... 变体
        if ([t.uppercaseString hasPrefix:@"#EXTM3U"] || [t.lowercaseString containsString:@"x-tvg-url"]) {
            NSString *u = [self attribute:@"x-tvg-url" inLine:t];
            if (u.length > 0) { found = u; *stop = YES; }
        }
    }];
    return found;
}

/// 逐行解析；M3U 与 TXT 各自维护解析状态
+ (NSArray<YGLiveGroup *> *)parseGroupsFromText:(NSString *)text {
    if (text.length == 0) return @[];

    // 按 \n / \r 切行（直播源常见 CRLF 混排）
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    [text enumerateSubstringsInRange:NSMakeRange(0, text.length)
                             options:NSStringEnumerationByLines
                          usingBlock:^(NSString *substring, NSRange substringRange, NSRange enclosingRange, BOOL *stop) {
        if (substring.length) [lines addObject:substring];
    }];

    NSNumber *m3u = [self looksLikeM3U:text];
    NSMutableDictionary<NSString *, YGLiveGroup *> *groups = [NSMutableDictionary dictionary];
    __block YGLiveGroup *lastGroup = nil;

    // 组访问器：按名字取/建组
    YGLiveGroup *(^groupNamed)(NSString *) = ^(NSString *name) {
        NSString *key = name.length ? name : @"其他";
        YGLiveGroup *g = groups[key];
        if (g == nil) {
            g = [[YGLiveGroup alloc] init];
            g.name = key;
            g.channels = [NSMutableArray array];
            groups[key] = g;
        }
        return g;
    };

    for (NSString *line in lines) {
        NSString *t = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if (t.length == 0) continue;

        if ([m3u boolValue]) {
            // ---- M3U ----
            if ([t.uppercaseString hasPrefix:@"#EXTINF"]) {
                // #EXTINF:-1 tvg-logo="x" group-title="分类",频道名
                NSString *group = nil;
                NSString *title = nil;
                NSRange gRange = [t rangeOfString:@"group-title=\""];
                if (gRange.location != NSNotFound) {
                    NSUInteger start = NSMaxRange(gRange);
                    NSRange end = [t rangeOfString:@"\"" options:0 range:NSMakeRange(start, t.length - start)];
                    if (end.location != NSNotFound) group = [t substringWithRange:NSMakeRange(start, end.location - start)];
                }
                NSRange comma = [t rangeOfString:@"," options:NSBackwardsSearch];
                if (comma.location != NSNotFound) {
                    title = [t substringFromIndex:comma.location + 1];
                    title = [title stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
                }
                // 待配对状态：下一个非 # 行作为 URL
                YGLiveGroup *g = groupNamed(group);
                YGLiveChannel *ch = [[YGLiveChannel alloc] init];
                ch.name = title.length ? title : @"未命名频道";
                ch.tvgId = [self attribute:@"tvg-id" inLine:t];   // 13c EPG 匹配
                ch.tvgName = [self attribute:@"tvg-name" inLine:t];
                ch.urls = [NSArray array]; // 暂空，URL 行补
                [g.channels addObject:ch];
                lastGroup = g;
                continue;
            }
            if ([t.uppercaseString hasPrefix:@"#EXTGRP:"]) {
                // 显式分组行：改写最近一个频道所属组
                NSString *gname = [t substringFromIndex:@"#EXTGRP:".length];
                gname = [gname stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
                if (lastGroup != nil && lastGroup.channels.count > 0) {
                    YGLiveChannel *ch = lastGroup.channels.lastObject;
                    if ([ch.urls count] == 0 && [ch.name isEqualToString:@"未命名频道"] == NO) {
                        YGLiveGroup *g = groupNamed(gname);
                        [g.channels addObject:ch];
                        [lastGroup.channels removeLastObject];
                        lastGroup = g;
                    } else {
                        lastGroup = groupNamed(gname);
                    }
                }
                continue;
            }
            if ([t hasPrefix:@"#"]) continue; // 其他注释/指令
            // URL 行：配给最近一个频道
            if (lastGroup != nil && lastGroup.channels.count > 0) {
                YGLiveChannel *ch = lastGroup.channels.lastObject;
                if (ch.urls.count == 0) ch.urls = @[t];
            }
        } else {
            // ---- TXT ----
            if ([t hasSuffix:@",#genre#"]) {
                // 分组声明行：「分类,#genre#」
                NSString *gname = [t substringToIndex:t.length - @",#genre#".length];
                lastGroup = groupNamed([gname stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]]);
                continue;
            }
            if ([t hasPrefix:@"#"]) continue;
            // 频道行：「频道名,URL」或「频道名,url1#url2」
            NSRange comma = [t rangeOfString:@","];
            if (comma.location == NSNotFound || lastGroup == nil) continue;
            NSString *name = [t substringWithRange:NSMakeRange(0, comma.location)];
            name = [name stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
            NSString *urlPart = [t substringFromIndex:comma.location + 1];
            NSMutableArray<NSString *> *urls = [NSMutableArray array];
            for (NSString *u in [urlPart componentsSeparatedByCharactersInSet:
                 [NSCharacterSet characterSetWithCharactersInString:@"#|"]]) {
                NSString *uu = [u stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
                if (uu.length) [urls addObject:uu];
            }
            if (name.length && urls.count) {
                YGLiveChannel *ch = [[YGLiveChannel alloc] init];
                ch.name = name;
                ch.urls = urls;
                [lastGroup.channels addObject:ch];
            }
        }
    }

    // 输出：仅保留有频道的组
    NSMutableArray<YGLiveGroup *> *result = [NSMutableArray array];
    for (NSString *key in groups) {
        YGLiveGroup *g = groups[key];
        if (g.channels.count > 0) [result addObject:g];
    }
    return result;
}

@end
