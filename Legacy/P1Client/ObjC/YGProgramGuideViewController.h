// 直播节目单（13c）：展示某频道的当天节目时间轴，当前节目高亮。
// 数据源：XMLTV（x-tvg-url）或 DIYP {name}/{date} 模板，由 YGEPG 统一解析。
#import <UIKit/UIKit.h>
#import "YGLiveSource.h"

NS_ASSUME_NONNULL_BEGIN

@interface YGProgramGuideViewController : UITableViewController
- (instancetype)initWithChannel:(YGLiveChannel *)channel
                        epgText:(nullable NSString *)epgText
                     relativeTo:(nullable NSString *)origin NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_UNAVAILABLE;
@end

NS_ASSUME_NONNULL_END
