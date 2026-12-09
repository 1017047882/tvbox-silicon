// 本地存储：源列表与设置持久化 + TVBox 订阅 JSON 直连导入（Tier 0）。
// 持久化到 Documents/yingxia-config.json（JSON 文件，便于用户检查与备份）。
// 服务端地址为可选配置：Tier 0 直连不依赖它，仅在需要辅助服务端功能时使用。

#import <Foundation/Foundation.h>
#import "YGModels.h"

NS_ASSUME_NONNULL_BEGIN

@interface YGStore : NSObject

/// 进程级单例
+ (instancetype)sharedStore;

/// 已保存的源（含 Tier 1 类型，仅登记不可直连）
@property (nonatomic, strong) NSMutableArray<YGSource *> *sources;

/// 辅助服务端地址（可选，如 http://192.168.1.10:8787）
@property (nonatomic, copy, nullable) NSString *serverBaseURL;

/// 首次访问时从磁盘加载
- (void)loadIfNeeded;

/// 写回磁盘
- (void)save;

/// TVBox 订阅 JSON 导入（{"sites":[{"key","name","type","api"}]} 或直接站点数组）。
/// 返回导入/更新的源数量；directCount 非空时带回其中 type 0/1（可直连）的数量。
- (NSInteger)importConfigData:(NSData *)data
                  directCount:(nullable NSInteger *)directCount
                        error:(NSError **)error;

@end

NS_ASSUME_NONNULL_END
