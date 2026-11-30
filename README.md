# AuraMPV (Flutter + libmpv)

基于 **Material 3** 与 **media_kit (`libmpv`)** 构建的跨平台本地媒体播放器，原生支持 **Linux x64** 与 **Android**，集成弹弹play 弹幕匹配、FFmpeg 片段剪辑/动图导出及实时性能监控浮层。

<a href="https://sm.ms/Q8MSL" target="_blank"><img src="https://files.seeusercontent.com/2026/11/28/xx6T/mpvv.png" alt="mpvv.png" title="mpvv.png"></a>

---

## 核心特性

- **libmpv 底层引擎与硬件解码**：通过 `media_kit` 驱动硬解（`hwdec`: `auto-safe` / `vaapi` / `nvdec` / `mediacodec` / `no`），支持 `NativePlayer` 实时属性调节、`mpv.conf` 参数透传与画面比例/滤镜调校。
- **实时性能调试浮层（`I` 键）**：按需开启类似原生 `mpv` 的统计 OSD，实时展示 `hwdec-current`、视频输出渲染方式（零拷贝硬件直出 vs 回读/软渲染）、解码与片源帧率、VO/解码丢帧数以及 Flutter UI/Raster 单帧耗时。
- **Material 3 沉浸式界面与交互**：采用 `material_ui` 与 `dynamic_color` 动态取色体系；支持文件/文件夹/字幕/弹幕拖拽播放、防遮挡紧邻气泡弹窗（打开媒体、带右键重置的垂直音量条与滚轮刻度倍速条）。
- **媒体库、队列与断点续播**：单文件与文件夹递归扫描、外挂字幕与音轨、章节跳转、播放队列与 SQLite 历史断点记忆（支持一键清空队列与历史）。
- **弹弹play 弹幕引擎**：支持前 16MB MD5 匹配、关键词搜剧与评论拉取，兼容本地 `.xml` / `.json` 弹幕导入；基于 `RepaintBoundary` 与 `TextPainter` 布局缓存的高性能渲染层。
- **片段切割与 GIF / AVIF 导出**：A-B 区间剪辑，支持无损快剪（`-c copy`）、H.264（`libx264`）重编码、两遍调色板 GIF（`palettegen` + `paletteuse`）以及动态 AVIF（`libsvtav1`）。
- **画中画与后台播放**：支持 Android 原生画中画（PiP）与 `audio_service` 前台通知栏后台音频播放。

---

## 常用快捷键（桌面端）

| 快捷键 / 手势 | 功能 |
| :--- | :--- |
| `Space` / 舞台右键单击 | 播放 / 暂停 |
| 舞台左键单击 | 显示 / 隐藏控制栏 |
| `←` / `→` | 快退 / 快进 5 秒 |
| `,` / `.` | 上一帧 / 下一帧步进 |
| `[` / `]` | 播放倍速 `-0.1x` / `+0.1x` |
| `D` | 开启 / 关闭弹幕 |
| `I` | 开启 / 关闭 mpv 实时性能统计浮层 |
| `A` / `B` | 标记片段剪辑起点 A / 终点 B |
| `F` | 切换全屏 |
| 舞台滚轮 | 调节音量（0% – 150%） |
| 音量 / 倍速弹窗内右键 | 快速重置为 `100%` / `1.0x` |

---

## 编译与运行指南

### 环境要求

- **Dart SDK**: `>=3.11.0 <4.0.0`（对应 **Flutter 3.41+**）
- Linux x64 需提前安装 GTK3 与 libmpv 运行时依赖（片段剪辑与转码统一内置于 `ffmpeg_kit_flutter_new`）。

### 1. 初始化依赖

```bash
cd flutter_player
flutter pub get
```

> **Linux EGL 补丁说明**：由于上游 `media_kit_video ^2.0.1` 在 Flutter 3.38+ Linux 平台线程下无法获取当前 EGL 上下文而回退至软件渲染（参见 `media-kit/media-kit#1404`、`#1466`），当前 `pubspec.yaml` 通过 `dependency_overrides` 临时引用了社区修复分支 `freeKC/media-kit` (`fix-linux-egl`)，待上游合并发版后可移除。

### 2. Linux x64 桌面端运行

```bash
# Ubuntu / Debian 运行与构建依赖示例
sudo apt install clang cmake ninja-build pkg-config libgtk-3-dev libmpv-dev mpv

# 首次拉取源码若缺少平台模板可先补全
flutter create --platforms=linux .

flutter run -d linux --release
# 或构建 Release 产物
flutter build linux --release
```

### 3. Android 端运行（arm64-v8a / x86_64）

最低支持 `minSdkVersion 21`（Android 5.0+）：

```bash
flutter run -d android --release
# 分 ABI 构建 APK
flutter build apk --release --split-per-abi
```

---

## 开源协议与第三方依赖库声明

### 项目开源协议

本项目整合并分发了包含 GPL-3.0 编码器（如 `ffmpeg_kit_flutter_new` 内置的 `libx264`、`libx265` 等）与 LGPL 动态库（`libmpv`、`FFmpeg`）的原生多媒体组件，整体作品遵循 **GNU General Public License v3.0 (GPL-3.0)** 开源协议。

### Flutter / Dart 依赖库声明

| 依赖库 | 版本约束 | 用途说明 | 开源协议 |
| :--- | :--- | :--- | :--- |
| [material_ui](https://pub.dev/packages/material_ui) | `^1.11.1` | Material 3 组件库 | BSD-3-Clause |
| [dynamic_color](https://pub.dev/packages/dynamic_color) | `^2.1.0` | 系统壁纸动态取色 | Apache-2.0 |
| [media_kit](https://pub.dev/packages/media_kit) | `^1.2.6` | libmpv 跨平台播放核心接口 | MIT |
| [media_kit_video](https://pub.dev/packages/media_kit_video) | `^2.0.1`（含 `fix-linux-egl` 覆写） | 视频纹理渲染输出桥接 | MIT |
| [media_kit_libs_video](https://pub.dev/packages/media_kit_libs_video) | `^1.0.7` | 桌面端 `libmpv` / `FFmpeg` 原生二进制包 | MIT（封装）/ LGPL-2.1+ & LGPL-3.0（二进制） |
| [media_kit_libs_android_video](https://pub.dev/packages/media_kit_libs_android_video) | `^1.3.8` | Android 端 `libmpv` / `FFmpeg` 原生二进制包 | MIT（封装）/ LGPL-2.1+ & LGPL-3.0（二进制） |
| [ffmpeg_kit_flutter_new](https://pub.dev/packages/ffmpeg_kit_flutter_new) | `^5.0.0` | Linux x64 与 Android 端片段裁剪、转码与 GIF/AVIF 导出（Full GPL 变体） | LGPL-3.0 & GPL-3.0 |
| [file_picker](https://pub.dev/packages/file_picker) | `^13.4.1` | 文件与目录选择器 | MIT |
| [desktop_drop](https://pub.dev/packages/desktop_drop) | `^0.7.1` | 桌面端文件/文件夹拖拽接收 | Apache-2.0 |
| [path](https://pub.dev/packages/path) | `^1.9.1` | 跨平台路径拼接与解析 | BSD-3-Clause |
| [path_provider](https://pub.dev/packages/path_provider) | `^2.1.5` | 应用沙盒与数据目录定位 | BSD-3-Clause |
| [sqflite](https://pub.dev/packages/sqflite) | `^2.4.2` | 移动端 SQLite 持久化存储 | BSD-2-Clause |
| [sqflite_common_ffi](https://pub.dev/packages/sqflite_common_ffi) | `^2.4.0` | 桌面端 FFI SQLite 支持 | BSD-2-Clause |
| [crypto](https://pub.dev/packages/crypto) | `^3.0.7` | 弹弹play 特征值 MD5 计算 | BSD-3-Clause |
| [http](https://pub.dev/packages/http) | `^1.6.0` | 弹弹play 接口网络请求 | BSD-3-Clause |
| [xml](https://pub.dev/packages/xml) | `^7.1.0` | 本地 XML 弹幕解析 | MIT |
| [audio_service](https://pub.dev/packages/audio_service) | `^0.18.19` | Android 后台音频播放与媒体通知控制 | MIT |
| [floating](https://pub.dev/packages/floating) | `^6.0.0` | Android 原生画中画（PiP）支持 | MIT |
| [window_manager](https://pub.dev/packages/window_manager) | `^0.7.1` | Linux 桌面窗口尺寸、全屏与关闭钩子管理 | MIT |
| [intl](https://pub.dev/packages/intl) | `^0.20.2` | 日期时间与格式化支持 | BSD-3-Clause |
| [flutter_lints](https://pub.dev/packages/flutter_lints) | `^6.0.0` | Dart 静态代码规范检查（开发依赖） | BSD-3-Clause |

### 底层原生多媒体引擎与编解码器致谢

- **[mpv / libmpv](https://mpv.io/)**：提供核心音视频解码、硬解调度（VA-API / NVDEC / MediaCodec）、滤镜、音轨/字幕切换与 `mpv.conf` 属性控制（LGPL-2.1+ / GPL-2.0+）。
- **[FFmpeg](https://ffmpeg.org/)**：提供底层音视频解复用、解码、调色板 GIF 生成及转码管线（LGPL-2.1+ / LGPL-3.0 / GPL-3.0）。
- **[x264](https://www.videolan.org/developers/x264.html) / [SVT-AV1](https://gitlab.com/AOMediaCodec/SVT-AV1)**：分别用于 MP4 重编码（GPL-2.0+）与动态 AVIF 编码（BSD-3-Clause Clear）。
- **[弹弹play 开放平台](https://api.dandanplay.net/)**：提供动画特征值匹配与弹幕数据接口（联网功能需遵循其服务端 API 使用条款）。
