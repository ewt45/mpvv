import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

import 'aurampv_ffmpeg_bindings_generated.dart' as bindings;

abstract final class AurampvExportFormatCode {
  static const int losslessCopy =
      bindings.AurampvExportFormat.AURAMPV_FORMAT_LOSSLESS_COPY;
  static const int compress =
      bindings.AurampvExportFormat.AURAMPV_FORMAT_COMPRESS;
  static const int gif = bindings.AurampvExportFormat.AURAMPV_FORMAT_GIF;
  static const int avif = bindings.AurampvExportFormat.AURAMPV_FORMAT_AVIF;
}

abstract final class AurampvTaskStateCode {
  static const int idle = bindings.AurampvTaskState.AURAMPV_STATE_IDLE;
  static const int running = bindings.AurampvTaskState.AURAMPV_STATE_RUNNING;
  static const int done = bindings.AurampvTaskState.AURAMPV_STATE_DONE;
  static const int cancelled =
      bindings.AurampvTaskState.AURAMPV_STATE_CANCELLED;
  static const int error = bindings.AurampvTaskState.AURAMPV_STATE_ERROR;
}

class AurampvClipJob {
  final String inputPath;
  final String outputPath;
  final int startUs;
  final int endUs;
  final int formatCode;
  final int targetWidth;
  final int targetHeight;
  final int cropTop;
  final int cropBottom;
  final int cropLeft;
  final int cropRight;
  final int sourceWidth;
  final int sourceHeight;
  final int crf;
  final int preset;
  final int videoEncThreads;

  const AurampvClipJob({
    required this.inputPath,
    required this.outputPath,
    required this.startUs,
    required this.endUs,
    required this.formatCode,
    required this.targetWidth,
    required this.targetHeight,
    required this.cropTop,
    required this.cropBottom,
    required this.cropLeft,
    required this.cropRight,
    required this.sourceWidth,
    required this.sourceHeight,
    required this.crf,
    this.preset = 6,
    this.videoEncThreads = 0,
  });
}

class AurampvCancelledException implements Exception {
  const AurampvCancelledException();

  @override
  String toString() => '已手动中止导出';
}

int _executeInWorkerIsolate(int taskAddress, AurampvClipJob job) {
  final taskPtr = Pointer<bindings.AurampvFfmpegTask>.fromAddress(taskAddress);
  final inputPtr = job.inputPath.toNativeUtf8();
  final outputPtr = job.outputPath.toNativeUtf8();
  final paramsPtr = calloc<bindings.AurampvClipParams>();

  try {
    paramsPtr.ref
      ..input_path = inputPtr.cast<Char>()
      ..output_path = outputPtr.cast<Char>()
      ..start_us = job.startUs
      ..end_us = job.endUs
      ..format = job.formatCode
      ..target_width = job.targetWidth
      ..target_height = job.targetHeight
      ..crop_top = job.cropTop
      ..crop_bottom = job.cropBottom
      ..crop_left = job.cropLeft
      ..crop_right = job.cropRight
      ..source_width = job.sourceWidth
      ..source_height = job.sourceHeight
      ..crf = job.crf
      ..preset = job.preset
      ..video_enc_threads = job.videoEncThreads;

    return bindings.aurampv_ffmpeg_execute(taskPtr, paramsPtr);
  } finally {
    calloc.free(paramsPtr);
    calloc.free(outputPtr);
    calloc.free(inputPtr);
  }
}

Future<int> _runWorkerIsolate(int taskAddress, AurampvClipJob job) {
  return Isolate.run(() => _executeInWorkerIsolate(taskAddress, job));
}

class AurampvFfmpeg {
  Pointer<bindings.AurampvFfmpegTask>? _activeTask;
  bool _cancelRequested = false;

  static String licenseSummary() {
    try {
      final ptr = bindings.aurampv_ffmpeg_license_summary();
      if (ptr != nullptr) {
        return ptr.cast<Utf8>().toDartString();
      }
    } catch (_) {}
    return 'FFmpeg (LGPL-2.1+ / LGPL-3.0) + SVT-AV1 (BSD-3-Clause Clear) + dav1d (BSD-2-Clause) + zlib';
  }

  Future<void> cancelExport() async {
    _cancelRequested = true;
    final task = _activeTask;
    if (task != null && task != nullptr) {
      bindings.aurampv_ffmpeg_cancel(task);
    }
  }

  Future<void> _deletePartialOutput(String outputPath) async {
    try {
      final file = File(outputPath);
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {}
  }

  String _readTaskString(
    int Function(Pointer<bindings.AurampvFfmpegTask>, Pointer<Char>, int) reader,
    Pointer<bindings.AurampvFfmpegTask> task,
    int capacity,
  ) {
    final buf = calloc<Char>(capacity);
    try {
      final len = reader(task, buf, capacity);
      if (len <= 0) return '';
      return buf.cast<Utf8>().toDartString(length: len);
    } finally {
      calloc.free(buf);
    }
  }

  Future<void> exportClip(
    AurampvClipJob job, {
    required void Function(double progress, String logLine) onProgress,
  }) async {
    final task = bindings.aurampv_ffmpeg_create_task();
    if (task == nullptr) {
      throw Exception('创建原生 FFmpeg FFI 任务失败');
    }

    _activeTask = task;
    _cancelRequested = false;

    String lastEmittedLog = '';
    int lastEmittedPerMille = -1;

    final pollTimer = Timer.periodic(const Duration(milliseconds: 80), (_) {
      if (task == nullptr) return;
      final perMille = bindings.aurampv_ffmpeg_get_progress_per_mille(task);
      final logLine = _readTaskString(
        bindings.aurampv_ffmpeg_copy_last_log,
        task,
        512,
      );
      if (perMille != lastEmittedPerMille || logLine != lastEmittedLog) {
        lastEmittedPerMille = perMille;
        lastEmittedLog = logLine;
        onProgress(
          (perMille / 1000.0).clamp(0.0, 0.99),
          logLine.isNotEmpty ? logLine : '正在处理...',
        );
      }
    });

    try {
      final rc = await _runWorkerIsolate(task.address, job);
      pollTimer.cancel();

      final finalState = bindings.aurampv_ffmpeg_get_state(task);
      if (_cancelRequested ||
          rc == -2 ||
          finalState == AurampvTaskStateCode.cancelled) {
        await _deletePartialOutput(job.outputPath);
        throw const AurampvCancelledException();
      }

      if (rc != 0 || finalState != AurampvTaskStateCode.done) {
        await _deletePartialOutput(job.outputPath);
        final errDetail = _readTaskString(
          bindings.aurampv_ffmpeg_copy_error,
          task,
          1024,
        );
        throw Exception(
          errDetail.isNotEmpty
              ? 'FFmpeg FFI 导出失败: $errDetail'
              : 'FFmpeg FFI 导出失败 (code=$rc, state=$finalState)',
        );
      }

      onProgress(1.0, '导出完成: ${job.outputPath}');
    } finally {
      pollTimer.cancel();
      if (_activeTask == task) {
        _activeTask = null;
      }
      bindings.aurampv_ffmpeg_destroy_task(task);
    }
  }
}
