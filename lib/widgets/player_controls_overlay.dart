import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../controllers/app_controller.dart';
import '../controllers/player_controller.dart';
import '../models/media_models.dart';
import 'app_settings_sheet.dart';
import 'clip_export_sheet.dart';
import 'player_controls_popups.dart';
import 'player_seekbar.dart';
import 'queue_history_sheet.dart';
import 'shortcut_utils.dart';
import 'tracks_chapters_sheet.dart';

class PlayerControlsOverlay extends StatefulWidget {
  final AuraAppController appController;
  final AuraPlayerController controller;
  final bool visible;
  final ValueChanged<bool> onVisibilityChanged;
  final Future<void> Function() onStopMedia;
  final VoidCallback onMediaOpened;
  final PlayerDrawerKind? activeDrawer;
  final ValueChanged<PlayerDrawerKind> onToggleDrawer;
  final VoidCallback onCloseDrawer;
  final VoidCallback onToggleFullscreen;
  final bool isFullscreen;
  final double leftContentInset;
  final double rightContentInset;
  final double topContentInset;
  final double bottomContentInset;

  const PlayerControlsOverlay({
    super.key,
    required this.appController,
    required this.controller,
    required this.visible,
    required this.onVisibilityChanged,
    required this.onStopMedia,
    required this.onMediaOpened,
    required this.activeDrawer,
    required this.onToggleDrawer,
    required this.onCloseDrawer,
    required this.onToggleFullscreen,
    required this.isFullscreen,
    this.leftContentInset = 0,
    this.rightContentInset = 0,
    this.topContentInset = 0,
    this.bottomContentInset = 0,
  });

  @override
  State<PlayerControlsOverlay> createState() => _PlayerControlsOverlayState();
}

class _PlayerControlsOverlayState extends State<PlayerControlsOverlay> {
  double _virtualBrightness = 0.7;
  String? _gestureFeedback;
  String? _persistentHudMessage;
  int _feedbackToken = 0;

  final FocusNode _focusNode = FocusNode();
  final GlobalKey _stackKey = GlobalKey();
  final GlobalKey _moreKey = GlobalKey();
  final GlobalKey _speedKey = GlobalKey();
  final GlobalKey _volumeKey = GlobalKey();
  final GlobalKey _loopModeKey = GlobalKey();

  ControlPopupKind? _activePopup;
  bool _controlsMounted = false;
  bool _controlsOffstage = false;
  bool _isRecordingShortcut = false;
  int _queueTabIndex = 0;

  Timer? _seekBoostTimer;
  String? _heldBoostCombo;
  String? _heldBoostBaseKey;
  bool _boostActive = false;
  double? _rateBeforeBoost;

  Rect? _anchorRect;
  Size? _lastLayoutSize;

  int? _primaryDownPointer;
  Offset? _primaryDownPos;
  DateTime? _primaryDownAt;
  int? _secondaryDownPointer;
  Offset? _secondaryDownPos;
  DateTime? _secondaryDownAt;

  @override
  void initState() {
    super.initState();
    _controlsMounted = widget.visible || widget.activeDrawer != null;
    _controlsOffstage = !widget.visible;
  }

  @override
  void didUpdateWidget(covariant PlayerControlsOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.visible) {
      _controlsMounted = true;
      _controlsOffstage = false;
    } else if (widget.activeDrawer != null && !_controlsMounted) {
      _controlsMounted = true;
      _controlsOffstage = true;
    } else if (_controlsOffstage && widget.activeDrawer == null) {
      _controlsMounted = false;
    }

    if (oldWidget.visible && !widget.visible) {
      if (_activePopup != null) {
        setState(() {
          _activePopup = null;
          _anchorRect = null;
        });
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !widget.visible && !_focusNode.hasFocus) {
          _focusNode.requestFocus();
        }
      });
    }
  }

  @override
  void dispose() {
    _seekBoostTimer?.cancel();
    _focusNode.dispose();
    super.dispose();
  }

  bool get _isDesktopPlatform {
    if (kIsWeb) return true;
    return Platform.isLinux || Platform.isWindows || Platform.isMacOS;
  }

  Rect? _resolveAnchorRect(ControlPopupKind kind) {
    final key = switch (kind) {
      ControlPopupKind.more => _moreKey,
      ControlPopupKind.volume => _volumeKey,
      ControlPopupKind.speed => _speedKey,
      ControlPopupKind.loopMode => _loopModeKey,
    };
    final btnObj = key.currentContext?.findRenderObject();
    final stackObj = _stackKey.currentContext?.findRenderObject();
    if (btnObj is! RenderBox || stackObj is! RenderBox) return null;
    if (!btnObj.hasSize || !stackObj.hasSize) return null;
    final topLeft = stackObj.globalToLocal(btnObj.localToGlobal(Offset.zero));
    return topLeft & btnObj.size;
  }

  void _toggleControlsVisibility() {
    if (_activePopup != null) {
      _closePopup();
      return;
    }
    widget.onVisibilityChanged(!widget.visible);
  }

  void _togglePopup(ControlPopupKind kind) {
    if (_activePopup == kind) {
      _closePopup();
      return;
    }
    final rect = _resolveAnchorRect(kind);
    setState(() {
      _activePopup = kind;
      _anchorRect = rect;
    });
  }

  void _closePopup() {
    if (_activePopup == null) return;
    setState(() {
      _activePopup = null;
      _anchorRect = null;
    });
  }

  void _showHudFeedback(String message) {
    final token = ++_feedbackToken;
    setState(() => _gestureFeedback = message);
    Future.delayed(const Duration(milliseconds: 900), () {
      if (mounted && _feedbackToken == token) {
        setState(() => _gestureFeedback = null);
      }
    });
  }

  void _togglePlayWithFeedback(AuraPlayerController c) {
    final willPlay = !c.playing;
    c.player.playOrPause();
    _showHudFeedback(willPlay ? '播放' : '暂停');
  }

  bool _isEditableTextFocused() {
    final ctx = FocusManager.instance.primaryFocus?.context;
    if (ctx == null) return false;
    if (ctx.widget is EditableText) return true;
    return ctx.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  String _formatTime(Duration d) {
    final h = d.inHours;
    final m = (d.inMinutes % 60).toString().padLeft(2, '0');
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }

  // --- Keyboard & Shortcut Handling ---

  void _cancelSeekBoost({bool restoreRate = true, bool showRestoredHud = false}) {
    _seekBoostTimer?.cancel();
    _seekBoostTimer = null;
    final wasActive = _boostActive;
    final origin = _rateBeforeBoost;
    _heldBoostCombo = null;
    _heldBoostBaseKey = null;
    _boostActive = false;
    _rateBeforeBoost = null;

    if (_persistentHudMessage != null) {
      if (mounted) {
        setState(() => _persistentHudMessage = null);
      } else {
        _persistentHudMessage = null;
      }
    }

    if (wasActive && restoreRate && origin != null) {
      widget.controller.setPlaybackRate(origin);
      if (showRestoredHud && mounted) {
        _showHudFeedback('恢复 ${origin.toStringAsFixed(1)}x');
      }
    }
  }

  void _startSeekBoost(AuraPlayerController c, String combo, LogicalKeyboardKey key) {
    if (_heldBoostCombo != null) return;
    _heldBoostCombo = combo;
    _heldBoostBaseKey = canonicalBaseKeyName(key);
    _boostActive = false;
    _rateBeforeBoost = c.rate;
    _seekBoostTimer?.cancel();
    _seekBoostTimer = Timer(const Duration(milliseconds: 260), () {
      if (!mounted || _heldBoostCombo != combo) return;
      final boostRate = c.normalizeRate(c.preferences.longPressSpeedRate);
      _boostActive = true;
      setState(() {
        _persistentHudMessage = '倍速播放 ${boostRate.toStringAsFixed(1)}x >>';
      });
      c.setPlaybackRate(boostRate);
    });
  }

  ShortcutBinding? _findMatchedShortcut(AuraPlayerController c, String combo) {
    for (final b in c.preferences.shortcuts) {
      if (b.layer == ShortcutLayer.app && b.keyCombo == combo) return b;
    }
    for (final b in c.preferences.shortcuts) {
      if (b.layer == ShortcutLayer.mpv && b.keyCombo == combo) return b;
    }
    return null;
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (widget.visible && _isRecordingShortcut) return KeyEventResult.ignored;

    final key = event.logicalKey;
    final c = widget.controller;

    if (event is KeyUpEvent) {
      return _handleBoostKeyUp(c, key);
    }
    if (_isEditableTextFocused()) return KeyEventResult.ignored;
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }

    if (key == LogicalKeyboardKey.escape && event is KeyDownEvent) {
      if (_activePopup != null) {
        _closePopup();
        return KeyEventResult.handled;
      }
      if (widget.activeDrawer != null) {
        widget.onCloseDrawer();
        return KeyEventResult.handled;
      }
    }

    final combo = canonicalizeKeyCombo(key);
    if (combo == null) return KeyEventResult.ignored;

    final matched = _findMatchedShortcut(c, combo);
    if (matched == null) return KeyEventResult.ignored;

    if (matched.layer == ShortcutLayer.app && matched.appAction != null) {
      return _handleAppShortcut(c, event, key, combo, matched.appAction!);
    }
    if (matched.layer == ShortcutLayer.mpv) {
      if (event is KeyRepeatEvent) return KeyEventResult.handled;
      c.executeMpvCommand(matched.mpvCommand).then((ok) {
        if (!mounted) return;
        _showHudFeedback(ok ? 'mpv: ${matched.label}' : 'mpv 命令无效');
      });
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  KeyEventResult _handleBoostKeyUp(AuraPlayerController c, LogicalKeyboardKey key) {
    if (_heldBoostBaseKey == null ||
        canonicalBaseKeyName(key) != _heldBoostBaseKey) {
      return KeyEventResult.ignored;
    }
    final wasBoostActive = _boostActive;
    _cancelSeekBoost(restoreRate: true, showRestoredHud: wasBoostActive);
    if (!wasBoostActive) {
      c.player.seek(c.position + const Duration(seconds: 5));
      _showHudFeedback('+5s');
    }
    return KeyEventResult.handled;
  }

  KeyEventResult _handleAppShortcut(
    AuraPlayerController c,
    KeyEvent event,
    LogicalKeyboardKey key,
    String combo,
    AppShortcutAction action,
  ) {
    if (action == AppShortcutAction.seekForward) {
      if (event is! KeyRepeatEvent) {
        _startSeekBoost(c, combo, key);
      }
      return KeyEventResult.handled;
    }

    final allowsRepeat = action == AppShortcutAction.seekBackward ||
        action == AppShortcutAction.volumeUp ||
        action == AppShortcutAction.volumeDown;
    if (event is KeyRepeatEvent && !allowsRepeat) {
      return KeyEventResult.handled;
    }

    switch (action) {
      case AppShortcutAction.playPause:
        _togglePlayWithFeedback(c);
      case AppShortcutAction.seekForward:
        break;
      case AppShortcutAction.seekBackward:
        final target = c.position - const Duration(seconds: 5);
        c.player.seek(target.isNegative ? Duration.zero : target);
        _showHudFeedback('-5s');
      case AppShortcutAction.frameStepForward:
        c.frameStep(forward: true);
        _showHudFeedback('下一帧');
      case AppShortcutAction.frameStepBackward:
        c.frameStep(forward: false);
        _showHudFeedback('上一帧');
      case AppShortcutAction.speedUp:
        final nextRate = c.normalizeRate(c.rate + 0.1);
        c.setPlaybackRate(nextRate);
        _showHudFeedback('${nextRate.toStringAsFixed(1)}x');
      case AppShortcutAction.speedDown:
        final nextRate = c.normalizeRate(c.rate - 0.1);
        c.setPlaybackRate(nextRate);
        _showHudFeedback('${nextRate.toStringAsFixed(1)}x');
      case AppShortcutAction.toggleDanmaku:
        c.updateDanmakuConfig(
          c.danmakuConfig.copyWith(enabled: !c.danmakuConfig.enabled),
        );
        _showHudFeedback(c.danmakuConfig.enabled ? '弹幕已开启' : '弹幕已关闭');
      case AppShortcutAction.toggleStatsOverlay:
        c.toggleStatsOverlay();
      case AppShortcutAction.markClipA:
        c.setClipPointA();
        _showHudFeedback('已标记起点 A');
      case AppShortcutAction.markClipB:
        c.setClipPointB();
        _showHudFeedback('已标记终点 B');
      case AppShortcutAction.toggleFullscreen:
        widget.onToggleFullscreen();
      case AppShortcutAction.volumeUp:
        final nextVol = (c.volume + 5.0).clamp(0.0, 150.0);
        c.setVolumeLevel(nextVol);
        _showHudFeedback('音量 ${nextVol.round()}%');
      case AppShortcutAction.volumeDown:
        final nextVol = (c.volume - 5.0).clamp(0.0, 150.0);
        c.setVolumeLevel(nextVol);
        _showHudFeedback('音量 ${nextVol.round()}%');
      case AppShortcutAction.toggleMute:
        c.toggleMute();
        _showHudFeedback(c.isMuted ? '已静音' : '取消静音');
    }
    return KeyEventResult.handled;
  }

  // --- Stage Pointer / Gesture Input ---

  Widget _buildStageInputLayer(AuraPlayerController c) {
    return _isDesktopPlatform
        ? _buildDesktopStageInput(c)
        : _buildTouchStageInput(c);
  }

  Widget _buildDesktopStageInput(AuraPlayerController c) {
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (event) {
        if (!_focusNode.hasFocus) _focusNode.requestFocus();
        if ((event.buttons & kSecondaryMouseButton) != 0) {
          _secondaryDownPointer = event.pointer;
          _secondaryDownPos = event.localPosition;
          _secondaryDownAt = DateTime.now();
          _primaryDownPointer = null;
        } else if ((event.buttons & kPrimaryMouseButton) != 0) {
          _primaryDownPointer = event.pointer;
          _primaryDownPos = event.localPosition;
          _primaryDownAt = DateTime.now();
          _secondaryDownPointer = null;
        } else {
          _primaryDownPointer = null;
          _secondaryDownPointer = null;
        }
      },
      onPointerUp: (event) {
        if (_secondaryDownPointer == event.pointer &&
            _secondaryDownPos != null &&
            _secondaryDownAt != null) {
          final moved = (event.localPosition - _secondaryDownPos!).distance;
          final elapsed =
              DateTime.now().difference(_secondaryDownAt!).inMilliseconds;
          _secondaryDownPointer = null;
          if (moved <= 8.0 && elapsed <= 500) {
            _togglePlayWithFeedback(c);
          }
          return;
        }
        if (_primaryDownPointer == event.pointer &&
            _primaryDownPos != null &&
            _primaryDownAt != null) {
          final moved = (event.localPosition - _primaryDownPos!).distance;
          final elapsed =
              DateTime.now().difference(_primaryDownAt!).inMilliseconds;
          _primaryDownPointer = null;
          if (moved <= 8.0 && elapsed <= 500) {
            _toggleControlsVisibility();
          }
        }
      },
      onPointerCancel: (_) {
        _primaryDownPointer = null;
        _secondaryDownPointer = null;
      },
      onPointerSignal: (event) {
        if (event is! PointerScrollEvent || event.scrollDelta.dy == 0) return;
        final step = event.scrollDelta.dy < 0 ? 5.0 : -5.0;
        final nextVol = (c.volume + step).clamp(0.0, 150.0);
        c.setVolumeLevel(nextVol);
        _showHudFeedback('音量 ${nextVol.round()}%');
      },
      child: const SizedBox.expand(),
    );
  }

  Widget _buildTouchStageInput(AuraPlayerController c) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _toggleControlsVisibility,
      onDoubleTapDown: (details) {
        final width = MediaQuery.of(context).size.width;
        if (details.localPosition.dx < width * 0.35) {
          final target = c.position - const Duration(seconds: 10);
          c.player.seek(target.isNegative ? Duration.zero : target);
          _showHudFeedback('快退 10s');
        } else if (details.localPosition.dx > width * 0.65) {
          c.player.seek(c.position + const Duration(seconds: 10));
          _showHudFeedback('快进 10s');
        } else {
          _togglePlayWithFeedback(c);
        }
      },
      onVerticalDragUpdate: (details) {
        final width = MediaQuery.of(context).size.width;
        final delta = -details.delta.dy * 0.5;
        if (details.localPosition.dx < width * 0.5) {
          setState(() {
            _virtualBrightness =
                (_virtualBrightness + delta / 100).clamp(0.1, 1.0);
          });
          _showHudFeedback('亮度 ${(_virtualBrightness * 100).round()}%');
        } else {
          final nextVol = (c.volume + delta).clamp(0.0, 150.0);
          c.setVolumeLevel(nextVol);
          _showHudFeedback('音量 ${nextVol.round()}%');
        }
      },
      onHorizontalDragUpdate: (details) {
        final deltaSec = (details.delta.dx * 0.35).round();
        if (deltaSec == 0) return;
        final next = c.position + Duration(seconds: deltaSec);
        c.player.seek(next.isNegative ? Duration.zero : next);
        _showHudFeedback(
          '跳转 ${_formatTime(next.isNegative ? Duration.zero : next)}',
        );
      },
      child: const SizedBox.expand(),
    );
  }

  Widget _wrapControlBarrier({required Widget child, VoidCallback? onTap}) {
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (_) {},
      onPointerSignal: (_) {},
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap ?? () {},
        onDoubleTap: () {},
        child: child,
      ),
    );
  }

  // --- Build & Overlay Composition ---

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final cs = Theme.of(context).colorScheme;
    final hudMessage = _persistentHudMessage ?? _gestureFeedback;

    return Focus(
      focusNode: _focusNode,
      autofocus: true,
      onFocusChange: (hasFocus) {
        if (!hasFocus) _cancelSeekBoost(restoreRate: true);
      },
      onKeyEvent: _handleKeyEvent,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (!_isDesktopPlatform && _virtualBrightness < 0.7)
            IgnorePointer(
              child: Container(
                color: Colors.black.withValues(
                  alpha: (0.7 - _virtualBrightness).clamp(0.0, 0.6),
                ),
              ),
            ),
          Positioned.fill(child: _buildStageInputLayer(c)),
          if (hudMessage != null) _buildHudBadge(cs, hudMessage),
          if (_controlsMounted) _buildControlsLayer(c, cs),
        ],
      ),
    );
  }

  Widget _buildHudBadge(ColorScheme cs, String message) {
    return IgnorePointer(
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
          decoration: BoxDecoration(
            color: cs.surfaceContainerHighest.withValues(alpha: 0.9),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Text(
            message,
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
          ),
        ),
      ),
    );
  }

  Widget _buildControlsLayer(AuraPlayerController c, ColorScheme cs) {
    return Positioned.fill(
      child: Offstage(
        offstage: _controlsOffstage,
        child: TickerMode(
          enabled: !_controlsOffstage,
          child: ExcludeFocus(
            excluding: !widget.visible,
            child: AnimatedOpacity(
              opacity: widget.visible ? 1.0 : 0.0,
              duration: const Duration(milliseconds: 180),
              onEnd: () {
                if (!widget.visible && _controlsMounted && mounted) {
                  setState(() {
                    _controlsOffstage = true;
                    if (widget.activeDrawer == null) {
                      _controlsMounted = false;
                    }
                  });
                }
              },
              child: IgnorePointer(
                ignoring: !widget.visible,
                child: ListenableBuilder(
                  listenable: c,
                  builder: (context, _) => LayoutBuilder(
                    builder: (context, constraints) =>
                        _buildControlsStack(c, cs, constraints),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _syncAnchorOnResize(BoxConstraints constraints) {
    if (_activePopup != null && _lastLayoutSize != constraints.biggest) {
      _lastLayoutSize = constraints.biggest;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _activePopup == null) return;
        final updated = _resolveAnchorRect(_activePopup!);
        if (updated != null && updated != _anchorRect) {
          setState(() => _anchorRect = updated);
        }
      });
    } else {
      _lastLayoutSize = constraints.biggest;
    }
  }

  Widget _buildControlsStack(
    AuraPlayerController c,
    ColorScheme cs,
    BoxConstraints constraints,
  ) {
    _syncAnchorOnResize(constraints);

    final activeKind = _activePopup;
    final anchor = activeKind != null
        ? (_anchorRect ?? _resolveAnchorRect(activeKind))
        : null;
    final isWide = constraints.maxWidth >= 720;
    final drawerWidth =
        isWide ? 400.0 : (constraints.maxWidth * 0.88).clamp(280.0, 380.0);

    return Stack(
      key: _stackKey,
      fit: StackFit.expand,
      children: [
        if (_activePopup != null)
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _closePopup,
              child: const SizedBox.expand(),
            ),
          ),
        Column(
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: _buildTopBarScrim(c),
                  ),
                  if (widget.activeDrawer != null)
                    Positioned(
                      top: 0,
                      right: 0,
                      bottom: 0,
                      width: drawerWidth,
                      child: _wrapControlBarrier(
                        onTap: _closePopup,
                        child: _buildRightDrawerPanel(
                          c,
                          cs,
                          widget.activeDrawer!,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            _buildBottomBarScrim(c, cs),
          ],
        ),
        if (activeKind != null && anchor != null)
          _buildAnchoredPopup(c, cs, activeKind, anchor, constraints),
      ],
    );
  }

  Widget _buildTopBarScrim(AuraPlayerController c) {
    return _wrapControlBarrier(
      onTap: _closePopup,
      child: Container(
        padding: EdgeInsets.fromLTRB(
          16 + widget.leftContentInset,
          12 + widget.topContentInset,
          16 + widget.rightContentInset,
          20,
        ),
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Colors.black87, Colors.transparent],
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              c.currentItem?.title ?? '未选择媒体',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context)
                  .textTheme
                  .titleMedium
                  ?.copyWith(color: Colors.white),
            ),
            if (c.videoParams.w != null)
              Text(
                '${c.videoParams.w}×${c.videoParams.h} · ${c.videoFps.toStringAsFixed(2)} fps · hwdec:${c.preferences.hwdecMode}',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Colors.white70,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildBottomBarScrim(AuraPlayerController c, ColorScheme cs) {
    return _wrapControlBarrier(
      onTap: _closePopup,
      child: Container(
        padding: EdgeInsets.fromLTRB(
          16 + widget.leftContentInset,
          24,
          16 + widget.rightContentInset,
          12 + widget.bottomContentInset,
        ),
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.bottomCenter,
            end: Alignment.topCenter,
            colors: [Colors.black87, Colors.transparent],
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            PlayerSeekbar(controller: c, onSeekStart: _closePopup),
            _buildTransportControls(c, cs),
          ],
        ),
      ),
    );
  }

  Widget _buildTransportControls(AuraPlayerController c, ColorScheme cs) {
    return SizedBox(
      width: double.infinity,
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 4,
        children: [
          _buildPlaybackButtons(c),
          _buildUtilityButtons(c, cs),
        ],
      ),
    );
  }

  Widget _buildPlaybackButtons(AuraPlayerController c) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          color: Colors.white,
          tooltip: '上一首/集',
          onPressed: () {
            _closePopup();
            c.playPrevious(
              fromQueueDrawer: widget.activeDrawer == PlayerDrawerKind.queue,
            );
          },
          icon: const Icon(Icons.skip_previous),
        ),
        IconButton(
          color: Colors.white,
          tooltip: '上一帧 (,)',
          onPressed: () {
            _closePopup();
            c.frameStep(forward: false);
          },
          icon: const Icon(Icons.chevron_left),
        ),
        FilledButton(
          onPressed: () {
            _closePopup();
            _togglePlayWithFeedback(c);
          },
          style: FilledButton.styleFrom(
            shape: const CircleBorder(),
            padding: const EdgeInsets.all(14),
          ),
          child: Icon(
            c.playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
            size: 28,
          ),
        ),
        IconButton(
          color: Colors.white,
          tooltip: '下一帧 (.)',
          onPressed: () {
            _closePopup();
            c.frameStep(forward: true);
          },
          icon: const Icon(Icons.chevron_right),
        ),
        IconButton(
          color: Colors.white,
          tooltip: '下一首/集',
          onPressed: () {
            _closePopup();
            c.playNext(
              fromQueueDrawer: widget.activeDrawer == PlayerDrawerKind.queue,
            );
          },
          icon: const Icon(Icons.skip_next),
        ),
        Container(
          width: 1,
          height: 18,
          margin: const EdgeInsets.symmetric(horizontal: 4),
          color: Colors.white24,
        ),
        IconButton(
          color: Colors.white,
          tooltip: '停止并关闭媒体',
          onPressed: () {
            _closePopup();
            widget.onStopMedia();
          },
          icon: const Icon(Icons.stop_rounded),
        ),
        IconButton(
          color: Colors.white,
          tooltip: '全屏切换 (F)',
          onPressed: () {
            _closePopup();
            widget.onToggleFullscreen();
          },
          icon: Icon(
            widget.isFullscreen ? Icons.fullscreen_exit : Icons.fullscreen,
          ),
        ),
      ],
    );
  }

  Widget _buildUtilityButtons(AuraPlayerController c, ColorScheme cs) {
    final activeBg = Colors.white.withValues(alpha: 0.16);
    final isMoreHighlighted = _activePopup == ControlPopupKind.more ||
        widget.activeDrawer == PlayerDrawerKind.clip ||
        widget.activeDrawer == PlayerDrawerKind.settings;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        TextButton(
          key: _speedKey,
          style: TextButton.styleFrom(
            backgroundColor: _activePopup == ControlPopupKind.speed
                ? Colors.white.withValues(alpha: 0.14)
                : null,
          ),
          onPressed: () => _togglePopup(ControlPopupKind.speed),
          child: Text(
            '${c.rate.toStringAsFixed(1)}x',
            style: TextStyle(
              color: _activePopup == ControlPopupKind.speed
                  ? cs.primary
                  : Colors.white,
              fontWeight: FontWeight.w600,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
        IconButton(
          key: _volumeKey,
          color: _activePopup == ControlPopupKind.volume
              ? cs.primary
              : Colors.white,
          tooltip: '音量与静音',
          onPressed: () => _togglePopup(ControlPopupKind.volume),
          icon: Icon(
            c.isMuted
                ? Icons.volume_off_rounded
                : (c.volume < 50
                    ? Icons.volume_down_rounded
                    : Icons.volume_up_rounded),
          ),
        ),
        IconButton(
          key: _loopModeKey,
          style: IconButton.styleFrom(
            backgroundColor: _activePopup == ControlPopupKind.loopMode
                ? activeBg
                : null,
          ),
          color: _activePopup == ControlPopupKind.loopMode
              ? cs.primary
              : Colors.white,
          tooltip: '播放循环方式：${c.preferences.playbackLoopMode.label}',
          onPressed: () => _togglePopup(ControlPopupKind.loopMode),
          icon: const Icon(Icons.repeat_rounded),
        ),
        IconButton(
          color: c.danmakuConfig.enabled ? Colors.white : Colors.white54,
          tooltip: '匹配弹弹play 弹幕',
          onPressed: () {
            _closePopup();
            c.matchDandanplayForCurrent();
          },
          icon: Icon(
            c.danmakuConfig.enabled
                ? Icons.subtitles_rounded
                : Icons.subtitles_off_rounded,
          ),
        ),
        IconButton(
          style: IconButton.styleFrom(
            backgroundColor: widget.activeDrawer == PlayerDrawerKind.tracks
                ? activeBg
                : null,
          ),
          color: widget.activeDrawer == PlayerDrawerKind.tracks
              ? cs.primary
              : Colors.white,
          tooltip: '轨道 / 章节 / 弹幕',
          onPressed: () {
            _closePopup();
            widget.onToggleDrawer(PlayerDrawerKind.tracks);
          },
          icon: const Icon(Icons.layers_rounded),
        ),
        IconButton(
          style: IconButton.styleFrom(
            backgroundColor: widget.activeDrawer == PlayerDrawerKind.queue
                ? activeBg
                : null,
          ),
          color: widget.activeDrawer == PlayerDrawerKind.queue
              ? cs.primary
              : Colors.white,
          tooltip: '播放队列与历史',
          onPressed: () {
            _closePopup();
            widget.onToggleDrawer(PlayerDrawerKind.queue);
          },
          icon: const Icon(Icons.queue_music_rounded),
        ),
        IconButton(
          key: _moreKey,
          style: IconButton.styleFrom(
            backgroundColor: isMoreHighlighted ? activeBg : null,
          ),
          color: isMoreHighlighted ? cs.primary : Colors.white,
          tooltip: '更多工具与设置',
          onPressed: () => _togglePopup(ControlPopupKind.more),
          icon: const Icon(Icons.more_vert_rounded),
        ),
      ],
    );
  }

  Widget _buildAnchoredPopup(
    AuraPlayerController c,
    ColorScheme cs,
    ControlPopupKind activeKind,
    Rect anchor,
    BoxConstraints constraints,
  ) {
    final popupWidth = switch (activeKind) {
      ControlPopupKind.more => 224.0,
      ControlPopupKind.volume => 60.0,
      ControlPopupKind.speed => 244.0,
      ControlPopupKind.loopMode => 192.0,
    };
    final stackW = constraints.maxWidth;
    final stackH = constraints.maxHeight;
    final maxLeft = (stackW - popupWidth - 12.0).clamp(12.0, double.infinity);
    final left = (anchor.center.dx - popupWidth / 2).clamp(12.0, maxLeft);
    final bottom = (stackH - anchor.top + 10.0)
        .clamp(12.0, (stackH - 12.0).clamp(12.0, double.infinity));

    final popupChild = switch (activeKind) {
      ControlPopupKind.more => PlayerMoreMenuPopup(
          controller: c,
          activeDrawer: widget.activeDrawer,
          onClosePopup: _closePopup,
          onToggleDrawer: widget.onToggleDrawer,
        ),
      ControlPopupKind.volume => PlayerVolumePopup(controller: c),
      ControlPopupKind.speed => SpeedRulerPopup(
          rate: c.rate,
          onChanged: c.setPlaybackRate,
          onReset: () => c.setPlaybackRate(1.0),
        ),
      ControlPopupKind.loopMode => PlayerLoopModePopup(
          currentMode: c.preferences.playbackLoopMode,
          onSelected: (mode) {
            _closePopup();
            c.setPlaybackLoopMode(mode);
          },
        ),
    };

    return Positioned(
      left: left,
      bottom: bottom,
      child: _wrapControlBarrier(child: popupChild),
    );
  }

  Widget _buildRightDrawerPanel(
    AuraPlayerController c,
    ColorScheme cs,
    PlayerDrawerKind kind,
  ) {
    final (title, icon) = switch (kind) {
      PlayerDrawerKind.tracks => ('轨道 / 章节 / 弹幕', Icons.layers_rounded),
      PlayerDrawerKind.clip => ('片段剪辑与导出', Icons.content_cut),
      PlayerDrawerKind.queue => ('播放队列与历史', Icons.queue_music_rounded),
      PlayerDrawerKind.settings => ('应用设置', Icons.settings_rounded),
    };

    return Material(
      color: cs.surfaceContainerLow.withValues(alpha: 0.96),
      elevation: 10,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.only(
          topLeft: Radius.circular(18),
          bottomLeft: Radius.circular(18),
        ),
        side: BorderSide(color: Colors.white.withValues(alpha: 0.12)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: EdgeInsets.only(right: widget.rightContentInset),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(16, 10 + widget.topContentInset, 8,10),
              child: Row(
                children: [
                  Icon(icon, size: 20, color: cs.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  IconButton(
                    tooltip: '关闭',
                    onPressed: widget.onCloseDrawer,
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: switch (kind) {
                PlayerDrawerKind.tracks => TracksChaptersSheet(controller: c),
                PlayerDrawerKind.clip => ClipExportSheet(
                    controller: c,
                    onStartManualCrop: () {
                      c.setManualCropSelecting(true);
                      widget.onVisibilityChanged(false);
                    },
                  ),
                PlayerDrawerKind.queue => QueueHistorySheet(
                    appController: widget.appController,
                    playerController: c,
                    tabIndex: _queueTabIndex,
                    onTabChanged: (idx) => setState(() => _queueTabIndex = idx),
                    onMediaOpened: widget.onMediaOpened,
                    keepOpenOnQueueItemTap: true,
                  ),
                PlayerDrawerKind.settings => AppSettingsSheet(
                    controller: widget.appController,
                    onApplied: widget.onCloseDrawer,
                    onRecordingShortcutChanged: (recording) {
                      if (mounted) {
                        setState(() => _isRecordingShortcut = recording);
                      }
                    },
                  ),
              },
            ),
          ],
        ),
      ),
    );
  }
}
