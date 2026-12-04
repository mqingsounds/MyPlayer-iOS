# MyPlayer iOS（一期）

机顶盒视频播放器 MyPlayer 的 iOS 移植版。云端编译（GitHub Actions）+ Sideloadly 免费签名侧载。

## 功能（一期）

- **VLC 全格式播放**：mp4/mkv/avi/rmvb/ts/m3u8…（MobileVLCKit 3.6）
- **网络流播放**：rtsp/rtmp/http…"HDMI 输入预览"用安卓盒子推 RTSP 流替代
- **双窗口**：主窗口 + 第二路独立窗口（默认静音、独立音量/位置/大小）
- **Web 控制后台**：同一 Wi-Fi 下任意设备浏览器访问 `http://手机IP:8081`
  - 播放/暂停/停止、音量、两路窗口的位置/大小调节
  - 网页上传视频（4MB 分片，支持大文件）与图片
  - 文件列表点选播放
- **图片叠加层**：logo/促销图，独立位置/大小，叠加在视频之上
- **后台音频**：息屏/切后台继续播放
- **文件共享**：iTunes/Apple Devices 可直接拖文件进 App 的 Documents

## 目录

```
MyPlayer-iOS/
├── MyPlayer/
│   ├── MyPlayerApp.swift      入口
│   ├── ContentView.swift      视频窗口层 + 图片叠加 + 控制台地址横幅
│   ├── PlayerController.swift 播放控制器（主/第二路/图片/目录/IP）
│   └── HTTPServer.swift       内嵌 HTTP 服务器 + Web 控制页
├── project.yml                XcodeGen 工程定义
├── Podfile                    MobileVLCKit
└── .github/workflows/build.yml 云构建（未签名 IPA）
```

## 沙盒目录（通过 文件共享/网页上传 放内容）

- `Documents/MyPlayerVideos/` 视频文件
- `Documents/MyPlayerImages/` 叠加图片

## 与 Android 版的功能对照

| Android 版 | iOS 版 |
|---|---|
| VLC 播放 + 双窗口 | ✅ 相同 |
| Web 控制后台 :8081 | ✅ 相同（App 需在前台）|
| 图片叠加 | ✅ 相同 |
| HDMI IN（TC358749XBG）| ⚠️ 用网络流替代（盒子推 RTSP）；USB-C 采集卡接口预留给 iPhone 15+ |
| 开机自启 | ❌ iOS 禁止；近似方案见"充电自启配置" |
| 扫描全盘 | ⚠️ 改为沙盒目录 + 文件共享 |

## 充电自启配置（近似开机自启）

iPhone 上：快捷指令 App → 自动化 → 新建 → 触发器选「连接电源时」→
动作选「打开 App」→ 选 MyPlayer → 运行前询问设为「关闭」。
之后插上充电器即自动进入播放器。
注意：iOS 重启后必须人工解锁一次屏幕，此为系统硬限制。

## 云构建

push 到 GitHub 自动触发；或 Actions → Build Unsigned IPA → Run workflow。
产物在 Artifacts（MyPlayer-unsigned.zip → 解压得 IPA），Sideloadly 签名安装。

## 免费签名限制

- 7 天证书过期，重装一次 Sideloadly 即可
- 同时最多 3 个侧载应用（HelloWorld + MyPlayer = 2 个，还有 1 个余量）
