// 直播节目单（13c）：XMLTV（可 gzip）+ DIYP {name}/{date} 双源解析。
// 移植自上游 Sources/TVCore/ProgramGuide.swift，按 iOS 10 / 1GB 设备裁剪：
//   - 下载大小上限 32MB，超限拒绝（防超大 XMLTV 打爆内存）
//   - gzip 解压用 zlib gzopen（流式，不整块 inflate 到超大 buffer 除外）
//   - NSXMLParser 流式解析，只保留目标频道 + 当天窗口的节目
#import <Foundation/Foundation.h>
#import "YGLiveSource.h"

NS_ASSUME_NONNULL_BEGIN

#pragma mark - 节目

@interface YGProgramme : NSObject
@property (nonatomic, copy) NSString *title;
@property (nonatomic, strong) NSDate *start;
@property (nonatomic, strong) NSDate *end;
/// 该节目在 date 时刻是否正在播出
- (BOOL)isOnAt:(NSDate *)date;
@end

#pragma mark - 节目单（按归一化频道 key 索引）

@interface YGEPGGuide : NSObject
/// 取某频道的当天节目（先精确 tvg-id，再归一化频道名）；无则 nil
- (nullable NSArray<YGProgramme *> *)scheduleForChannel:(YGLiveChannel *)channel;
- (BOOL)isEmpty;
@end

#pragma mark - EPG 加载器

@interface YGEPG : NSObject

/// 从 EPG 地址文本拆出各条（逗号/换行分隔，含 query 内逗号保护）
+ (NSArray<NSString *> *)addressPieces:(NSString *)text;

/// 该地址是否为 DIYP 每频道模板（含 {name} 或 diyp 路径补全）；识别出的返回补全后的模板，否则 nil
+ (nullable NSString *)diypTemplateForAddress:(NSString *)text relativeTo:(nullable NSString *)origin;

/// XMLTV 全量加载：地址文本（可多个逗号分隔）→ 下载 → 可选 gzip 解压 → NSXMLParser
/// → 只保留 channels 中频道、当天窗口的节目。异步，回调主线程；全失败回调 error。
+ (void)loadGuideForChannels:(NSArray<YGLiveChannel *> *)channels
                  addressText:(nullable NSString *)addressText
                  relativeTo:(nullable NSString *)origin
                  completion:(void (^)(YGEPGGuide * _Nullable guide, NSError * _Nullable error))completion;

/// DIYP 单频道加载：把模板的 {name}/{date} 套成实际 URL → 下载 JSON → 解析 epg_data。
/// 异步，回调主线程。
+ (void)loadGuideForChannel:(YGLiveChannel *)channel
              diypTemplate:(NSString *)template
                completion:(void (^)(YGEPGGuide * _Nullable guide, NSError * _Nullable error))completion;

/// 频道名归一化（供匹配）：全角转半角、去 1080P/HD/高清 后缀、小写
+ (NSString *)channelKey:(NSString *)name;

/// 北京时间当天日期字符串 yyyy-MM-dd
+ (NSString *)dayString:(NSDate *)date;

@end

NS_ASSUME_NONNULL_END
