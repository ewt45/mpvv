import 'dart:async';
import 'dart:io';
import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';
import '../models/media_models.dart';

class ExportCancelledException implements Exception {
  const ExportCancelledException();

  @override
  String toString() => '已手动中止导出';
}

class FfmpegService {
  int? _activeSessionId;
  bool _cancelRequested = false;

  static String formatDuration(Duration d) {
    final hours = d.inHours.toString().padLeft(2, '0');
    final mins = (d.inMinutes % 60).toString().padLeft(2, '0');
    final secs = (d.inSeconds % 60).toString().padLeft(2, '0');
    final ms = (d.inMilliseconds % 1000).toString().padLeft(3, '0');
    return '$hours:$mins:$secs.$ms';
  }

  static List<String> _buildTransformFilters(
    ClipExportRequest req, {
    required bool requireEven,
  }) {
    final filters = <String>[];
    var baseW = req.sourceWidth > 0 ? req.sourceWidth : 2;
    var baseH = req.sourceHeight > 0 ? req.sourceHeight : 2;

    if (req.crop.hasCrop) {
      final lr = req.crop.left + req.crop.right;
      final tb = req.crop.top + req.crop.bottom;
      final wExpr = lr > 0 ? 'iw-$lr' : 'iw';
      final hExpr = tb > 0 ? 'ih-$tb' : 'ih';
      if (requireEven) {
        final alignedW = lr > 0 ? 'trunc(($wExpr)/2)*2' : 'trunc(iw/2)*2';
        final alignedH = tb > 0 ? 'trunc(($hExpr)/2)*2' : 'trunc(ih/2)*2';
        filters.add('crop=$alignedW:$alignedH:${req.crop.left}:${req.crop.top}');
      } else {
        filters.add('crop=$wExpr:$hExpr:${req.crop.left}:${req.crop.top}');
      }
      baseW = (baseW - lr).clamp(1, baseW).toInt();
      baseH = (baseH - tb).clamp(1, baseH).toInt();
      if (requireEven) {
        if (baseW.isOdd) baseW = baseW > 2 ? baseW - 1 : 2;
        if (baseH.isOdd) baseH = baseH > 2 ? baseH - 1 : 2;
      }
    }

    var outW = req.targetWidth > 0 ? req.targetWidth : baseW;
    var outH = req.targetHeight > 0 ? req.targetHeight : baseH;
    if (requireEven) {
      if (outW.isOdd) outW = outW > 2 ? outW - 1 : 2;
      if (outH.isOdd) outH = outH > 2 ? outH - 1 : 2;
    }

    if (outW != baseW || outH != baseH) {
      filters.add('scale=$outW:$outH:flags=lanczos');
    }

    return filters;
  }

  static List<String> buildArguments(ClipExportRequest req) {
    final startStr = formatDuration(req.start);
    final durationMs = (req.end - req.start).inMilliseconds.clamp(100, 36000000);
    final durationStr = formatDuration(Duration(milliseconds: durationMs));

    switch (req.format) {
      case ClipExportFormat.losslessCopy:
        return [
          '-y',
          '-ss',
          startStr,
          '-i',
          req.inputPath,
          '-t',
          durationStr,
          '-c',
          'copy',
          '-avoid_negative_ts',
          'make_zero',
          req.outputPath,
        ];
      case ClipExportFormat.mp4Encode:
        final filters = _buildTransformFilters(req, requireEven: false);
        return [
          '-y',
          '-ss',
          startStr,
          '-t',
          durationStr,
          '-i',
          req.inputPath,
          if (filters.isNotEmpty) ...['-vf', filters.join(',')],
          '-c:v',
          'libx264',
          '-preset',
          'medium',
          '-crf',
          req.crf.toString(),
          '-c:a',
          'aac',
          '-b:a',
          '192k',
          req.outputPath,
        ];
      case ClipExportFormat.gif:
        final filters = _buildTransformFilters(req, requireEven: false);
        final prefix = filters.isNotEmpty ? '${filters.join(',')},' : '';
        final filterGraph =
            '${prefix}split[s0][s1];[s0]palettegen=stats_mode=diff[p];[s1][p]paletteuse=dither=bayer:bayer_scale=5';
        return [
          '-y',
          '-ss',
          startStr,
          '-t',
          durationStr,
          '-i',
          req.inputPath,
          '-vf',
          filterGraph,
          '-loop',
          '0',
          req.outputPath,
        ];
      case ClipExportFormat.avif:
        final filters = _buildTransformFilters(req, requireEven: false);
        return [
          '-y',
          '-ss',
          startStr,
          '-t',
          durationStr,
          '-i',
          req.inputPath,
          if (filters.isNotEmpty) ...['-vf', filters.join(',')],
          '-c:v',
          'libsvtav1',
          '-crf',
          req.crf.toString(),
          '-preset',
          '6',
          '-pix_fmt',
          'yuv420p',
          '-an',
          '-f',
          'avif',
          req.outputPath,
        ];
    }
  }

  static String previewCommand(ClipExportRequest req) {
    final args = buildArguments(req)
        .map((a) => a.contains(' ') || a.contains(';') ? '"$a"' : a)
        .join(' ');
    return 'ffmpeg $args';
  }

  Future<void> cancelExport() async {
    _cancelRequested = true;
    final sessionId = _activeSessionId;
    if (sessionId != null) {
      await FFmpegKit.cancel(sessionId);
    } else {
      stderr.writeln("没有 sessionId, 无法停止 ffmpeg");
    }
  }

  Future<void> _deletePartialOutput(String outputPath) async {
    try {
      final f = File(outputPath);
      if (await f.exists()) {
        await f.delete();
      }
    } catch (_) {}
  }

  Future<void> exportClip(
    ClipExportRequest req, {
    required void Function(double progress, String logLine) onProgress,
  }) async {
    final totalMs = (req.end - req.start).inMilliseconds.clamp(100, 36000000);
    final args = buildArguments(req);
    _cancelRequested = false;
    _activeSessionId = null;

    final completer = Completer<void>();

    final session = await FFmpegKit.executeWithArgumentsAsync(
      args,
      (completedSession) async {
        final rc = await completedSession.getReturnCode();
        _activeSessionId = null;
        if (_cancelRequested || ReturnCode.isCancel(rc)) {
          await _deletePartialOutput(req.outputPath);
          if (!completer.isCompleted) {
            completer.completeError(const ExportCancelledException());
          }
          return;
        }
        if (ReturnCode.isSuccess(rc)) {
          onProgress(1.0, '导出完成: ${req.outputPath}');
          if (!completer.isCompleted) {
            completer.complete();
          }
        } else {
          final failLogs = await completedSession.getFailStackTrace();
          final String? rawLogs =
              (failLogs == null || failLogs.isEmpty)
                  ? await completedSession.getLogsAsString()
                  : failLogs;
          final errorDetail =
              (rawLogs != null && rawLogs.isNotEmpty)
                  ? rawLogs
                  : '${rc?.getValue()}';
          if (!completer.isCompleted) {
            completer.completeError(
              Exception('FFmpegKit 导出失败: $errorDetail'),
            );
          }
        }
      },
      (log) {
        final msg = log.getMessage();
        final progress = _parseTimeProgress(msg, totalMs);
        onProgress(progress ?? -1, msg);
      },
      (statistics) {
        final timeMs = statistics.getTime();
        if (timeMs > 0) {
          onProgress((timeMs / totalMs).clamp(0.0, 0.99), '编码中...');
        }
      },
    );

    if (!completer.isCompleted) {
      _activeSessionId = session.getSessionId();
      if (_cancelRequested && _activeSessionId != null) {
        await FFmpegKit.cancel(_activeSessionId);
      }
    }

    return completer.future;
  }

  double? _parseTimeProgress(String line, int totalMs) {
    final match = RegExp(r'time=(\d{2}):(\d{2}):(\d{2})\.(\d{2})').firstMatch(line);
    if (match == null) return null;
    final h = int.parse(match.group(1)!);
    final m = int.parse(match.group(2)!);
    final s = int.parse(match.group(3)!);
    final cs = int.parse(match.group(4)!);
    final currentMs = ((h * 3600 + m * 60 + s) * 1000) + cs * 10;
    return (currentMs / totalMs).clamp(0.0, 0.99);
  }
}
