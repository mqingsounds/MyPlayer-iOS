import SwiftUI
import UIKit

/**
 * 外接屏管理（对应安卓版 VideoPresentation）。
 * 检测到 HDMI 扩展屏（Lightning/USB-C 转换器）时：
 *   - 扩展屏：创建独立 UIWindow 显示视频舞台（主视频+第二路+图片叠加）
 *   - 手机屏：切换为控制台（显示后台地址与说明）
 * 拔掉扩展屏自动切回手机全屏播放。
 */
final class ExternalDisplayManager: ObservableObject {
    static let shared = ExternalDisplayManager()
    @Published var externalConnected = false
    private var externalWindow: UIWindow?

    private init() {
        NotificationCenter.default.addObserver(
            forName: UIScreen.didConnectNotification, object: nil, queue: .main) { [weak self] _ in
            self?.attach()
        }
        NotificationCenter.default.addObserver(
            forName: UIScreen.didDisconnectNotification, object: nil, queue: .main) { [weak self] _ in
            self?.detach()
        }
        // 启动时可能已插着扩展屏
        if UIScreen.screens.count > 1 { attach() }
    }

    private func attach() {
        // 屏幕刚连接时 bounds 可能未就绪，稍作延迟
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            self?.reallyAttach()
        }
    }

    private func reallyAttach() {
        guard let screen = UIScreen.screens.first(where: { $0 != UIScreen.main }) else { return }
        let w = UIWindow(frame: screen.bounds)
        w.screen = screen
        w.rootViewController = UIHostingController(rootView: VideoStageView())
        w.isHidden = false
        externalWindow = w
        externalConnected = true
    }

    private func detach() {
        externalWindow?.rootViewController = nil
        externalWindow?.isHidden = true
        externalWindow = nil
        externalConnected = false
    }
}
