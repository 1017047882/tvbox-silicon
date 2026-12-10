// Yingxia P1 客户端骨架（Objective-C）
// 目标设备：iPad mini 2 / iOS 10.3.3（A7 / 1GB）
// 结构：Tab 1 = 源管理（订阅导入 / 添加源 / 分类 / 详情 / 播放）
//       Tab 2 = 设置（辅助服务端地址 + 连接测试，服务端可选）
// 架构：Tier 0 直连——CMS XML/JSON 源由客户端内置解析器直接解析，
//       辅助服务端（AssistServer）关闭时全部核心功能可用。

#import <UIKit/UIKit.h>
#import "YGSourceViewController.h"
#import "YGSettingsViewController.h"
#import "YGStore.h"
#import "YGLiveViewController.h"
#import "YGUserTab.h"
#import "YGBilibili.h"

#pragma mark - 应用代理

@interface P1AppDelegate : UIResponder <UIApplicationDelegate>
@property (strong, nonatomic) UIWindow *window;
@end

@implementation P1AppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    // 预热本地存储（读配置文件）
    [[YGStore sharedStore] loadIfNeeded];
    // B 站签名器预热（后台取 buvid/mixinKey，均有持久化；进 B 站源免串行等待）
    [[YGBilibiliSigner shared] prewarm];

    // 全局暗色主题（批次 12c：对齐上游深色版式；网格/详情页已是暗色，此处理顺导航/TabBar/表格页）
    [UINavigationBar appearance].barStyle = UIBarStyleBlack;
    [UINavigationBar appearance].barTintColor = [UIColor colorWithWhite:0.09 alpha:1.0];
    [UINavigationBar appearance].translucent = NO;
    [UITabBar appearance].barStyle = UIBarStyleBlack;
    [UITabBar appearance].barTintColor = [UIColor colorWithWhite:0.09 alpha:1.0];
    [UITabBar appearance].translucent = NO;
    [UIToolbar appearance].barStyle = UIBarStyleBlack;
    [[UITabBarItem appearance] setTitleTextAttributes:@{
        NSForegroundColorAttributeName : [UIColor colorWithWhite:1.0 alpha:0.75]
    } forState:UIControlStateNormal];
    [[UITabBarItem appearance] setTitleTextAttributes:@{
        NSForegroundColorAttributeName : [UIColor whiteColor]
    } forState:UIControlStateSelected];
    // 表格页（源管理/分类/设置/收藏/历史）暗色
    [UITableView appearance].backgroundColor = [UIColor colorWithWhite:0.055 alpha:1.0];
    [UITableViewCell appearance].backgroundColor = [UIColor colorWithWhite:0.055 alpha:1.0];
    [[UILabel appearanceWhenContainedIn:[UITableViewCell class], nil]
        setTextColor:[UIColor colorWithWhite:0.92 alpha:1.0]];
    [[UILabel appearanceWhenContainedIn:[UITableViewHeaderFooterView class], nil]
        setTextColor:[UIColor colorWithWhite:0.6 alpha:1.0]];

    self.window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];

    YGSourceViewController *sources = [[YGSourceViewController alloc] initWithStyle:UITableViewStylePlain];
    UINavigationController *sourcesNav = [[UINavigationController alloc] initWithRootViewController:sources];
    sourcesNav.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"源" image:nil tag:0];

    YGSettingsViewController *settings = [[YGSettingsViewController alloc] initWithStyle:UITableViewStyleGrouped];
    UINavigationController *settingsNav = [[UINavigationController alloc] initWithRootViewController:settings];
    settingsNav.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"设置" image:nil tag:1];

    YGLiveViewController *live = [[YGLiveViewController alloc] initWithStyle:UITableViewStylePlain];
    UINavigationController *liveNav = [[UINavigationController alloc] initWithRootViewController:live];
    liveNav.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"直播" image:nil tag:2];

    YGFavoritesViewController *favorites = [[YGFavoritesViewController alloc] initWithStyle:UITableViewStylePlain];
    UINavigationController *favNav = [[UINavigationController alloc] initWithRootViewController:favorites];
    favNav.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"收藏" image:nil tag:3];

    YGHistoryViewController *history = [[YGHistoryViewController alloc] initWithStyle:UITableViewStylePlain];
    UINavigationController *histNav = [[UINavigationController alloc] initWithRootViewController:history];
    histNav.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"历史" image:nil tag:4];

    UITabBarController *tabs = [[UITabBarController alloc] init];
    tabs.viewControllers = @[sourcesNav, favNav, histNav, liveNav, settingsNav];
    tabs.title = @"kp映匣";

    self.window.rootViewController = tabs;
    [self.window makeKeyAndVisible];
    return YES;
}

@end

int main(int argc, char * argv[]) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass([P1AppDelegate class]));
    }
}
