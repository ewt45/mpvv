import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import '../controllers/player_controller.dart';
import '../models/media_models.dart';
import '../services/ffmpeg_service.dart';

class ClipExportSheet extends StatefulWidget {
  final AuraPlayerController controller;

  const ClipExportSheet({super.key, required this.controller});

  @override
  State<ClipExportSheet> createState() => _ClipExportSheetState();
}

class _ClipExportSheetState extends State<ClipExportSheet> {
  ClipExportFormat _format = ClipExportFormat.mp4Copy;
  int _fps = 15;
  int _width = 640;
  int _crf = 28;
  bool _commandExpanded = false;
  bool _copiedCommand = false;

  Future<void> _handleExport(AuraPlayerController c) async {
    await c.runClipExport(
      format: _format,
      fps: _fps,
      targetWidth: _width,
      crf: _crf,
    );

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
          await c.runClipExport(
            format: _format,
            fps: _fps,
            targetWidth: _width,
            crf: _crf,
            overrideOutputDir: chosenDir,
          );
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

  void _copyCommand(String cmd) {
    Clipboard.setData(ClipboardData(text: cmd));
    setState(() => _copiedCommand = true);
    Future.delayed(const Duration(milliseconds: 1400), () {
      if (mounted) {
        setState(() => _copiedCommand = false);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final c = widget.controller;
        final cs = Theme.of(context).colorScheme;
        final start = c.clipStart ?? Duration.zero;
        final end = c.clipEnd ?? c.position;
        final validRange = c.currentItem != null && end > start;
        final defaultDir = c.currentItem != null
            ? p.dirname(c.currentItem!.path)
            : '媒体同目录';
        final targetDir = c.customExportDir ?? defaultDir;

        final ext = _format == ClipExportFormat.gif
            ? 'gif'
            : _format == ClipExportFormat.avif
                ? 'avif'
                : 'mp4';

        final previewReq = ClipExportRequest(
          inputPath: c.currentItem?.path ?? '/path/to/video.mp4',
          outputPath: p.join(
            targetDir,
            '${c.currentItem != null ? p.basenameWithoutExtension(c.currentItem!.path) : 'output'}_clip.$ext',
          ),
          start: start,
          end: validRange ? end : start + const Duration(seconds: 5),
          format: _format,
          fps: _fps,
          targetWidth: _width,
          crf: _crf,
        );
        final commandText = FfmpegService.previewCommand(previewReq);

        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '片段切割 / 转码与动图导出',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: c.setClipPointA,
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 10,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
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
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton(
                        onPressed: c.setClipPointB,
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 10,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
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
                    const SizedBox(width: 8),
                    OutlinedButton(
                      onPressed: (c.clipStart != null || c.clipEnd != null)
                          ? c.clearClipPoints
                          : null,
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: const Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.clear_rounded, size: 16),
                          SizedBox(height: 2),
                          Text(
                            '清除',
                            style: TextStyle(fontSize: 11),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('循环播放片段区间'),
                  value: c.abLoopEnabled,
                  onChanged: (_) => c.toggleAbLoop(),
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<ClipExportFormat>(
                  initialValue: _format,
                  decoration: const InputDecoration(
                    labelText: '导出格式',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  items: const [
                    DropdownMenuItem(
                      value: ClipExportFormat.mp4Copy,
                      child: Text('无损快剪 (MP4)'),
                    ),
                    DropdownMenuItem(
                      value: ClipExportFormat.mp4Encode,
                      child: Text('转码 MP4 (H.264)'),
                    ),
                    DropdownMenuItem(
                      value: ClipExportFormat.gif,
                      child: Text('GIF 动图'),
                    ),
                    DropdownMenuItem(
                      value: ClipExportFormat.avif,
                      child: Text('AVIF 动图'),
                    ),
                  ],
                  onChanged: (v) {
                    if (v != null) {
                      setState(() => _format = v);
                    }
                  },
                ),
                if (_format != ClipExportFormat.mp4Copy) ...[
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<int>(
                          initialValue: _fps,
                          decoration: const InputDecoration(
                            labelText: '帧率 (FPS)',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                          items: const [10, 15, 24, 30]
                              .map((v) => DropdownMenuItem(
                                    value: v,
                                    child: Text('$v fps'),
                                  ))
                              .toList(),
                          onChanged: (v) => setState(() => _fps = v ?? 15),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: DropdownButtonFormField<int>(
                          initialValue: _width,
                          decoration: const InputDecoration(
                            labelText: '输出宽度',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                          items: const [
                            DropdownMenuItem(value: 0, child: Text('原画宽度')),
                            DropdownMenuItem(value: 1280, child: Text('1280px')),
                            DropdownMenuItem(value: 720, child: Text('720px')),
                            DropdownMenuItem(value: 640, child: Text('640px')),
                            DropdownMenuItem(value: 480, child: Text('480px')),
                          ],
                          onChanged: (v) => setState(() => _width = v ?? 640),
                        ),
                      ),
                    ],
                  ),
                  if (_format == ClipExportFormat.mp4Encode ||
                      _format == ClipExportFormat.avif) ...[
                    const SizedBox(height: 8),
                    Text(
                      'CRF 质量因子: $_crf (越小画质越高)',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    Slider(
                      value: _crf.toDouble(),
                      min: 18,
                      max: 42,
                      divisions: 24,
                      onChanged: (v) => setState(() => _crf = v.round()),
                    ),
                  ],
                ],
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(12),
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
                        '导出目录（默认与媒体同目录）',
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
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          OutlinedButton.icon(
                            onPressed: () => _handleOpenExportDirectory(c),
                            icon: const Icon(Icons.folder_open_outlined, size: 16),
                            label: const Text('打开导出目录'),
                            style: OutlinedButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                            ),
                          ),
                          OutlinedButton(
                            onPressed: c.pickExportDirectory,
                            style: OutlinedButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                            ),
                            child: const Text('更改'),
                          ),
                          if (c.customExportDir != null)
                            TextButton.icon(
                              onPressed: () => c.setCustomExportDir(null),
                              icon: const Icon(Icons.restore, size: 16),
                              label: const Text('恢复同目录'),
                              style: TextButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                Container(
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      InkWell(
                        onTap: () => setState(
                          () => _commandExpanded = !_commandExpanded,
                        ),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  commandText,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontFamily: 'monospace',
                                    fontSize: 11,
                                  ),
                                ),
                              ),
                              IconButton(
                                tooltip: _copiedCommand ? '已复制' : '复制 FFmpeg 命令',
                                visualDensity: VisualDensity.compact,
                                iconSize: 16,
                                onPressed: () => _copyCommand(commandText),
                                icon: Icon(
                                  _copiedCommand
                                      ? Icons.check_rounded
                                      : Icons.copy_rounded,
                                  color: _copiedCommand ? cs.primary : null,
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
                const SizedBox(height: 12),
                if (c.isExporting)
                  FilledButton.tonalIcon(
                    onPressed: c.cancelClipExport,
                    style: FilledButton.styleFrom(
                      backgroundColor: cs.errorContainer,
                      foregroundColor: cs.onErrorContainer,
                    ),
                    icon: const Icon(Icons.stop_circle_outlined),
                    label: const Text('中止导出'),
                  )
                else
                  FilledButton.icon(
                    onPressed: !validRange ? null : () => _handleExport(c),
                    icon: const Icon(Icons.movie_creation_outlined),
                    label: const Text('开始导出片段 / 动图'),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
