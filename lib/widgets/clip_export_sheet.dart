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
  static const List<int> _widthPresets = [3840, 1920, 1280, 640];
  static const List<int> _heightPresets = [2160, 1080, 720, 480];

  final GlobalKey<TooltipState> _losslessTooltipKey = GlobalKey<TooltipState>();

  late final TextEditingController _topCtrl;
  late final TextEditingController _bottomCtrl;
  late final TextEditingController _leftCtrl;
  late final TextEditingController _rightCtrl;
  late final TextEditingController _widthCtrl;
  late final TextEditingController _heightCtrl;

  bool _commandExpanded = false;
  bool _copiedExportLog = false;
  bool _suppressWidthListener = false;
  bool _suppressHeightListener = false;
  bool _widthValid = false;
  bool _heightValid = false;
  int? _lastSyncedWidth;
  int? _lastSyncedHeight;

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
    final initW = c.clipTargetWidth ?? c.videoParams.w;
    final initH = c.clipTargetHeight ?? c.videoParams.h;
    _lastSyncedWidth = initW;
    _lastSyncedHeight = initH;
    _widthCtrl = TextEditingController(
      text: (initW != null && initW > 0) ? initW.toString() : '',
    );
    _heightCtrl = TextEditingController(
      text: (initH != null && initH > 0) ? initH.toString() : '',
    );
    _widthValid = _isPositiveIntText(_widthCtrl);
    _heightValid = _isPositiveIntText(_heightCtrl);
    _widthCtrl.addListener(_onWidthTextChanged);
    _heightCtrl.addListener(_onHeightTextChanged);
  }

  @override
  void dispose() {
    _widthCtrl.removeListener(_onWidthTextChanged);
    _heightCtrl.removeListener(_onHeightTextChanged);
    _topCtrl.dispose();
    _bottomCtrl.dispose();
    _leftCtrl.dispose();
    _rightCtrl.dispose();
    _widthCtrl.dispose();
    _heightCtrl.dispose();
    super.dispose();
  }

  void _setControllerText(TextEditingController ctrl, String text) {
    if (ctrl.text == text) return;
    ctrl.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  void _setDimensionTextSilently(
    TextEditingController ctrl,
    String text, {
    required bool isWidth,
  }) {
    if (ctrl.text == text) return;
    if (isWidth) {
      _suppressWidthListener = true;
    } else {
      _suppressHeightListener = true;
    }
    try {
      ctrl.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
    } finally {
      if (isWidth) {
        _suppressWidthListener = false;
      } else {
        _suppressHeightListener = false;
      }
    }
  }

  double? _computeCurrentRatio(AuraPlayerController c) {
    final w = c.clipTargetWidth ?? c.videoParams.w;
    final h = c.clipTargetHeight ?? c.videoParams.h;
    if (w != null && w > 0 && h != null && h > 0) {
      return w / h;
    }
    return null;
  }

  bool _isPositiveIntText(TextEditingController ctrl) {
    final v = int.tryParse(ctrl.text.trim());
    return v != null && v > 0;
  }

  void _refreshDimensionValidity({bool rebuild = true}) {
    final nextW = _isPositiveIntText(_widthCtrl);
    final nextH = _isPositiveIntText(_heightCtrl);
    if (nextW != _widthValid || nextH != _heightValid) {
      _widthValid = nextW;
      _heightValid = nextH;
      if (rebuild && mounted) {
        setState(() {});
      }
    }
  }

  void _onWidthTextChanged() {
    if (_suppressWidthListener) return;
    final raw = _widthCtrl.text;
    final digits = raw.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits != raw) {
      _setDimensionTextSilently(_widthCtrl, digits, isWidth: true);
    }
    final parsed = digits.isEmpty ? null : int.tryParse(digits);
    final c = widget.controller;
    if (parsed != null && parsed > 0 && parsed != c.clipTargetWidth) {
      _applyWidthChange(c, parsed);
    }
    _refreshDimensionValidity();
  }

  void _onHeightTextChanged() {
    if (_suppressHeightListener) return;
    final raw = _heightCtrl.text;
    final digits = raw.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits != raw) {
      _setDimensionTextSilently(_heightCtrl, digits, isWidth: false);
    }
    final parsed = digits.isEmpty ? null : int.tryParse(digits);
    final c = widget.controller;
    if (parsed != null && parsed > 0 && parsed != c.clipTargetHeight) {
      _applyHeightChange(c, parsed);
    }
    _refreshDimensionValidity();
  }

  void _applyWidthChange(AuraPlayerController c, int newWidth) {
    if (newWidth <= 0) return;
    final ratio = _computeCurrentRatio(c);
    if (c.clipAspectLinked && ratio != null && ratio > 0) {
      final newHeight = (newWidth / ratio).round().clamp(1, 16384).toInt();
      _lastSyncedWidth = newWidth;
      _lastSyncedHeight = newHeight;
      _setDimensionTextSilently(
        _heightCtrl,
        newHeight.toString(),
        isWidth: false,
      );
      c.setClipTargetDimensions(newWidth, newHeight);
    } else {
      _lastSyncedWidth = newWidth;
      c.setClipTargetWidth(newWidth);
    }
  }

  void _applyHeightChange(AuraPlayerController c, int newHeight) {
    if (newHeight <= 0) return;
    final ratio = _computeCurrentRatio(c);
    if (c.clipAspectLinked && ratio != null && ratio > 0) {
      final newWidth = (newHeight * ratio).round().clamp(1, 16384).toInt();
      _lastSyncedWidth = newWidth;
      _lastSyncedHeight = newHeight;
      _setDimensionTextSilently(
        _widthCtrl,
        newWidth.toString(),
        isWidth: true,
      );
      c.setClipTargetDimensions(newWidth, newHeight);
    } else {
      _lastSyncedHeight = newHeight;
      c.setClipTargetHeight(newHeight);
    }
  }

  void _onWidthPresetSelected(AuraPlayerController c, int? selected) {
    if (selected == null || selected <= 0) return;
    _applyWidthChange(c, selected);
    _setDimensionTextSilently(_widthCtrl, selected.toString(), isWidth: true);
    _refreshDimensionValidity();
  }

  void _onHeightPresetSelected(AuraPlayerController c, int? selected) {
    if (selected == null || selected <= 0) return;
    _applyHeightChange(c, selected);
    _setDimensionTextSilently(_heightCtrl, selected.toString(), isWidth: false);
    _refreshDimensionValidity();
  }

  void _syncExternalValues(AuraPlayerController c) {
    _syncIntController(_topCtrl, c.clipCrop.top);
    _syncIntController(_bottomCtrl, c.clipCrop.bottom);
    _syncIntController(_leftCtrl, c.clipCrop.left);
    _syncIntController(_rightCtrl, c.clipCrop.right);
    _syncDimensionController(
      _widthCtrl,
      c.clipTargetWidth ?? c.videoParams.w,
      isWidth: true,
    );
    _syncDimensionController(
      _heightCtrl,
      c.clipTargetHeight ?? c.videoParams.h,
      isWidth: false,
    );
  }

  void _syncIntController(TextEditingController ctrl, int modelValue) {
    final currentParsed = int.tryParse(ctrl.text.trim()) ?? 0;
    if (currentParsed == modelValue) return;
    final nextText = modelValue > 0 ? modelValue.toString() : '';
    _setControllerText(ctrl, nextText);
  }

  void _syncDimensionController(
    TextEditingController ctrl,
    int? modelValue, {
    required bool isWidth,
  }) {
    final lastSynced = isWidth ? _lastSyncedWidth : _lastSyncedHeight;
    if (modelValue == lastSynced) return;
    if (isWidth) {
      _lastSyncedWidth = modelValue;
    } else {
      _lastSyncedHeight = modelValue;
    }
    final targetText = (modelValue != null && modelValue > 0)
        ? modelValue.toString()
        : '';
    _setDimensionTextSilently(ctrl, targetText, isWidth: isWidth);
    _refreshDimensionValidity(rebuild: false);
  }

  void _updateCropMargin(
    AuraPlayerController c, {
    int? top,
    int? bottom,
    int? left,
    int? right,
  }) {
    final nextTop = (top ?? c.clipCrop.top).clamp(0, 1000000).toInt();
    final nextBottom = (bottom ?? c.clipCrop.bottom).clamp(0, 1000000).toInt();
    final nextLeft = (left ?? c.clipCrop.left).clamp(0, 1000000).toInt();
    final nextRight = (right ?? c.clipCrop.right).clamp(0, 1000000).toInt();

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
      ClipExportFormat.encode =>
        '仅使用 AV1 (libsvtav1) 重新编码压缩视频轨，音频、字幕等其余轨道直接复制并统一封装为 MKV，支持精准剪辑、画面裁剪与缩放。',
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

  Future<void> _copyExportLog(String text) async {
    if (text.trim().isEmpty) return;
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    setState(() => _copiedExportLog = true);
    Future<void>.delayed(const Duration(milliseconds: 1400), () {
      if (mounted) {
        setState(() => _copiedExportLog = false);
      }
    });
  }

  Widget _buildExportLogRow(
    BuildContext context, {
    required String text,
    Color? textColor,
  }) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.08),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 4),
              child: SelectableText(
                text,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: textColor ?? cs.onSurfaceVariant,
                      fontSize: 12,
                      height: 1.4,
                    ),
              ),
            ),
          ),
          const SizedBox(width: 4),
          TextButton.icon(
            onPressed: () => _copyExportLog(text),
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            icon: Icon(
              _copiedExportLog ? Icons.check_rounded : Icons.copy_rounded,
              size: 14,
              color: _copiedExportLog ? cs.primary : cs.onSurfaceVariant,
            ),
            label: Text(
              _copiedExportLog ? '已复制' : '复制',
              style: TextStyle(
                fontSize: 11,
                color: _copiedExportLog ? cs.primary : cs.onSurfaceVariant,
              ),
            ),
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

  Widget _buildCropField({
    required TextEditingController controller,
    required String label,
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
        hintText: '0',
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 10,
          vertical: 14,
        ),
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
        final validRange = c.currentItem != null &&
            c.clipStart != null &&
            c.clipEnd != null &&
            c.clipEnd! > c.clipStart!;
        final defaultDir = c.currentItem != null
            ? p.dirname(c.currentItem!.path)
            : '媒体同目录';
        final targetDir = c.customExportDir ?? defaultDir;

        final ext = switch (c.clipFormat) {
          ClipExportFormat.losslessCopy => 'mkv',
          ClipExportFormat.encode => 'mkv',
          ClipExportFormat.gif => 'gif',
          ClipExportFormat.avif => 'avif',
        };

        final srcW = c.videoParams.w;
        final srcH = c.videoParams.h;
        final hasValidVideoTrack =
            c.tracks.video.any((t) => t.id != 'auto' && t.id != 'no') &&
                c.currentTrack.video.id != 'no';
        String? unavailableReason;
        if (c.currentItem == null) {
          unavailableReason = '当前未加载媒体文件';
        } else if (c.currentItem!.kind == MediaKind.audio) {
          unavailableReason = '当前为纯音频文件，不包含视频轨';
        } else if (srcW == null || srcW <= 0 || srcH == null || srcH <= 0) {
          unavailableReason = hasValidVideoTrack
              ? '视频轨画面尺寸尚未解析完成'
              : '未检测到可用的视频轨';
        }

        if (unavailableReason != null ||
            srcW == null ||
            srcW <= 0 ||
            srcH == null ||
            srcH <= 0) {
          final reason = unavailableReason ?? '无法获取视频画面尺寸';
          return Padding(
            padding: const EdgeInsets.all(24),
            child: Center(
              child: Text(
                '无法进行操作\n原因：$reason',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
              ),
            ),
          );
        }

        final targetW = (c.clipTargetWidth != null && c.clipTargetWidth! > 0)
            ? c.clipTargetWidth!
            : srcW;
        final targetH = (c.clipTargetHeight != null && c.clipTargetHeight! > 0)
            ? c.clipTargetHeight!
            : srcH;
        final isOriginalDimensions = targetW == srcW && targetH == srcH;

        final remainingCropW = srcW - c.clipCrop.left - c.clipCrop.right;
        final remainingCropH = srcH - c.clipCrop.top - c.clipCrop.bottom;
        final validCrop = remainingCropW > 0 && remainingCropH > 0;
        final validDimensions = _widthValid && _heightValid;
        final isExportValid =
            validRange && (isLossless || (validDimensions && validCrop));

        final croppedSummary = c.clipCrop.hasCrop
            ? (validCrop ? '${remainingCropW}×$remainingCropH' : '尺寸无效')
            : null;

        final String? commandText = isExportValid
            ? FfmpegService.previewCommand(
                ClipExportRequest(
                  inputPath: c.currentItem!.path,
                  outputPath: p.join(
                    targetDir,
                    '${p.basenameWithoutExtension(c.currentItem!.path)}_clip.$ext',
                  ),
                  start: c.clipStart!,
                  end: c.clipEnd!,
                  format: c.clipFormat,
                  targetWidth: targetW,
                  targetHeight: targetH,
                  crop: c.clipCrop,
                  sourceWidth: srcW,
                  sourceHeight: srcH,
                  crf: c.clipCrf,
                  preset: c.clipPreset,
                  videoEncThreads: c.clipVideoEncThreads,
                ),
              )
            : null;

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
                      value: ClipExportFormat.encode,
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
                              !validDimensions
                                  ? '输出宽高'
                                  : isOriginalDimensions
                                      ? '输出宽高 · 保持不变'
                                      : '输出宽高 · $targetW×$targetH (px)',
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
                                    (!validDimensions ||
                                        c.clipTargetWidth != srcW ||
                                        c.clipTargetHeight != srcH))
                                ? () {
                                    _lastSyncedWidth = srcW;
                                    _lastSyncedHeight = srcH;
                                    _setDimensionTextSilently(
                                      _widthCtrl,
                                      srcW.toString(),
                                      isWidth: true,
                                    );
                                    _setDimensionTextSilently(
                                      _heightCtrl,
                                      srcH.toString(),
                                      isWidth: false,
                                    );
                                    _refreshDimensionValidity(rebuild: false);
                                    c.clearClipTargetDimensions();
                                  }
                                : null,
                            icon: const Icon(Icons.delete_outline_rounded),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Expanded(
                            child: DropdownMenu<int>(
                              controller: _widthCtrl,
                              enabled: !isLossless,
                              expandedInsets: EdgeInsets.zero,
                              requestFocusOnTap: true,
                              enableFilter: false,
                              label: const Text('宽'),
                              textStyle: const TextStyle(
                                fontSize: 12,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                              keyboardType: TextInputType.number,
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly,
                              ],
                              dropdownMenuEntries: [
                                DropdownMenuEntry<int>(
                                  value: srcW,
                                  label: srcW.toString() + '（保持不变）',
                                ),
                                for (final preset in _widthPresets)
                                  if (preset != srcW)
                                    DropdownMenuEntry<int>(
                                      value: preset,
                                      label: preset.toString(),
                                    ),
                              ],
                              onSelected: (selected) =>
                                  _onWidthPresetSelected(c, selected),
                            ),
                          ),
                          const SizedBox(width: 2),
                          IconButton(
                            tooltip: c.clipAspectLinked ? '断开宽高比例链接' : '链接宽高比例',
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(
                              minWidth: 32,
                              minHeight: 36,
                            ),
                            onPressed: isLossless
                                ? null
                                : () =>
                                    c.setClipAspectLinked(!c.clipAspectLinked),
                            icon: Icon(
                              c.clipAspectLinked
                                  ? Icons.link_rounded
                                  : Icons.link_off_rounded,
                              size: 20,
                              color: c.clipAspectLinked
                                  ? cs.primary
                                  : cs.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(width: 2),
                          Expanded(
                            child: DropdownMenu<int>(
                              controller: _heightCtrl,
                              enabled: !isLossless,
                              expandedInsets: EdgeInsets.zero,
                              requestFocusOnTap: true,
                              enableFilter: false,
                              label: const Text('高'),
                              textStyle: const TextStyle(
                                fontSize: 12,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                              keyboardType: TextInputType.number,
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly,
                              ],
                              dropdownMenuEntries: [
                                DropdownMenuEntry<int>(
                                  value: srcH,
                                  label: srcH.toString() + '（保持不变）',
                                ),
                                for (final preset in _heightPresets)
                                  if (preset != srcH)
                                    DropdownMenuEntry<int>(
                                      value: preset,
                                      label: preset.toString(),
                                    ),
                              ],
                              onSelected: (selected) =>
                                  _onHeightPresetSelected(c, selected),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      InkWell(
                        borderRadius: BorderRadius.circular(8),
                        onTap: isLossless
                            ? null
                            : () => c.setClipMoreOptionsExpanded(
                                  !c.clipMoreOptionsExpanded,
                                ),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: 48),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 10),
                            child: Row(
                              children: [
                                const SizedBox(width: 24),
                                Expanded(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment: CrossAxisAlignment.center,
                                    children: [
                                      Text(
                                        '更多选项',
                                        textAlign: TextAlign.center,
                                        style: Theme.of(context).textTheme.labelLarge?.copyWith(color: cs.onSurface),
                                      ),
                                      if (!c.clipMoreOptionsExpanded || isLossless) ...[
                                        const SizedBox(height: 2),
                                        Text(
                                          '画面裁剪，导出质量等',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          textAlign: TextAlign.center,
                                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                                color: cs.onSurfaceVariant,
                                                fontSize: 11,
                                              ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                                SizedBox(
                                  width: 24,
                                  child: Align(
                                    alignment: Alignment.centerRight,
                                    child: Icon(
                                      (!isLossless && c.clipMoreOptionsExpanded)
                                          ? Icons.expand_less_rounded
                                          : Icons.expand_more_rounded,
                                      size: 20,
                                      color: cs.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      if (!isLossless && c.clipMoreOptionsExpanded) ...[
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                croppedSummary != null
                                    ? '画面裁剪 · $croppedSummary (px)'
                                    : '画面裁剪 (px)',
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
                              onPressed: widget.onStartManualCrop,
                              icon: const Icon(Icons.pan_tool_outlined),
                            ),
                            IconButton(
                              tooltip: '清除',
                              onPressed: c.clipCrop.hasCrop
                                  ? () {
                                      _topCtrl.clear();
                                      _bottomCtrl.clear();
                                      _leftCtrl.clear();
                                      _rightCtrl.clear();
                                      c.clearClipCrop();
                                    }
                                  : null,
                              icon: const Icon(
                                Icons.delete_outline_rounded,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        LayoutBuilder(
                          builder: (context, constraints) {
                            final topField = _buildCropField(
                              controller: _topCtrl,
                              label: '上',
                              enabled: true,
                              onValueChanged: (v) =>
                                  _updateCropMargin(c, top: v ?? 0),
                            );
                            final bottomField = _buildCropField(
                              controller: _bottomCtrl,
                              label: '下',
                              enabled: true,
                              onValueChanged: (v) =>
                                  _updateCropMargin(c, bottom: v ?? 0),
                            );
                            final leftField = _buildCropField(
                              controller: _leftCtrl,
                              label: '左',
                              enabled: true,
                              onValueChanged: (v) =>
                                  _updateCropMargin(c, left: v ?? 0),
                            );
                            final rightField = _buildCropField(
                              controller: _rightCtrl,
                              label: '右',
                              enabled: true,
                              onValueChanged: (v) =>
                                  _updateCropMargin(c, right: v ?? 0),
                            );

                            if (constraints.maxWidth >= 320) {
                              return Row(
                                children: [
                                  Expanded(child: topField),
                                  const SizedBox(width: 8),
                                  Expanded(child: bottomField),
                                  const SizedBox(width: 8),
                                  Expanded(child: leftField),
                                  const SizedBox(width: 8),
                                  Expanded(child: rightField),
                                ],
                              );
                            }
                            return Column(
                              children: [
                                Row(
                                  children: [
                                    Expanded(child: topField),
                                    const SizedBox(width: 10),
                                    Expanded(child: bottomField),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                Row(
                                  children: [
                                    Expanded(child: leftField),
                                    const SizedBox(width: 10),
                                    Expanded(child: rightField),
                                  ],
                                ),
                              ],
                            );
                          },
                        ),
                        if (c.clipFormat == ClipExportFormat.encode ||
                            c.clipFormat == ClipExportFormat.avif) ...[
                          const SizedBox(height: 14),
                          Text(
                            'CRF 质量因子: ${c.clipCrf} (越小画质越高)',
                            style: Theme.of(context)
                                .textTheme
                                .labelLarge
                                ?.copyWith(color: cs.onSurface),
                          ),
                          Slider(
                            value: c.clipCrf.toDouble(),
                            min: 18,
                            max: 42,
                            divisions: 24,
                            onChanged: (v) => c.setClipCrf(v.round()),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Preset 编码预设: ${c.clipPreset} (越大越快/更省资源)',
                            style: Theme.of(context)
                                .textTheme
                                .labelLarge
                                ?.copyWith(color: cs.onSurface),
                          ),
                          Slider(
                            value: c.clipPreset.toDouble(),
                            min: 4,
                            max: 10,
                            divisions: 6,
                            onChanged: (v) => c.setClipPreset(v.round()),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            '视频编码核心数',
                            style: Theme.of(context)
                                .textTheme
                                .labelLarge
                                ?.copyWith(color: cs.onSurface),
                          ),
                          const SizedBox(height: 8),
                          DropdownMenu<int>(
                            key: ValueKey(
                              'enc_threads_${c.clipVideoEncThreads}_${c.maxVideoEncThreads}',
                            ),
                            initialSelection: c.clipVideoEncThreads,
                            expandedInsets: EdgeInsets.zero,
                            selectOnly: true,
                            inputDecorationTheme: const InputDecorationTheme(
                              border: OutlineInputBorder(),
                            ),
                            dropdownMenuEntries: [
                              for (int i = 1; i <= c.maxVideoEncThreads; i++)
                                DropdownMenuEntry<int>(
                                  value: i,
                                  label: i == c.defaultVideoEncThreads
                                      ? '$i 核（默认 · 一半核心）'
                                      : '$i 核',
                                ),
                              DropdownMenuEntry<int>(
                                value: 0,
                                label:
                                    '不限制（自动全部 ${c.maxVideoEncThreads} 核）',
                              ),
                            ],
                            onSelected: (v) {
                              if (v != null) {
                                c.setClipVideoEncThreads(v);
                              }
                            },
                          ),
                          const SizedBox(height: 6),
                          Text(
                            '视频解码核心数采用 FFmpeg 默认值；限制编码核心数可缓解导出卡顿',
                            style: Theme.of(context)
                                .textTheme
                                .bodySmall
                                ?.copyWith(
                                  color: cs.onSurfaceVariant,
                                  fontSize: 11,
                                ),
                          ),
                        ],
                      ],
                    ],
                  ),
                ),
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
                                      (!_commandExpanded
                                          ? (commandText ?? '参数未就绪')
                                          : ''),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontFamily: 'monospace',
                                    fontSize: 11,
                                    color: commandText == null
                                        ? cs.onSurfaceVariant
                                        : null,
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
                            commandText ?? '参数未就绪，请先设置有效的导出选项。',
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 11,
                              height: 1.45,
                              color: commandText == null
                                  ? cs.onSurfaceVariant
                                  : null,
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
                  if (c.exportLog.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    _buildExportLogRow(
                      context,
                      text: c.exportLog,
                      textColor: cs.onSurface,
                    ),
                  ],
                ] else if (c.lastExportedFile != null) ...[
                  _buildExportLogRow(
                    context,
                    text: '导出成功: ${c.lastExportedFile}',
                    textColor: cs.primary,
                  ),
                ] else if (c.exportNeedsFolderPick) ...[
                  _buildExportLogRow(
                    context,
                    text: c.exportLog,
                    textColor: cs.error,
                  ),
                ] else if (c.exportLog.isNotEmpty) ...[
                  _buildExportLogRow(
                    context,
                    text: c.exportLog,
                    textColor: c.exportLog.startsWith('导出错误')
                        ? cs.error
                        : cs.onSurfaceVariant,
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
                        ),
                        icon: const Icon(Icons.stop_rounded),
                        label: const Text(
                          '预览播放',
                          maxLines: 1,
                          softWrap: false,
                        ),
                      )
                    else
                      OutlinedButton.icon(
                        onPressed: c.currentItem == null ? null : c.toggleAbLoop,
                        icon: const Icon(Icons.visibility_outlined),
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
                              ),
                              icon: const Icon(Icons.stop_circle_outlined),
                              label: const Text(
                                '中止导出',
                                maxLines: 1,
                                softWrap: false,
                              ),
                            )
                          : FilledButton.icon(
                              onPressed:
                                  !isExportValid ? null : () => _handleExport(c),
                              icon: const Icon(Icons.movie_creation_outlined),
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
