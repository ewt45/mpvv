# AuraMPV (Flutter + libmpv)

基于 **Material 3** 与 **media_kit (`libmpv`)** 构建的跨平台媒体播放器，原生支持 **Linux x64** 与 **Android**。

## 核心特性

- **libmpv 底层引擎**：通过 `media_kit` 驱动硬件解码（`hwdec`: `auto-safe` / `vaapi` / `mediacodec`），支持 `NativePlayer` 实时属性调节与 `mpv.conf` 参数透传。
- **Material 3 自适应布局**：支持 `dynamic_color` 系统动态取色与深色影院色彩体系；桌面端配备 `NavigationRail`、键盘快捷键与侧边抽屉，移动端配备拇指友好 `NavigationBar`、双击/滑动手势与 `ModalBottomSheet`。
- **本地媒体与多轨控制**：单文件与文件夹递归扫描、外挂字幕（`.srt` / `.ass` / `.vtt`）、多音轨与章节跳转、播放队列与断点续播记忆。
- **弹弹play 弹幕引擎**：支持前 16MB MD5 特征值匹配（`/api/v2/match`）、剧集搜索与评论拉取（`/api/v2/comment/{episodeId}`），兼容本地 `.xml` / `.json` 弹幕导入；独立 `CustomPainter` 碰撞避让弹幕图层，支持字号、透明度、速度、区域与时间轴偏移调节。
- **片段切割与 GIF/AVIF 动图导出**：A-B 帧级区间选择，支持无损切片（`-c copy`）、H.264/HEVC 重编码、两遍调色板高画质 GIF（`palettegen` + `paletteuse`）以及高压缩比动态 AVIF（`libsvtav1` / `libaom-av1`）。
- **画中画与后台播放**：Android 原生 PiP 切换及 `audio_service` 前台通知栏后台音频播放。

## 编译与运行指南

### 1. 初始化依赖
```bash
cd flutter_player
flutter pub get
```

### 2. Linux x64 桌面端运行
确保系统已安装 GTK3、GStreamer/libmpv 运行时依赖与 `ffmpeg`（用于剪辑与动图导出）：
```bash
# Ubuntu / Debian 示例
sudo apt install clang cmake ninja-build pkg-config libgtk-3-dev libmpv-dev mpv ffmpeg

flutter run -d linux
# 或构建 Release 包
flutter build linux --release
```

### 3. Android 端运行（arm64-v8a / x86_64）
最低支持 `minSdkVersion 21`（Android 5.0+）：
```bash
flutter run -d android
# 构建 APK
flutter build apk --release --split-per-abi
```
