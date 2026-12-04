import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:window_manager/window_manager.dart';
import '../controllers/app_controller.dart';
import '../controllers/player_controller.dart';
import '../models/media_models.dart';
import '../widgets/danmaku_overlay.dart';
import '../widgets/performance_stats_overlay.dart';
import '../widgets/player_controls_overlay.dart';
import '../widgets/video_crop_overlay.dart';

class PlayerScreen extends StatefulWidget {
  final AuraAppController appController;
  final AuraPlayerController playerController;

  const PlayerScreen({
    super.key,
    required this.appController,
    required this.playerController,
  });

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> {
  bool _isFullscreen = false;
  bool _controlsVisible = false;
  PlayerDrawerKind? _activeDrawer;
  final GlobalKey _videoStageKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    final pendingNotice =
        widget.playerController.playerAlertNoticeNotifier.value;
    if (pendingNotice != null) {
      _controlsVisible = true;
      if (pendingNotice.openQueueDrawer) {
        _activeDrawer = PlayerDrawerKind.queue;
      }
    }
    widget.playerController.playerAlertNoticeNotifier
        .addListener(_onPlayerAlertNotice);
  }

  @override
  void didUpdateWidget(covariant PlayerScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.playerController, widget.playerController)) {
      oldWidget.playerController.playerAlertNoticeNotifier
          .removeListener(_onPlayerAlertNotice);
      widget.playerController.playerAlertNoticeNotifier
          .addListener(_onPlayerAlertNotice);
    }
  }

  @override
  void dispose() {
    widget.playerController.playerAlertNoticeNotifier
        .removeListener(_onPlayerAlertNotice);
    if (_isFullscreen && Platform.isLinux) {
      try {
        final window = WindowManager.instance.getCurrent();
        if (window != null) {
          window.isFullScreen = false;
        }
      } catch (_) {}
    }
    super.dispose();
  }

  void _onPlayerAlertNotice() {
    final notice = widget.playerController.playerAlertNoticeNotifier.value;
    if (!mounted || notice == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(() {
        _controlsVisible = true;
        if (notice.openQueueDrawer) {
          _activeDrawer = PlayerDrawerKind.queue;
        }
      });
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
    final isDesktop = MediaQuery.sizeOf(context).width >= 720;
    final mediaPadding = MediaQuery.paddingOf(context);
    final c = widget.playerController;

    final leftContentInset =
        !isDesktop && !_isFullscreen ? mediaPadding.left : 0.0;
    final rightContentInset =
        !isDesktop && !_isFullscreen ? mediaPadding.right : 0.0;
    final topContentInset =
        !isDesktop && !_isFullscreen ? mediaPadding.top : 0.0;
    final bottomContentInset =
        !isDesktop && !_isFullscreen ? mediaPadding.bottom : 0.0;

    return Scaffold(
      backgroundColor: Colors.black,
      body: Container(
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
                appController: widget.appController,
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
                  if (_isFullscreen && Platform.isLinux) {
                    _isFullscreen = false;
                    try {
                      final window = WindowManager.instance.getCurrent();
                      if (window != null) {
                        window.isFullScreen = false;
                      }
                    } catch (_) {}
                  }
                  await widget.appController.closePlayerSession();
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
      ),
    );
  }
}
