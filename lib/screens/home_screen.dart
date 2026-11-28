import 'dart:io';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:window_manager/window_manager.dart';
import '../controllers/player_controller.dart';
import '../models/media_models.dart';
import '../widgets/clip_export_sheet.dart';
import '../widgets/danmaku_overlay.dart';
import '../widgets/mpv_settings_sheet.dart';
import '../widgets/performance_stats_overlay.dart';
import '../widgets/player_controls_overlay.dart';
import '../widgets/tracks_chapters_sheet.dart';

enum _RightDrawerKind { tracks, clip, queue, mpv }

class HomeScreen extends StatefulWidget {
  final AuraPlayerController controller;

  const HomeScreen({super.key, required this.controller});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  bool _isFullscreen = false;
  bool _controlsVisible = false;
  _RightDrawerKind? _activeDrawer;
  int _queueTabIndex = 0; // 0: 播放队列, 1: 历史断点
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
    final cs = Theme.of(context).colorScheme;
    final mediaPadding = MediaQuery.paddingOf(context);
    final drawerOpen = _activeDrawer != null;
    final screenW = MediaQuery.of(context).size.width;
    final drawerWidth = isDesktop ? 420.0 : (screenW * 0.92).clamp(280.0, 400.0);

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(
            child: _buildPlayerStage(
              c,
              topContentInset:
                  !isDesktop && !_isFullscreen ? mediaPadding.top : 0.0,
              bottomContentInset:
                  !isDesktop && !_isFullscreen ? mediaPadding.bottom : 0.0,
            ),
          ),

          // Unified right-side overlay drawer for tracks, clip, queue/history, and mpv settings
          Positioned.fill(
            child: IgnorePointer(
              ignoring: !drawerOpen,
              child: AnimatedOpacity(
                opacity: drawerOpen ? 1.0 : 0.0,
                duration: const Duration(milliseconds: 200),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => setState(() => _activeDrawer = null),
                      child: Container(
                        color: Colors.black.withValues(alpha: 0.45),
                      ),
                    ),
                    Align(
                      alignment: Alignment.centerRight,
                      child: AnimatedSlide(
                        offset: drawerOpen
                            ? Offset.zero
                            : const Offset(1.0, 0.0),
                        duration: const Duration(milliseconds: 200),
                        curve: Curves.easeOutCubic,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () {},
                          child: SizedBox(
                            width: drawerWidth,
                            height: double.infinity,
                            child: _buildRightOverlayDrawer(c, cs),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRightOverlayDrawer(AuraPlayerController c, ColorScheme cs) {
    final kind = _activeDrawer;
    if (kind == null) return const SizedBox.shrink();

    final (title, icon) = switch (kind) {
      _RightDrawerKind.tracks => ('轨道 / 章节 / 弹幕', Icons.layers_rounded),
      _RightDrawerKind.clip => ('片段剪辑与导出', Icons.content_cut),
      _RightDrawerKind.queue => ('播放队列与历史', Icons.queue_music_rounded),
      _RightDrawerKind.mpv => ('mpv 引擎与滤镜', Icons.tune_rounded),
    };

    return Material(
      color: cs.surfaceContainerLow.withValues(alpha: 0.97),
      elevation: 12,
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
              child: Row(
                children: [
                  Icon(icon, size: 20, color: cs.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      title,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  if (kind == _RightDrawerKind.queue && _queueTabIndex == 0) ...[
                    _buildQueueSplitButton(c, cs),
                    const SizedBox(width: 4),
                  ],
                  IconButton(
                    tooltip: '关闭',
                    onPressed: () => setState(() => _activeDrawer = null),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: switch (kind) {
                _RightDrawerKind.tracks => TracksChaptersSheet(controller: c),
                _RightDrawerKind.clip => ClipExportSheet(controller: c),
                _RightDrawerKind.queue => ListenableBuilder(
                    listenable: c,
                    builder: (context, _) => _buildQueueHistoryDrawerBody(c, cs),
                  ),
                _RightDrawerKind.mpv => MpvSettingsSheet(
                    controller: c,
                    onApplied: () => setState(() => _activeDrawer = null),
                  ),
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildQueueSplitButton(AuraPlayerController c, ColorScheme cs) {
    return Material(
      color: cs.primaryContainer,
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        height: 36,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            InkWell(
              onTap: () async {
                final opened = await c.pickFiles();
                if (opened && mounted) {
                  setState(() {
                    _activeDrawer = null;
                    _controlsVisible = false;
                  });
                }
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.add, size: 17, color: cs.onPrimaryContainer),
                    const SizedBox(width: 4),
                    Text(
                      '添加文件',
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                            color: cs.onPrimaryContainer,
                            fontWeight: FontWeight.w600,
                          ),
                    ),
                  ],
                ),
              ),
            ),
            Container(
              width: 1,
              height: 20,
              color: cs.onPrimaryContainer.withValues(alpha: 0.22),
            ),
            PopupMenuButton<String>(
              tooltip: '更多添加方式',
              offset: const Offset(0, 38),
              onSelected: (value) async {
                if (value == 'folder') {
                  final opened = await c.pickFolder();
                  if (opened && mounted) {
                    setState(() {
                      _activeDrawer = null;
                      _controlsVisible = false;
                    });
                  }
                }
              },
              itemBuilder: (context) => const [
                PopupMenuItem<String>(
                  value: 'folder',
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.create_new_folder_outlined, size: 18),
                      SizedBox(width: 10),
                      Text('扫描文件夹'),
                    ],
                  ),
                ),
              ],
              child: SizedBox(
                width: 32,
                height: 36,
                child: Center(
                  child: Icon(
                    Icons.arrow_drop_down_rounded,
                    size: 20,
                    color: cs.onPrimaryContainer,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildQueueHistoryDrawerBody(AuraPlayerController c, ColorScheme cs) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: SegmentedButton<int>(
            segments: [
              ButtonSegment(
                value: 0,
                label: Text('播放队列 (${c.playlist.length})'),
                icon: const Icon(Icons.queue_music_rounded),
              ),
              ButtonSegment(
                value: 1,
                label: Text('历史断点 (${c.history.length})'),
                icon: const Icon(Icons.history),
              ),
            ],
            selected: {_queueTabIndex},
            onSelectionChanged: (s) => setState(() => _queueTabIndex = s.first),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 12, 6),
          child: Row(
            children: [
              Text(
                _queueTabIndex == 0
                    ? '共 ${c.playlist.length} 项'
                    : '共 ${c.history.length} 条记录',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
              ),
              const Spacer(),
              TextButton.icon(
                onPressed: (_queueTabIndex == 0
                        ? c.playlist.isEmpty
                        : c.history.isEmpty)
                    ? null
                    : () {
                        if (_queueTabIndex == 0) {
                          c.clearPlaylist();
                        } else {
                          c.clearHistory();
                        }
                      },
                icon: const Icon(Icons.delete_sweep_outlined, size: 16),
                label: Text(_queueTabIndex == 0 ? '清空队列' : '清空历史'),
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                ),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: _queueTabIndex == 0
              ? (c.playlist.isEmpty
                  ? const Center(child: Text('播放队列为空'))
                  : ListView.builder(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      itemCount: c.playlist.length,
                      itemBuilder: (_, idx) {
                        final item = c.playlist[idx];
                        final active = item.path == c.currentItem?.path;
                        return ListTile(
                          selected: active,
                          selectedTileColor: cs.primaryContainer.withValues(
                            alpha: 0.35,
                          ),
                          leading: Icon(
                            item.kind == MediaKind.audio
                                ? Icons.music_note
                                : Icons.movie_outlined,
                            color: active ? cs.primary : null,
                          ),
                          title: Text(
                            item.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            item.folderPath,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          trailing: IconButton(
                            tooltip: '从队列移除',
                            icon: const Icon(Icons.delete_outline, size: 18),
                            onPressed: () => c.removeFromPlaylist(item),
                          ),
                          onTap: () => c.openMedia(item),
                        );
                      },
                    ))
              : (c.history.isEmpty
                  ? const Center(child: Text('暂无播放历史与断点记录'))
                  : ListView.builder(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      itemCount: c.history.length,
                      itemBuilder: (_, i) {
                        final item = c.history[i];
                        final posMin = (item.lastPositionMs ~/ 60000)
                            .toString()
                            .padLeft(2, '0');
                        final posSec = ((item.lastPositionMs ~/ 1000) % 60)
                            .toString()
                            .padLeft(2, '0');
                        final active = item.path == c.currentItem?.path;
                        return ListTile(
                          selected: active,
                          selectedTileColor: cs.primaryContainer.withValues(
                            alpha: 0.35,
                          ),
                          leading: Icon(
                            Icons.history,
                            color: active ? cs.primary : null,
                          ),
                          title: Text(
                            item.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text('断点续播位置: $posMin:$posSec'),
                          trailing: const Icon(Icons.play_arrow_rounded),
                          onTap: () {
                            c.openMedia(item, resume: true);
                            setState(() {
                              _activeDrawer = null;
                              _controlsVisible = false;
                            });
                          },
                        );
                      },
                    )),
        ),
      ],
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
              onOpenTracks: () =>
                  setState(() => _activeDrawer = _RightDrawerKind.tracks),
              onOpenClip: () =>
                  setState(() => _activeDrawer = _RightDrawerKind.clip),
              onOpenMpvSettings: () =>
                  setState(() => _activeDrawer = _RightDrawerKind.mpv),
              onOpenQueue: () =>
                  setState(() => _activeDrawer = _RightDrawerKind.queue),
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
