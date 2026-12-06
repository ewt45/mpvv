import 'dart:math' as math;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../../../models/media_models.dart';

enum _CropDragMode {
  none,
  drawNew,
  move,
  topLeft,
  topRight,
  bottomLeft,
  bottomRight,
  left,
  right,
  top,
  bottom,
}

class VideoCropOverlay extends StatefulWidget {
  final int sourceWidth;
  final int sourceHeight;
  final ClipCropInsets crop;
  final bool interactive;
  final ValueChanged<ClipCropInsets> onCropChanged;
  final VoidCallback onFinishSelection;

  const VideoCropOverlay({
    super.key,
    required this.sourceWidth,
    required this.sourceHeight,
    required this.crop,
    required this.interactive,
    required this.onCropChanged,
    required this.onFinishSelection,
  });

  @override
  State<VideoCropOverlay> createState() => _VideoCropOverlayState();
}

class _VideoCropOverlayState extends State<VideoCropOverlay> {
  _CropDragMode _dragMode = _CropDragMode.none;
  Rect? _dragStartRect;
  Offset? _dragStartPos;
  Rect? _activeDraftRect;
  bool _hasActiveRect = false;

  @override
  void initState() {
    super.initState();
    _hasActiveRect = widget.crop.hasCrop;
  }

  @override
  void didUpdateWidget(covariant VideoCropOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.interactive && widget.interactive) {
      _dragMode = _CropDragMode.none;
      _activeDraftRect = null;
      _hasActiveRect = widget.crop.hasCrop;
    } else if (widget.crop.hasCrop && _dragMode == _CropDragMode.none) {
      _hasActiveRect = true;
    } else if (!widget.crop.hasCrop && _dragMode == _CropDragMode.none) {
      _hasActiveRect = false;
    }
  }

  Rect _cropToStageRect(double videoW, double videoH, double scale) {
    final maxLeft = math.max(0, widget.sourceWidth - 16);
    final leftPx = widget.crop.left.clamp(0, maxLeft).toInt();
    final maxRight = math.max(0, widget.sourceWidth - leftPx - 16);
    final rightPx = widget.crop.right.clamp(0, maxRight).toInt();

    final maxTop = math.max(0, widget.sourceHeight - 16);
    final topPx = widget.crop.top.clamp(0, maxTop).toInt();
    final maxBottom = math.max(0, widget.sourceHeight - topPx - 16);
    final bottomPx = widget.crop.bottom.clamp(0, maxBottom).toInt();

    return Rect.fromLTRB(
      leftPx * scale,
      topPx * scale,
      videoW - rightPx * scale,
      videoH - bottomPx * scale,
    );
  }

  ClipCropInsets _stageRectToCrop(Rect rect, double videoW, double videoH, double scale) {
    final leftPx = (rect.left / scale)
        .round()
        .clamp(0, math.max(0, widget.sourceWidth - 16))
        .toInt();
    final topPx = (rect.top / scale)
        .round()
        .clamp(0, math.max(0, widget.sourceHeight - 16))
        .toInt();
    final rightPx = ((videoW - rect.right) / scale)
        .round()
        .clamp(0, math.max(0, widget.sourceWidth - leftPx - 16))
        .toInt();
    final bottomPx = ((videoH - rect.bottom) / scale)
        .round()
        .clamp(0, math.max(0, widget.sourceHeight - topPx - 16))
        .toInt();
    return ClipCropInsets(
      top: topPx,
      bottom: bottomPx,
      left: leftPx,
      right: rightPx,
    );
  }

  _CropDragMode _hitTestDragMode(Offset pos, Rect rect) {
    const cornerRadius = 22.0;
    const edgeBand = 16.0;

    if ((pos - rect.topLeft).distance <= cornerRadius) {
      return _CropDragMode.topLeft;
    }
    if ((pos - rect.topRight).distance <= cornerRadius) {
      return _CropDragMode.topRight;
    }
    if ((pos - rect.bottomLeft).distance <= cornerRadius) {
      return _CropDragMode.bottomLeft;
    }
    if ((pos - rect.bottomRight).distance <= cornerRadius) {
      return _CropDragMode.bottomRight;
    }

    if ((pos.dx - rect.left).abs() <= edgeBand &&
        pos.dy >= rect.top - edgeBand &&
        pos.dy <= rect.bottom + edgeBand) {
      return _CropDragMode.left;
    }
    if ((pos.dx - rect.right).abs() <= edgeBand &&
        pos.dy >= rect.top - edgeBand &&
        pos.dy <= rect.bottom + edgeBand) {
      return _CropDragMode.right;
    }
    if ((pos.dy - rect.top).abs() <= edgeBand &&
        pos.dx >= rect.left - edgeBand &&
        pos.dx <= rect.right + edgeBand) {
      return _CropDragMode.top;
    }
    if ((pos.dy - rect.bottom).abs() <= edgeBand &&
        pos.dx >= rect.left - edgeBand &&
        pos.dx <= rect.right + edgeBand) {
      return _CropDragMode.bottom;
    }

    if (rect.contains(pos)) {
      return _CropDragMode.move;
    }
    return _CropDragMode.drawNew;
  }

  void _handlePanStart(
    DragStartDetails details,
    double videoW,
    double videoH,
    double scale,
  ) {
    final pos = Offset(
      details.localPosition.dx.clamp(0.0, videoW),
      details.localPosition.dy.clamp(0.0, videoH),
    );
    final currentRect = _hasActiveRect
        ? (_activeDraftRect ?? _cropToStageRect(videoW, videoH, scale))
        : null;

    final mode = currentRect != null
        ? _hitTestDragMode(pos, currentRect)
        : _CropDragMode.drawNew;

    setState(() {
      _dragMode = mode;
      _dragStartPos = pos;
      _dragStartRect = currentRect;
      if (mode == _CropDragMode.drawNew) {
        _activeDraftRect = Rect.fromPoints(pos, pos);
      } else {
        _activeDraftRect = currentRect;
      }
    });
  }

  void _handlePanUpdate(
    DragUpdateDetails details,
    double videoW,
    double videoH,
    double scale,
  ) {
    if (_dragMode == _CropDragMode.none || _dragStartPos == null) return;
    final pos = Offset(
      details.localPosition.dx.clamp(0.0, videoW),
      details.localPosition.dy.clamp(0.0, videoH),
    );
    final minBoxW = math.min(videoW, math.max(16.0, 16.0 * scale));
    final minBoxH = math.min(videoH, math.max(16.0, 16.0 * scale));

    late final Rect nextRect;
    if (_dragMode == _CropDragMode.drawNew) {
      final raw = Rect.fromPoints(_dragStartPos!, pos);
      nextRect = Rect.fromLTRB(
        raw.left.clamp(0.0, videoW),
        raw.top.clamp(0.0, videoH),
        raw.right.clamp(0.0, videoW),
        raw.bottom.clamp(0.0, videoH),
      );
      setState(() {
        _activeDraftRect = nextRect;
        if (nextRect.width >= minBoxW && nextRect.height >= minBoxH) {
          _hasActiveRect = true;
        }
      });
      if (nextRect.width >= minBoxW && nextRect.height >= minBoxH) {
        widget.onCropChanged(_stageRectToCrop(nextRect, videoW, videoH, scale));
      }
      return;
    }

    final base = _dragStartRect;
    if (base == null) return;
    final dx = pos.dx - _dragStartPos!.dx;
    final dy = pos.dy - _dragStartPos!.dy;

    var l = base.left;
    var t = base.top;
    var r = base.right;
    var b = base.bottom;

    switch (_dragMode) {
      case _CropDragMode.move:
        final clampedDx = dx.clamp(-base.left, videoW - base.right);
        final clampedDy = dy.clamp(-base.top, videoH - base.bottom);
        l = base.left + clampedDx;
        r = base.right + clampedDx;
        t = base.top + clampedDy;
        b = base.bottom + clampedDy;
      case _CropDragMode.left:
        l = (base.left + dx).clamp(0.0, r - minBoxW);
      case _CropDragMode.right:
        r = (base.right + dx).clamp(l + minBoxW, videoW);
      case _CropDragMode.top:
        t = (base.top + dy).clamp(0.0, b - minBoxH);
      case _CropDragMode.bottom:
        b = (base.bottom + dy).clamp(t + minBoxH, videoH);
      case _CropDragMode.topLeft:
        l = (base.left + dx).clamp(0.0, r - minBoxW);
        t = (base.top + dy).clamp(0.0, b - minBoxH);
      case _CropDragMode.topRight:
        r = (base.right + dx).clamp(l + minBoxW, videoW);
        t = (base.top + dy).clamp(0.0, b - minBoxH);
      case _CropDragMode.bottomLeft:
        l = (base.left + dx).clamp(0.0, r - minBoxW);
        b = (base.bottom + dy).clamp(t + minBoxH, videoH);
      case _CropDragMode.bottomRight:
        r = (base.right + dx).clamp(l + minBoxW, videoW);
        b = (base.bottom + dy).clamp(t + minBoxH, videoH);
      case _CropDragMode.none:
      case _CropDragMode.drawNew:
        break;
    }

    nextRect = Rect.fromLTRB(l, t, r, b);
    setState(() {
      _activeDraftRect = nextRect;
      _hasActiveRect = true;
    });
    widget.onCropChanged(_stageRectToCrop(nextRect, videoW, videoH, scale));
  }

  void _handlePanEnd(double videoW, double videoH, double scale) {
    final draft = _activeDraftRect;
    final minBoxW = math.min(videoW, math.max(16.0, 16.0 * scale));
    final minBoxH = math.min(videoH, math.max(16.0, 16.0 * scale));
    if (_dragMode == _CropDragMode.drawNew &&
        (draft == null || draft.width < minBoxW || draft.height < minBoxH)) {
      setState(() {
        _dragMode = _CropDragMode.none;
        _activeDraftRect = null;
        _hasActiveRect = widget.crop.hasCrop;
      });
      return;
    }
    setState(() {
      _dragMode = _CropDragMode.none;
      _activeDraftRect = null;
      _hasActiveRect = widget.crop.hasCrop ||
          (draft != null && draft.width >= minBoxW && draft.height >= minBoxH);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (widget.sourceWidth <= 0 || widget.sourceHeight <= 0) {
      return const SizedBox.shrink();
    }
    final cs = Theme.of(context).colorScheme;

    return LayoutBuilder(
      builder: (context, constraints) {
        final scale = math.min(
          constraints.maxWidth / widget.sourceWidth,
          constraints.maxHeight / widget.sourceHeight,
        );
        if (!scale.isFinite || scale <= 0) {
          return const SizedBox.shrink();
        }
        final videoW = widget.sourceWidth * scale;
        final videoH = widget.sourceHeight * scale;

        final displayRect = _hasActiveRect
            ? (_activeDraftRect ?? _cropToStageRect(videoW, videoH, scale))
            : null;
        final showDoneInCenter = widget.interactive &&
            displayRect != null &&
            _dragMode != _CropDragMode.drawNew &&
            displayRect.width >= 20 &&
            displayRect.height >= 20;

        final croppedPxW = displayRect != null
            ? (displayRect.width / scale)
                .round()
                .clamp(1, widget.sourceWidth)
                .toInt()
            : widget.sourceWidth;
        final croppedPxH = displayRect != null
            ? (displayRect.height / scale)
                .round()
                .clamp(1, widget.sourceHeight)
                .toInt()
            : widget.sourceHeight;

        final overlayBody = Center(
          child: SizedBox(
            width: videoW,
            height: videoH,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(
                  child: CustomPaint(
                    painter: _CropMaskPainter(
                      cropRect: displayRect,
                      interactive: widget.interactive,
                      accentColor: cs.primary,
                    ),
                  ),
                ),
                if (widget.interactive)
                  Positioned.fill(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onPanStart: (d) =>
                          _handlePanStart(d, videoW, videoH, scale),
                      onPanUpdate: (d) =>
                          _handlePanUpdate(d, videoW, videoH, scale),
                      onPanEnd: (_) => _handlePanEnd(videoW, videoH, scale),
                      onPanCancel: () => _handlePanEnd(videoW, videoH, scale),
                      child: const SizedBox.expand(),
                    ),
                  ),
                if (widget.interactive && displayRect == null)
                  Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.72),
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.25),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Text(
                            '在画面上拖拽框选裁剪区域',
                            style: TextStyle(color: Colors.white, fontSize: 13),
                          ),
                          const SizedBox(width: 8),
                          TextButton(
                            onPressed: widget.onFinishSelection,
                            child: const Text('取消'),
                          ),
                        ],
                      ),
                    ),
                  ),
                if (widget.interactive && displayRect != null)
                  Positioned(
                    left: displayRect.left,
                    top: math.max(6.0, displayRect.top - 28),
                    child: IgnorePointer(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.75),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          '${croppedPxW}×$croppedPxH px',
                          style: const TextStyle(
                            color: Colors.white,
                            fontFamily: 'monospace',
                            fontSize: 11,
                          ),
                        ),
                      ),
                    ),
                  ),
                if (showDoneInCenter)
                  Positioned(
                    left: (displayRect.center.dx - 44)
                        .clamp(4.0, math.max(4.0, videoW - 92))
                        .toDouble(),
                    top: (displayRect.center.dy - 20)
                        .clamp(4.0, math.max(4.0, videoH - 44))
                        .toDouble(),
                    child: FilledButton.icon(
                      onPressed: widget.onFinishSelection,
                      style: FilledButton.styleFrom(
                        elevation: 6,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                      ),
                      icon: const Icon(Icons.check_rounded, size: 18),
                      label: const Text('完成'),
                    ),
                  ),
              ],
            ),
          ),
        );

        if (!widget.interactive) {
          return IgnorePointer(child: overlayBody);
        }

        return Focus(
          autofocus: true,
          onKeyEvent: (node, event) {
            if (event is KeyDownEvent &&
                event.logicalKey == LogicalKeyboardKey.escape) {
              widget.onFinishSelection();
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: overlayBody,
        );
      },
    );
  }
}

class _CropMaskPainter extends CustomPainter {
  final Rect? cropRect;
  final bool interactive;
  final Color accentColor;

  const _CropMaskPainter({
    required this.cropRect,
    required this.interactive,
    required this.accentColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final fullRect = Offset.zero & size;
    final maskPaint = Paint()
      ..color = Colors.black.withValues(alpha: interactive ? 0.62 : 0.56);

    final rect = cropRect;
    if (rect == null) {
      if (interactive) {
        canvas.drawRect(fullRect, maskPaint);
      }
      return;
    }

    final maskPath = Path.combine(
      PathOperation.difference,
      Path()..addRect(fullRect),
      Path()..addRect(rect),
    );
    canvas.drawPath(maskPath, maskPaint);

    // Outer dark hairline + crisp inner white border for legibility on bright/dark video
    canvas.drawRect(
      rect,
      Paint()
        ..color = Colors.black.withValues(alpha: 0.45)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.0,
    );
    canvas.drawRect(
      rect,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.92)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );

    if (interactive) {
      final handleFill = Paint()..color = Colors.white;
      final handleStroke = Paint()
        ..color = accentColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0;

      final corners = [
        rect.topLeft,
        rect.topRight,
        rect.bottomLeft,
        rect.bottomRight,
      ];
      for (final pt in corners) {
        canvas.drawCircle(pt, 6.0, handleFill);
        canvas.drawCircle(pt, 6.0, handleStroke);
      }

      final edgeCenters = [
        rect.topCenter,
        rect.bottomCenter,
        rect.centerLeft,
        rect.centerRight,
      ];
      for (final pt in edgeCenters) {
        canvas.drawCircle(pt, 4.5, handleFill);
        canvas.drawCircle(pt, 4.5, handleStroke);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _CropMaskPainter oldDelegate) {
    return oldDelegate.cropRect != cropRect ||
        oldDelegate.interactive != interactive ||
        oldDelegate.accentColor != accentColor;
  }
}
