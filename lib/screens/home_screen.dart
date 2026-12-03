import 'dart:async';
import 'dart:io';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:window_manager/window_manager.dart';
import '../controllers/player_controller.dart';
import '../models/media_models.dart';
import '../widgets/danmaku_overlay.dart';
import '../widgets/performance_stats_overlay.dart';
import '../widgets/player_controls_overlay.dart';
import '../widgets/queue_history_sheet.dart';
import '../widgets/video_crop_overlay.dart';

class HomeScreen extends StatefulWidget {
  final AuraPlayerController controller;
  final String? initialMediaPath;

  const HomeScreen({
    super.key,
    required this.controller,
    this.initialMediaPath,
  });

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  bool _isFullscreen = false;
  bool _controlsVisible = false;
  PlayerDrawerKind? _activeDrawer;
  bool _isDraggingFiles = false;
  bool _landingDrawerOpen = false;
  bool? _lastLandingWide;
  int _landingQueueTabIndex = 0;
  final GlobalKey _videoStageKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    widget.controller.missingMediaNoticeNotifier
        .addListener(_onMissingMediaNotice);
    final startupPath = widget.initialMediaPath;
    if (startupPath != null && startupPath.trim().isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          unawaited(widget.controller.openStartupMediaPath(startupPath));
        }
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final isWide = MediaQuery.sizeOf(context).width >= 720;
    if (_lastLandingWide != isWide) {
      _lastLandingWide = isWide;
      _landingDrawerOpen = isWide;
    }
  }

  @override
  void dispose() {
    widget.controller.missingMediaNoticeNotifier
        .removeListener(_onMissingMediaNotice);
    super.dispose();
  }

  void _onMissingMediaNotice() {
    final notice = widget.controller.missingMediaNoticeNotifier.value;
    if (!mounted || notice == null) return;

    final fileName = notice.fileName;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final messenger = ScaffoldMessenger.maybeOf(context);
      if (messenger == null) return;

      void copyFileName() {
        unawaited(Clipboard.setData(ClipboardData(text: fileName)));
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          ScaffoldMessenger.maybeOf(context)
            ?..hideCurrentSnackBar()
            ..showSnackBar(
              SnackBar(
                content: Text(
                  '已复制文件名：$fileName',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                behavior: SnackBarBehavior.floating,
                duration: const Duration(seconds: 2),
              ),
            );
        });
      }

      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 5),
            content: InkWell(
              onTap: copyFileName,
              child: Text(
                '媒体文件不存在：$fileName',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            action: SnackBarAction(
              label: '复制文件名',
              onPressed: copyFileName,
            ),
          ),
        );
    });
  }

  Future<void> _toggleFullscreen() async {
    setState(() => _isFullscreen = !_isFullscreen);
    if (Platform.isLinux) {
      try {
        final window = WindowManager.instance.getCurrent();
        if (window != null) {
          window.isFullScreen = _isFullscreen;
        }
      } catch (_) {}
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDesktop = MediaQuery.of(context).size.width >= 720;
    final c = widget.controller;

    return DropTarget(
      onDragEntered: (_) => setState(() => _isDraggingFiles = true),
      onDragExited: (_) => setState(() => _isDraggingFiles = false),
      onDragDone: (details) async {
        setState(() => _isDraggingFiles = false);
        final droppedPaths = details.files
            .map((f) => f.path.isNotEmpty ? f.path : f.name)
            .where((path) => path.isNotEmpty)
            .toList();
        if (droppedPaths.isEmpty) return;
        await c.handleDroppedPaths(droppedPaths);
        if (mounted && c.currentItem != null) {
          setState(() {
            _activeDrawer = null;
            _controlsVisible = false;
          });
        }
      },
      child: Stack(
        children: [
          ValueListenableBuilder<bool>(
            valueListenable: c.hasActiveMediaNotifier,
            builder: (context, hasActiveMedia, _) {
              if (c.isShuttingDown || c.isDisposed) {
                return const Scaffold(
                  backgroundColor: Colors.black,
                  body: SizedBox.shrink(),
                );
              }
              return hasActiveMedia
                  ? _buildImmersivePlayStack(c, isDesktop: isDesktop)
                  : Scaffold(
                      body: SafeArea(
                        child: ListenableBuilder(
                          listenable: c,
                          builder: (context, _) => _buildEmptyPlayLanding(c),
                        ),
                      ),
                    );
            },
          ),
          if (_isDraggingFiles)
            Positioned.fill(
              child: IgnorePointer(
                child: Container(
                  color: Theme.of(context)
                      .colorScheme
                      .scrim
                      .withValues(alpha: 0.65),
                  child: Center(
                    child: Card.filled(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 32,
                          vertical: 24,
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.file_download_outlined,
                              size: 48,
                              color: Theme.of(context).colorScheme.primary,
                            ),
                            const SizedBox(height: 12),
                            Text(
                              '松开以播放媒体、扫描目录或挂载字幕/弹幕',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildImmersivePlayStack(
    AuraPlayerController c, {
    required bool isDesktop,
  }) {
    final mediaPadding = MediaQuery.paddingOf(context);

    return Scaffold(
      backgroundColor: Colors.black,
      body: _buildPlayerStage(
        c,
        topContentInset:
            !isDesktop && !_isFullscreen ? mediaPadding.top : 0.0,
        bottomContentInset:
            !isDesktop && !_isFullscreen ? mediaPadding.bottom : 0.0,
      ),
    );
  }

  Widget _buildEmptyPlayLanding(AuraPlayerController c) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth >= 720;
        final drawerWidth = isWide
            ? 400.0
            : (constraints.maxWidth * 0.88).clamp(280.0, 380.0);

        if (isWide) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Center(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(24, 60, 24, 24),
                        child: _buildEmptyWelcomeCard(c),
                      ),
                    ),
                    Positioned(
                      top: 12,
                      right: 12,
                      child: _buildLandingQueueToggleButton(),
                    ),
                  ],
                ),
              ),
              if (_landingDrawerOpen)
                SizedBox(
                  width: drawerWidth,
                  child: _buildLandingQueueDrawerPanel(c, isDockedWide: true),
                ),
            ],
          );
        }

        return Stack(
          fit: StackFit.expand,
          children: [
            Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 60, 16, 24),
                child: _buildEmptyWelcomeCard(c),
              ),
            ),
            Positioned(
              top: 12,
              right: 12,
              child: _buildLandingQueueToggleButton(),
            ),
            if (_landingDrawerOpen) ...[
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => setState(() => _landingDrawerOpen = false),
                  child: Container(
                    color: Colors.black.withValues(alpha: 0.45),
                  ),
                ),
              ),
              Positioned(
                top: 0,
                right: 0,
                bottom: 0,
                width: drawerWidth,
                child: _buildLandingQueueDrawerPanel(c, isDockedWide: false),
              ),
            ],
          ],
        );
      },
    );
  }

  Widget _buildLandingQueueToggleButton() {
    final cs = Theme.of(context).colorScheme;
    return Tooltip(
      message: _landingDrawerOpen ? '收起播放队列与历史' : '打开播放队列与历史',
      child: FilledButton.tonalIcon(
        onPressed: () =>
            setState(() => _landingDrawerOpen = !_landingDrawerOpen),
        style: _landingDrawerOpen
            ? FilledButton.styleFrom(
                backgroundColor: cs.primaryContainer,
                foregroundColor: cs.onPrimaryContainer,
              )
            : null,
        icon: const Icon(Icons.queue_music_rounded, size: 18),
        label: const Text('播放队列与历史'),
      ),
    );
  }

  Widget _buildLandingQueueDrawerPanel(
    AuraPlayerController c, {
    required bool isDockedWide,
  }) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.surfaceContainerLow,
      elevation: isDockedWide ? 2 : 10,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.only(
          topLeft: Radius.circular(18),
          bottomLeft: Radius.circular(18),
        ),
        side: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.4)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
            child: Row(
              children: [
                Icon(Icons.queue_music_rounded, size: 20, color: cs.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '播放队列与历史',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                IconButton(
                  tooltip: '关闭',
                  onPressed: () => setState(() => _landingDrawerOpen = false),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: QueueHistorySheet(
              controller: c,
              tabIndex: _landingQueueTabIndex,
              onTabChanged: (idx) =>
                  setState(() => _landingQueueTabIndex = idx),
              onMediaOpened: () {
                if (mounted) {
                  setState(() {
                    _controlsVisible = false;
                    _activeDrawer = null;
                  });
                }
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyWelcomeCard(AuraPlayerController c) {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 480),
      child: Card.outlined(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.movie_filter_rounded,
                size: 56,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(height: 16),
              Text(
                'AuraMPV Material 3 播放引擎',
                style: Theme.of(context).textTheme.headlineSmall,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              Text(
                '支持拖拽本地音视频/文件夹/字幕/弹幕到窗口内直接播放，或点击下方按钮导入。',
                style: Theme.of(context).textTheme.bodyMedium,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 24),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                alignment: WrapAlignment.center,
                children: [
                  FilledButton.icon(
                    onPressed: () async {
                      await c.pickFiles();
                      if (mounted && c.currentItem != null) {
                        setState(() {
                          _controlsVisible = false;
                          _activeDrawer = null;
                        });
                      }
                    },
                    icon: const Icon(Icons.file_open),
                    label: const Text('打开媒体文件'),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: () async {
                      await c.pickFolder();
                      if (mounted && c.currentItem != null) {
                        setState(() {
                          _controlsVisible = false;
                          _activeDrawer = null;
                        });
                      }
                    },
                    icon: const Icon(Icons.folder_open),
                    label: const Text('扫描文件夹'),
                  ),
                  if (c.history.isNotEmpty)
                    OutlinedButton.icon(
                      onPressed: () async {
                        final opened = await c.openMedia(
                          c.history.first,
                          fromQueueDrawer: false,
                        );
                        if (mounted && opened) {
                          setState(() {
                            _controlsVisible = false;
                            _activeDrawer = null;
                          });
                        }
                      },
                      icon: const Icon(Icons.history),
                      label: const Text('继续上次播放'),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPlayerStage(
    AuraPlayerController c, {
    double leftContentInset = 0,
    double rightContentInset = 0,
    double topContentInset = 0,
    double bottomContentInset = 0,
  }) {
    return Container(
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ListenableBuilder(
            listenable: c,
            builder: (context, _) {
              final videoWidget = RepaintBoundary(
                key: _videoStageKey,
                child: Video(
                  controller: c.videoController,
                  controls: NoVideoControls,
                ),
              );
              final srcW = c.videoParams.w;
              final srcH = c.videoParams.h;
              final cropActive = c.isClipCropPreviewActive;
              if (!cropActive ||
                  srcW == null ||
                  srcW <= 0 ||
                  srcH == null ||
                  srcH <= 0) {
                return SizedBox.expand(child: videoWidget);
              }

              final maxLeft = srcW > 16 ? srcW - 16 : 0;
              final left = c.clipCrop.left.clamp(0, maxLeft).toInt();
              final maxRight = (srcW - left) > 16 ? (srcW - left - 16) : 0;
              final right = c.clipCrop.right.clamp(0, maxRight).toInt();

              final maxTop = srcH > 16 ? srcH - 16 : 0;
              final top = c.clipCrop.top.clamp(0, maxTop).toInt();
              final maxBottom = (srcH - top) > 16 ? (srcH - top - 16) : 0;
              final bottom = c.clipCrop.bottom.clamp(0, maxBottom).toInt();

              final cropW = (srcW - left - right).toDouble();
              final cropH = (srcH - top - bottom).toDouble();

              return SizedBox.expand(
                child: FittedBox(
                  fit: BoxFit.contain,
                  alignment: Alignment.center,
                  child: SizedBox(
                    width: cropW,
                    height: cropH,
                    child: ClipRect(
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Positioned(
                            left: -left.toDouble(),
                            top: -top.toDouble(),
                            width: srcW.toDouble(),
                            height: srcH.toDouble(),
                            child: videoWidget,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
          ListenableBuilder(
            listenable: c,
            builder: (context, _) {
              final srcW = c.videoParams.w;
              final srcH = c.videoParams.h;
              final showMask = !c.isManualCropSelecting &&
                  !c.abLoopEnabled &&
                  c.clipFormat != ClipExportFormat.losslessCopy &&
                  _activeDrawer == PlayerDrawerKind.clip &&
                  c.clipCrop.hasCrop &&
                  srcW != null &&
                  srcW > 0 &&
                  srcH != null &&
                  srcH > 0;
              if (!showMask) return const SizedBox.shrink();
              return Positioned.fill(
                child: VideoCropOverlay(
                  sourceWidth: srcW,
                  sourceHeight: srcH,
                  crop: c.clipCrop,
                  interactive: false,
                  onCropChanged: c.setClipCrop,
                  onFinishSelection: () {},
                ),
              );
            },
          ),
          ListenableBuilder(
            listenable: c,
            builder: (context, _) => DanmakuOverlay(
              comments: c.danmakuList,
              positionListenable: c.positionNotifier,
              config: c.danmakuConfig,
            ),
          ),
          Positioned.fill(
            child: PlayerControlsOverlay(
              controller: c,
              visible: _controlsVisible,
              isFullscreen: _isFullscreen,
              leftContentInset: leftContentInset,
              rightContentInset: rightContentInset,
              topContentInset: topContentInset,
              bottomContentInset: bottomContentInset,
              onVisibilityChanged: (visible) {
                if (_controlsVisible != visible) {
                  setState(() => _controlsVisible = visible);
                }
              },
              onToggleFullscreen: _toggleFullscreen,
              onStopMedia: () async {
                setState(() {
                  _activeDrawer = null;
                  _controlsVisible = false;
                });
                await c.stopAndCloseMedia();
              },
              onMediaOpened: () {
                if (mounted) {
                  setState(() {
                    _activeDrawer = null;
                    _controlsVisible = false;
                  });
                }
              },
              activeDrawer: _activeDrawer,
              onToggleDrawer: (kind) => setState(() {
                _activeDrawer = _activeDrawer == kind ? null : kind;
              }),
              onCloseDrawer: () => setState(() => _activeDrawer = null),
            ),
          ),
          ListenableBuilder(
            listenable: c,
            builder: (context, _) {
              final srcW = c.videoParams.w;
              final srcH = c.videoParams.h;
              final active = c.isManualCropSelecting &&
                  c.clipFormat != ClipExportFormat.losslessCopy &&
                  srcW != null &&
                  srcW > 0 &&
                  srcH != null &&
                  srcH > 0;
              if (!active) return const SizedBox.shrink();
              return Positioned.fill(
                child: VideoCropOverlay(
                  sourceWidth: srcW,
                  sourceHeight: srcH,
                  crop: c.clipCrop,
                  interactive: true,
                  onCropChanged: c.setClipCrop,
                  onFinishSelection: () {
                    c.setManualCropSelecting(false);
                    if (mounted) {
                      setState(() => _controlsVisible = true);
                    }
                  },
                ),
              );
            },
          ),
          PerformanceStatsOverlay(
            visibleListenable: c.statsOverlayVisible,
            statsListenable: c.performanceStats,
            onClose: () => c.setStatsOverlayVisible(false),
            leftInset: leftContentInset,
            topInset: topContentInset,
          ),
        ],
      ),
    );
  }
}
