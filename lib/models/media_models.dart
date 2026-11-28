import 'dart:convert';

enum MediaKind { video, audio }

enum AspectMode { fit, fill, ratio16x9, ratio21x9, ratio4x3 }

enum DanmakuMode { scroll, top, bottom }

enum ClipExportFormat { mp4Copy, mp4Encode, gif, avif }

enum PlayerDrawerKind { tracks, clip, queue, mpv }

class MediaItem {
  final String id;
  final String path;
  final String title;
  final MediaKind kind;
  final String folderPath;
  final int durationMs;
  final int lastPositionMs;
  final DateTime? lastPlayedAt;
  final String? externalSubtitlePath;
  final int? dandanEpisodeId;

  const MediaItem({
    required this.id,
    required this.path,
    required this.title,
    required this.kind,
    required this.folderPath,
    this.durationMs = 0,
    this.lastPositionMs = 0,
    this.lastPlayedAt,
    this.externalSubtitlePath,
    this.dandanEpisodeId,
  });

  MediaItem copyWith({
    int? durationMs,
    int? lastPositionMs,
    DateTime? lastPlayedAt,
    String? externalSubtitlePath,
    int? dandanEpisodeId,
  }) {
    return MediaItem(
      id: id,
      path: path,
      title: title,
      kind: kind,
      folderPath: folderPath,
      durationMs: durationMs ?? this.durationMs,
      lastPositionMs: lastPositionMs ?? this.lastPositionMs,
      lastPlayedAt: lastPlayedAt ?? this.lastPlayedAt,
      externalSubtitlePath: externalSubtitlePath ?? this.externalSubtitlePath,
      dandanEpisodeId: dandanEpisodeId ?? this.dandanEpisodeId,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'path': path,
        'title': title,
        'kind': kind.name,
        'folderPath': folderPath,
        'durationMs': durationMs,
        'lastPositionMs': lastPositionMs,
        'lastPlayedAt': lastPlayedAt?.toIso8601String(),
        'externalSubtitlePath': externalSubtitlePath,
        'dandanEpisodeId': dandanEpisodeId,
      };

  factory MediaItem.fromJson(Map<String, dynamic> json) => MediaItem(
        id: json['id'] as String,
        path: json['path'] as String,
        title: json['title'] as String,
        kind: MediaKind.values.firstWhere(
          (e) => e.name == json['kind'],
          orElse: () => MediaKind.video,
        ),
        folderPath: json['folderPath'] as String? ?? '',
        durationMs: (json['durationMs'] as num?)?.toInt() ?? 0,
        lastPositionMs: (json['lastPositionMs'] as num?)?.toInt() ?? 0,
        lastPlayedAt: json['lastPlayedAt'] != null
            ? DateTime.tryParse(json['lastPlayedAt'] as String)
            : null,
        externalSubtitlePath: json['externalSubtitlePath'] as String?,
        dandanEpisodeId: (json['dandanEpisodeId'] as num?)?.toInt(),
      );
}

class DanmakuComment {
  final double timeSec;
  final DanmakuMode mode;
  final int colorValue;
  final String text;
  final String source;

  const DanmakuComment({
    required this.timeSec,
    required this.mode,
    required this.colorValue,
    required this.text,
    this.source = 'dandanplay',
  });
}

class DanmakuConfig {
  final bool enabled;
  final double opacity;
  final double fontSize;
  final double speedMultiplier;
  final double areaRatio;
  final double timeOffsetSec;

  const DanmakuConfig({
    this.enabled = true,
    this.opacity = 0.88,
    this.fontSize = 20,
    this.speedMultiplier = 1.0,
    this.areaRatio = 0.75,
    this.timeOffsetSec = 0.0,
  });

  DanmakuConfig copyWith({
    bool? enabled,
    double? opacity,
    double? fontSize,
    double? speedMultiplier,
    double? areaRatio,
    double? timeOffsetSec,
  }) {
    return DanmakuConfig(
      enabled: enabled ?? this.enabled,
      opacity: opacity ?? this.opacity,
      fontSize: fontSize ?? this.fontSize,
      speedMultiplier: speedMultiplier ?? this.speedMultiplier,
      areaRatio: areaRatio ?? this.areaRatio,
      timeOffsetSec: timeOffsetSec ?? this.timeOffsetSec,
    );
  }
}

class DandanEpisodeMatch {
  final int episodeId;
  final int animeId;
  final String animeTitle;
  final String episodeTitle;
  final String type;

  const DandanEpisodeMatch({
    required this.episodeId,
    required this.animeId,
    required this.animeTitle,
    required this.episodeTitle,
    required this.type,
  });

  factory DandanEpisodeMatch.fromJson(Map<String, dynamic> json) {
    return DandanEpisodeMatch(
      episodeId: (json['episodeId'] as num?)?.toInt() ?? 0,
      animeId: (json['animeId'] as num?)?.toInt() ?? 0,
      animeTitle: json['animeTitle'] as String? ?? '未知作品',
      episodeTitle: json['episodeTitle'] as String? ?? '未知剧集',
      type: json['typeDescription'] as String? ?? json['type'] as String? ?? '',
    );
  }
}

class VideoFilterSettings {
  final double brightness; // -100 .. 100
  final double contrast; // -100 .. 100
  final double saturation; // -100 .. 100
  final double gamma; // -100 .. 100

  const VideoFilterSettings({
    this.brightness = 0,
    this.contrast = 0,
    this.saturation = 0,
    this.gamma = 0,
  });

  VideoFilterSettings copyWith({
    double? brightness,
    double? contrast,
    double? saturation,
    double? gamma,
  }) {
    return VideoFilterSettings(
      brightness: brightness ?? this.brightness,
      contrast: contrast ?? this.contrast,
      saturation: saturation ?? this.saturation,
      gamma: gamma ?? this.gamma,
    );
  }
}

class MpvPreferences {
  final String hwdecMode;
  final AspectMode aspectMode;
  final VideoFilterSettings filters;
  final bool autoPipOnBackground;
  final bool backgroundAudioEnabled;
  final String rawMpvConf;
  final bool useDarkTheme;
  final int seedColorValue;

  const MpvPreferences({
    this.hwdecMode = 'auto-safe',
    this.aspectMode = AspectMode.fit,
    this.filters = const VideoFilterSettings(),
    this.autoPipOnBackground = true,
    this.backgroundAudioEnabled = true,
    this.useDarkTheme = true,
    this.seedColorValue = 0xFFC83E4D,
    this.rawMpvConf = '''# AuraMPV Custom mpv.conf
# 请勿覆盖 vo 参数，media_kit 依赖内嵌纹理渲染
hwdec=auto-safe
video-sync=display-resample
sub-auto=fuzzy
slang=zh,chs,chi,en
alang=jpn,chi,eng
volume-max=150
keep-open=yes
''',
  });

  MpvPreferences copyWith({
    String? hwdecMode,
    AspectMode? aspectMode,
    VideoFilterSettings? filters,
    bool? autoPipOnBackground,
    bool? backgroundAudioEnabled,
    String? rawMpvConf,
    bool? useDarkTheme,
    int? seedColorValue,
  }) {
    return MpvPreferences(
      hwdecMode: hwdecMode ?? this.hwdecMode,
      aspectMode: aspectMode ?? this.aspectMode,
      filters: filters ?? this.filters,
      autoPipOnBackground: autoPipOnBackground ?? this.autoPipOnBackground,
      backgroundAudioEnabled:
          backgroundAudioEnabled ?? this.backgroundAudioEnabled,
      rawMpvConf: rawMpvConf ?? this.rawMpvConf,
      useDarkTheme: useDarkTheme ?? this.useDarkTheme,
      seedColorValue: seedColorValue ?? this.seedColorValue,
    );
  }

  Map<String, dynamic> toJson() => {
        'hwdecMode': hwdecMode,
        'aspectMode': aspectMode.name,
        'brightness': filters.brightness,
        'contrast': filters.contrast,
        'saturation': filters.saturation,
        'gamma': filters.gamma,
        'autoPipOnBackground': autoPipOnBackground,
        'backgroundAudioEnabled': backgroundAudioEnabled,
        'rawMpvConf': rawMpvConf,
        'useDarkTheme': useDarkTheme,
        'seedColorValue': seedColorValue,
      };

  factory MpvPreferences.fromJsonString(String source) {
    final json = jsonDecode(source) as Map<String, dynamic>;
    return MpvPreferences(
      hwdecMode: json['hwdecMode'] as String? ?? 'auto-safe',
      aspectMode: AspectMode.values.firstWhere(
        (e) => e.name == json['aspectMode'],
        orElse: () => AspectMode.fit,
      ),
      filters: VideoFilterSettings(
        brightness: (json['brightness'] as num?)?.toDouble() ?? 0,
        contrast: (json['contrast'] as num?)?.toDouble() ?? 0,
        saturation: (json['saturation'] as num?)?.toDouble() ?? 0,
        gamma: (json['gamma'] as num?)?.toDouble() ?? 0,
      ),
      autoPipOnBackground: json['autoPipOnBackground'] as bool? ?? true,
      backgroundAudioEnabled: json['backgroundAudioEnabled'] as bool? ?? true,
      rawMpvConf: json['rawMpvConf'] as String? ?? '',
      useDarkTheme: json['useDarkTheme'] as bool? ?? true,
      seedColorValue: (json['seedColorValue'] as num?)?.toInt() ?? 0xFFC83E4D,
    );
  }
}

class ClipExportRequest {
  final String inputPath;
  final String outputPath;
  final Duration start;
  final Duration end;
  final ClipExportFormat format;
  final int fps;
  final int targetWidth;
  final int crf;

  const ClipExportRequest({
    required this.inputPath,
    required this.outputPath,
    required this.start,
    required this.end,
    required this.format,
    this.fps = 15,
    this.targetWidth = 720,
    this.crf = 28,
  });
}

class MediaChapter {
  final String title;
  final Duration start;

  const MediaChapter({
    required this.title,
    required this.start,
  });
}

class PlayerPerformanceStats {
  final String hwdecCurrent;
  final String hwdecConfigured;
  final String hwdecInterop;
  final String currentVo;
  final String videoCodec;
  final String pixelFormat;
  final String hwPixelFormat;
  final String outPixelFormat;
  final double decodedFps;
  final double containerFps;
  final double displayFps;
  final int droppedFrames;
  final int decoderDroppedFrames;
  final int delayedFrames;
  final double? avSyncMs;
  final int? width;
  final int? height;
  final double uiFps;
  final double uiBuildMs;
  final double uiRasterMs;

  const PlayerPerformanceStats({
    this.hwdecCurrent = '',
    this.hwdecConfigured = 'auto-safe',
    this.hwdecInterop = '',
    this.currentVo = '',
    this.videoCodec = '',
    this.pixelFormat = '',
    this.hwPixelFormat = '',
    this.outPixelFormat = '',
    this.decodedFps = 0.0,
    this.containerFps = 0.0,
    this.displayFps = 0.0,
    this.droppedFrames = 0,
    this.decoderDroppedFrames = 0,
    this.delayedFrames = 0,
    this.avSyncMs,
    this.width,
    this.height,
    this.uiFps = 0.0,
    this.uiBuildMs = 0.0,
    this.uiRasterMs = 0.0,
  });

  bool get isHardwareDecoded =>
      hwdecCurrent.isNotEmpty && hwdecCurrent.toLowerCase() != 'no';

  bool get isHardwareRendered => hwdecInterop.isNotEmpty;

  String get renderMethodLabel {
    final fmt = outPixelFormat.isNotEmpty
        ? outPixelFormat
        : (pixelFormat.isNotEmpty ? pixelFormat : 'unknown');
    if (hwdecInterop.isNotEmpty) {
      return 'GPU 硬件直出 ($hwdecInterop · $fmt)';
    }
    if (isHardwareDecoded) {
      return '硬解回读 / 纹理合成 ($fmt)';
    }
    if (hwdecConfigured != 'no') {
      return 'S/W 软渲染或无 GL 互通 ($fmt)';
    }
    return 'CPU 软件渲染 ($fmt)';
  }
}

