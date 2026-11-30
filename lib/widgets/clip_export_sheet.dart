import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import '../controllers/player_controller.dart';
import '../models/media_models.dart';
import '../services/ffmpeg_service.dart';

class ClipExportSheet extends StatefulWidget {
  final AuraPlayerController controller;
  final VoidCallback? onStartManualCrop;

  const ClipExportSheet({
    super.key,
    required this.controller,
    this.onStartManualCrop,
  });

  @override
  State<ClipExportSheet> createState() => _ClipExportSheetState();
}

class _ClipExportSheetState extends State<ClipExportSheet> {
  static const String _losslessDisabledMsg = '该选项在 无损复制 时不可用';

  final GlobalKey<TooltipState> _losslessTooltipKey = GlobalKey<TooltipState>();

  late final TextEditingController _topCtrl;
  late final TextEditingController _bottomCtrl;
  late final TextEditingController _leftCtrl;
  late final TextEditingController _rightCtrl;
  late final TextEditingController _widthCtrl;
  late final TextEditingController _heightCtrl;

  bool _commandExpanded = false;

  @override
  void initState() {
    super.initState();
    final c = widget.controller;
    _topCtrl = TextEditingController(
      text: c.clipCrop.top > 0 ? c.clipCrop.top.toString() : '',
    );
    _bottomCtrl = TextEditingController(
      text: c.clipCrop.bottom > 0 ? c.clipCrop.bottom.toString() : '',
    );
    _leftCtrl = TextEditingController(
      text: c.clipCrop.left > 0 ? c.clipCrop.left.toString() : '',
    );
    _rightCtrl = TextEditingController(
      text: c.clipCrop.right > 0 ? c.clipCrop.right.toString() : '',
    );
    _widthCtrl = TextEditingController(
      text: c.clipTargetWidth != null ? c.clipTargetWidth.toString() : '',
    );
    _heightCtrl = TextEditingController(
      text: c.clipTargetHeight != null ? c.clipTargetHeight.toString() : '',
    );
  }

  @override
  void dispose() {
    _topCtrl.dispose();
    _bottomCtrl.dispose();
    _leftCtrl.dispose();
    _rightCtrl.dispose();
    _widthCtrl.dispose();
    _heightCtrl.dispose();
    super.dispose();
  }

  void _syncExternalValues(AuraPlayerController c) {
    _syncIntController(_topCtrl, c.clipCrop.top);
    _syncIntController(_bottomCtrl, c.clipCrop.bottom);
    _syncIntController(_leftCtrl, c.clipCrop.left);
    _syncIntController(_rightCtrl, c.clipCrop.right);
    _syncIntController(_widthCtrl, c.clipTargetWidth ?? 0);
    _syncIntController(_heightCtrl, c.clipTargetHeight ?? 0);
  }

  void _syncIntController(TextEditingController ctrl, int modelValue) {
    final currentParsed = int.tryParse(ctrl.text.trim()) ?? 0;
    if (currentParsed == modelValue) return;
    final nextText = modelValue > 0 ? modelValue.toString() : '';
    ctrl.value = TextEditingValue(
      text: nextText,
      selection: TextSelection.collapsed(offset: nextText.length),
    );
  }

  void _updateCropMargin(
    AuraPlayerController c, {
    int? top,
    int? bottom,
    int? left,
    int? right,
  }) {
    final srcW = c.videoParams.w;
    final srcH = c.videoParams.h;
    var nextTop = top ?? c.clipCrop.top;
    var nextBottom = bottom ?? c.clipCrop.bottom;
    var nextLeft = left ?? c.clipCrop.left;
    var nextRight = right ?? c.clipCrop.right;

    if (srcW != null && srcW > 16) {
      final maxTotalW = srcW - 16;
      if (left != null) {
        nextLeft = nextLeft.clamp(0, maxTotalW).toInt();
        if (nextLeft + nextRight > maxTotalW) {
          nextRight = (maxTotalW - nextLeft).clamp(0, maxTotalW).toInt();
        }
      } else if (right != null) {
        nextRight = nextRight.clamp(0, maxTotalW).toInt();
        if (nextLeft + nextRight > maxTotalW) {
          nextLeft = (maxTotalW - nextRight).clamp(0, maxTotalW).toInt();
        }
      }
    }
    if (srcH != null && srcH > 16) {
      final maxTotalH = srcH - 16;
      if (top != null) {
        nextTop = nextTop.clamp(0, maxTotalH).toInt();
        if (nextTop + nextBottom > maxTotalH) {
          nextBottom = (maxTotalH - nextTop).clamp(0, maxTotalH).toInt();
        }
      } else if (bottom != null) {
        nextBottom = nextBottom.clamp(0, maxTotalH).toInt();
        if (nextTop + nextBottom > maxTotalH) {
          nextTop = (maxTotalH - nextBottom).clamp(0, maxTotalH).toInt();
        }
      }
    }

    c.setClipCrop(
      ClipCropInsets(
        top: nextTop,
        bottom: nextBottom,
        left: nextLeft,
        right: nextRight,
      ),
    );
  }

  String _formatDescription(ClipExportFormat format) {
    return switch (format) {
      ClipExportFormat.losslessCopy =>
        '直接复制原音视频流封装为 MKV，速度极快且零画质损失；不支持修改宽高或裁剪。',
      ClipExportFormat.mp4Encode =>
        '使用 H.264 重新编码为 MP4，兼容各类设备，支持精准剪辑、画面裁剪与缩放。',
      ClipExportFormat.gif =>
        '生成调色板优化的循环 GIF 动图（无音轨），适合短片段与表情包分享。',
      ClipExportFormat.avif =>
        '基于 AV1 的高压缩动图格式（无音轨），相同画质下体积更小。',
    };
  }

  Future<void> _handleExport(AuraPlayerController c) async {
    await c.runClipExport();

    if (c.exportNeedsFolderPick && mounted) {
      final shouldPick = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('无目录写入权限'),
          content: const Text(
            '当前媒体所在目录没有写入权限，是否选择其他保存目录并继续导出？',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('选择保存目录'),
            ),
          ],
        ),
      );

      if (shouldPick == true) {
        final chosenDir = await c.pickExportDirectory();
        if (chosenDir != null && chosenDir.isNotEmpty) {
          await c.runClipExport(overrideOutputDir: chosenDir);
        }
      }
    }
  }

  Future<void> _handleOpenExportDirectory(AuraPlayerController c) async {
    final fallbackPath = await c.openExportDirectory();
    if (fallbackPath == null || !mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('导出目录路径'),
        content: SelectableText(fallbackPath),
        actions: [
          TextButton(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: fallbackPath));
              Navigator.of(ctx).pop();
            },
            child: const Text('复制路径'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('确定'),
          ),
        ],
      ),
    );
  }

  Widget _wrapLosslessDisabled({
    required bool disabled,
    required Widget child,
  }) {
    if (!disabled) return child;
    return Tooltip(
      key: _losslessTooltipKey,
      message: _losslessDisabledMsg,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _losslessTooltipKey.currentState?.ensureTooltipVisible(),
        child: AbsorbPointer(
          child: Opacity(
            opacity: 0.48,
            child: child,
          ),
        ),
      ),
    );
  }

  Widget _buildPxField({
    required TextEditingController controller,
    required String label,
    required String hintText,
    required bool enabled,
    required ValueChanged<int?> onValueChanged,
  }) {
    return TextField(
      controller: controller,
      enabled: enabled,
      keyboardType: TextInputType.number,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
      style: const TextStyle(
        fontFamily: 'monospace',
        fontSize: 13,
      ),
      decoration: InputDecoration(
        labelText: label,
        hintText: hintText,
        suffixText: 'px',
        suffixStyle: const TextStyle(fontSize: 11),
        border: const OutlineInputBorder(),
      ),
      onChanged: (raw) {
        final trimmed = raw.trim();
        onValueChanged(trimmed.isEmpty ? null : int.tryParse(trimmed));
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final c = widget.controller;
        _syncExternalValues(c);

        final cs = Theme.of(context).colorScheme;
        final isLossless = c.clipFormat == ClipExportFormat.losslessCopy;
        final start = c.clipStart ?? Duration.zero;
        final end = c.clipEnd ?? c.position;
        final validRange = c.currentItem != null && end > start;
        final defaultDir = c.currentItem != null
            ? p.dirname(c.currentItem!.path)
            : '媒体同目录';
        final targetDir = c.customExportDir ?? defaultDir;

        final ext = switch (c.clipFormat) {
          ClipExportFormat.losslessCopy => 'mkv',
          ClipExportFormat.mp4Encode => 'mp4',
          ClipExportFormat.gif => 'gif',
          ClipExportFormat.avif => 'avif',
        };

        final srcW = c.videoParams.w;
        final srcH = c.videoParams.h;
        final hasVideoSize = srcW != null && srcW > 0 && srcH != null && srcH > 0;
        final (resolvedW, resolvedH) = FfmpegService.resolveOutputDimensions(
          targetWidth: c.clipTargetWidth,
          targetHeight: c.clipTargetHeight,
          sourceWidth: srcW,
          sourceHeight: srcH,
        );

        final widthHint = c.clipTargetWidth == null &&
                c.clipTargetHeight != null &&
                resolvedW != null
            ? '自动 $resolvedW'
            : '保持不变';
        final heightHint = c.clipTargetHeight == null &&
                c.clipTargetWidth != null &&
                resolvedH != null
            ? '自动 $resolvedH'
            : '保持不变';

        final croppedSummary = (hasVideoSize && c.clipCrop.hasCrop)
            ? '${(srcW - c.clipCrop.left - c.clipCrop.right).clamp(16, srcW)}×${(srcH - c.clipCrop.top - c.clipCrop.bottom).clamp(16, srcH)}'
            : null;

        final resolvedSizeSummary = (resolvedW != null && resolvedH != null)
            ? '$resolvedW×$resolvedH'
            : null;

        final previewReq = ClipExportRequest(
          inputPath: c.currentItem?.path ?? '/path/to/video.mp4',
          outputPath: p.join(
            targetDir,
            '${c.currentItem != null ? p.basenameWithoutExtension(c.currentItem!.path) : 'output'}_clip.$ext',
          ),
          start: start,
          end: validRange ? end : start + const Duration(seconds: 5),
          format: c.clipFormat,
          targetWidth: c.clipTargetWidth,
          targetHeight: c.clipTargetHeight,
          crop: c.clipCrop,
          sourceWidth: srcW,
          sourceHeight: srcH,
          crf: c.clipCrf,
        );
        final commandText = FfmpegService.previewCommand(previewReq);

        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
                DropdownMenu<ClipExportFormat>(
                  initialSelection: c.clipFormat,
                  expandedInsets: EdgeInsets.zero,
                  selectOnly: true,
                  inputDecorationTheme: const InputDecorationTheme(
                    border: OutlineInputBorder(),
                  ),
                  dropdownMenuEntries: const [
                    DropdownMenuEntry(
                      value: ClipExportFormat.losslessCopy,
                      label: '无损复制',
                    ),
                    DropdownMenuEntry(
                      value: ClipExportFormat.mp4Encode,
                      label: '转码压缩',
                    ),
                    DropdownMenuEntry(
                      value: ClipExportFormat.gif,
                      label: 'GIF 动图',
                    ),
                    DropdownMenuEntry(
                      value: ClipExportFormat.avif,
                      label: 'AVIF 动图',
                    ),
                  ],
                  onSelected: (v) {
                    if (v != null) {
                      c.setClipFormat(v);
                    }
                  },
                ),
                const SizedBox(height: 8),
                Text(
                  _formatDescription(c.clipFormat),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: cs.onSurfaceVariant,
                        height: 1.4,
                      ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        (c.clipStart != null && c.clipEnd != null && c.clipEnd! > c.clipStart!)
                            ? '片段区间 · ${FfmpegService.formatDuration(c.clipEnd! - c.clipStart!)}'
                            : '片段区间',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context)
                            .textTheme
                            .labelLarge
                            ?.copyWith(color: cs.onSurface),
                      ),
                    ),
                    IconButton(
                      tooltip: '清除',
                      onPressed: (c.clipStart != null || c.clipEnd != null)
                          ? c.clearClipPoints
                          : null,
                      icon: const Icon(Icons.delete_outline_rounded),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: c.setClipPointA,
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 12,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '设起点 A',
                              style: TextStyle(
                                fontSize: 11,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              c.clipStart != null
                                  ? FfmpegService.formatDuration(c.clipStart!)
                                  : '未设置',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton(
                        onPressed: c.setClipPointB,
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 12,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '设终点 B',
                              style: TextStyle(
                                fontSize: 11,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              c.clipEnd != null
                                  ? FfmpegService.formatDuration(c.clipEnd!)
                                  : '未设置',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                _wrapLosslessDisabled(
                  disabled: isLossless,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              croppedSummary != null
                                  ? '画面裁剪 · $croppedSummary'
                                  : '画面裁剪',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context)
                                  .textTheme
                                  .labelLarge
                                  ?.copyWith(color: cs.onSurface),
                            ),
                          ),
                          IconButton(
                            tooltip: '手动框选裁剪区域',
                            onPressed: (!isLossless && hasVideoSize)
                                ? widget.onStartManualCrop
                                : null,
                            icon: const Icon(Icons.pan_tool_outlined),
                          ),
                          IconButton(
                            tooltip: '清除',
                            onPressed: (!isLossless && c.clipCrop.hasCrop)
                                ? () {
                                    _topCtrl.clear();
                                    _bottomCtrl.clear();
                                    _leftCtrl.clear();
                                    _rightCtrl.clear();
                                    c.clearClipCrop();
                                  }
                                : null,
                            icon: const Icon(Icons.delete_outline_rounded),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: _buildPxField(
                              controller: _topCtrl,
                              label: '上',
                              hintText: '0',
                              enabled: !isLossless,
                              onValueChanged: (v) =>
                                  _updateCropMargin(c, top: v ?? 0),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: _buildPxField(
                              controller: _bottomCtrl,
                              label: '下',
                              hintText: '0',
                              enabled: !isLossless,
                              onValueChanged: (v) =>
                                  _updateCropMargin(c, bottom: v ?? 0),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: _buildPxField(
                              controller: _leftCtrl,
                              label: '左',
                              hintText: '0',
                              enabled: !isLossless,
                              onValueChanged: (v) =>
                                  _updateCropMargin(c, left: v ?? 0),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: _buildPxField(
                              controller: _rightCtrl,
                              label: '右',
                              hintText: '0',
                              enabled: !isLossless,
                              onValueChanged: (v) =>
                                  _updateCropMargin(c, right: v ?? 0),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              resolvedSizeSummary != null
                                  ? '输出宽高 · $resolvedSizeSummary'
                                  : '输出宽高',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context)
                                  .textTheme
                                  .labelLarge
                                  ?.copyWith(color: cs.onSurface),
                            ),
                          ),
                          IconButton(
                            tooltip: '清除',
                            onPressed: (!isLossless &&
                                    (c.clipTargetWidth != null ||
                                        c.clipTargetHeight != null))
                                ? () {
                                    _widthCtrl.clear();
                                    _heightCtrl.clear();
                                    c.clearClipTargetDimensions();
                                  }
                                : null,
                            icon: const Icon(Icons.delete_outline_rounded),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: _buildPxField(
                              controller: _widthCtrl,
                              label: '宽度',
                              hintText: widthHint,
                              enabled: !isLossless,
                              onValueChanged: c.setClipTargetWidth,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: _buildPxField(
                              controller: _heightCtrl,
                              label: '高度',
                              hintText: heightHint,
                              enabled: !isLossless,
                              onValueChanged: c.setClipTargetHeight,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                if (c.clipFormat == ClipExportFormat.mp4Encode ||
                    c.clipFormat == ClipExportFormat.avif) ...[
                  const SizedBox(height: 14),
                  Text(
                    'CRF 质量因子: ${c.clipCrf} (越小画质越高)',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  Slider(
                    value: c.clipCrf.toDouble(),
                    min: 18,
                    max: 42,
                    divisions: 24,
                    onChanged: (v) => c.setClipCrf(v.round()),
                  ),
                ],
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHighest.withValues(alpha: 0.45),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.08),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        '导出目录',
                        style: Theme.of(context).textTheme.labelMedium?.copyWith(
                              color: cs.onSurfaceVariant,
                            ),
                      ),
                      const SizedBox(height: 6),
                      SelectableText(
                        targetDir,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              fontWeight: FontWeight.w500,
                              height: 1.4,
                            ),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          OutlinedButton.icon(
                            onPressed: () => _handleOpenExportDirectory(c),
                            icon: const Icon(Icons.folder_open_outlined, size: 16),
                            label: const Text('打开导出目录'),
                          ),
                          OutlinedButton(
                            onPressed: c.pickExportDirectory,
                            child: const Text('更改'),
                          ),
                          if (c.customExportDir != null)
                            TextButton.icon(
                              onPressed: () => c.setCustomExportDir(null),
                              icon: const Icon(Icons.restore, size: 16),
                              label: const Text('恢复同目录'),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Card.filled(
                  margin: EdgeInsets.zero,
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      InkWell(
                        onTap: () =>
                            setState(() => _commandExpanded = !_commandExpanded),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  '最终 ffmpeg 命令：' +
                                      (!_commandExpanded ? commandText : ''),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontFamily: 'monospace',
                                    fontSize: 11,
                                  ),
                                ),
                              ),
                              Icon(
                                _commandExpanded
                                    ? Icons.expand_less_rounded
                                    : Icons.expand_more_rounded,
                                size: 20,
                                color: cs.onSurfaceVariant,
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (_commandExpanded) ...[
                        Divider(
                          height: 1,
                          color: Colors.white.withValues(alpha: 0.08),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                          child: SelectableText(
                            commandText,
                            style: const TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 11,
                              height: 1.45,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                if (c.isExporting) ...[
                  LinearProgressIndicator(
                    value: c.exportProgress > 0 ? c.exportProgress : null,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    c.exportLog,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ] else if (c.lastExportedFile != null) ...[
                  Text(
                    '导出成功: ${c.lastExportedFile}',
                    style: TextStyle(
                      color: cs.primary,
                      fontSize: 12,
                    ),
                  ),
                ] else if (c.exportNeedsFolderPick) ...[
                  Text(
                    c.exportLog,
                    style: TextStyle(
                      color: cs.error,
                      fontSize: 12,
                    ),
                  ),
                ] else if (c.exportLog.isNotEmpty) ...[
                  Text(
                    c.exportLog,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                  ),
                ],
                const SizedBox(height: 14),
                Row(
                  children: [
                    if (c.abLoopEnabled)
                      FilledButton.tonalIcon(
                        onPressed: c.currentItem == null ? null : c.toggleAbLoop,
                        style: FilledButton.styleFrom(
                          backgroundColor: cs.primaryContainer,
                          foregroundColor: cs.onPrimaryContainer,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 12,
                          ),
                        ),
                        icon: const Icon(Icons.stop_rounded, size: 18),
                        label: const Text(
                          '预览播放',
                          maxLines: 1,
                          softWrap: false,
                        ),
                      )
                    else
                      OutlinedButton.icon(
                        onPressed: c.currentItem == null ? null : c.toggleAbLoop,
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 12,
                          ),
                        ),
                        icon: const Icon(
                          Icons.visibility_outlined,
                          size: 18,
                        ),
                        label: const Text(
                          '预览播放',
                          maxLines: 1,
                          softWrap: false,
                        ),
                      ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: c.isExporting
                          ? FilledButton.tonalIcon(
                              onPressed: c.cancelClipExport,
                              style: FilledButton.styleFrom(
                                backgroundColor: cs.errorContainer,
                                foregroundColor: cs.onErrorContainer,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 12,
                                ),
                              ),
                              icon: const Icon(
                                Icons.stop_circle_outlined,
                                size: 18,
                              ),
                              label: const Text(
                                '中止导出',
                                maxLines: 1,
                                softWrap: false,
                              ),
                            )
                          : FilledButton.icon(
                              onPressed:
                                  !validRange ? null : () => _handleExport(c),
                              style: FilledButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 12,
                                ),
                              ),
                              icon: const Icon(
                                Icons.movie_creation_outlined,
                                size: 18,
                              ),
                              label: const Text(
                                '开始导出',
                                maxLines: 1,
                                softWrap: false,
                              ),
                            ),
                    ),
                  ],
                ),
              ],
            ),
        );
      },
    );
  }
}
