import 'package:material_ui/material_ui.dart';
import '../controllers/player_controller.dart';

class PlayerSeekbar extends StatelessWidget {
  final AuraPlayerController controller;
  final VoidCallback onSeekStart;

  const PlayerSeekbar({
    super.key,
    required this.controller,
    required this.onSeekStart,
  });

  String _formatTime(Duration d) {
    final h = d.inHours;
    final m = (d.inMinutes % 60).toString().padLeft(2, '0');
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Duration>(
      valueListenable: controller.positionNotifier,
      builder: (context, pos, _) {
        final totalMs = controller.duration.inMilliseconds.clamp(1, 1 << 31);
        final posMs = pos.inMilliseconds.clamp(0, totalMs);
        final hasDuration = controller.duration.inMilliseconds > 0;
        final startFrac = (hasDuration && controller.clipStart != null)
            ? (controller.clipStart!.inMilliseconds / totalMs).clamp(0.0, 1.0)
            : null;
        final endFrac = (hasDuration && controller.clipEnd != null)
            ? (controller.clipEnd!.inMilliseconds / totalMs).clamp(0.0, 1.0)
            : null;

        return Row(
          children: [
            Text(
              _formatTime(pos),
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
            Expanded(
              child: _SeekbarTrack(
                posMs: posMs,
                totalMs: totalMs,
                startFrac: startFrac,
                endFrac: endFrac,
                onChanged: (v) {
                  onSeekStart();
                  controller.player.seek(Duration(milliseconds: v.round()));
                },
              ),
            ),
            Text(
              _formatTime(controller.duration),
              style: const TextStyle(
                color: Colors.white70,
                fontSize: 12,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _SeekbarTrack extends StatelessWidget {
  final int posMs;
  final int totalMs;
  final double? startFrac;
  final double? endFrac;
  final ValueChanged<double> onChanged;

  const _SeekbarTrack({
    required this.posMs,
    required this.totalMs,
    required this.startFrac,
    required this.endFrac,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    const trackInset = 14.0;

    return LayoutBuilder(
      builder: (context, sliderBox) {
        final trackWidth =
            (sliderBox.maxWidth - trackInset * 2).clamp(1.0, double.infinity);
        final hasRange =
            startFrac != null && endFrac != null && endFrac! > startFrac!;

        return Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.center,
          children: [
            SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 4,
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
              ),
              child: Slider(
                value: posMs.toDouble(),
                min: 0,
                max: totalMs.toDouble(),
                onChanged: onChanged,
              ),
            ),
            if (hasRange)
              Positioned(
                left: trackInset + startFrac! * trackWidth,
                width: ((endFrac! - startFrac!) * trackWidth)
                    .clamp(2.0, trackWidth),
                height: 6,
                child: IgnorePointer(
                  child: Container(
                    decoration: BoxDecoration(
                      color: Colors.amberAccent.withValues(alpha: 0.55),
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                ),
              ),
            if (startFrac != null)
              _buildMarkerBadge(
                left: trackInset + startFrac! * trackWidth - 7,
                label: 'A',
                color: Colors.cyanAccent,
              ),
            if (endFrac != null)
              _buildMarkerBadge(
                left: trackInset + endFrac! * trackWidth - 7,
                label: 'B',
                color: Colors.amberAccent,
              ),
          ],
        );
      },
    );
  }

  Widget _buildMarkerBadge({
    required double left,
    required String label,
    required Color color,
  }) {
    return Positioned(
      left: left,
      top: 2,
      child: IgnorePointer(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(4),
          ),
          child: Text(
            label,
            style: const TextStyle(
              color: Colors.black,
              fontSize: 9,
              height: 1.05,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
      ),
    );
  }
}
