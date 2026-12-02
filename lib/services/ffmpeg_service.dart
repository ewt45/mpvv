import 'dart:async';
import 'package:aurampv_ffmpeg/aurampv_ffmpeg.dart';
import '../models/media_models.dart';

class ExportCancelledException implements Exception {
  const ExportCancelledException();

  @override
  String toString() => '已手动中止导出';
}

class FfmpegService {
  final AurampvFfmpeg _ffi = AurampvFfmpeg();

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
      case ClipExportFormat.encode:
        final filters = _buildTransformFilters(req, requireEven: false);
        return [
          '-y',
          '-ss',
          startStr,
          '-t',
          durationStr,
          '-i',
          req.inputPath,
          '-map',
          '0',
          if (filters.isNotEmpty) ...['-vf', filters.join(',')],
          '-c',
          'copy',
          '-c:v:0',
          'libsvtav1',
          '-preset',
          req.preset.toString(),
          '-crf',
          req.crf.toString(),
          if (req.videoEncThreads > 0) ...[
            '-svtav1-params',
            'lp=${req.videoEncThreads}',
          ],
          '-pix_fmt',
          'yuv420p',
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
          req.preset.toString(),
          if (req.videoEncThreads > 0) ...[
            '-svtav1-params',
            'lp=${req.videoEncThreads}',
          ],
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

  static int _mapFormatCode(ClipExportFormat format) {
    return switch (format) {
      ClipExportFormat.losslessCopy => AurampvExportFormatCode.losslessCopy,
      ClipExportFormat.encode => AurampvExportFormatCode.compress,
      ClipExportFormat.gif => AurampvExportFormatCode.gif,
      ClipExportFormat.avif => AurampvExportFormatCode.avif,
    };
  }

  Future<void> cancelExport() {
    return _ffi.cancelExport();
  }

  Future<void> exportClip(
    ClipExportRequest req, {
    required void Function(double progress, String logLine) onProgress,
  }) async {
    final job = AurampvClipJob(
      inputPath: req.inputPath,
      outputPath: req.outputPath,
      startUs: req.start.inMicroseconds,
      endUs: req.end.inMicroseconds,
      formatCode: _mapFormatCode(req.format),
      targetWidth: req.targetWidth,
      targetHeight: req.targetHeight,
      cropTop: req.crop.top,
      cropBottom: req.crop.bottom,
      cropLeft: req.crop.left,
      cropRight: req.crop.right,
      sourceWidth: req.sourceWidth,
      sourceHeight: req.sourceHeight,
      crf: req.crf,
      preset: req.preset,
      videoEncThreads: req.videoEncThreads,
    );

    try {
      await _ffi.exportClip(job, onProgress: onProgress);
    } on AurampvCancelledException {
      throw const ExportCancelledException();
    }
  }
}
