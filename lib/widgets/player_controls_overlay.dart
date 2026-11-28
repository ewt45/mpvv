import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../controllers/player_controller.dart';
import '../models/media_models.dart';
import 'app_settings_sheet.dart';
import 'clip_export_sheet.dart';
import 'queue_history_sheet.dart';
import 'shortcut_utils.dart';
import 'tracks_chapters_sheet.dart';

enum _ControlPopupKind { more, volume, speed }

class PlayerControlsOverlay extends StatefulWidget {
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
  final FocusNode _focusNode = FocusNode();

  _ControlPopupKind? _activePopup;
  bool _controlsMounted = false;
  bool _isRecordingShortcut = false;
  int _queueTabIndex = 0;

  Timer? _seekBoostTimer;
  String? _heldBoostCombo;
  String? _heldBoostBaseKey;
  bool _boostActive = false;
  double? _rateBeforeBoost;
  final GlobalKey _stackKey = GlobalKey();
  final GlobalKey _moreKey = GlobalKey();
  final GlobalKey _speedKey = GlobalKey();
  final GlobalKey _volumeKey = GlobalKey();
  Rect? _anchorRect;
  Size? _lastLayoutSize;

  int? _primaryDownPointer;
  Offset? _primaryDownPos;
  DateTime? _primaryDownAt;

  int? _secondaryDownPointer;
  Offset? _secondaryDownPos;
  DateTime? _secondaryDownAt;

  int? _volRightDownPointer;
  Offset? _volRightDownPos;

  @override
  void initState() {
    super.initState();
    _controlsMounted = widget.visible;
  }

  bool get _isDesktopPlatform {
    if (kIsWeb) return true;
    return Platform.isLinux || Platform.isWindows || Platform.isMacOS;
  }

  Rect? _resolveAnchorRect(_ControlPopupKind kind) {
    final key = switch (kind) {
      _ControlPopupKind.more => _moreKey,
      _ControlPopupKind.volume => _volumeKey,
      _ControlPopupKind.speed => _speedKey,
    };
    final btnObj = key.currentContext?.findRenderObject();
    final stackObj = _stackKey.currentContext?.findRenderObject();
    if (btnObj is! RenderBox || stackObj is! RenderBox) return null;
    if (!btnObj.hasSize || !stackObj.hasSize) return null;
    final topLeft = stackObj.globalToLocal(btnObj.localToGlobal(Offset.zero));
    return topLeft & btnObj.size;
  }

  @override
  void didUpdateWidget(covariant PlayerControlsOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.visible && !_controlsMounted) {
      _controlsMounted = true;
    }
    if (oldWidget.visible && !widget.visible && _activePopup != null) {
      setState(() {
        _activePopup = null;
        _anchorRect = null;
      });
    }
  }

  void _toggleControlsVisibility() {
    if (_activePopup != null) {
      _closePopup();
      return;
    }
    widget.onVisibilityChanged(!widget.visible);
  }

  void _togglePopup(_ControlPopupKind kind) {
    if (_activePopup == kind) {
      setState(() {
        _activePopup = null;
        _anchorRect = null;
      });
      return;
    }
    final rect = _resolveAnchorRect(kind);
    setState(() {
      _activePopup = kind;
      _anchorRect = rect;
    });
  }

  void _closePopup() {
    if (_activePopup != null) {
      setState(() {
        _activePopup = null;
        _anchorRect = null;
      });
    }
  }

  int _feedbackToken = 0;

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

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (_isRecordingShortcut) {
      return KeyEventResult.ignored;
    }

    final key = event.logicalKey;
    final c = widget.controller;

    if (event is KeyUpEvent) {
      if (_heldBoostBaseKey != null &&
          canonicalBaseKeyName(key) == _heldBoostBaseKey) {
        final wasBoostActive = _boostActive;
        _cancelSeekBoost(
          restoreRate: true,
          showRestoredHud: wasBoostActive,
        );
        if (!wasBoostActive) {
          c.player.seek(c.position + const Duration(seconds: 5));
          _showHudFeedback('+5s');
        }
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    if (_isEditableTextFocused()) {
      return KeyEventResult.ignored;
    }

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
    if (combo == null) {
      return KeyEventResult.ignored;
    }

    ShortcutBinding? matched;
    for (final b in c.preferences.shortcuts) {
      if (b.layer == ShortcutLayer.app && b.keyCombo == combo) {
        matched = b;
        break;
      }
    }
    matched ??= c.preferences.shortcuts.cast<ShortcutBinding?>().firstWhere(
          (b) => b != null && b.layer == ShortcutLayer.mpv && b.keyCombo == combo,
          orElse: () => null,
        );

    if (matched == null) {
      return KeyEventResult.ignored;
    }

    if (matched.layer == ShortcutLayer.app && matched.appAction != null) {
      final action = matched.appAction!;
      final allowsRepeat = action == AppShortcutAction.seekBackward ||
          action == AppShortcutAction.volumeUp ||
          action == AppShortcutAction.volumeDown;

      if (action == AppShortcutAction.seekForward) {
        if (event is KeyRepeatEvent) {
          return KeyEventResult.handled;
        }
        if (_heldBoostCombo == null) {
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
              _persistentHudMessage =
                  '倍速播放 ${boostRate.toStringAsFixed(1)}x >>';
            });
            c.setPlaybackRate(boostRate);
          });
        }
        return KeyEventResult.handled;
      }

      if (event is KeyRepeatEvent && !allowsRepeat) {
        return KeyEventResult.handled;
      }

      switch (action) {
        case AppShortcutAction.playPause:
          _togglePlayWithFeedback(c);
          return KeyEventResult.handled;
        case AppShortcutAction.seekForward:
          return KeyEventResult.handled;
        case AppShortcutAction.seekBackward:
          final target = c.position - const Duration(seconds: 5);
          c.player.seek(target.isNegative ? Duration.zero : target);
          _showHudFeedback('-5s');
          return KeyEventResult.handled;
        case AppShortcutAction.frameStepForward:
          c.frameStep(forward: true);
          _showHudFeedback('下一帧');
          return KeyEventResult.handled;
        case AppShortcutAction.frameStepBackward:
          c.frameStep(forward: false);
          _showHudFeedback('上一帧');
          return KeyEventResult.handled;
        case AppShortcutAction.speedUp:
          final nextRate = c.normalizeRate(c.rate + 0.1);
          c.setPlaybackRate(nextRate);
          _showHudFeedback('${nextRate.toStringAsFixed(1)}x');
          return KeyEventResult.handled;
        case AppShortcutAction.speedDown:
          final nextRate = c.normalizeRate(c.rate - 0.1);
          c.setPlaybackRate(nextRate);
          _showHudFeedback('${nextRate.toStringAsFixed(1)}x');
          return KeyEventResult.handled;
        case AppShortcutAction.toggleDanmaku:
          c.updateDanmakuConfig(
            c.danmakuConfig.copyWith(enabled: !c.danmakuConfig.enabled),
          );
          _showHudFeedback(c.danmakuConfig.enabled ? '弹幕已开启' : '弹幕已关闭');
          return KeyEventResult.handled;
        case AppShortcutAction.toggleStatsOverlay:
          c.toggleStatsOverlay();
          return KeyEventResult.handled;
        case AppShortcutAction.markClipA:
          c.setClipPointA();
          _showHudFeedback('已标记起点 A');
          return KeyEventResult.handled;
        case AppShortcutAction.markClipB:
          c.setClipPointB();
          _showHudFeedback('已标记终点 B');
          return KeyEventResult.handled;
        case AppShortcutAction.toggleFullscreen:
          widget.onToggleFullscreen();
          return KeyEventResult.handled;
        case AppShortcutAction.volumeUp:
          final nextVol = (c.volume + 5.0).clamp(0.0, 150.0);
          c.setVolumeLevel(nextVol);
          _showHudFeedback('音量 ${nextVol.round()}%');
          return KeyEventResult.handled;
        case AppShortcutAction.volumeDown:
          final nextVol = (c.volume - 5.0).clamp(0.0, 150.0);
          c.setVolumeLevel(nextVol);
          _showHudFeedback('音量 ${nextVol.round()}%');
          return KeyEventResult.handled;
        case AppShortcutAction.toggleMute:
          c.toggleMute();
          _showHudFeedback(c.isMuted ? '已静音' : '取消静音');
          return KeyEventResult.handled;
      }
    }

    if (matched.layer == ShortcutLayer.mpv) {
      if (event is KeyRepeatEvent) {
        return KeyEventResult.handled;
      }
      final binding = matched;
      c.executeMpvCommand(binding.mpvCommand).then((ok) {
        if (!mounted) return;
        _showHudFeedback(ok ? 'mpv: ${binding.label}' : 'mpv 命令无效');
      });
      return KeyEventResult.handled;
    }

    return KeyEventResult.ignored;
  }

  String _formatTime(Duration d) {
    final h = d.inHours;
    final m = (d.inMinutes % 60).toString().padLeft(2, '0');
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }

  @override
  void dispose() {
    _seekBoostTimer?.cancel();
    _focusNode.dispose();
    super.dispose();
  }

  Widget _buildStageInputLayer(AuraPlayerController c) {
    if (_isDesktopPlatform) {
      return Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (event) {
          if (!_focusNode.hasFocus) {
            _focusNode.requestFocus();
          }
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
          if (event is PointerScrollEvent) {
            final dy = event.scrollDelta.dy;
            if (dy == 0) return;
            final step = dy < 0 ? 5.0 : -5.0;
            final nextVol = (c.volume + step).clamp(0.0, 150.0);
            c.setVolumeLevel(nextVol);
            _showHudFeedback('音量 ${nextVol.round()}%');
          }
        },
        child: const SizedBox.expand(),
      );
    }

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

  Widget _buildMoreMenuItem({
    required IconData icon,
    required String label,
    required bool selected,
    required ColorScheme cs,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        child: Row(
          children: [
            Icon(
              icon,
              size: 18,
              color: selected ? cs.primary : Colors.white,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: selected ? cs.primary : Colors.white,
                  fontSize: 13,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMorePopup(AuraPlayerController c, ColorScheme cs) {
    return Material(
      color: cs.surfaceContainerHigh.withValues(alpha: 0.96),
      elevation: 10,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: Colors.white.withValues(alpha: 0.14)),
      ),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: 224,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ValueListenableBuilder<bool>(
              valueListenable: c.statsOverlayVisible,
              builder: (context, statsOpen, _) => _buildMoreMenuItem(
                icon: Icons.analytics_outlined,
                label: '实时性能调试浮层 (I)',
                selected: statsOpen,
                cs: cs,
                onTap: () {
                  _closePopup();
                  c.toggleStatsOverlay();
                },
              ),
            ),
            Divider(height: 1, color: Colors.white.withValues(alpha: 0.1)),
            _buildMoreMenuItem(
              icon: Icons.picture_in_picture_alt,
              label: '画中画 (PiP)',
              selected: false,
              cs: cs,
              onTap: () {
                _closePopup();
                c.enterPictureInPicture();
              },
            ),
            Divider(height: 1, color: Colors.white.withValues(alpha: 0.1)),
            _buildMoreMenuItem(
              icon: Icons.content_cut,
              label: '片段切割 / GIF & AVIF 导出',
              selected: widget.activeDrawer == PlayerDrawerKind.clip,
              cs: cs,
              onTap: () {
                _closePopup();
                widget.onToggleDrawer(PlayerDrawerKind.clip);
              },
            ),
            Divider(height: 1, color: Colors.white.withValues(alpha: 0.1)),
            _buildMoreMenuItem(
              icon: Icons.settings_rounded,
              label: '应用设置',
              selected: widget.activeDrawer == PlayerDrawerKind.settings,
              cs: cs,
              onTap: () {
                _closePopup();
                widget.onToggleDrawer(PlayerDrawerKind.settings);
              },
            ),
          ],
        ),
      ),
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
              padding: EdgeInsets.fromLTRB(
                16,
                10 + widget.topContentInset,
                8,
                10,
              ),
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
                PlayerDrawerKind.clip => ClipExportSheet(controller: c),
                PlayerDrawerKind.queue => QueueHistorySheet(
                    controller: c,
                    tabIndex: _queueTabIndex,
                    onTabChanged: (idx) => setState(() => _queueTabIndex = idx),
                    onMediaOpened: widget.onMediaOpened,
                  ),
                PlayerDrawerKind.settings => AppSettingsSheet(
                    controller: c,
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

  Widget _buildVolumePopup(AuraPlayerController c, ColorScheme cs) {
    final muted = c.isMuted;
    final vol = c.volume.clamp(0.0, 150.0);

    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (event) {
        if ((event.buttons & kSecondaryMouseButton) != 0) {
          _volRightDownPointer = event.pointer;
          _volRightDownPos = event.localPosition;
        }
      },
      onPointerUp: (event) {
        if (_volRightDownPointer == event.pointer &&
            _volRightDownPos != null) {
          final dist = (event.localPosition - _volRightDownPos!).distance;
          _volRightDownPointer = null;
          if (dist <= 8.0) {
            c.setVolumeLevel(100.0);
          }
        }
      },
      onPointerCancel: (_) => _volRightDownPointer = null,
      onPointerSignal: (event) {
        if (event is PointerScrollEvent && event.scrollDelta.dy != 0) {
          final step = event.scrollDelta.dy < 0 ? 5.0 : -5.0;
          c.setVolumeLevel((c.volume + step).clamp(0.0, 150.0));
        }
      },
      child: Material(
        color: cs.surfaceContainerHigh.withValues(alpha: 0.96),
        elevation: 10,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: Colors.white.withValues(alpha: 0.14)),
        ),
        child: SizedBox(
          width: 60,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  muted ? '静音' : '${vol.round()}%',
                  style: TextStyle(
                    color: muted ? cs.error : Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(height: 6),
                SizedBox(
                  height: 132,
                  child: RotatedBox(
                    quarterTurns: 3,
                    child: SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        trackHeight: 4,
                        thumbShape: const RoundSliderThumbShape(
                          enabledThumbRadius: 7,
                        ),
                        overlayShape: const RoundSliderOverlayShape(
                          overlayRadius: 14,
                        ),
                      ),
                      child: Slider(
                        value: vol,
                        min: 0,
                        max: 150,
                        onChanged: (v) => c.setVolumeLevel(v),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 2),
                IconButton(
                  tooltip: muted ? '取消静音' : '静音',
                  iconSize: 20,
                  onPressed: c.toggleMute,
                  icon: Icon(
                    muted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                    color: muted ? cs.error : Colors.white,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final cs = Theme.of(context).colorScheme;

    final hudMessage = _persistentHudMessage ?? _gestureFeedback;

    return Focus(
      focusNode: _focusNode,
      autofocus: true,
      onFocusChange: (hasFocus) {
        if (!hasFocus) {
          _cancelSeekBoost(restoreRate: true);
        }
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

          // Stage input layer (strictly behind control scrims)
          Positioned.fill(child: _buildStageInputLayer(c)),

          // Center HUD feedback badge
          if (hudMessage != null)
            IgnorePointer(
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHighest.withValues(alpha: 0.9),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Text(
                    hudMessage,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                  ),
                ),
              ),
            ),

          // Animated M3 Scrim Controls (unmounted when hidden to eliminate idle UI rebuilds)
          if (_controlsMounted)
            Positioned.fill(
              child: AnimatedOpacity(
                opacity: widget.visible ? 1.0 : 0.0,
                duration: const Duration(milliseconds: 180),
                onEnd: () {
                  if (!widget.visible && _controlsMounted && mounted) {
                    setState(() => _controlsMounted = false);
                  }
                },
                child: IgnorePointer(
                  ignoring: !widget.visible,
                  child: ListenableBuilder(
                    listenable: c,
                    builder: (context, _) => LayoutBuilder(
                      builder: (context, constraints) {
                        if (_activePopup != null &&
                            _lastLayoutSize != constraints.biggest) {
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

                        final activeKind = _activePopup;
                        final anchor = activeKind != null
                            ? (_anchorRect ?? _resolveAnchorRect(activeKind))
                            : null;
                        final isWide = constraints.maxWidth >= 720;
                        final drawerWidth = isWide
                            ? 400.0
                            : (constraints.maxWidth * 0.88).clamp(280.0, 380.0);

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
                              // Top Bar Scrim (title & metadata only)
                              Positioned(
                                top: 0,
                                left: 0,
                                right: 0,
                                child: _wrapControlBarrier(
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
                                        colors: [
                                          Colors.black87,
                                          Colors.transparent,
                                        ],
                                      ),
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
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
                                            style: Theme.of(context)
                                                .textTheme
                                                .bodySmall
                                                ?.copyWith(
                                              color: Colors.white70,
                                              fontFeatures: const [
                                                FontFeature.tabularFigures(),
                                              ],
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),

                              // Non-modal right drawer inside overlay: covers top title scrim, avoids bottom bar
                              if (widget.activeDrawer != null)
                                Positioned(
                                  top: 0,
                                  right: 0,
                                  bottom: 4,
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

                        // Bottom Bar Scrim
                        _wrapControlBarrier(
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
                                // Progress Slider (isolated rebuild on position ticks)
                                ValueListenableBuilder<Duration>(
                                  valueListenable: c.positionNotifier,
                                  builder: (context, pos, _) {
                                    final totalMs = c.duration.inMilliseconds
                                        .clamp(1, 1 << 31);
                                    final posMs =
                                        pos.inMilliseconds.clamp(0, totalMs);
                                    return Row(
                                      children: [
                                        Text(
                                          _formatTime(pos),
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 12,
                                            fontFeatures: [
                                              FontFeature.tabularFigures(),
                                            ],
                                          ),
                                        ),
                                        Expanded(
                                          child: SliderTheme(
                                            data: SliderTheme.of(context)
                                                .copyWith(
                                              trackHeight: 4,
                                              thumbShape:
                                                  const RoundSliderThumbShape(
                                                enabledThumbRadius: 7,
                                              ),
                                            ),
                                            child: Slider(
                                              value: posMs.toDouble(),
                                              min: 0,
                                              max: totalMs.toDouble(),
                                              onChanged: (v) {
                                                _closePopup();
                                                c.player.seek(
                                                  Duration(
                                                    milliseconds: v.round(),
                                                  ),
                                                );
                                              },
                                            ),
                                          ),
                                        ),
                                        Text(
                                          _formatTime(c.duration),
                                          style: const TextStyle(
                                            color: Colors.white70,
                                            fontSize: 12,
                                            fontFeatures: [
                                              FontFeature.tabularFigures(),
                                            ],
                                          ),
                                        ),
                                      ],
                                    );
                                  },
                                ),

                                // Primary Action Row
                                SizedBox(
                                  width: double.infinity,
                                  child: Wrap(
                                    alignment: WrapAlignment.spaceBetween,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    spacing: 4,
                                    children: [
                                      Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          IconButton(
                                            color: Colors.white,
                                            tooltip: '上一首/集',
                                            onPressed: () {
                                              _closePopup();
                                              c.playPrevious();
                                            },
                                            icon: const Icon(
                                              Icons.skip_previous,
                                            ),
                                          ),
                                          IconButton(
                                            color: Colors.white,
                                            tooltip: '上一帧 (,)',
                                            onPressed: () {
                                              _closePopup();
                                              c.frameStep(forward: false);
                                            },
                                            icon: const Icon(
                                              Icons.chevron_left,
                                            ),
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
                                              c.playing
                                                  ? Icons.pause_rounded
                                                  : Icons.play_arrow_rounded,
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
                                            icon: const Icon(
                                              Icons.chevron_right,
                                            ),
                                          ),
                                          IconButton(
                                            color: Colors.white,
                                            tooltip: '下一首/集',
                                            onPressed: () {
                                              _closePopup();
                                              c.playNext();
                                            },
                                            icon: const Icon(Icons.skip_next),
                                          ),
                                          Container(
                                            width: 1,
                                            height: 18,
                                            margin: const EdgeInsets.symmetric(
                                              horizontal: 4,
                                            ),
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
                                        ],
                                      ),
                                      Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          TextButton(
                                            key: _speedKey,
                                            style: TextButton.styleFrom(
                                              backgroundColor: _activePopup ==
                                                      _ControlPopupKind.speed
                                                  ? Colors.white.withValues(
                                                      alpha: 0.14,
                                                    )
                                                  : null,
                                            ),
                                            onPressed: () => _togglePopup(
                                              _ControlPopupKind.speed,
                                            ),
                                            child: Text(
                                              '${c.rate.toStringAsFixed(1)}x',
                                              style: TextStyle(
                                                color: _activePopup ==
                                                        _ControlPopupKind.speed
                                                    ? cs.primary
                                                    : Colors.white,
                                                fontWeight: FontWeight.w600,
                                                fontFeatures: const [
                                                  FontFeature.tabularFigures(),
                                                ],
                                              ),
                                            ),
                                          ),
                                          IconButton(
                                            key: _volumeKey,
                                            color: _activePopup ==
                                                    _ControlPopupKind.volume
                                                ? cs.primary
                                                : Colors.white,
                                            tooltip: '音量与静音',
                                            onPressed: () => _togglePopup(
                                              _ControlPopupKind.volume,
                                            ),
                                            icon: Icon(
                                              c.isMuted
                                                  ? Icons.volume_off_rounded
                                                  : (c.volume < 50
                                                      ? Icons
                                                          .volume_down_rounded
                                                      : Icons
                                                          .volume_up_rounded),
                                            ),
                                          ),
                                          IconButton(
                                            color: Colors.white,
                                            tooltip: '全屏切换 (F)',
                                            onPressed: () {
                                              _closePopup();
                                              widget.onToggleFullscreen();
                                            },
                                            icon: Icon(
                                              widget.isFullscreen
                                                  ? Icons.fullscreen_exit
                                                  : Icons.fullscreen,
                                            ),
                                          ),
                                          IconButton(
                                            color: c.danmakuConfig.enabled
                                                ? Colors.white
                                                : Colors.white54,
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
                                              backgroundColor: widget
                                                          .activeDrawer ==
                                                      PlayerDrawerKind.tracks
                                                  ? Colors.white
                                                      .withValues(alpha: 0.16)
                                                  : null,
                                            ),
                                            color: widget.activeDrawer ==
                                                    PlayerDrawerKind.tracks
                                                ? cs.primary
                                                : Colors.white,
                                            tooltip: '轨道 / 章节 / 弹幕',
                                            onPressed: () {
                                              _closePopup();
                                              widget.onToggleDrawer(
                                                PlayerDrawerKind.tracks,
                                              );
                                            },
                                            icon: const Icon(
                                              Icons.layers_rounded,
                                            ),
                                          ),
                                          IconButton(
                                            style: IconButton.styleFrom(
                                              backgroundColor: widget
                                                          .activeDrawer ==
                                                      PlayerDrawerKind.queue
                                                  ? Colors.white
                                                      .withValues(alpha: 0.16)
                                                  : null,
                                            ),
                                            color: widget.activeDrawer ==
                                                    PlayerDrawerKind.queue
                                                ? cs.primary
                                                : Colors.white,
                                            tooltip: '播放队列与历史',
                                            onPressed: () {
                                              _closePopup();
                                              widget.onToggleDrawer(
                                                PlayerDrawerKind.queue,
                                              );
                                            },
                                            icon: const Icon(
                                              Icons.queue_music_rounded,
                                            ),
                                          ),
                                          IconButton(
                                            key: _moreKey,
                                            style: IconButton.styleFrom(
                                              backgroundColor: (_activePopup ==
                                                          _ControlPopupKind
                                                              .more ||
                                                      widget.activeDrawer ==
                                                          PlayerDrawerKind
                                                              .clip ||
                                                      widget.activeDrawer ==
                                                          PlayerDrawerKind
                                                              .settings)
                                                  ? Colors.white
                                                      .withValues(alpha: 0.16)
                                                  : null,
                                            ),
                                            color: (_activePopup ==
                                                        _ControlPopupKind
                                                            .more ||
                                                    widget.activeDrawer ==
                                                        PlayerDrawerKind.clip ||
                                                    widget.activeDrawer ==
                                                        PlayerDrawerKind
                                                            .settings)
                                                ? cs.primary
                                                : Colors.white,
                                            tooltip: '更多工具与设置',
                                            onPressed: () => _togglePopup(
                                              _ControlPopupKind.more,
                                            ),
                                            icon: const Icon(
                                              Icons.more_vert_rounded,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),

                        // Anchored Popups via Positioned + measured button Rect (avoids RenderFollowerLayer layout errors)
                        if (activeKind != null && anchor != null)
                          () {
                            final popupWidth = switch (activeKind) {
                              _ControlPopupKind.more => 224.0,
                              _ControlPopupKind.volume => 60.0,
                              _ControlPopupKind.speed => 244.0,
                            };
                            final stackW = constraints.maxWidth;
                            final stackH = constraints.maxHeight;
                            final maxLeft = (stackW - popupWidth - 12.0)
                                .clamp(12.0, double.infinity);
                            final left = (anchor.center.dx - popupWidth / 2)
                                .clamp(12.0, maxLeft);
                            final bottom = (stackH - anchor.top + 10.0)
                                .clamp(12.0, (stackH - 12.0).clamp(12.0, double.infinity));

                            final Widget popupChild = switch (activeKind) {
                              _ControlPopupKind.more => _buildMorePopup(c, cs),
                              _ControlPopupKind.volume =>
                                _buildVolumePopup(c, cs),
                              _ControlPopupKind.speed => _SpeedRulerPopup(
                                  rate: c.rate,
                                  onChanged: (next) => c.setPlaybackRate(next),
                                  onReset: () => c.setPlaybackRate(1.0),
                                ),
                            };

                            return Positioned(
                              left: left,
                              bottom: bottom,
                              child: _wrapControlBarrier(child: popupChild),
                            );
                          }(),
                      ],
                    );
                      },
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _SpeedRulerPopup extends StatefulWidget {
  final double rate;
  final ValueChanged<double> onChanged;
  final VoidCallback onReset;

  const _SpeedRulerPopup({
    required this.rate,
    required this.onChanged,
    required this.onReset,
  });

  @override
  State<_SpeedRulerPopup> createState() => _SpeedRulerPopupState();
}

class _SpeedRulerPopupState extends State<_SpeedRulerPopup>
    with SingleTickerProviderStateMixin {
  static const int _tickCount = 70; // 0.1x .. 7.0x
  static const double _tickWidth = 12.0;
  static const double _viewportWidth = 220.0;
  static const double _maxOffset = (_tickCount - 1) * _tickWidth;

  late final AnimationController _animController;
  double _animFrom = 0.0;
  double _animTo = 0.0;
  double _scrollOffset = 0.0;
  bool _isDragging = false;
  DateTime _ignoreExternalSyncUntil = DateTime.fromMillisecondsSinceEpoch(0);

  int _lastIndex = 9;
  int? _rightDownPointer;
  Offset? _rightDownPos;

  int _rateToIndex(double r) {
    return (r * 10).round().clamp(1, _tickCount) - 1;
  }

  double _indexToRate(int idx) {
    return (idx.clamp(0, _tickCount - 1) + 1) / 10.0;
  }

  @override
  void initState() {
    super.initState();
    _lastIndex = _rateToIndex(widget.rate);
    _scrollOffset = _lastIndex * _tickWidth;
    _animFrom = _scrollOffset;
    _animTo = _scrollOffset;
    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 110),
    )..addListener(() {
        final t = Curves.easeOutCubic.transform(_animController.value);
        setState(() {
          _scrollOffset = _animFrom + (_animTo - _animFrom) * t;
        });
      });
  }

  @override
  void didUpdateWidget(covariant _SpeedRulerPopup oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_isDragging || DateTime.now().isBefore(_ignoreExternalSyncUntil)) {
      return;
    }
    final targetIdx = _rateToIndex(widget.rate);
    if (targetIdx != _lastIndex) {
      _lastIndex = targetIdx;
      _animateToIndex(targetIdx);
    }
  }

  void _animateToIndex(int idx) {
    final target = (idx * _tickWidth).clamp(0.0, _maxOffset);
    _animFrom = _scrollOffset;
    _animTo = target;
    _animController.forward(from: 0.0);
  }

  void _selectIndex(int idx, {bool isReset = false}) {
    final clamped = idx.clamp(0, _tickCount - 1);
    _ignoreExternalSyncUntil = DateTime.now().add(
      const Duration(milliseconds: 240),
    );
    if (clamped != _lastIndex || (_scrollOffset - clamped * _tickWidth).abs() > 0.1) {
      setState(() => _lastIndex = clamped);
      if (isReset) {
        widget.onReset();
      } else {
        widget.onChanged(_indexToRate(clamped));
      }
      _animateToIndex(clamped);
    }
  }

  void _stepByWheel(double delta) {
    final step = delta < 0 ? 1 : -1;
    final nextIdx = (_lastIndex + step).clamp(0, _tickCount - 1);
    if (nextIdx == _lastIndex) return;
    _selectIndex(nextIdx);
  }

  void _handleResetToOne() {
    _selectIndex(9, isReset: true);
  }

  @override
  void dispose() {
    _animController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final currentRate = _indexToRate(_lastIndex);
    final edgeSpacer = (_viewportWidth - _tickWidth) / 2;
    final totalStripWidth = edgeSpacer * 2 + _tickCount * _tickWidth;

    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (event) {
        if ((event.buttons & kSecondaryMouseButton) != 0) {
          _rightDownPointer = event.pointer;
          _rightDownPos = event.localPosition;
        }
      },
      onPointerUp: (event) {
        if (_rightDownPointer == event.pointer && _rightDownPos != null) {
          final dist = (event.localPosition - _rightDownPos!).distance;
          _rightDownPointer = null;
          if (dist <= 8.0) {
            _handleResetToOne();
          }
        }
      },
      onPointerCancel: (_) => _rightDownPointer = null,
      onPointerSignal: (event) {
        if (event is PointerScrollEvent) {
          final d = event.scrollDelta.dy != 0
              ? event.scrollDelta.dy
              : event.scrollDelta.dx;
          if (d != 0) {
            _stepByWheel(d);
          }
        }
      },
      child: Material(
        color: cs.surfaceContainerHigh.withValues(alpha: 0.96),
        elevation: 10,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: Colors.white.withValues(alpha: 0.14)),
        ),
        child: SizedBox(
          width: 244,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Center(
                  child: Text(
                    '${currentRate.toStringAsFixed(1)}x',
                    style: TextStyle(
                      color: cs.primary,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onHorizontalDragStart: (_) {
                    _isDragging = true;
                    _animController.stop();
                  },
                  onHorizontalDragUpdate: (details) {
                    final nextOffset =
                        (_scrollOffset - details.delta.dx).clamp(0.0, _maxOffset);
                    final rawIdx = (nextOffset / _tickWidth)
                        .round()
                        .clamp(0, _tickCount - 1);
                    setState(() {
                      _scrollOffset = nextOffset;
                      if (rawIdx != _lastIndex) {
                        _lastIndex = rawIdx;
                        _ignoreExternalSyncUntil = DateTime.now().add(
                          const Duration(milliseconds: 240),
                        );
                        widget.onChanged(_indexToRate(rawIdx));
                      }
                    });
                  },
                  onHorizontalDragEnd: (_) {
                    _isDragging = false;
                    _animateToIndex(_lastIndex);
                  },
                  onHorizontalDragCancel: () {
                    _isDragging = false;
                    _animateToIndex(_lastIndex);
                  },
                  child: SizedBox(
                    width: _viewportWidth,
                    height: 30,
                    child: Stack(
                      alignment: Alignment.bottomCenter,
                      children: [
                        ClipRect(
                          child: ShaderMask(
                            shaderCallback: (bounds) => const LinearGradient(
                              begin: Alignment.centerLeft,
                              end: Alignment.centerRight,
                              colors: [
                                Colors.transparent,
                                Colors.white,
                                Colors.white,
                                Colors.transparent,
                              ],
                              stops: [0.0, 0.14, 0.86, 1.0],
                            ).createShader(bounds),
                            blendMode: BlendMode.dstIn,
                            child: Stack(
                              clipBehavior: Clip.hardEdge,
                              children: [
                                Positioned(
                                  left: -_scrollOffset,
                                  top: 0,
                                  bottom: 0,
                                  width: totalStripWidth,
                                  child: Row(
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                      SizedBox(width: edgeSpacer),
                                      for (int index = 0;
                                          index < _tickCount;
                                          index++)
                                        _buildTickItem(
                                          cs: cs,
                                          index: index,
                                        ),
                                      SizedBox(width: edgeSpacer),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        Positioned(
                          bottom: 2,
                          child: IgnorePointer(
                            child: Container(
                              width: 2.5,
                              height: 24,
                              decoration: BoxDecoration(
                                color: cs.primary,
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTickItem({
    required ColorScheme cs,
    required int index,
  }) {
    final tenth = index + 1;
    final isWhole = tenth % 10 == 0;
    final isHalf = tenth % 5 == 0;
    final isSelected = index == _lastIndex;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _selectIndex(index),
      child: SizedBox(
        width: _tickWidth,
        height: 30,
        child: Align(
          alignment: Alignment.bottomCenter,
          child: Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Container(
              width: isSelected ? 2.2 : (isWhole ? 1.8 : 1.2),
              height: isWhole ? 20 : (isHalf ? 13 : 8),
              decoration: BoxDecoration(
                color: isSelected
                    ? cs.primary
                    : (isWhole
                        ? Colors.white70
                        : (isHalf ? Colors.white54 : Colors.white24)),
                borderRadius: BorderRadius.circular(1),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
