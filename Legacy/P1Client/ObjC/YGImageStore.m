// 图片仓库实现
#import "YGImageStore.h"
#import <ImageIO/ImageIO.h>

static const NSUInteger kYGCacheCountLimit = 300;        // 缓存张数上限
static const NSUInteger kYGCacheBytesLimit = 30 * 1024 * 1024; // 缓存字节上限 30MB
static NSString * const kYGFetchUserAgent = @"okhttp/3.15";    // 部分图床按 UA 分流

@interface YGImageStore ()
@property (nonatomic, strong) NSCache<NSString *, UIImage *> *cache;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSMutableArray<void (^)(UIImage * _Nullable)> *> *inflight;
@property (nonatomic, strong) NSURLSession *session;
@end

@implementation YGImageStore

+ (instancetype)shared {
    static YGImageStore *store;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        store = [[YGImageStore alloc] init];
    });
    return store;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _cache = [[NSCache alloc] init];
        _cache.countLimit = kYGCacheCountLimit;
        _cache.totalCostLimit = kYGCacheBytesLimit;
        _inflight = [NSMutableDictionary dictionary];
        NSURLSessionConfiguration *config = [NSURLSessionConfiguration defaultSessionConfiguration];
        config.timeoutIntervalForRequest = 15.0;
        config.URLCache = nil; // 自管缓存，不用系统 URL 缓存（避免内存双重占用）
        _session = [NSURLSession sessionWithConfiguration:config];
        // 内存告警时系统自动清 NSCache（evictsObjectsWithDiscardableContent 默认 YES）
    }
    return self;
}

- (void)fetchImageForURLString:(NSString *)urlString maxPixel:(NSInteger)maxPixel completion:(void (^)(UIImage *))completion {
    if (urlString.length == 0 || completion == NULL) return;
    NSString *key = [NSString stringWithFormat:@"%@|%ld", urlString, (long)maxPixel];

    UIImage *cached = [self.cache objectForKey:key];
    if (cached != nil) {
        completion(cached);
        return;
    }

    NSMutableArray<void (^)(UIImage * _Nullable)> *waiters = self.inflight[key];
    if (waiters != nil) {
        [waiters addObject:completion];
        return;
    }
    self.inflight[key] = [NSMutableArray arrayWithObject:completion];

    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:urlString]];
    request.timeoutInterval = 15.0;
    // B 站图床（hdslb.com）对其 CDN 校验 Referer，缺省回 403
    NSURL *fetchURL = [NSURL URLWithString:urlString];
    if ([fetchURL.host.lowercaseString hasSuffix:@"hdslb.com"]) {
        [request setValue:@"https://www.bilibili.com/" forHTTPHeaderField:@"Referer"];
        [request setValue:@"Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.2 Safari/605.1.15" forHTTPHeaderField:@"User-Agent"];
    } else {
        [request setValue:kYGFetchUserAgent forHTTPHeaderField:@"User-Agent"];
    }

    __weak typeof(self) wself = self;
    [[self.session dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        __strong typeof(wself) sself = wself;
        UIImage *image = nil;
        if (sself != nil && error == nil && data.length > 0 &&
            [(NSHTTPURLResponse *)response statusCode] / 100 == 2) {
            image = [sself decodeThumbnailFromData:data maxPixel:maxPixel];
            if (image != nil) {
                [sself.cache setObject:image forKey:key cost:image.size.width * image.size.height * 4];
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (sself == nil) return;
            NSMutableArray<void (^)(UIImage * _Nullable)> *waiters = sself.inflight[key];
            [sself.inflight removeObjectForKey:key];
            for (void (^block)(UIImage * _Nullable) in waiters) block(image);
        });
    }] resume];
}

/// 限尺寸解码：直接产出 maxPixel 最长边的缩略位图，不整图解码
- (UIImage *)decodeThumbnailFromData:(NSData *)data maxPixel:(NSInteger)maxPixel {
    CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)data, NULL);
    if (source == NULL) return nil;
    NSDictionary *options = @{
        (__bridge NSString *)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
        (__bridge NSString *)kCGImageSourceThumbnailMaxPixelSize: @(maxPixel),
        (__bridge NSString *)kCGImageSourceCreateThumbnailWithTransform: @YES,
    };
    CGImageRef thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, (__bridge CFDictionaryRef)options);
    CFRelease(source);
    if (thumbnail == NULL) return nil;
    UIImage *image = [UIImage imageWithCGImage:thumbnail];
    CGImageRelease(thumbnail);
    return image;
}

- (void)clearCache {
    [self.cache removeAllObjects];
}

@end
