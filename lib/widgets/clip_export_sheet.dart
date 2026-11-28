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
  ClipExportFormat _format = ClipExportFormat.gif;
  int _fps = 15;
  int _width = 640;
  int _crf = 28;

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

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final c = widget.controller;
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
                      child: OutlinedButton.icon(
                        onPressed: c.setClipPointA,
                        icon: const Icon(Icons.first_page),
                        label: Text(
                          '设起点 A (${FfmpegService.formatDuration(start)})',
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: c.setClipPointB,
                        icon: const Icon(Icons.last_page),
                        label: c.clipEnd != null
                            ? Text(
                                '设终点 B (${FfmpegService.formatDuration(c.clipEnd!)})',
                              )
                            : ValueListenableBuilder<Duration>(
                                valueListenable: c.positionNotifier,
                                builder: (context, pos, _) => Text(
                                  '设终点 B (${FfmpegService.formatDuration(pos)})',
                                ),
                              ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  dense: true,
                  title: const Text('A-B 区间循环预览'),
                  value: c.abLoopEnabled,
                  onChanged: (_) => c.toggleAbLoop(),
                ),
                const SizedBox(height: 8),
                SegmentedButton<ClipExportFormat>(
                  segments: const [
                    ButtonSegment(
                      value: ClipExportFormat.mp4Copy,
                      label: Text('无损快剪'),
                    ),
                    ButtonSegment(
                      value: ClipExportFormat.mp4Encode,
                      label: Text('转码 MP4'),
                    ),
                    ButtonSegment(
                      value: ClipExportFormat.gif,
                      label: Text('GIF 动图'),
                    ),
                    ButtonSegment(
                      value: ClipExportFormat.avif,
                      label: Text('AVIF 动图'),
                    ),
                  ],
                  selected: {_format},
                  onSelectionChanged: (s) => setState(() => _format = s.first),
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
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('导出目录（默认与媒体同目录）'),
                  subtitle: Text(
                    targetDir,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (c.customExportDir != null)
                        IconButton(
                          tooltip: '恢复默认同目录',
                          onPressed: () => c.setCustomExportDir(null),
                          icon: const Icon(Icons.restore, size: 18),
                        ),
                      TextButton(
                        onPressed: c.pickExportDirectory,
                        child: const Text('更改'),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: SelectableText(
                    FfmpegService.previewCommand(previewReq),
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 11,
                    ),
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
                      color: Theme.of(context).colorScheme.primary,
                      fontSize: 12,
                    ),
                  ),
                ] else if (c.exportNeedsFolderPick) ...[
                  Text(
                    c.exportLog,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                      fontSize: 12,
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: (!validRange || c.isExporting)
                      ? null
                      : () => _handleExport(c),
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
