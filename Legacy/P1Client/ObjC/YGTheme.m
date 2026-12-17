// 全局暗色主题实现（批次 13e 统一视觉）
#import "YGTheme.h"
#import <math.h>

@implementation YGTheme

#pragma mark - 颜色

+ (UIColor *)background {
    return [UIColor colorWithWhite:0.055 alpha:1.0];
}

+ (UIColor *)card {
    return [UIColor colorWithWhite:0.10 alpha:1.0];
}

+ (UIColor *)bar {
    return [UIColor colorWithWhite:0.09 alpha:1.0];
}

+ (UIColor *)accent {
    return [UIColor colorWithRed:0.30 green:0.52 blue:1.0 alpha:1.0];
}

+ (UIColor *)textPrimary {
    return [UIColor colorWithWhite:0.92 alpha:1.0];
}

+ (UIColor *)textSecondary {
    return [UIColor colorWithWhite:0.60 alpha:1.0];
}

+ (UIColor *)separator {
    return [UIColor colorWithWhite:0.20 alpha:1.0];
}

#pragma mark - 全局外观

+ (void)applyGlobalAppearance {
    UINavigationBar *nav = [UINavigationBar appearance];
    nav.barStyle = UIBarStyleBlack;
    nav.barTintColor = [self bar];
    nav.tintColor = [self accent];
    nav.translucent = NO;
    nav.titleTextAttributes = @{ NSForegroundColorAttributeName : [UIColor whiteColor] };

    UITabBar *tab = [UITabBar appearance];
    tab.barStyle = UIBarStyleBlack;
    tab.barTintColor = [self bar];
    tab.tintColor = [self accent]; // 选中项图标/文字强调蓝
    tab.translucent = NO;

    UIToolbar *toolbar = [UIToolbar appearance];
    toolbar.barStyle = UIBarStyleBlack;
    toolbar.barTintColor = [self bar];
    toolbar.tintColor = [self accent];

    // iOS 10 上 UITabBarItem 选中色需单独指定（tintColor 仅作用于图标）
    [[UITabBarItem appearance] setTitleTextAttributes:@{
        NSForegroundColorAttributeName : [UIColor colorWithWhite:1.0 alpha:0.55]
    } forState:UIControlStateNormal];
    [[UITabBarItem appearance] setTitleTextAttributes:@{
        NSForegroundColorAttributeName : [self accent]
    } forState:UIControlStateSelected];

    // 表格页（源管理/分类/设置/收藏/历史/直播）统一暗色
    [UITableView appearance].backgroundColor = [self background];
    [UITableView appearance].separatorColor = [self separator];
    [UITableViewCell appearance].backgroundColor = [self background];
    [[UILabel appearanceWhenContainedIn:[UITableViewCell class], nil]
        setTextColor:[self textPrimary]];
    [[UILabel appearanceWhenContainedIn:[UITableViewHeaderFooterView class], nil]
        setTextColor:[self textSecondary]];
}

#pragma mark - 卡片

+ (void)styleCard:(UIView *)view {
    view.backgroundColor = [self card];
    view.layer.cornerRadius = 12.0;
    view.clipsToBounds = YES;
}

#pragma mark - Tab 图标（25x25 模板图，简单几何笔画）

/// 在 25x25 画布中央以 1.8pt 圆头线条绘制图标；返回 alwaysTemplate 图
+ (UIImage *)tabIconNamed:(NSString *)name {
    CGSize size = CGSizeMake(25.0, 25.0);
    UIGraphicsBeginImageContextWithOptions(size, NO, 0.0);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (ctx == NULL) return [UIImage new];
    [[UIColor blackColor] setStroke];
    [[UIColor blackColor] setFill];
    CGContextSetLineWidth(ctx, 1.8);
    CGContextSetLineCap(ctx, kCGLineCapRound);
    CGContextSetLineJoin(ctx, kCGLineJoinRound);

    if ([name isEqualToString:@"source"]) {
        // 源：三行「圆点 + 横线」列表
        for (NSInteger i = 0; i < 3; i++) {
            CGFloat y = 6.5 + i * 6.0;
            CGContextFillEllipseInRect(ctx, CGRectMake(4.2, y - 1.5, 3.0, 3.0));
            CGContextMoveToPoint(ctx, 10.5, y);
            CGContextAddLineToPoint(ctx, 20.5, y);
            CGContextStrokePath(ctx);
        }
    } else if ([name isEqualToString:@"favorite"]) {
        // 收藏：五角星描边
        UIBezierPath *star = [UIBezierPath bezierPath];
        for (NSInteger i = 0; i < 10; i++) {
            CGFloat r = (i % 2 == 0) ? 9.0 : 4.0;
            CGFloat angle = -M_PI_2 + i * M_PI / 5.0;
            CGPoint p = CGPointMake(12.5 + r * cos(angle), 13.2 + r * sin(angle));
            if (i == 0) [star moveToPoint:p]; else [star addLineToPoint:p];
        }
        [star closePath];
        star.lineWidth = 1.6;
        [star stroke];
    } else if ([name isEqualToString:@"history"]) {
        // 历史：时钟（圆 + 时针分针）
        CGContextStrokeEllipseInRect(ctx, CGRectMake(4.0, 4.0, 17.0, 17.0));
        CGContextMoveToPoint(ctx, 12.5, 7.5);
        CGContextAddLineToPoint(ctx, 12.5, 12.8);
        CGContextAddLineToPoint(ctx, 16.3, 15.2);
        CGContextStrokePath(ctx);
    } else if ([name isEqualToString:@"live"]) {
        // 直播：电视（屏幕 + 底座 + 天线）
        CGContextStrokeRect(ctx, CGRectMake(3.5, 7.0, 18.0, 11.5));
        CGContextMoveToPoint(ctx, 9.5, 21.6);
        CGContextAddLineToPoint(ctx, 15.5, 21.6);
        CGContextMoveToPoint(ctx, 12.5, 18.5);
        CGContextAddLineToPoint(ctx, 12.5, 21.6);
        CGContextMoveToPoint(ctx, 7.8, 3.8);
        CGContextAddLineToPoint(ctx, 12.5, 7.0);
        CGContextAddLineToPoint(ctx, 17.2, 3.8);
        CGContextStrokePath(ctx);
    } else {
        // 设置：三条滑杆（线段避开滑块 + 空心圆滑块）
        const CGFloat ys[3] = {6.5, 12.5, 18.5};
        const CGFloat kx[3] = {9.0, 16.0, 11.0};
        for (NSInteger i = 0; i < 3; i++) {
            CGContextMoveToPoint(ctx, 4.5, ys[i]);
            CGContextAddLineToPoint(ctx, kx[i] - 3.2, ys[i]);
            CGContextMoveToPoint(ctx, kx[i] + 3.2, ys[i]);
            CGContextAddLineToPoint(ctx, 20.5, ys[i]);
            CGContextStrokePath(ctx);
            CGContextStrokeEllipseInRect(ctx, CGRectMake(kx[i] - 2.4, ys[i] - 2.4, 4.8, 4.8));
        }
    }

    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

@end
