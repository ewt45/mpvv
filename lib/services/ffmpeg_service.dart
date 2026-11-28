import 'dart:async';
import 'dart:convert';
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
  Process? _activeLinuxProcess;
  int? _activeSessionId;
  bool _cancelRequested = false;

  static String formatDuration(Duration d) {
    final hours = d.inHours.toString().padLeft(2, '0');
    final mins = (d.inMinutes % 60).toString().padLeft(2, '0');
    final secs = (d.inSeconds % 60).toString().padLeft(2, '0');
    final ms = (d.inMilliseconds % 1000).toString().padLeft(3, '0');
    return '$hours:$mins:$secs.$ms';
  }

  static List<String> buildArguments(ClipExportRequest req) {
    final startStr = formatDuration(req.start);
    final durationMs = (req.end - req.start).inMilliseconds.clamp(100, 36000000);
    final durationStr = formatDuration(Duration(milliseconds: durationMs));

    switch (req.format) {
      case ClipExportFormat.mp4Copy:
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
        final scaleFilter = req.targetWidth > 0
            ? 'scale=${req.targetWidth}:-2:flags=lanczos'
            : 'null';
        return [
          '-y',
          '-ss',
          startStr,
          '-t',
          durationStr,
          '-i',
          req.inputPath,
          '-vf',
          scaleFilter,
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
        final width = req.targetWidth > 0 ? req.targetWidth : 480;
        final filterGraph =
            'fps=${req.fps},scale=$width:-1:flags=lanczos,split[s0][s1];[s0]palettegen=stats_mode=diff[p];[s1][p]paletteuse=dither=bayer:bayer_scale=5';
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
        final width = req.targetWidth > 0 ? req.targetWidth : 640;
        final avifFilter = 'fps=${req.fps},scale=$width:-2:flags=lanczos';
        return [
          '-y',
          '-ss',
          startStr,
          '-t',
          durationStr,
          '-i',
          req.inputPath,
          '-vf',
          avifFilter,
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
    final linuxProc = _activeLinuxProcess;
    if (linuxProc != null) {
      linuxProc.kill(ProcessSignal.sigterm);
    }
    final sessionId = _activeSessionId;
    if (Platform.isAndroid) {
      if (sessionId != null) {
        await FFmpegKit.cancel(sessionId);
      } else {
        await FFmpegKit.cancel();
      }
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
    _activeLinuxProcess = null;
    _activeSessionId = null;

    if (Platform.isLinux) {
      final check = await Process.run('which', ['ffmpeg']);
      if (check.exitCode != 0) {
        throw Exception('未检测到系统 ffmpeg，请先执行 sudo apt install ffmpeg');
      }

      final process = await Process.start('ffmpeg', args);
      _activeLinuxProcess = process;
      final stderrLines = <String>[];

      process.stderr
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((line) {
        stderrLines.add(line);
        final progress = _parseTimeProgress(line, totalMs);
        onProgress(progress ?? -1, line);
      });

      try {
        final exitCode = await process.exitCode;
        if (_cancelRequested) {
          await _deletePartialOutput(req.outputPath);
          throw const ExportCancelledException();
        }
        if (exitCode != 0) {
          throw Exception(
            'FFmpeg 导出失败 (exit $exitCode): ${stderrLines.take(5).join('\n')}',
          );
        }
        onProgress(1.0, '导出完成: ${req.outputPath}');
      } finally {
        _activeLinuxProcess = null;
      }
      return;
    }

    if (Platform.isAndroid) {
      final completer = Completer<void>();
      final commandStr = args
          .map((a) => a.contains(' ') || a.contains(';') ? '"$a"' : a)
          .join(' ');

      final session = await FFmpegKit.executeAsync(
        commandStr,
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
            if (!completer.isCompleted) {
              completer.completeError(
                Exception('FFmpegKit 导出失败: ${failLogs ?? rc?.getValue()}'),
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
      _activeSessionId = session.getSessionId();
      if (_cancelRequested && _activeSessionId != null) {
        await FFmpegKit.cancel(_activeSessionId);
      }
      return completer.future;
    }

    throw UnsupportedError('仅支持 Linux x64 与 Android 平台导出');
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
