// Yingxia P0 验证包（Swift 版）
// 目标设备：iPad mini 2 / iOS 10.3.3
// 目的：在 ObjC 版验证播放链路之外，顺带实测「新工具链 Swift 产物 + SwiftSupport
// 运行时嵌入」在 iOS 10.3 真机上的加载风险（探针已确认产物 minOS 可为 10.3）。

import UIKit
import AVKit

// P0 固定测试流：与 ObjC 版一致，Apple 公开 HLS 示例（H.264/AAC）
private let probeStreamURL =
    URL(string: "https://devstreaming-cdn.apple.com/videos/streaming/examples/bipbop_16x9/bipbop_16x9_variant.m3u8")!

final class P0RootController: UITableViewController {

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return 2
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "cell")
            ?? UITableViewCell(style: .subtitle, reuseIdentifier: "cell")
        if indexPath.row == 0 {
            cell.textLabel?.text = "播放 HLS 测试流（H.264）"
            cell.detailTextLabel?.text = "bipbop_16x9_variant.m3u8"
            cell.accessoryType = .disclosureIndicator
        } else {
            cell.textLabel?.text = "设备信息"
            cell.detailTextLabel?.text = "\(UIDevice.current.model) · iOS \(UIDevice.current.systemVersion)"
            cell.accessoryType = .none
        }
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard indexPath.row == 0 else { return }
        let playerController = AVPlayerViewController()
        playerController.player = AVPlayer(url: probeStreamURL)
        navigationController?.pushViewController(playerController, animated: true)
    }
}

final class P0AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        let window = UIWindow(frame: UIScreen.main.bounds)
        let root = P0RootController(style: .plain)
        root.title = "Yingxia P0 (Swift)"
        window.rootViewController = UINavigationController(rootViewController: root)
        window.makeKeyAndVisible()
        self.window = window
        return true
    }
}

UIApplicationMain(CommandLine.argc, CommandLine.unsafeArgv, nil, NSStringFromClass(P0AppDelegate.self))
