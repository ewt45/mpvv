import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import '../../../models/media_models.dart';

class DanmakuOverlay extends StatefulWidget {
  final List<DanmakuComment> comments;
  final ValueListenable<Duration> positionListenable;
  final DanmakuConfig config;

  const DanmakuOverlay({
    super.key,
    required this.comments,
    required this.positionListenable,
    required this.config,
  });

  @override
  State<DanmakuOverlay> createState() => _DanmakuOverlayState();
}

class _DanmakuOverlayState extends State<DanmakuOverlay> {
  final Map<int, TextPainter> _painterCache = {};

  @override
  void didUpdateWidget(covariant DanmakuOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.comments, widget.comments) ||
        oldWidget.comments.length != widget.comments.length ||
        oldWidget.config.fontSize != widget.config.fontSize ||
        oldWidget.config.opacity != widget.config.opacity ||
        (!widget.config.enabled && oldWidget.config.enabled)) {
      _clearCache();
    }
  }

  void _clearCache() {
    for (final tp in _painterCache.values) {
      tp.dispose();
    }
    _painterCache.clear();
  }

  @override
  void dispose() {
    _clearCache();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.config.enabled || widget.comments.isEmpty) {
      return const SizedBox.shrink();
    }

    return IgnorePointer(
      child: RepaintBoundary(
        child: CustomPaint(
          painter: _DanmakuPainter(
            comments: widget.comments,
            positionListenable: widget.positionListenable,
            config: widget.config,
            painterCache: _painterCache,
          ),
          size: Size.infinite,
        ),
      ),
    );
  }
}

class _DanmakuPainter extends CustomPainter {
  static const int _maxCacheEntries = 500;

  final List<DanmakuComment> comments;
  final ValueListenable<Duration> positionListenable;
  final DanmakuConfig config;
  final Map<int, TextPainter> painterCache;

  _DanmakuPainter({
    required this.comments,
    required this.positionListenable,
    required this.config,
    required this.painterCache,
  }) : super(repaint: positionListenable);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0 || comments.isEmpty) return;

    final currentSec =
        (positionListenable.value.inMilliseconds / 1000.0) +
            config.timeOffsetSec;
    final scrollLifeSec = 7.0 / config.speedMultiplier;
    const fixedLifeSec = 4.0;
    final lineHeight = config.fontSize * 1.38;
    final maxAreaHeight = size.height * config.areaRatio;
    final laneCount = (maxAreaHeight / lineHeight).floor().clamp(1, 24);

    // Binary search first visible candidate window
    final windowStart = currentSec - scrollLifeSec;
    int low = 0;
    int high = comments.length - 1;
    while (low < high) {
      final mid = (low + high) >> 1;
      if (comments[mid].timeSec < windowStart) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }

    final laneOccupiedUntil = List<double>.filled(laneCount, -1e9);
    final topLanes = List<bool>.filled(laneCount, false);
    final bottomLanes = List<bool>.filled(laneCount, false);

    for (int i = low; i < comments.length; i++) {
      final c = comments[i];
      if (c.timeSec > currentSec) break;

      final age = currentSec - c.timeSec;
      if (age < 0) continue;

      if (c.mode == DanmakuMode.scroll) {
        if (age > scrollLifeSec) continue;
        final textPainter = _getOrLayoutTextPainter(i, c);
        final textWidth = textPainter.width;
        final progress = age / scrollLifeSec;
        final x = size.width - progress * (size.width + textWidth);

        int chosenLane = -1;
        for (int l = 0; l < laneCount; l++) {
          if (laneOccupiedUntil[l] < x + textWidth * 0.1) {
            chosenLane = l;
            break;
          }
        }
        if (chosenLane == -1) chosenLane = i % laneCount;
        laneOccupiedUntil[chosenLane] = x + textWidth + 24;

        final y = chosenLane * lineHeight + 8;
        textPainter.paint(canvas, Offset(x, y));
      } else if (c.mode == DanmakuMode.top) {
        if (age > fixedLifeSec) continue;
        final lane = topLanes.indexWhere((used) => !used);
        if (lane == -1) continue;
        topLanes[lane] = true;
        final textPainter = _getOrLayoutTextPainter(i, c);
        final x = (size.width - textPainter.width) / 2;
        final y = lane * lineHeight + 12;
        textPainter.paint(canvas, Offset(x, y));
      } else {
        if (age > fixedLifeSec) continue;
        final lane = bottomLanes.indexWhere((used) => !used);
        if (lane == -1) continue;
        bottomLanes[lane] = true;
        final textPainter = _getOrLayoutTextPainter(i, c);
        final x = (size.width - textPainter.width) / 2;
        final y = size.height - (lane + 1) * lineHeight - 16;
        textPainter.paint(canvas, Offset(x, y));
      }
    }
  }

  TextPainter _getOrLayoutTextPainter(int index, DanmakuComment comment) {
    final existing = painterCache[index];
    if (existing != null) return existing;

    if (painterCache.length >= _maxCacheEntries) {
      final oldestKey = painterCache.keys.first;
      painterCache.remove(oldestKey)?.dispose();
    }

    final baseColor =
        Color(comment.colorValue).withValues(alpha: config.opacity);
    final tp = TextPainter(
      text: TextSpan(
        text: comment.text,
        style: TextStyle(
          fontSize: config.fontSize,
          fontWeight: FontWeight.w600,
          color: baseColor,
          shadows: [
            ui.Shadow(
              offset: const Offset(1, 1),
              blurRadius: 3,
              color: Colors.black.withValues(alpha: config.opacity * 0.9),
            ),
          ],
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    );
    tp.layout();
    painterCache[index] = tp;
    return tp;
  }

  @override
  bool shouldRepaint(covariant _DanmakuPainter oldDelegate) {
    return !identical(oldDelegate.comments, comments) ||
        oldDelegate.config != config ||
        oldDelegate.positionListenable != positionListenable;
  }
}
