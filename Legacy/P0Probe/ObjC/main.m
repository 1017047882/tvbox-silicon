// Yingxia P0 验证包（Objective-C 版）
// 目标设备：iPad mini 2 / iOS 10.3.3
// 目的：真机验证「安装、启动、H.264 硬解播放」最小链路。
// 纯 Objective-C，无 Swift 运行时依赖，用于隔离验证系统播放链路本身。

#import <UIKit/UIKit.h>
#import <AVKit/AVKit.h>

// P0 固定测试流：Apple 公开 HLS 示例（H.264/AAC），HTTPS + TLS 1.2 兼容 iOS 10
static NSString * const kProbeStreamURL =
    @"https://devstreaming-cdn.apple.com/videos/streaming/examples/bipbop_16x9/bipbop_16x9_variant.m3u8";

#pragma mark - 根列表页

@interface P0RootViewController : UITableViewController
@end

@implementation P0RootViewController

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return 2;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"cell"];
    if (cell == nil) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"cell"];
        cell.textLabel.font = [UIFont systemFontOfSize:17.0];
        cell.detailTextLabel.font = [UIFont systemFontOfSize:12.0];
    }
    if (indexPath.row == 0) {
        cell.textLabel.text = @"播放 HLS 测试流（H.264）";
        cell.detailTextLabel.text = @"bipbop_16x9_variant.m3u8";
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else {
        cell.textLabel.text = @"设备信息";
        cell.detailTextLabel.text = [NSString stringWithFormat:@"%@ · iOS %@",
                                     [UIDevice currentDevice].model,
                                     [UIDevice currentDevice].systemVersion];
        cell.accessoryType = UITableViewCellAccessoryNone;
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.row != 0) {
        return;
    }
    AVPlayerViewController *playerController = [[AVPlayerViewController alloc] init];
    playerController.player = [AVPlayer playerWithURL:[NSURL URLWithString:kProbeStreamURL]];
    [self.navigationController pushViewController:playerController animated:YES];
}

@end

#pragma mark - 应用代理

@interface P0AppDelegate : UIResponder <UIApplicationDelegate>
@property (strong, nonatomic) UIWindow *window;
@end

@implementation P0AppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    self.window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    P0RootViewController *root = [[P0RootViewController alloc] initWithStyle:UITableViewStylePlain];
    root.title = @"Yingxia P0 (ObjC)";
    self.window.rootViewController = [[UINavigationController alloc] initWithRootViewController:root];
    [self.window makeKeyAndVisible];
    return YES;
}

@end

int main(int argc, char * argv[]) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass([P0AppDelegate class]));
    }
}
