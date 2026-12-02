# AuraMPV (Flutter + libmpv)

基于 **Material 3** 与 **media_kit (`libmpv`)** 构建的跨平台本地媒体播放器，原生支持 **Linux x64** 与 **Android**，集成弹弹play 弹幕匹配、FFmpeg C-API 片段剪辑/AV1/GIF/AVIF 导出及实时性能监控浮层。

<a href="https://sm.ms/Q8MSL" target="_blank"><img src="https://files.seeusercontent.com/2026/11/28/xx6T/mpvv.png" alt="mpvv.png" title="mpvv.png"></a>

---

## 核心特性

- **libmpv 底层引擎与硬件解码**：通过 `media_kit` 驱动硬解（`hwdec`: `auto-safe` / `vaapi` / `nvdec` / `mediacodec` / `no`），支持 `NativePlayer` 实时属性调节、`mpv.conf` 参数透传与画面比例/滤镜调校。
- **实时性能调试浮层（`I` 键）**：按需开启类似原生 `mpv` 的统计 OSD，实时展示 `hwdec-current`、视频输出渲染方式（零拷贝硬件直出 vs 回读/软渲染）、解码与片源帧率、VO/解码丢帧数以及 Flutter UI/Raster 单帧耗时。
- **Material 3 沉浸式界面与交互**：采用 `material_ui` 与 `dynamic_color` 动态取色体系；支持文件/文件夹/字幕/弹幕拖拽播放、防遮挡紧邻气泡弹窗（打开媒体、带右键重置的垂直音量条与滚轮刻度倍速条）。
- **媒体库、队列与断点续播**：单文件与文件夹递归扫描、外挂字幕与音轨、章节跳转、播放队列与 SQLite 历史断点记忆（支持一键清空队列与历史）。
- **弹弹play 弹幕引擎**：支持前 16MB MD5 匹配、关键词搜剧与评论拉取，兼容本地 `.xml` / `.json` 弹幕导入；基于 `RepaintBoundary` 与 `TextPainter` 布局缓存的高性能渲染层。
- **自建 FFmpeg C-API FFI 片段剪辑与转码**：A-B 区间剪辑，基于自定义跨平台 FFI 插件 `aurampv_ffmpeg`（Linux 与 Android 统一加载静态链接 FFmpeg 的 `libaurampv_ffmpeg.so`，不启动外部 `ffmpeg` 进程），支持无损 MKV 流复制、**转码压缩 MKV (`libsvtav1` 视频重编码 + 其余轨道直拷)**、两遍调色板 **GIF**（`palettegen` + `paletteuse`）与动态 **AVIF**（`libsvtav1`）。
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
- Linux x64 需安装 GTK3、libmpv 以及编译工具（`clang`/`gcc`、`cmake`、`ninja-build`、`meson`、`pkg-config`）。
- Android 需配置 **Android NDK r25+**（环境变量 `ANDROID_NDK_HOME`）以及 `cmake`、`ninja`、`meson`、`pkg-config`。

### 1. 构建静态 FFmpeg 9.1 原生库（首次编译必做）

`packages/aurampv_ffmpeg` 基于现代 Dart **`package_ffi`**（`hook/build.dart` + `native_toolchain_c` / Native Assets）自动编译并在链接期将静态构建的 **FFmpeg 9.1**（`libavformat`、`libavcodec`、`libavfilter`、`libswscale`、`libswresample`、`libavutil`）与 **SVT-AV1 4.3.0**、**dav1d 1.5.5**、**zlib 1.4** 打包进 `libaurampv_ffmpeg.so`，不生成多余 CLI 程序或文档，且隐藏所有内部符号以免与宿主动态库冲突：

```bash
cd flutter_player

# 统一入口脚本（工作目录与产物均位于 scripts/build/ 下，必须指定一个或多个平台：linux / android / all）
# （未传 --continue 时默认自动清理旧的编译中间目录与 .a 产物，并保留 downloads/ 压缩包与 .sha256）
./scripts/build_ffmpeg.sh linux

# 构建 Android (arm64-v8a / x86_64) 静态 FFmpeg 预编译库
export ANDROID_NDK_HOME=/path/to/android-ndk
./scripts/build_ffmpeg.sh android
# 或同时指定多个目标 / all，并静默第三方编译刷屏日志：
./scripts/build_ffmpeg.sh linux android --quiet
./scripts/build_ffmpeg.sh all --quiet

# 常用参数：
#   --clean      编译前清理编译内容（含 .a 静态库），保留 downloads/ 缓存与 .sha256
#   --continue   保留上次中间产物与 .a 文件，从中断处继续编译
#   --quiet, -q  仅静默第三方编译细节（写入 logs/），脚本自身提示与复制提醒正常输出
#   --help, -h   查看完整参数说明
```

编译完成后，终端会输出总计耗时，请按提示手动将 `scripts/build/output/<abi>/` 下的 `include/` 与 `lib/` 复制到 `packages/aurampv_ffmpeg/prebuilt/<abi>/`，目标目录结构如下：

```text
packages/aurampv_ffmpeg/prebuilt/
├── linux-x86_64/
│   ├── include/
│   └── lib/
│       └── libavcodec.a, libavfilter.a, libavformat.a, libavutil.a,
│           libswresample.a, libswscale.a, libSvtAv1Enc.a, libdav1d.a, libz.a
├── android-arm64-v8a/
│   ├── include/
│   └── lib/ (*.a)
└── android-x86_64/
    ├── include/
    └── lib/ (*.a)
```

### 2. 初始化 Flutter 依赖

```bash
cd flutter_player
flutter pub get
```

> **Linux EGL 补丁说明**：由于上游 `media_kit_video ^2.0.1` 在 Flutter 3.38+ Linux 平台线程下无法获取当前 EGL 上下文而回退至软件渲染（参见 `media-kit/media-kit#1404`、`#1466`），当前 `pubspec.yaml` 通过 `dependency_overrides` 临时引用了社区修复分支 `freeKC/media-kit` (`fix-linux-egl`)，待上游合并发版后可移除。

### 3. Linux x64 桌面端运行

```bash
# Ubuntu / Debian 运行与构建依赖示例
sudo apt install clang cmake ninja-build meson pkg-config libgtk-3-dev libmpv-dev mpv

flutter run -d linux --release
# 或构建 Release 产物
flutter build linux --release
```

### 4. Android 端运行（arm64-v8a / x86_64）

最低支持 `minSdkVersion 21`（Android 5.0+）：

```bash
flutter run -d android --release
# 分 ABI 构建 APK
flutter build apk --release --split-per-abi
```

---

## 开源协议与第三方依赖库声明

### 项目开源协议

本项目整合并分发了 `libmpv`、静态封装的 **FFmpeg 9.1**（LGPL-2.1+ / LGPL-3.0，`--enable-version3`）、**SVT-AV1 4.3.0**（BSD-3-Clause Clear）、**dav1d 1.5.5**（BSD-2-Clause）与 **zlib 1.4**，完整项目遵循 **GNU General Public License v3.0 (GPL-3.0)** 开源协议。完整协议正文见 [`LICENSE`](./LICENSE)，详细第三方声明可展开下方折叠列表或在应用内「设置 -> 常规 -> 开源协议与第三方声明」查看。

<details>
<summary><strong>展开查看：第三方开源软件声明（FFmpeg 9.1 静态核心、构建参数与对应源码声明）</strong></summary>

#### 1. 片段剪辑与转码核心 (`aurampv_ffmpeg` FFI 动态库)

AuraMPV 通过基于 Dart **`package_ffi`**（`hook/build.dart` + `native_toolchain_c` Native Assets）的跨平台包 `packages/aurampv_ffmpeg`，将下列原生库静态编译并封装于私有动态库 `libaurampv_ffmpeg.so`（Linux x64 与 Android 共用同一套 FFmpeg C API 导出实现，使用 `-fvisibility=hidden`、`--exclude-libs,ALL` 与符号版本脚本隔离内部符号，避免与宿主系统库及 `libmpv` 发生符号或动态库版本冲突）：

| 组件 | 上游源码仓库 | 开源协议 | 用途说明 |
| :--- | :--- | :--- | :--- |
| **FFmpeg 9.1** (`libavformat`, `libavcodec`, `libavfilter`, `libswscale`, `libswresample`, `libavutil`) | https://ffmpeg.org/ / https://git.ffmpeg.org/ffmpeg.git | LGPL-2.1+ / LGPL-3.0（启用 `--enable-version3`，**未启用** `--enable-gpl` 与 `--enable-nonfree`） | 通用视频解复用与解码、无损 MKV 流复制、滤镜裁剪与 Lanczos 缩放、调色板 GIF 生成、多轨道直拷与 MKV/AVIF 封装 |
| **SVT-AV1 4.3.0** (`libsvtav1`) | https://gitlab.com/AOMediaCodec/SVT-AV1 | BSD-3-Clause Clear | 高性能 AV1 视频编码（用于 MKV 转码压缩与动态 AVIF 导出） |
| **dav1d 1.5.5** (`libdav1d`) | https://code.videolan.org/videolan/dav1d | BSD-2-Clause | 高性能 AV1 视频解码输入支持 |
| **zlib 1.4** (`libz`) | https://github.com/madler/zlib | Zlib License | 容器标签与压缩数据流解压缩支持 |

> **说明**：本项目已彻底移除 `ffmpeg_kit_flutter_new` 与 `libx264` 编码器，不再调用外部 `ffmpeg` 命令行子进程，也不包含任何 `--enable-nonfree` 闭源/非自由依赖。

#### 2. 静态依赖构建参数与可复现脚本

- 统一构建脚本（支持 `linux` / `android` / `all`、`--clean`、`--continue`、`--quiet`、`--help` 与 SHA-256 下载校验缓存）：[`scripts/build_ffmpeg.sh`](./scripts/build_ffmpeg.sh)
- 关键 FFmpeg `./configure` 裁剪参数：
  - `--disable-programs`（不生成 `ffmpeg` / `ffprobe` / `ffplay` 可执行文件）
  - `--disable-doc --disable-htmlpages --disable-manpages --disable-podpages --disable-txtpages`（不生成任何文档）
  - `--disable-shared --enable-static --enable-pic`（纯静态归档编译，位置无关代码）
  - `--enable-version3 --enable-libdav1d --enable-libsvtav1 --enable-zlib`（LGPL-3.0 兼容许可配置，不含 GPL 独占编码器与 nonfree 模块）

#### 3. 对应源码获取 (Corresponding Source Notice under GPL-3.0)

依据 GNU GPL v3.0 与 LGPL v3.0 条款，本软件所使用的完整 C-FFI 封装源码、构建脚本（`scripts/build_ffmpeg.sh`）以及所引用的上游 FFmpeg 9.1、SVT-AV1 4.3.0、dav1d 1.5.5、zlib 1.4 与 libmpv 版本均可通过上述官方代码仓库及本仓库一并获取并自行重新编译替换。

</details>

<details>
<summary><strong>展开查看：Flutter / Dart 依赖库与原生集成组件清单</strong></summary>

| 依赖库 | 版本约束 | 用途说明 | 开源协议 |
| :--- | :--- | :--- | :--- |
| [material_ui](https://pub.dev/packages/material_ui) | `^1.11.1` | Material 3 组件库 | BSD-3-Clause |
| [dynamic_color](https://pub.dev/packages/dynamic_color) | `^2.1.0` | 系统壁纸动态取色 | Apache-2.0 |
| [media_kit](https://pub.dev/packages/media_kit) | `^1.2.6` | libmpv 跨平台播放核心接口 | MIT |
| [media_kit_video](https://pub.dev/packages/media_kit_video) | `^2.0.1`（含 `fix-linux-egl` 覆写） | 视频纹理渲染输出桥接 | MIT |
| [media_kit_libs_video](https://pub.dev/packages/media_kit_libs_video) | `^1.0.7` | 桌面端 `libmpv` / `FFmpeg` 原生二进制包 | MIT（封装）/ LGPL-2.1+ & LGPL-3.0（二进制） |
| [media_kit_libs_android_video](https://pub.dev/packages/media_kit_libs_android_video) | `^1.3.8` | Android 端 `libmpv` / `FFmpeg` 原生二进制包 | MIT（封装）/ LGPL-2.1+ & LGPL-3.0（二进制） |
| `aurampv_ffmpeg`（本地 `package_ffi` 包） | `packages/aurampv_ffmpeg` | Linux x64 与 Android 统一 C-API FFmpeg 剪辑核心（基于 `hooks`/`code_assets`/`native_toolchain_c` 静态链接 FFmpeg + SVT-AV1 + dav1d + zlib） | GPL-3.0（封装代码）/ LGPL-3.0 & BSD（静态库） |
| [ffi](https://pub.dev/packages/ffi) | `^2.1.3` | Dart 原生 C 结构体与指针互操作 | BSD-3-Clause |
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

</details>

### 底层原生多媒体引擎与编解码器致谢

- **[mpv / libmpv](https://mpv.io/)**：提供核心音视频解码、硬解调度（VA-API / NVDEC / MediaCodec）、滤镜、音轨/字幕切换与 `mpv.conf` 属性控制（LGPL-2.1+ / GPL-2.0+）。
- **[FFmpeg](https://ffmpeg.org/)**：提供底层音视频解复用、通用解码、调色板 GIF 生成及转码滤镜管线（LGPL-2.1+ / LGPL-3.0，以 `--enable-version3` 静态编译）。
- **[SVT-AV1](https://gitlab.com/AOMediaCodec/SVT-AV1)** & **[dav1d](https://code.videolan.org/videolan/dav1d)**：分别提供 AV1 编码（MKV 转码压缩与动态 AVIF，BSD-3-Clause Clear）与高速 AV1 解码（BSD-2-Clause）。
- **[弹弹play 开放平台](https://api.dandanplay.net/)**：提供动画特征值匹配与弹幕数据接口（联网功能需遵循其服务端 API 使用条款）。
