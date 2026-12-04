import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import '../controllers/player_controller.dart';
import '../models/media_models.dart';

enum ControlPopupKind { more, volume, speed, loopMode }

IconData iconForPlaybackLoopMode(PlaybackLoopMode mode) {
  return switch (mode) {
    PlaybackLoopMode.singleOnce => Icons.looks_one_outlined,
    PlaybackLoopMode.singleLoop => Icons.repeat_one_rounded,
    PlaybackLoopMode.queueOnce => Icons.playlist_play_rounded,
    PlaybackLoopMode.queueLoop => Icons.repeat_rounded,
    PlaybackLoopMode.queueShuffle => Icons.shuffle_rounded,
  };
}

class PlayerLoopModePopup extends StatelessWidget {
  final PlaybackLoopMode currentMode;
  final ValueChanged<PlaybackLoopMode> onSelected;

  const PlayerLoopModePopup({
    super.key,
    required this.currentMode,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dividerColor = Colors.white.withValues(alpha: 0.1);

    return Material(
      color: cs.surfaceContainerHigh.withValues(alpha: 0.96),
      elevation: 10,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: Colors.white.withValues(alpha: 0.14)),
      ),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: 192,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (int i = 0; i < PlaybackLoopMode.values.length; i++) ...[
              if (i > 0) Divider(height: 1, color: dividerColor),
              _LoopModeMenuItem(
                icon: iconForPlaybackLoopMode(PlaybackLoopMode.values[i]),
                label: PlaybackLoopMode.values[i].label,
                selected: currentMode == PlaybackLoopMode.values[i],
                cs: cs,
                onTap: () => onSelected(PlaybackLoopMode.values[i]),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _LoopModeMenuItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final ColorScheme cs;
  final VoidCallback onTap;

  const _LoopModeMenuItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.cs,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final fg = selected ? cs.primary : Colors.white;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          children: [
            Icon(icon, size: 18, color: fg),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: fg,
                  fontSize: 13,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
            ),
            if (selected) Icon(Icons.check_rounded, size: 16, color: cs.primary),
          ],
        ),
      ),
    );
  }
}

class PlayerMoreMenuPopup extends StatelessWidget {
  final AuraPlayerController controller;
  final PlayerDrawerKind? activeDrawer;
  final VoidCallback onClosePopup;
  final ValueChanged<PlayerDrawerKind> onToggleDrawer;

  const PlayerMoreMenuPopup({
    super.key,
    required this.controller,
    required this.activeDrawer,
    required this.onClosePopup,
    required this.onToggleDrawer,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dividerColor = Colors.white.withValues(alpha: 0.1);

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
              valueListenable: controller.statsOverlayVisible,
              builder: (context, statsOpen, _) => _MoreMenuItem(
                icon: Icons.analytics_outlined,
                label: '实时性能调试浮层 (I)',
                selected: statsOpen,
                cs: cs,
                onTap: () {
                  onClosePopup();
                  controller.toggleStatsOverlay();
                },
              ),
            ),
            Divider(height: 1, color: dividerColor),
            _MoreMenuItem(
              icon: Icons.picture_in_picture_alt,
              label: '画中画 (PiP)',
              selected: false,
              cs: cs,
              onTap: () {
                onClosePopup();
                controller.enterPictureInPicture();
              },
            ),
            Divider(height: 1, color: dividerColor),
            _MoreMenuItem(
              icon: Icons.content_cut,
              label: '片段剪辑',
              selected: activeDrawer == PlayerDrawerKind.clip,
              cs: cs,
              onTap: () {
                onClosePopup();
                onToggleDrawer(PlayerDrawerKind.clip);
              },
            ),
            Divider(height: 1, color: dividerColor),
            _MoreMenuItem(
              icon: Icons.settings_rounded,
              label: '应用设置',
              selected: activeDrawer == PlayerDrawerKind.settings,
              cs: cs,
              onTap: () {
                onClosePopup();
                onToggleDrawer(PlayerDrawerKind.settings);
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _MoreMenuItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final ColorScheme cs;
  final VoidCallback onTap;

  const _MoreMenuItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.cs,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final fg = selected ? cs.primary : Colors.white;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        child: Row(
          children: [
            Icon(icon, size: 18, color: fg),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: fg,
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
}

class PlayerVolumePopup extends StatefulWidget {
  final AuraPlayerController controller;

  const PlayerVolumePopup({super.key, required this.controller});

  @override
  State<PlayerVolumePopup> createState() => _PlayerVolumePopupState();
}

class _PlayerVolumePopupState extends State<PlayerVolumePopup> {
  int? _rightDownPointer;
  Offset? _rightDownPos;

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final cs = Theme.of(context).colorScheme;
    final muted = c.isMuted;
    final vol = c.volume.clamp(0.0, 150.0);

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
            c.setVolumeLevel(100.0);
          }
        }
      },
      onPointerCancel: (_) => _rightDownPointer = null,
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
}

class SpeedRulerPopup extends StatefulWidget {
  final double rate;
  final ValueChanged<double> onChanged;
  final VoidCallback onReset;

  const SpeedRulerPopup({
    super.key,
    required this.rate,
    required this.onChanged,
    required this.onReset,
  });

  @override
  State<SpeedRulerPopup> createState() => _SpeedRulerPopupState();
}

class _SpeedRulerPopupState extends State<SpeedRulerPopup>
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

  int _rateToIndex(double r) => (r * 10).round().clamp(1, _tickCount) - 1;
  double _indexToRate(int idx) => (idx.clamp(0, _tickCount - 1) + 1) / 10.0;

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
  void didUpdateWidget(covariant SpeedRulerPopup oldWidget) {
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
    _animFrom = _scrollOffset;
    _animTo = (idx * _tickWidth).clamp(0.0, _maxOffset);
    _animController.forward(from: 0.0);
  }

  void _selectIndex(int idx, {bool isReset = false}) {
    final clamped = idx.clamp(0, _tickCount - 1);
    _ignoreExternalSyncUntil =
        DateTime.now().add(const Duration(milliseconds: 240));
    if (clamped != _lastIndex ||
        (_scrollOffset - clamped * _tickWidth).abs() > 0.1) {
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
    if (nextIdx != _lastIndex) {
      _selectIndex(nextIdx);
    }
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
            _selectIndex(9, isReset: true);
          }
        }
      },
      onPointerCancel: (_) => _rightDownPointer = null,
      onPointerSignal: (event) {
        if (event is PointerScrollEvent) {
          final d = event.scrollDelta.dy != 0
              ? event.scrollDelta.dy
              : event.scrollDelta.dx;
          if (d != 0) _stepByWheel(d);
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
                Text(
                  '${currentRate.toStringAsFixed(1)}x',
                  style: TextStyle(
                    color: cs.primary,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(height: 8),
                _buildRulerStrip(cs),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildRulerStrip(ColorScheme cs) {
    const edgeSpacer = (_viewportWidth - _tickWidth) / 2;
    const totalStripWidth = edgeSpacer * 2 + _tickCount * _tickWidth;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragStart: (_) {
        _isDragging = true;
        _animController.stop();
      },
      onHorizontalDragUpdate: (details) {
        final nextOffset =
            (_scrollOffset - details.delta.dx).clamp(0.0, _maxOffset);
        final rawIdx =
            (nextOffset / _tickWidth).round().clamp(0, _tickCount - 1);
        setState(() {
          _scrollOffset = nextOffset;
          if (rawIdx != _lastIndex) {
            _lastIndex = rawIdx;
            _ignoreExternalSyncUntil =
                DateTime.now().add(const Duration(milliseconds: 240));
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
                          const SizedBox(width: edgeSpacer),
                          for (int i = 0; i < _tickCount; i++)
                            _buildTickItem(cs: cs, index: i),
                          const SizedBox(width: edgeSpacer),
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
    );
  }

  Widget _buildTickItem({required ColorScheme cs, required int index}) {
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
