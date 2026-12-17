// 全局暗色主题（批次 13e 统一视觉）：颜色、系统控件外观、Tab 图标集中定义，
// 各页面只引用本类，避免散落的 colorWithWhite/colorWithRed 魔法值漂移。
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface YGTheme : NSObject

/// 页面底色（0.055）/ 卡片底色（0.10）/ 导航与 TabBar 底色（0.09）
+ (UIColor *)background;
+ (UIColor *)card;
+ (UIColor *)bar;
/// 强调色（蓝，选中态/主按钮/开关）
+ (UIColor *)accent;
/// 主文字（0.92）/ 次文字（0.60）/ 分隔线（0.20）
+ (UIColor *)textPrimary;
+ (UIColor *)textSecondary;
+ (UIColor *)separator;

/// 统一系统控件外观（导航栏/TabBar/Toolbar/表格/分组头脚注），启动时调用一次
+ (void)applyGlobalAppearance;

/// 卡片样式：卡片底色 + 12pt 圆角 + 裁剪
+ (void)styleCard:(UIView *)view;

/// 程序化 Tab 图标（模板渲染，随 tintColor 变色；iOS 10 无 SF Symbols）
/// name: source / favorite / history / live / settings
+ (UIImage *)tabIconNamed:(NSString *)name;

@end

NS_ASSUME_NONNULL_END
