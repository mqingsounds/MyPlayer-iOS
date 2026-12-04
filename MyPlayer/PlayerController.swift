import Foundation
import MobileVLCKit
import SwiftUI
import AVFoundation

// MARK: - 一个独立的视频窗口（主窗口 / 第二路通用）
final class PlayerWindow: ObservableObject {
    let player = VLCMediaPlayer()
    let id: String                       // "main" / "second"
    @Published var rect: CGRect          // 归一化窗口矩形（0~1，相对全屏）
    @Published var currentPath: String = ""
    @Published var isPlaying: Bool = false
    @Published var volume: Int = 100 {
        didSet { applyVolume() }
    }

    init(id: String, rect: CGRect, startMuted: Bool = false) {
        self.id = id
        self.rect = rect
        if startMuted { volume = 0 }
        applyVolume()
        player.drawable = nil
    }

    private func applyVolume() {
        // MobileVLCKit 3.7+: 音量在 VLCMediaPlayerAudio（player.audio）上
        if let audio = player.audio {
            audio.volume = Int32(volume)
        }
    }

    func play(_ source: String) {
        guard let url = PlayerController.resolve(source) else { return }
        let media = VLCMedia(url: url)
        player.media = media
        player.play()
        currentPath = source
        isPlaying = true
    }

    func togglePause() {
        if player.isPlaying {
            player.pause()
            isPlaying = false
        } else {
            player.play()
            isPlaying = true
        }
    }

    func stop() {
        player.stop()
        isPlaying = false
        currentPath = ""
    }

    var position: Double { max(0, min(1, Double(player.position))) }
    // 总时长取自 VLCMedia.length（毫秒），播放器本体无 duration 属性
    var durationSec: Double { Double(player.media?.length?.value ?? 0) / 1000.0 }
}

// MARK: - 图片叠加层状态
final class ImageOverlayState: ObservableObject {
    @Published var path: String = ""
    @Published var visible: Bool = false
    @Published var rect: CGRect = CGRect(x: 0.62, y: 0.05, width: 0.33, height: 0.25)

    var image: UIImage? {
        guard !path.isEmpty else { return nil }
        return UIImage(contentsOfFile: PlayerController.imagesDir.appendingPathComponent(path).path)
    }
}

// MARK: - 全局播放控制器（单例）
final class PlayerController: ObservableObject {
    static let shared = PlayerController()

    let main = PlayerWindow(id: "main",
                            rect: CGRect(x: 0, y: 0, width: 1, height: 1))
    let second = PlayerWindow(id: "second",
                              rect: CGRect(x: 0.05, y: 0.62, width: 0.40, height: 0.32),
                              startMuted: true)
    let image = ImageOverlayState()

    init() {
        // 后台音频：息屏/切后台继续出声
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
    }

    func window(_ id: String) -> PlayerWindow? { id == "second" ? second : main }

    // MARK: 路径解析：网络流直接用，否则当本地文件名
    static func resolve(_ source: String) -> URL? {
        let s = source.trimmingCharacters(in: .whitespacesAndNewlines)
        for p in ["http://", "https://", "rtsp://", "rtmp://", "mms://", "ftp://", "file://"] where s.lowercased().hasPrefix(p) {
            return URL(string: s)
        }
        return videosDir.appendingPathComponent(s)
    }

    // MARK: 沙盒目录
    static let fm = FileManager.default
    static var documents: URL {
        fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }
    static var videosDir: URL {
        let d = documents.appendingPathComponent("MyPlayerVideos")
        try? fm.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    static var imagesDir: URL {
        let d = documents.appendingPathComponent("MyPlayerImages")
        try? fm.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    static let videoExts: Set<String> = ["mp4","mkv","avi","mov","wmv","flv","ts","m3u8","webm",
                                         "rmvb","3gp","mpg","mpeg","m2ts","m4v","f4v","vob","asf"]
    static let imageExts: Set<String> = ["png","jpg","jpeg","gif","bmp","webp"]

    static func listVideos() -> [String] {
        let items = (try? fm.contentsOfDirectory(atPath: videosDir.path)) ?? []
        return items.filter { videoExts.contains(($0 as NSString).pathExtension.lowercased()) }.sorted()
    }
    static func listImages() -> [String] {
        let items = (try? fm.contentsOfDirectory(atPath: imagesDir.path)) ?? []
        return items.filter { imageExts.contains(($0 as NSString).pathExtension.lowercased()) }.sorted()
    }

    // MARK: 取本机 Wi-Fi IP（显示控制台地址用）
    static func wifiIP() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0 else { return nil }
        defer { freeifaddrs(ifaddr) }
        var ptr: UnsafeMutablePointer<ifaddrs>? = ifaddr
        while let p = ptr {
            let ifa = p.pointee
            ptr = ifa.ifa_next
            guard let sa = ifa.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET) else { continue }
            let name = String(cString: ifa.ifa_name)
            guard name.hasPrefix("en") else { continue }
            var addr = sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee }
            var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            guard inet_ntop(AF_INET, &addr.sin_addr, &buf, socklen_t(INET_ADDRSTRLEN)) != nil else { continue }
            let s = String(cString: buf)
            if s != "127.0.0.1" { return s }
        }
        return nil
    }
}
