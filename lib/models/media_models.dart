import 'dart:convert';
import 'package:aurampv_ffmpeg/aurampv_ffmpeg.dart';

export 'package:aurampv_ffmpeg/aurampv_ffmpeg.dart'
    show ClipExportFormat, ClipCropInsets, ClipExportRequest;

enum MediaKind { video, audio }

enum AspectMode { fit, fill, ratio16x9, ratio21x9, ratio4x3 }

enum DanmakuMode { scroll, top, bottom }

enum PlayerDrawerKind { tracks, clip, queue, settings }

enum ShortcutLayer { app, mpv }

enum PlaybackLoopMode {
  singleOnce,
  singleLoop,
  queueOnce,
  queueLoop,
  queueShuffle;

  String get label => switch (this) {
        PlaybackLoopMode.singleOnce => '当前文件单次',
        PlaybackLoopMode.singleLoop => '当前文件循环',
        PlaybackLoopMode.queueOnce => '播放队列单次',
        PlaybackLoopMode.queueLoop => '播放队列循环',
        PlaybackLoopMode.queueShuffle => '播放队列随机',
      };

  bool get isQueueLoopMode => switch (this) {
        PlaybackLoopMode.queueOnce ||
        PlaybackLoopMode.queueLoop ||
        PlaybackLoopMode.queueShuffle =>
          true,
        PlaybackLoopMode.singleOnce || PlaybackLoopMode.singleLoop => false,
      };
}

enum AppShortcutAction {
  playPause,
  seekForward,
  seekBackward,
  frameStepForward,
  frameStepBackward,
  speedUp,
  speedDown,
  toggleFullscreen,
  toggleDanmaku,
  toggleStatsOverlay,
  markClipA,
  markClipB,
  volumeUp,
  volumeDown,
  toggleMute,
}

class ShortcutBinding {
  final String id;
  final ShortcutLayer layer;
  final String label;
  final String keyCombo;
  final AppShortcutAction? appAction;
  final String mpvCommand;

  const ShortcutBinding({
    required this.id,
    required this.layer,
    required this.label,
    required this.keyCombo,
    this.appAction,
    this.mpvCommand = '',
  });

  ShortcutBinding copyWith({
    String? id,
    ShortcutLayer? layer,
    String? label,
    String? keyCombo,
    AppShortcutAction? appAction,
    String? mpvCommand,
  }) {
    return ShortcutBinding(
      id: id ?? this.id,
      layer: layer ?? this.layer,
      label: label ?? this.label,
      keyCombo: keyCombo ?? this.keyCombo,
      appAction: appAction ?? this.appAction,
      mpvCommand: mpvCommand ?? this.mpvCommand,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'layer': layer.name,
        'label': label,
        'keyCombo': keyCombo,
        'appAction': appAction?.name,
        'mpvCommand': mpvCommand,
      };

  factory ShortcutBinding.fromJson(Map<String, dynamic> json) {
    final layer = ShortcutLayer.values.firstWhere(
      (e) => e.name == json['layer'],
      orElse: () => ShortcutLayer.mpv,
    );
    final actionName = json['appAction'] as String?;
    AppShortcutAction? action;
    if (actionName != null) {
      for (final candidate in AppShortcutAction.values) {
        if (candidate.name == actionName) {
          action = candidate;
          break;
        }
      }
    }
    return ShortcutBinding(
      id: json['id'] as String? ?? 'mpv_${DateTime.now().microsecondsSinceEpoch}',
      layer: layer,
      label: json['label'] as String? ?? '自定义 mpv 命令',
      keyCombo: json['keyCombo'] as String? ?? '',
      appAction: action,
      mpvCommand: json['mpvCommand'] as String? ?? '',
    );
  }
}

const List<ShortcutBinding> kDefaultShortcutBindings = [
  ShortcutBinding(
    id: 'app.playPause',
    layer: ShortcutLayer.app,
    label: '播放 / 暂停',
    keyCombo: 'Space',
    appAction: AppShortcutAction.playPause,
  ),
  ShortcutBinding(
    id: 'app.seekForward',
    layer: ShortcutLayer.app,
    label: '快进 +5s（短按）/ 倍速播放（长按）',
    keyCombo: 'ArrowRight',
    appAction: AppShortcutAction.seekForward,
  ),
  ShortcutBinding(
    id: 'app.seekBackward',
    layer: ShortcutLayer.app,
    label: '快退 -5s',
    keyCombo: 'ArrowLeft',
    appAction: AppShortcutAction.seekBackward,
  ),
  ShortcutBinding(
    id: 'app.frameStepForward',
    layer: ShortcutLayer.app,
    label: '下一帧',
    keyCombo: 'Period',
    appAction: AppShortcutAction.frameStepForward,
  ),
  ShortcutBinding(
    id: 'app.frameStepBackward',
    layer: ShortcutLayer.app,
    label: '上一帧',
    keyCombo: 'Comma',
    appAction: AppShortcutAction.frameStepBackward,
  ),
  ShortcutBinding(
    id: 'app.speedUp',
    layer: ShortcutLayer.app,
    label: '播放速度 +0.1x',
    keyCombo: 'BracketRight',
    appAction: AppShortcutAction.speedUp,
  ),
  ShortcutBinding(
    id: 'app.speedDown',
    layer: ShortcutLayer.app,
    label: '播放速度 -0.1x',
    keyCombo: 'BracketLeft',
    appAction: AppShortcutAction.speedDown,
  ),
  ShortcutBinding(
    id: 'app.toggleFullscreen',
    layer: ShortcutLayer.app,
    label: '切换全屏',
    keyCombo: 'KeyF',
    appAction: AppShortcutAction.toggleFullscreen,
  ),
  ShortcutBinding(
    id: 'app.toggleDanmaku',
    layer: ShortcutLayer.app,
    label: '开关弹幕',
    keyCombo: 'KeyD',
    appAction: AppShortcutAction.toggleDanmaku,
  ),
  ShortcutBinding(
    id: 'app.toggleStatsOverlay',
    layer: ShortcutLayer.app,
    label: '实时性能调试浮层',
    keyCombo: 'KeyI',
    appAction: AppShortcutAction.toggleStatsOverlay,
  ),
  ShortcutBinding(
    id: 'app.markClipA',
    layer: ShortcutLayer.app,
    label: '标记裁剪起点 A',
    keyCombo: 'KeyA',
    appAction: AppShortcutAction.markClipA,
  ),
  ShortcutBinding(
    id: 'app.markClipB',
    layer: ShortcutLayer.app,
    label: '标记裁剪终点 B',
    keyCombo: 'KeyB',
    appAction: AppShortcutAction.markClipB,
  ),
  ShortcutBinding(
    id: 'app.volumeUp',
    layer: ShortcutLayer.app,
    label: '音量 +5%',
    keyCombo: 'ArrowUp',
    appAction: AppShortcutAction.volumeUp,
  ),
  ShortcutBinding(
    id: 'app.volumeDown',
    layer: ShortcutLayer.app,
    label: '音量 -5%',
    keyCombo: 'ArrowDown',
    appAction: AppShortcutAction.volumeDown,
  ),
  ShortcutBinding(
    id: 'app.toggleMute',
    layer: ShortcutLayer.app,
    label: '静音 / 取消静音',
    keyCombo: 'KeyM',
    appAction: AppShortcutAction.toggleMute,
  ),
  ShortcutBinding(
    id: 'mpv.cycleSub',
    layer: ShortcutLayer.mpv,
    label: '切换字幕轨道',
    keyCombo: 'KeyS',
    mpvCommand: 'cycle sub',
  ),
  ShortcutBinding(
    id: 'mpv.cycleAudio',
    layer: ShortcutLayer.mpv,
    label: '切换音频轨道',
    keyCombo: 'Shift+KeyA',
    mpvCommand: 'cycle audio',
  ),
  ShortcutBinding(
    id: 'mpv.subDelayPlus',
    layer: ShortcutLayer.mpv,
    label: '字幕延迟 +0.1s',
    keyCombo: 'Ctrl+BracketRight',
    mpvCommand: 'add sub-delay 0.1',
  ),
  ShortcutBinding(
    id: 'mpv.subDelayMinus',
    layer: ShortcutLayer.mpv,
    label: '字幕延迟 -0.1s',
    keyCombo: 'Ctrl+BracketLeft',
    mpvCommand: 'add sub-delay -0.1',
  ),
  ShortcutBinding(
    id: 'mpv.screenshot',
    layer: ShortcutLayer.mpv,
    label: '视频截图',
    keyCombo: 'Ctrl+KeyS',
    mpvCommand: 'screenshot',
  ),
];

String formatShortcutDisplay(String combo) {
  if (combo.trim().isEmpty) return '未绑定';
  final parts = combo.split('+');
  final mapped = parts.map((part) {
    if (part.startsWith('Key') && part.length == 4) {
      return part.substring(3);
    }
    if (part.startsWith('Digit') && part.length == 6) {
      return part.substring(5);
    }
    return switch (part) {
      'ArrowRight' => '→',
      'ArrowLeft' => '←',
      'ArrowUp' => '↑',
      'ArrowDown' => '↓',
      'Period' => '.',
      'Comma' => ',',
      'BracketRight' => ']',
      'BracketLeft' => '[',
      'Slash' => '/',
      'Backslash' => '\\',
      'Minus' => '-',
      'Equal' => '=',
      'Semicolon' => ';',
      'Quote' => "'",
      'Backquote' => '`',
      _ => part,
    };
  });
  return mapped.join(' + ');
}

List<String> parseMpvCommandTokens(String raw) {
  final tokens = <String>[];
  final buf = StringBuffer();
  String? quote;
  var escaping = false;

  for (var i = 0; i < raw.length; i++) {
    final ch = raw[i];
    if (escaping) {
      buf.write(ch);
      escaping = false;
      continue;
    }
    if (ch == '\\') {
      escaping = true;
      continue;
    }
    if (quote != null) {
      if (ch == quote) {
        quote = null;
      } else {
        buf.write(ch);
      }
      continue;
    }
    if (ch == '"' || ch == "'") {
      quote = ch;
      continue;
    }
    if (ch.trim().isEmpty) {
      if (buf.isNotEmpty) {
        tokens.add(buf.toString());
        buf.clear();
      }
      continue;
    }
    buf.write(ch);
  }

  if (escaping) {
    buf.write('\\');
  }
  if (buf.isNotEmpty) {
    tokens.add(buf.toString());
  }
  return tokens;
}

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
  final bool isMissing;
  final bool isCompleted;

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
    this.isMissing = false,
    this.isCompleted = false,
  });

  MediaItem copyWith({
    int? durationMs,
    int? lastPositionMs,
    DateTime? lastPlayedAt,
    String? externalSubtitlePath,
    int? dandanEpisodeId,
    bool? isMissing,
    bool? isCompleted,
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
      isMissing: isMissing ?? this.isMissing,
      isCompleted: isCompleted ?? this.isCompleted,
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
        'isMissing': isMissing,
        'isCompleted': isCompleted,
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
        isMissing: json['isMissing'] as bool? ?? false,
        isCompleted: json['isCompleted'] as bool? ?? false,
      );
}

class MediaQueue {
  final String id;
  final String name;
  final List<MediaItem> items;
  final bool isTemporary;
  final DateTime updatedAt;

  MediaQueue({
    required this.id,
    required this.name,
    List<MediaItem>? items,
    this.isTemporary = false,
    DateTime? updatedAt,
  })  : items = List<MediaItem>.unmodifiable(items ?? const <MediaItem>[]),
        updatedAt = updatedAt ?? DateTime.now();

  MediaQueue copyWith({
    String? id,
    String? name,
    List<MediaItem>? items,
    bool? isTemporary,
    DateTime? updatedAt,
  }) {
    return MediaQueue(
      id: id ?? this.id,
      name: name ?? this.name,
      items: items ?? this.items,
      isTemporary: isTemporary ?? this.isTemporary,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'items': items.map((e) => e.toJson()).toList(),
        'isTemporary': isTemporary,
        'updatedAt': updatedAt.toIso8601String(),
      };

  factory MediaQueue.fromJson(Map<String, dynamic> json) {
    final rawItems = json['items'];
    final parsedItems = rawItems is List
        ? rawItems
            .whereType<Map<String, dynamic>>()
            .map(MediaItem.fromJson)
            .toList()
        : <MediaItem>[];
    return MediaQueue(
      id: json['id'] as String? ?? 'queue_${DateTime.now().microsecondsSinceEpoch}',
      name: json['name'] as String? ?? '未命名队列',
      items: parsedItems,
      isTemporary: json['isTemporary'] as bool? ?? false,
      updatedAt: json['updatedAt'] != null
          ? (DateTime.tryParse(json['updatedAt'] as String) ?? DateTime.now())
          : DateTime.now(),
    );
  }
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
  final double longPressSpeedRate;
  final List<ShortcutBinding> shortcuts;
  final ClipExportFormat clipFormat;
  final int clipCrf;
  final int clipPreset;
  final int? clipVideoEncThreads;
  final bool clipMoreOptionsExpanded;
  final PlaybackLoopMode playbackLoopMode;
  final bool pauseOnPlaybackFailure;

  const MpvPreferences({
    this.hwdecMode = 'auto-safe',
    this.aspectMode = AspectMode.fit,
    this.filters = const VideoFilterSettings(),
    this.autoPipOnBackground = true,
    this.backgroundAudioEnabled = true,
    this.useDarkTheme = true,
    this.seedColorValue = 0xFFC83E4D,
    this.longPressSpeedRate = 2.0,
    this.shortcuts = kDefaultShortcutBindings,
    this.clipFormat = ClipExportFormat.losslessCopy,
    this.clipCrf = 28,
    this.clipPreset = 6,
    this.clipVideoEncThreads,
    this.clipMoreOptionsExpanded = false,
    this.playbackLoopMode = PlaybackLoopMode.queueOnce,
    this.pauseOnPlaybackFailure = true,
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
    double? longPressSpeedRate,
    List<ShortcutBinding>? shortcuts,
    ClipExportFormat? clipFormat,
    int? clipCrf,
    int? clipPreset,
    int? clipVideoEncThreads,
    bool? clipMoreOptionsExpanded,
    PlaybackLoopMode? playbackLoopMode,
    bool? pauseOnPlaybackFailure,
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
      longPressSpeedRate: longPressSpeedRate ?? this.longPressSpeedRate,
      shortcuts: shortcuts ?? this.shortcuts,
      clipFormat: clipFormat ?? this.clipFormat,
      clipCrf: clipCrf ?? this.clipCrf,
      clipPreset: clipPreset ?? this.clipPreset,
      clipVideoEncThreads: clipVideoEncThreads ?? this.clipVideoEncThreads,
      clipMoreOptionsExpanded:
          clipMoreOptionsExpanded ?? this.clipMoreOptionsExpanded,
      playbackLoopMode: playbackLoopMode ?? this.playbackLoopMode,
      pauseOnPlaybackFailure:
          pauseOnPlaybackFailure ?? this.pauseOnPlaybackFailure,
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
        'longPressSpeedRate': longPressSpeedRate,
        'shortcuts': shortcuts.map((e) => e.toJson()).toList(),
        'clipFormat': clipFormat.name,
        'clipCrf': clipCrf,
        'clipPreset': clipPreset,
        'clipVideoEncThreads': clipVideoEncThreads,
        'clipMoreOptionsExpanded': clipMoreOptionsExpanded,
        'playbackLoopMode': playbackLoopMode.name,
        'pauseOnPlaybackFailure': pauseOnPlaybackFailure,
      };

  factory MpvPreferences.fromJsonString(String source) {
    final json = jsonDecode(source) as Map<String, dynamic>;
    final rawShortcuts = json['shortcuts'];
    List<ShortcutBinding> parsedShortcuts = kDefaultShortcutBindings;
    if (rawShortcuts is List) {
      final loaded = rawShortcuts
          .whereType<Map<String, dynamic>>()
          .map(ShortcutBinding.fromJson)
          .toList();
      final existingIds = loaded.map((e) => e.id).toSet();
      final missingAppDefaults = kDefaultShortcutBindings
          .where(
            (d) => d.layer == ShortcutLayer.app && !existingIds.contains(d.id),
          )
          .toList();
      parsedShortcuts = [...loaded, ...missingAppDefaults];
    }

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
      longPressSpeedRate:
          ((json['longPressSpeedRate'] as num?)?.toDouble() ?? 2.0)
              .clamp(1.2, 5.0),
      shortcuts: parsedShortcuts,
      clipFormat: () {
        final rawFormat = json['clipFormat'] as String?;
        if (rawFormat == 'mp4Copy') return ClipExportFormat.losslessCopy;
        return ClipExportFormat.values.firstWhere(
          (e) => e.name == rawFormat,
          orElse: () => ClipExportFormat.losslessCopy,
        );
      }(),
      clipCrf: ((json['clipCrf'] as num?)?.toInt() ?? 28).clamp(18, 42),
      clipPreset: ((json['clipPreset'] as num?)?.toInt() ?? 6).clamp(4, 10),
      clipVideoEncThreads: () {
        final raw = (json['clipVideoEncThreads'] as num?)?.toInt();
        if (raw == null) return null;
        return raw < 0 ? 0 : raw;
      }(),
      clipMoreOptionsExpanded:
          json['clipMoreOptionsExpanded'] as bool? ?? false,
      playbackLoopMode: PlaybackLoopMode.values.firstWhere(
        (e) => e.name == json['playbackLoopMode'],
        orElse: () => PlaybackLoopMode.queueOnce,
      ),
      pauseOnPlaybackFailure:
          json['pauseOnPlaybackFailure'] as bool? ?? true,
    );
  }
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

