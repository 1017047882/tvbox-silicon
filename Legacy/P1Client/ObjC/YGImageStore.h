// 图片仓库：海报/缩略图下载与解码（1GB 设备内存敏感设计）
//   - CGImageSourceCreateThumbnailAtIndex 直接解码到目标尺寸（不整图解码再缩，
//     避免一张 1080p 海报解码瞬时占用 ~8MB）
//   - NSCache 内存缓存：countLimit/totalCostLimit 双上限，内存告警自动清空
//   - 同 URL 并发请求去重（in-flight 表）
//   - 无磁盘缓存：直播/刷新场景重复拉取可接受，后续按需加

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface YGImageStore : NSObject

+ (instancetype)shared;

/// 取图（下载 + 限尺寸解码 + 内存缓存）；urlString 无效或失败时 completion(nil)
/// maxPixel：解码最长边像素（建议 160 = 列表行 2x；详情海报用 300）
- (void)fetchImageForURLString:(nullable NSString *)urlString
                      maxPixel:(NSInteger)maxPixel
                    completion:(void (^)(UIImage * _Nullable image))completion;

/// 手动清空内存缓存（设置页「清缓存」用）
- (void)clearCache;

@end

NS_ASSUME_NONNULL_END
