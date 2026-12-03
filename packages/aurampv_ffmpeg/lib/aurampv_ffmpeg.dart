import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

import 'aurampv_ffmpeg_bindings_generated.dart' as bindings;

enum ClipExportFormat {
  losslessCopy,
  encode,
  gif,
  avif;

  int get nativeCode => switch (this) {
        ClipExportFormat.losslessCopy =>
          bindings.AurampvExportFormat.AURAMPV_FORMAT_LOSSLESS_COPY,
        ClipExportFormat.encode =>
          bindings.AurampvExportFormat.AURAMPV_FORMAT_COMPRESS,
        ClipExportFormat.gif => bindings.AurampvExportFormat.AURAMPV_FORMAT_GIF,
        ClipExportFormat.avif =>
          bindings.AurampvExportFormat.AURAMPV_FORMAT_AVIF,
      };

  String get fileExtension => switch (this) {
        ClipExportFormat.losslessCopy => 'mkv',
        ClipExportFormat.encode => 'mkv',
        ClipExportFormat.gif => 'gif',
        ClipExportFormat.avif => 'avif',
      };

  bool get supportsTransform => this != ClipExportFormat.losslessCopy;

  bool get supportsQualityTuning =>
      this == ClipExportFormat.encode || this == ClipExportFormat.avif;
}

class ClipCropInsets {
  final int top;
  final int bottom;
  final int left;
  final int right;

  const ClipCropInsets({
    this.top = 0,
    this.bottom = 0,
    this.left = 0,
    this.right = 0,
  });

  bool get isEmpty => top <= 0 && bottom <= 0 && left <= 0 && right <= 0;
  bool get hasCrop => !isEmpty;

  ClipCropInsets copyWith({
    int? top,
    int? bottom,
    int? left,
    int? right,
  }) {
    final safeTop = top ?? this.top;
    final safeBottom = bottom ?? this.bottom;
    final safeLeft = left ?? this.left;
    final safeRight = right ?? this.right;
    return ClipCropInsets(
      top: safeTop < 0 ? 0 : safeTop,
      bottom: safeBottom < 0 ? 0 : safeBottom,
      left: safeLeft < 0 ? 0 : safeLeft,
      right: safeRight < 0 ? 0 : safeRight,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ClipCropInsets &&
        other.top == top &&
        other.bottom == bottom &&
        other.left == left &&
        other.right == right;
  }

  @override
  int get hashCode => Object.hash(top, bottom, left, right);
}

class ClipExportRequest {
  final String inputPath;
  final String outputPath;
  final Duration start;
  final Duration end;
  final ClipExportFormat format;
  final int targetWidth;
  final int targetHeight;
  final ClipCropInsets crop;
  final int sourceWidth;
  final int sourceHeight;
  final int crf;
  final int preset;
  final int videoEncThreads;

  const ClipExportRequest({
    required this.inputPath,
    required this.outputPath,
    required this.start,
    required this.end,
    required this.format,
    required this.targetWidth,
    required this.targetHeight,
    this.crop = const ClipCropInsets(),
    required this.sourceWidth,
    required this.sourceHeight,
    this.crf = 28,
    this.preset = 6,
    this.videoEncThreads = 0,
  });
}

abstract final class AurampvTaskStateCode {
  static const int idle = bindings.AurampvTaskState.AURAMPV_STATE_IDLE;
  static const int running = bindings.AurampvTaskState.AURAMPV_STATE_RUNNING;
  static const int done = bindings.AurampvTaskState.AURAMPV_STATE_DONE;
  static const int cancelled =
      bindings.AurampvTaskState.AURAMPV_STATE_CANCELLED;
  static const int error = bindings.AurampvTaskState.AURAMPV_STATE_ERROR;
}

class AurampvCancelledException implements Exception {
  const AurampvCancelledException();

  @override
  String toString() => '已手动中止导出';
}

int _executeInWorkerIsolate(int taskAddress, ClipExportRequest req) {
  final taskPtr = Pointer<bindings.AurampvFfmpegTask>.fromAddress(taskAddress);
  final inputPtr = req.inputPath.toNativeUtf8();
  final outputPtr = req.outputPath.toNativeUtf8();
  final paramsPtr = calloc<bindings.AurampvClipParams>();

  try {
    paramsPtr.ref
      ..input_path = inputPtr.cast<Char>()
      ..output_path = outputPtr.cast<Char>()
      ..start_us = req.start.inMicroseconds
      ..end_us = req.end.inMicroseconds
      ..format = req.format.nativeCode
      ..target_width = req.targetWidth
      ..target_height = req.targetHeight
      ..crop_top = req.crop.top
      ..crop_bottom = req.crop.bottom
      ..crop_left = req.crop.left
      ..crop_right = req.crop.right
      ..source_width = req.sourceWidth
      ..source_height = req.sourceHeight
      ..crf = req.crf
      ..preset = req.preset
      ..video_enc_threads = req.videoEncThreads;

    return bindings.aurampv_ffmpeg_execute(taskPtr, paramsPtr);
  } finally {
    calloc.free(paramsPtr);
    calloc.free(outputPtr);
    calloc.free(inputPtr);
  }
}

Future<int> _runWorkerIsolate(int taskAddress, ClipExportRequest req) {
  return Isolate.run(() => _executeInWorkerIsolate(taskAddress, req));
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
    int Function(Pointer<bindings.AurampvFfmpegTask>, Pointer<Char>, int)
        reader,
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
    ClipExportRequest req, {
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
      final rc = await _runWorkerIsolate(task.address, req);
      pollTimer.cancel();

      final finalState = bindings.aurampv_ffmpeg_get_state(task);
      if (_cancelRequested ||
          rc == -2 ||
          finalState == AurampvTaskStateCode.cancelled) {
        await _deletePartialOutput(req.outputPath);
        throw const AurampvCancelledException();
      }

      if (rc != 0 || finalState != AurampvTaskStateCode.done) {
        await _deletePartialOutput(req.outputPath);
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

      onProgress(1.0, '导出完成: ${req.outputPath}');
    } finally {
      pollTimer.cancel();
      if (_activeTask == task) {
        _activeTask = null;
      }
      bindings.aurampv_ffmpeg_destroy_task(task);
    }
  }
}
