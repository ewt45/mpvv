import 'dart:io';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:window_manager/window_manager.dart';
import '../controllers/player_controller.dart';
import '../models/media_models.dart';
import '../widgets/danmaku_overlay.dart';
import '../widgets/performance_stats_overlay.dart';
import '../widgets/player_controls_overlay.dart';

class HomeScreen extends StatefulWidget {
  final AuraPlayerController controller;

  const HomeScreen({super.key, required this.controller});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  bool _isFullscreen = false;
  bool _controlsVisible = false;
  PlayerDrawerKind? _activeDrawer;
  bool _isDraggingFiles = false;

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
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: Card.outlined(
          margin: const EdgeInsets.all(24),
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
                        onPressed: () {
                          c.openMedia(c.history.first);
                          setState(() {
                            _controlsVisible = false;
                            _activeDrawer = null;
                          });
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
          Center(
            child: RepaintBoundary(
              child: Video(
                controller: c.videoController,
                controls: NoVideoControls,
              ),
            ),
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
