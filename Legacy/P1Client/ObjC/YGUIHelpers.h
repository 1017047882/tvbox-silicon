// UI 辅助函数（暗色主题等；独立文件避免 YGModels 引 UIKit——冒烟在 macOS 无 UIKit 编译）
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// 暗色表格 cell 统一样式（12d：UIAppearance 对 UITableViewCell.textLabel 在 iOS 10
/// 上不稳定，各表格页 cellForRow 显式调用本函数兜底）
void YGStyleDarkCell(UITableViewCell *cell);

NS_ASSUME_NONNULL_END
