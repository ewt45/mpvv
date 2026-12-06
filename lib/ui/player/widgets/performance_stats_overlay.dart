import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import '../../../models/media_models.dart';

class PerformanceStatsOverlay extends StatelessWidget {
  final ValueListenable<bool> visibleListenable;
  final ValueListenable<PlayerPerformanceStats> statsListenable;
  final VoidCallback onClose;
  final double leftInset;
  final double topInset;

  const PerformanceStatsOverlay({
    super.key,
    required this.visibleListenable,
    required this.statsListenable,
    required this.onClose,
    this.leftInset = 0,
    this.topInset = 0,
  });

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: visibleListenable,
      builder: (context, visible, _) {
        if (!visible) return const SizedBox.shrink();

        return Positioned(
          left: 14 + leftInset,
          top: 14 + topInset,
          child: RepaintBoundary(
            child: ValueListenableBuilder<PlayerPerformanceStats>(
              valueListenable: statsListenable,
              builder: (context, stats, _) => _buildHudCard(context, stats),
            ),
          ),
        );
      },
    );
  }

  Widget _buildHudCard(BuildContext context, PlayerPerformanceStats stats) {
    final hwActive = stats.isHardwareDecoded;
    final hwRender = stats.isHardwareRendered;
    final statusColor = hwActive
        ? (hwRender ? const Color(0xFF4ADE80) : const Color(0xFFFBBF24))
        : const Color(0xFFF87171);

    final hwdecText = stats.hwdecCurrent.isEmpty
        ? '检测中... (配置: ${stats.hwdecConfigured})'
        : hwActive
            ? '${stats.hwdecCurrent} (配置: ${stats.hwdecConfigured})'
            : 'no · 软件解码 (配置: ${stats.hwdecConfigured})';

    final fpsParts = <String>[
      '解码 ${stats.decodedFps > 0 ? stats.decodedFps.toStringAsFixed(2) : '--'} fps',
      '片源 ${stats.containerFps > 0 ? stats.containerFps.toStringAsFixed(2) : '--'}',
    ];
    if (stats.displayFps > 0) {
      fpsParts.add('屏幕 ${stats.displayFps.toStringAsFixed(1)}Hz');
    }

    final totalDrops = stats.droppedFrames + stats.decoderDroppedFrames;
    final dropColor = totalDrops > 0 ? const Color(0xFFFBBF24) : Colors.white;
    final uiFrameMs = stats.uiBuildMs + stats.uiRasterMs;
    final uiColor = uiFrameMs > 16.6
        ? const Color(0xFFF87171)
        : (uiFrameMs > 10.0 ? const Color(0xFFFBBF24) : const Color(0xFF93C5FD));

    final streamDesc = [
      if (stats.width != null && stats.height != null)
        '${stats.width}×${stats.height}',
      if (stats.videoCodec.isNotEmpty) stats.videoCodec,
      if (stats.hwPixelFormat.isNotEmpty) 'hw:${stats.hwPixelFormat}',
    ].join(' · ');

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 380),
      child: Material(
        color: const Color(0xCC0D1117),
        elevation: 6,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: Colors.white.withValues(alpha: 0.16)),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 8, 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: statusColor,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 7),
                  const Text(
                    'mpv 实时性能统计 (I)',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.2,
                    ),
                  ),
                  const SizedBox(width: 10),
                  InkWell(
                    onTap: onClose,
                    borderRadius: BorderRadius.circular(10),
                    child: const Padding(
                      padding: EdgeInsets.all(2),
                      child: Icon(
                        Icons.close_rounded,
                        size: 15,
                        color: Colors.white70,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              _statRow('hwdec-current', hwdecText, valueColor: statusColor),
              _statRow(
                '渲染方式',
                '${stats.renderMethodLabel}${stats.currentVo.isNotEmpty ? ' · vo:${stats.currentVo}' : ''}',
                valueColor: hwRender
                    ? const Color(0xFF4ADE80)
                    : const Color(0xFFFBBF24),
              ),
              _statRow('实时帧率', fpsParts.join(' · ')),
              _statRow(
                '丢帧统计',
                'VO ${stats.droppedFrames} · 解码 ${stats.decoderDroppedFrames} · 延迟 ${stats.delayedFrames}',
                valueColor: dropColor,
              ),
              if (streamDesc.isNotEmpty) _statRow('视频流', streamDesc),
              _statRow(
                'UI / Raster',
                stats.uiFps > 0
                    ? '${stats.uiFps.toStringAsFixed(0)} fps · Build ${stats.uiBuildMs.toStringAsFixed(1)}ms · Raster ${stats.uiRasterMs.toStringAsFixed(1)}ms'
                    : '界面空闲 (0 repaints/s)',
                valueColor: stats.uiFps > 0 ? uiColor : Colors.white70,
              ),
              if (stats.avSyncMs != null)
                _statRow(
                  'A-V 同步',
                  '${stats.avSyncMs! >= 0 ? '+' : ''}${stats.avSyncMs!.toStringAsFixed(1)} ms',
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _statRow(
    String label,
    String value, {
    Color valueColor = Colors.white,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1.5),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 92,
            child: Text(
              label,
              style: const TextStyle(
                color: Colors.white60,
                fontSize: 11,
                fontFamily: 'monospace',
              ),
            ),
          ),
          Flexible(
            child: Text(
              value,
              style: TextStyle(
                color: valueColor,
                fontSize: 11,
                fontWeight: FontWeight.w500,
                fontFamily: 'monospace',
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
