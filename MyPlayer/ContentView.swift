import SwiftUI
import MobileVLCKit

// VLC 视频画面（UIView 作为 drawable）
// 关键：drawable 只在变化时设置——播放中反复重设会让 VLC 重建视频输出视图，
// 导致"有声音无画面"（音频通道不受影响）
struct VLCVideoView: UIViewRepresentable {
    let player: VLCMediaPlayer
    func makeUIView(context: Context) -> UIView {
        player.drawable = context.coordinator.view
        return context.coordinator.view
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    final class Coordinator {
        let view: UIView = {
            let v = UIView()
            v.backgroundColor = .black
            return v
        }()
    }
    func updateUIView(_ uiView: UIView, context: Context) {
        if (player.drawable as? UIView) !== uiView {
            player.drawable = uiView
        }
    }
}

// 单个可调窗口
struct WindowLayer: View {
    @ObservedObject var win: PlayerWindow
    var body: some View {
        GeometryReader { geo in
            VLCVideoView(player: win.player)
                .frame(width: geo.size.width * win.rect.width,
                       height: geo.size.height * win.rect.height)
                .background(Color.black)
                .clipped()
                .position(x: geo.size.width * (win.rect.minX + win.rect.width / 2),
                          y: geo.size.height * (win.rect.minY + win.rect.height / 2))
        }
        .allowsHitTesting(false)
    }
}

// 图片叠加层
struct ImageLayer: View {
    @ObservedObject var state: ImageOverlayState
    var body: some View {
        GeometryReader { geo in
            Group {
                if state.visible, let img = state.image {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFit()
                        .frame(width: geo.size.width * state.rect.width,
                               height: geo.size.height * state.rect.height)
                        .clipped()
                }
            }
            .position(x: geo.size.width * (state.rect.minX + state.rect.width / 2),
                      y: geo.size.height * (state.rect.minY + state.rect.height / 2))
        }
        .allowsHitTesting(false)
    }
}

// MARK: - 视频舞台（扩展屏 或 无扩展屏时的手机屏）
struct VideoStageView: View {
    @ObservedObject private var main = PlayerController.shared.main
    @ObservedObject private var second = PlayerController.shared.second
    @ObservedObject private var image = PlayerController.shared.image
    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.ignoresSafeArea()
            WindowLayer(win: main)
            WindowLayer(win: second)
            ImageLayer(state: image)
        }
    }
}

// MARK: - 控制台（有扩展屏时手机屏显示）
struct ConsoleView: View {
    @ObservedObject private var main = PlayerController.shared.main
    @ObservedObject private var second = PlayerController.shared.second

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "tv")
                .font(.system(size: 46))
                .foregroundColor(.blue)
            Text("视频已输出到扩展屏")
                .font(.title3.weight(.semibold))
                .foregroundColor(.white)
            Text(controlURL)
                .font(.system(.body, design: .monospaced))
                .foregroundColor(.green)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(0.6)))
            Text("本机作为控制台\n同一 Wi-Fi 的浏览器打开上面地址即可控制\n（扩展屏的窗口大小/位置也在网页里调）")
                .font(.caption)
                .foregroundColor(.gray)
                .multilineTextAlignment(.center)
            statusRows
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.ignoresSafeArea())
    }

    private var statusRows: some View {
        VStack(spacing: 6) {
            statusRow(icon: "1.circle", win: main, title: "主窗口")
            statusRow(icon: "2.circle", win: second, title: "第二路")
        }
    }

    private func statusRow(icon: String, win: PlayerWindow, title: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).foregroundColor(.blue)
            Text(title).foregroundColor(.white).font(.footnote)
            Text(win.isPlaying ? "▶ \((win.currentPath as NSString).lastPathComponent)" : "停止")
                .foregroundColor(win.isPlaying ? .green : .gray)
                .font(.footnote)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(Capsule().fill(Color(white: 0.1)))
    }

    private var controlURL: String {
        if let ip = PlayerController.wifiIP() {
            return "http://\(ip):\(HTTPServer.port)"
        }
        return "（未连接 Wi-Fi）"
    }
}

// MARK: - 根视图
struct ContentView: View {
    @ObservedObject private var ext = ExternalDisplayManager.shared
    @State private var serverStarted = false

    var body: some View {
        ZStack(alignment: .top) {
            if ext.externalConnected {
                ConsoleView()
            } else {
                VideoStageView()
                controlBanner
                    .padding(.top, 6)
            }
        }
        .onAppear {
            if !serverStarted {
                serverStarted = true
                _ = ExternalDisplayManager.shared
                HTTPServer.shared.start()
            }
        }
    }

    private var controlBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "wifi")
            Text(controlURL)
                .font(.system(size: 14, weight: .medium, design: .monospaced))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
        }
        .foregroundColor(.white)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Capsule().fill(Color.black.opacity(0.65)))
        .onTapGesture {}
    }

    private var controlURL: String {
        if let ip = PlayerController.wifiIP() {
            return "控制后台 http://\(ip):\(HTTPServer.port)"
        }
        return "控制后台启动中…（需连接 Wi-Fi）"
    }
}
