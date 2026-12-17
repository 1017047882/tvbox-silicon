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
#import "YGTheme.h"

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

    // 全局暗色主题（13e 统一收敛到 YGTheme：导航/TabBar/表格/卡片/图标同一套色板）
    [YGTheme applyGlobalAppearance];

    self.window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];

    YGSourceViewController *sources = [[YGSourceViewController alloc] initWithStyle:UITableViewStylePlain];
    UINavigationController *sourcesNav = [[UINavigationController alloc] initWithRootViewController:sources];
    sourcesNav.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"源"
        image:[YGTheme tabIconNamed:@"source"] tag:0];

    YGSettingsViewController *settings = [[YGSettingsViewController alloc] initWithStyle:UITableViewStyleGrouped];
    UINavigationController *settingsNav = [[UINavigationController alloc] initWithRootViewController:settings];
    settingsNav.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"设置"
        image:[YGTheme tabIconNamed:@"settings"] tag:1];

    YGLiveViewController *live = [[YGLiveViewController alloc] initWithStyle:UITableViewStylePlain];
    UINavigationController *liveNav = [[UINavigationController alloc] initWithRootViewController:live];
    liveNav.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"直播"
        image:[YGTheme tabIconNamed:@"live"] tag:2];

    YGFavoritesViewController *favorites = [[YGFavoritesViewController alloc] initWithStyle:UITableViewStylePlain];
    UINavigationController *favNav = [[UINavigationController alloc] initWithRootViewController:favorites];
    favNav.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"收藏"
        image:[YGTheme tabIconNamed:@"favorite"] tag:3];

    YGHistoryViewController *history = [[YGHistoryViewController alloc] initWithStyle:UITableViewStylePlain];
    UINavigationController *histNav = [[UINavigationController alloc] initWithRootViewController:history];
    histNav.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"历史"
        image:[YGTheme tabIconNamed:@"history"] tag:4];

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
