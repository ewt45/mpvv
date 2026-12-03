import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../models/media_models.dart';
import '../services/audio_handler.dart';
import '../services/dandanplay_service.dart';
import '../services/ffmpeg_service.dart';
import '../services/storage_service.dart';

class AuraPlayerController extends ChangeNotifier {
  static const _pipChannel = MethodChannel('com.aurampv.player/pip');
  static const _videoExts = {
    '.mp4',
    '.mkv',
    '.avi',
    '.mov',
    '.webm',
    '.flv',
    '.ts',
    '.m4v',
    '.wmv',
  };
  static const _audioExts = {
    '.mp3',
    '.flac',
    '.aac',
    '.ogg',
    '.opus',
    '.wav',
    '.m4a',
  };

  late final Player player;
  late final VideoController videoController;

  final StorageService _storage = StorageService();
  final DandanplayService _dandanService = const DandanplayService();
  final FfmpegService _ffmpegService = FfmpegService();
  AuraAudioHandler? audioHandler;

  List<MediaItem> playlist = [];
  List<MediaItem> history = [];
  MediaItem? currentItem;

  bool playing = false;
  final ValueNotifier<Duration> positionNotifier =
      ValueNotifier<Duration>(Duration.zero);
  Duration get position => positionNotifier.value;
  Duration duration = Duration.zero;
  double rate = 1.0;
  double volume = 100.0;
  VideoParams videoParams = const VideoParams();
  double videoFps = 24.0;
  Tracks tracks = const Tracks();
  Track currentTrack = const Track();
  List<MediaChapter> chapters = [];

  final ValueNotifier<(int, bool)> themeConfigNotifier =
      ValueNotifier<(int, bool)>((0xFFC83E4D, true));
  final ValueNotifier<bool> hasActiveMediaNotifier = ValueNotifier<bool>(false);
  final ValueNotifier<bool> statsOverlayVisible = ValueNotifier<bool>(false);
  final ValueNotifier<PlayerPerformanceStats> performanceStats =
      ValueNotifier<PlayerPerformanceStats>(const PlayerPerformanceStats());
  final ValueNotifier<({int seq, String path, String fileName})?>
      missingMediaNoticeNotifier = ValueNotifier(null);

  MediaChapter? get currentChapter {
    if (chapters.isEmpty) return null;
    MediaChapter? active;
    for (final ch in chapters) {
      if (ch.start <= position) {
        active = ch;
      } else {
        break;
      }
    }
    return active ?? chapters.first;
  }

  MpvPreferences preferences = const MpvPreferences();

  // Danmaku state
  List<DanmakuComment> danmakuList = [];
  DanmakuConfig danmakuConfig = const DanmakuConfig();
  bool isMatchingDanmaku = false;
  String? danmakuStatus;
  List<DandanEpisodeMatch> dandanCandidates = [];

  // A-B Loop & Clip Export state
  Duration? clipStart;
  Duration? clipEnd;
  bool abLoopEnabled = false;
  bool _wasPlayingBeforePreview = false;
  bool isManualCropSelecting = false;
  ClipExportFormat clipFormat = ClipExportFormat.losslessCopy;
  ClipCropInsets clipCrop = const ClipCropInsets();
  int clipTargetWidth = -2;
  int clipTargetHeight = -2;
  bool clipAspectLinked = true;
  int clipCrf = 28;
  int clipPreset = 6;
  int clipVideoEncThreads = 2;
  bool clipMoreOptionsExpanded = false;
  bool isExporting = false;
  double exportProgress = 0.0;
  String exportLog = '';
  String? lastExportedFile;
  String? customExportDir;
  bool exportNeedsFolderPick = false;

  int get maxVideoEncThreads =>
      Platform.numberOfProcessors > 0 ? Platform.numberOfProcessors : 4;

  int get defaultVideoEncThreads =>
      (maxVideoEncThreads ~/ 2).clamp(1, maxVideoEncThreads);

  bool get isClipCropPreviewActive =>
      abLoopEnabled &&
      !isManualCropSelecting &&
      clipFormat != ClipExportFormat.losslessCopy &&
      clipCrop.hasCrop;

  Timer? _resumeTimer;
  Timer? _statsTimer;
  bool _timingsCallbackRegistered = false;
  bool _pollingStats = false;
  final Queue<({int tsMs, int buildUs, int rasterUs})> _frameTimingWindow =
      Queue();
  final List<StreamSubscription<dynamic>> _subs = [];
  Future<void>? _shutdownFuture;
  bool _isDisposed = false;
  bool _superDisposed = false;
  String? _lastPersistedPath;
  int _lastPersistedPosMs = -1;
  int _lastPersistedDurMs = -1;
  String? _lastPersistedSubPath;
  final Map<String, MediaItem> _historyByPath = {};
  final Set<String> _missingMediaPaths = {};
  int _missingMediaNoticeSeq = 0;
  double _lastNonZeroVolume = 100.0;

  bool isMediaMissing(String path) => _missingMediaPaths.contains(path);
  bool get isMuted => volume <= 0.01;
  bool get isShuttingDown => _shutdownFuture != null && !_isDisposed;
  bool get isDisposed => _isDisposed;

  AuraPlayerController() {
    player = Player(
      configuration: const PlayerConfiguration(
        title: 'AuraMPV',
        osc: false,
      ),
    );
    videoController = VideoController(
      player,
      configuration: const VideoControllerConfiguration(
        enableHardwareAcceleration: true,
      ),
    );
    _bindStreams();
  }

  void _syncStageAvailability() {
    if (_superDisposed) return;
    hasActiveMediaNotifier.value =
        currentItem != null && _shutdownFuture == null && !_isDisposed;
  }

  Future<void> initialize() async {
    preferences = await _storage.loadPreferences();
    clipFormat = preferences.clipFormat;
    clipCrf = preferences.clipCrf.clamp(18, 42);
    clipPreset = preferences.clipPreset.clamp(4, 10);
    final savedThreads = preferences.clipVideoEncThreads;
    clipVideoEncThreads = savedThreads == null
        ? defaultVideoEncThreads
        : (savedThreads == 0 ? 0 : savedThreads.clamp(1, maxVideoEncThreads));
    clipMoreOptionsExpanded = preferences.clipMoreOptionsExpanded;
    themeConfigNotifier.value = (
      preferences.seedColorValue,
      preferences.useDarkTheme,
    );
    playlist = await _storage.loadPlaylist();
    history = await _storage.loadHistory();
    _historyByPath
      ..clear()
      ..addEntries(history.map((e) => MapEntry(e.path, e)));
    _missingMediaPaths
      ..clear()
      ..addAll(playlist.where((e) => e.isMissing).map((e) => e.path))
      ..addAll(history.where((e) => e.isMissing).map((e) => e.path));
    unawaited(applyMpvPreferences());
    unawaited(_observeMpvProperties());

    _resumeTimer = Timer.periodic(const Duration(seconds: 10), (_) {
      _persistCurrentPosition();
    });
    _syncStageAvailability();
    notifyListeners();
  }

  void _bindStreams() {
    _subs.add(player.stream.playing.listen((v) {
      final wasPlaying = playing;
      playing = v;
      if (wasPlaying && !v) {
        unawaited(_persistCurrentPosition(force: true));
      }
      _syncAndroidPipState();
      notifyListeners();
    }));

    _subs.add(player.stream.position.listen((v) {
      positionNotifier.value = v;
      if (abLoopEnabled && clipStart != null && clipEnd != null) {
        if (v >= clipEnd! && clipEnd! > clipStart!) {
          player.seek(clipStart!);
        }
      }
    }));

    _subs.add(player.stream.duration.listen((v) {
      duration = v;
      notifyListeners();
    }));

    _subs.add(player.stream.rate.listen((v) {
      rate = v;
      notifyListeners();
    }));

    _subs.add(player.stream.volume.listen((v) {
      volume = v;
      if (v > 0.01) {
        _lastNonZeroVolume = v;
      }
      notifyListeners();
    }));

    _subs.add(player.stream.videoParams.listen((v) {
      videoParams = v;
      notifyListeners();
    }));

    _subs.add(player.stream.tracks.listen((v) {
      tracks = v;
      notifyListeners();
    }));

    _subs.add(player.stream.track.listen((v) {
      currentTrack = v;
      notifyListeners();
    }));

    _subs.add(player.stream.error.listen((_) {
      final item = currentItem;
      if (item == null || _shutdownFuture != null || _isDisposed) return;
      final localPath = _resolveLocalFilePath(item.path);
      if (localPath != null && !File(localPath).existsSync()) {
        unawaited(
          _handleRuntimeMissingMedia(item.path, fileName: item.title),
        );
      }
    }));
  }

  String? _resolveLocalFilePath(String rawPath) {
    final trimmed = rawPath.trim();
    if (trimmed.isEmpty) return '';
    if (trimmed.startsWith('file://')) {
      final uri = Uri.tryParse(trimmed);
      if (uri != null && uri.scheme == 'file') {
        try {
          return uri.toFilePath(windows: Platform.isWindows);
        } catch (_) {}
      }
    }
    final schemeMatch = RegExp(r'^([a-zA-Z][a-zA-Z0-9+.-]*):').firstMatch(trimmed);
    if (schemeMatch != null && schemeMatch.group(1)!.length > 1) {
      return null;
    }
    return trimmed;
  }

  Future<bool> _checkLocalMediaExists(String rawPath) async {
    final localPath = _resolveLocalFilePath(rawPath);
    if (localPath == null) return true;
    if (localPath.isEmpty) return false;
    return File(localPath).exists();
  }

  void _emitMissingMediaNotice(String path, {String? fileName}) {
    if (_superDisposed || _isDisposed) return;
    final resolvedName =
        (fileName != null && fileName.isNotEmpty) ? fileName : p.basename(path);
    missingMediaNoticeNotifier.value = (
      seq: ++_missingMediaNoticeSeq,
      path: path,
      fileName: resolvedName,
    );
  }

  Future<void> _setMediaMissingState(String path, bool isMissing) async {
    var anyChanged = isMissing
        ? _missingMediaPaths.add(path)
        : _missingMediaPaths.remove(path);

    for (int i = 0; i < playlist.length; i++) {
      if (playlist[i].path == path && playlist[i].isMissing != isMissing) {
        playlist[i] = playlist[i].copyWith(isMissing: isMissing);
        anyChanged = true;
      }
    }
    for (int i = 0; i < history.length; i++) {
      if (history[i].path == path && history[i].isMissing != isMissing) {
        history[i] = history[i].copyWith(isMissing: isMissing);
        anyChanged = true;
      }
    }
    final hist = _historyByPath[path];
    if (hist != null && hist.isMissing != isMissing) {
      _historyByPath[path] = hist.copyWith(isMissing: isMissing);
      anyChanged = true;
    }
    if (currentItem?.path == path && currentItem!.isMissing != isMissing) {
      currentItem = currentItem!.copyWith(isMissing: isMissing);
      anyChanged = true;
    }

    if (anyChanged) {
      await _storage.setMediaMissingState(path, isMissing);
    }
  }

  Future<void> _handleRuntimeMissingMedia(
    String path, {
    String? fileName,
  }) async {
    if (_superDisposed || _isDisposed) return;
    await _setMediaMissingState(path, true);
    await stopAndCloseMedia();
    _emitMissingMediaNotice(path, fileName: fileName);
  }

  void _pruneMissingMediaPaths() {
    if (_missingMediaPaths.isEmpty) return;
    final activePaths = <String>{
      ...playlist.map((e) => e.path),
      ...history.map((e) => e.path),
    };
    _missingMediaPaths.removeWhere((p) => !activePaths.contains(p));
  }

  Future<void> _observeMpvProperties() async {
    final native = player.platform;
    if (native is! NativePlayer || _shutdownFuture != null || _isDisposed) {
      return;
    }
    try {
      await native.waitForPlayerInitialization;
      if (_shutdownFuture != null || _isDisposed) return;

      await native.observeProperty('chapter-list', (value) async {
        if (_shutdownFuture != null || _isDisposed) return;
        if (value.isEmpty) {
          chapters = [];
          notifyListeners();
          return;
        }
        try {
          final rawList = jsonDecode(value) as List<dynamic>;
          final parsed = <MediaChapter>[];
          for (int i = 0; i < rawList.length; i++) {
            final map = rawList[i] as Map<String, dynamic>;
            final timeSec = (map['time'] as num?)?.toDouble() ?? 0.0;
            final title = (map['title'] as String?)?.trim();
            parsed.add(
              MediaChapter(
                title: (title != null && title.isNotEmpty)
                    ? title
                    : '章节 ${i + 1}',
                start: Duration(milliseconds: (timeSec * 1000).round()),
              ),
            );
          }
          if (_shutdownFuture != null || _isDisposed) return;
          chapters = parsed;
          notifyListeners();
        } catch (_) {}
      });

      if (_shutdownFuture != null || _isDisposed) return;
      await native.observeProperty('container-fps', (value) async {
        if (_shutdownFuture != null || _isDisposed) return;
        final parsed = double.tryParse(value);
        if (parsed != null && parsed > 0) {
          videoFps = parsed;
          notifyListeners();
        }
      });
    } catch (_) {}
  }

  Future<void> _syncAndroidPipState() async {
    if (!Platform.isAndroid) return;
    try {
      await _pipChannel.invokeMethod('setAutoPip', {
        'enabled': preferences.autoPipOnBackground,
        'playing': playing,
      });
    } catch (_) {}
  }

  Future<void> enterPictureInPicture() async {
    if (!Platform.isAndroid) return;
    try {
      await _pipChannel.invokeMethod('enterPip', {
        'width': videoParams.dw ?? 16,
        'height': videoParams.dh ?? 9,
      });
    } catch (_) {}
  }

  Future<bool> pickFiles() async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: [
        ..._videoExts.map((e) => e.substring(1)),
        ..._audioExts.map((e) => e.substring(1)),
      ],
    );
    if (files.isEmpty) return false;
    final newItems = <MediaItem>[];
    for (final f in files) {
      final path = f.path;
      if (path == null) continue;
      newItems.add(_createMediaItem(path));
    }
    if (newItems.isEmpty) return false;
    await addItemsToPlaylist(newItems, playFirst: true);
    return true;
  }

  String? _resolvePickedDirectoryPath(Uri? uri) {
    if (uri == null) return null;
    if (uri.scheme == 'file' || uri.scheme.isEmpty) {
      try {
        return uri.toFilePath(windows: Platform.isWindows);
      } catch (_) {
        return uri.path.isNotEmpty ? uri.path : null;
      }
    }
    if (Platform.isAndroid &&
        uri.scheme == 'content' &&
        uri.authority == 'com.android.externalstorage.documents') {
      final segments = uri.pathSegments;
      final treeIdx = segments.indexOf('tree');
      if (treeIdx >= 0 && treeIdx + 1 < segments.length) {
        final docId = Uri.decodeComponent(segments[treeIdx + 1]);
        if (docId.startsWith('primary:')) {
          final rel = docId.substring('primary:'.length);
          return rel.isEmpty
              ? '/storage/emulated/0'
              : '/storage/emulated/0/$rel';
        }
      }
    }
    return null;
  }

  Future<bool> pickFolder() async {
    final Uri? dirUri;
    try {
      dirUri = await FilePicker.pickDirectory(dialogTitle: '扫描媒体文件夹');
    } catch (_) {
      return false;
    }
    final dirPath = _resolvePickedDirectoryPath(dirUri);
    if (dirPath == null || dirPath.isEmpty) return false;
    final dir = Directory(dirPath);
    if (!await dir.exists()) return false;

    final scanned = <MediaItem>[];
    await for (final entity in dir.list(recursive: true, followLinks: false)) {
      if (entity is File) {
        final ext = p.extension(entity.path).toLowerCase();
        if (_videoExts.contains(ext) || _audioExts.contains(ext)) {
          scanned.add(_createMediaItem(entity.path));
        }
      }
    }
    scanned.sort((a, b) => a.title.compareTo(b.title));
    if (scanned.isEmpty) return false;
    await addItemsToPlaylist(scanned, playFirst: true);
    return true;
  }

  Future<String> getAppDataDirectoryPath() async {
    final dir = await getApplicationSupportDirectory();
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir.path;
  }

  Future<String?> openDirectoryOrFallback(String dirPath) async {
    if (Platform.isLinux) {
      try {
        final res = await Process.run('xdg-open', [dirPath]);
        if (res.exitCode == 0) return null;
      } catch (_) {}
    } else if (Platform.isWindows) {
      try {
        final res = await Process.run('explorer', [dirPath]);
        if (res.exitCode == 0) return null;
      } catch (_) {}
    } else if (Platform.isMacOS) {
      try {
        final res = await Process.run('open', [dirPath]);
        if (res.exitCode == 0) return null;
      } catch (_) {}
    }
    return dirPath;
  }

  Future<String?> openAppDataDirectory() async {
    final dirPath = await getAppDataDirectoryPath();
    return openDirectoryOrFallback(dirPath);
  }

  String _normalizeDroppedPath(String rawPath) {
    var normalized = rawPath.replaceAll(RegExp(r'[\r\n]+$'), '');
    if (normalized.startsWith('file://')) {
      final uri = Uri.tryParse(normalized);
      if (uri != null && uri.scheme == 'file') {
        try {
          normalized = uri.toFilePath(windows: Platform.isWindows);
        } catch (_) {}
      }
    }
    return normalized;
  }

  Future<void> handleDroppedPaths(List<String> paths) async {
    const subExts = {'.srt', '.ass', '.ssa', '.vtt', '.sub'};
    const danmakuExts = {'.xml', '.json'};
    final mediaItems = <MediaItem>[];

    for (final raw in paths) {
      final rawPath = _normalizeDroppedPath(raw);
      if (rawPath.isEmpty) continue;
      final type = FileSystemEntity.typeSync(rawPath, followLinks: true);
      if (type == FileSystemEntityType.directory) {
        final dir = Directory(rawPath);
        await for (final entity
            in dir.list(recursive: true, followLinks: false)) {
          if (entity is File) {
            final ext = p.extension(entity.path).toLowerCase();
            if (_videoExts.contains(ext) || _audioExts.contains(ext)) {
              mediaItems.add(_createMediaItem(entity.path));
            }
          }
        }
      } else if (type == FileSystemEntityType.file) {
        final ext = p.extension(rawPath).toLowerCase();
        if (_videoExts.contains(ext) || _audioExts.contains(ext)) {
          mediaItems.add(_createMediaItem(rawPath));
        } else if (subExts.contains(ext)) {
          await player.setSubtitleTrack(
            SubtitleTrack.uri(rawPath, title: p.basename(rawPath)),
          );
          if (currentItem != null) {
            currentItem = currentItem!.copyWith(externalSubtitlePath: rawPath);
            _upsertHistory(currentItem!);
          }
          notifyListeners();
        } else if (danmakuExts.contains(ext)) {
          try {
            danmakuList = await _dandanService.loadLocalDanmakuFile(rawPath);
            danmakuStatus =
                '已通过拖拽加载弹幕 ${p.basename(rawPath)} (${danmakuList.length} 条)';
            notifyListeners();
          } catch (_) {}
        }
      }
    }

    if (mediaItems.isNotEmpty) {
      mediaItems.sort((a, b) => a.title.compareTo(b.title));
      await addItemsToPlaylist(mediaItems, playFirst: true);
    }
  }

  MediaItem _createMediaItem(String filePath) {
    final ext = p.extension(filePath).toLowerCase();
    final kind = _audioExts.contains(ext) ? MediaKind.audio : MediaKind.video;
    final existing = _historyByPath[filePath];
    return existing != null
        ? existing.copyWith(isMissing: false)
        : MediaItem(
            id: filePath.hashCode.toString(),
            path: filePath,
            title: p.basename(filePath),
            kind: kind,
            folderPath: p.dirname(filePath),
          );
  }

  Future<void> addItemsToPlaylist(
    List<MediaItem> items, {
    bool playFirst = false,
  }) async {
    final existingPaths = playlist.map((e) => e.path).toSet();
    final addedItems = <MediaItem>[];
    for (final item in items) {
      if (!existingPaths.contains(item.path)) {
        playlist.add(item);
        addedItems.add(item);
        existingPaths.add(item.path);
      }
      if (!item.isMissing && isMediaMissing(item.path)) {
        await _setMediaMissingState(item.path, false);
      }
    }
    if (addedItems.isNotEmpty) {
      await _storage.addPlaylistItems(addedItems);
    }
    if (playFirst && items.isNotEmpty) {
      final target = addedItems.isNotEmpty ? addedItems.first : items.first;
      await openMedia(target);
    } else {
      notifyListeners();
    }
  }

  double normalizeRate(double r) {
    final tenths = (r * 10).round().clamp(1, 70);
    return tenths / 10.0;
  }

  Future<void> setPlaybackRate(double r) async {
    await player.setRate(normalizeRate(r));
  }

  Future<void> setVolumeLevel(double v) async {
    final clamped = v.clamp(0.0, 150.0);
    if (clamped > 0.01) {
      _lastNonZeroVolume = clamped;
    }
    await player.setVolume(clamped);
  }

  Future<void> toggleMute() async {
    if (!isMuted) {
      _lastNonZeroVolume = volume > 0.01 ? volume : _lastNonZeroVolume;
      await player.setVolume(0.0);
    } else {
      final restore = _lastNonZeroVolume > 0.01 ? _lastNonZeroVolume : 100.0;
      await player.setVolume(restore);
    }
  }

  Future<void> stopAndCloseMedia() async {
    setStatsOverlayVisible(false);
    await _persistCurrentPosition(force: true);
    try {
      await player.stop();
    } catch (_) {}
    currentItem = null;
    playing = false;
    positionNotifier.value = Duration.zero;
    duration = Duration.zero;
    videoParams = const VideoParams();
    chapters = [];
    tracks = const Tracks();
    currentTrack = const Track();
    danmakuList = [];
    danmakuStatus = null;
    dandanCandidates = [];
    clipStart = null;
    clipEnd = null;
    abLoopEnabled = false;
    _wasPlayingBeforePreview = false;
    isManualCropSelecting = false;
    clipCrop = const ClipCropInsets();
    clipTargetWidth = -2;
    clipTargetHeight = -2;
    _lastPersistedPath = null;
    _lastPersistedPosMs = -1;
    _lastPersistedDurMs = -1;
    _lastPersistedSubPath = null;
    _syncStageAvailability();
    notifyListeners();
  }

  Future<bool> openStartupMediaPath(String rawPath) async {
    final normalized = _normalizeDroppedPath(rawPath).trim();
    if (normalized.isEmpty) return false;
    final item = _createMediaItem(normalized);
    final exists = await _checkLocalMediaExists(item.path);
    if (!exists) {
      return openMedia(item, resume: true, fromQueueDrawer: false);
    }
    await addItemsToPlaylist([item], playFirst: true);
    return true;
  }

  Future<bool> openMedia(
    MediaItem item, {
    bool resume = true,
    bool fromQueueDrawer = false,
  }) async {
    final exists = await _checkLocalMediaExists(item.path);
    if (!exists) {
      await _setMediaMissingState(item.path, true);
      if (!fromQueueDrawer && currentItem != null) {
        await stopAndCloseMedia();
      }
      _emitMissingMediaNotice(item.path, fileName: item.title);
      notifyListeners();
      return false;
    }
    await _setMediaMissingState(item.path, false);

    await _persistCurrentPosition(force: true);
    currentItem = item.copyWith(
      lastPlayedAt: DateTime.now(),
      isMissing: false,
    );
    danmakuList = [];
    danmakuStatus = null;
    clipStart = null;
    clipEnd = null;
    abLoopEnabled = false;
    _wasPlayingBeforePreview = false;
    isManualCropSelecting = false;
    clipCrop = const ClipCropInsets();
    clipTargetWidth = -2;
    clipTargetHeight = -2;
    videoParams = const VideoParams();
    tracks = const Tracks();
    currentTrack = const Track();
    _syncStageAvailability();

    await player.open(Media(item.path), play: true);
    await applyMpvPreferences();

    final histEntry = _historyByPath[item.path];
    if (resume && histEntry != null && histEntry.lastPositionMs > 3000) {
      await Future.delayed(const Duration(milliseconds: 250));
      await player.seek(Duration(milliseconds: histEntry.lastPositionMs));
    }

    if (item.externalSubtitlePath != null) {
      await player.setSubtitleTrack(SubtitleTrack.uri(item.externalSubtitlePath!));
    }

    audioHandler?.updateCurrentMedia(
      id: item.path,
      title: item.title,
      duration: item.durationMs > 0
          ? Duration(milliseconds: item.durationMs)
          : null,
    );

    _upsertHistory(currentItem!);
    if (statsOverlayVisible.value) {
      unawaited(_refreshPerformanceStats());
    }
    notifyListeners();
    return true;
  }

  Future<void> playNext({bool fromQueueDrawer = false}) async {
    if (playlist.isEmpty || currentItem == null) return;
    final idx = playlist.indexWhere((e) => e.path == currentItem!.path);
    if (idx >= 0 && idx + 1 < playlist.length) {
      await openMedia(
        playlist[idx + 1],
        fromQueueDrawer: fromQueueDrawer,
      );
    }
  }

  Future<void> playPrevious({bool fromQueueDrawer = false}) async {
    if (playlist.isEmpty || currentItem == null) return;
    final idx = playlist.indexWhere((e) => e.path == currentItem!.path);
    if (idx > 0) {
      await openMedia(
        playlist[idx - 1],
        fromQueueDrawer: fromQueueDrawer,
      );
    }
  }

  Future<void> pickExternalSubtitle() async {
    final file = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: ['srt', 'ass', 'ssa', 'vtt', 'sub'],
    );
    final path = file?.path;
    if (path == null) return;

    await player.setSubtitleTrack(
      SubtitleTrack.uri(path, title: p.basename(path)),
    );
    if (currentItem != null) {
      currentItem = currentItem!.copyWith(externalSubtitlePath: path);
      _upsertHistory(currentItem!);
    }
    notifyListeners();
  }

  Future<void> pickExternalAudio() async {
    final file = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: ['mp3', 'aac', 'm4a', 'flac', 'ogg', 'opus', 'wav'],
    );
    final path = file?.path;
    if (path == null) return;
    await player.setAudioTrack(AudioTrack.uri(path, title: p.basename(path)));
    notifyListeners();
  }

  Future<void> frameStep({bool forward = true}) async {
    if (playing) {
      await player.pause();
    }
    final native = player.platform;
    if (native is NativePlayer) {
      await native.command([forward ? 'frame_step' : 'frame_back_step']);
    } else {
      final fps = videoFps > 0 ? videoFps : 24.0;
      final stepMs = (1000 / fps).round();
      final delta = Duration(milliseconds: forward ? stepMs : -stepMs);
      await player.seek(position + delta);
    }
  }

  Future<bool> executeMpvCommand(String rawCommand) async {
    final tokens = parseMpvCommandTokens(rawCommand);
    if (tokens.isEmpty) return false;
    final native = player.platform;
    if (native is! NativePlayer) return false;
    try {
      await native.command(tokens);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> applyMpvPreferences() async {
    final native = player.platform;
    if (native is! NativePlayer) return;

    await native.setProperty('hwdec', preferences.hwdecMode);
    await native.setProperty(
      'brightness',
      preferences.filters.brightness.round().toString(),
    );
    await native.setProperty(
      'contrast',
      preferences.filters.contrast.round().toString(),
    );
    await native.setProperty(
      'saturation',
      preferences.filters.saturation.round().toString(),
    );
    await native.setProperty(
      'gamma',
      preferences.filters.gamma.round().toString(),
    );

    switch (preferences.aspectMode) {
      case AspectMode.fit:
        await native.setProperty('video-aspect-override', '-1');
        await native.setProperty('panscan', '0.0');
        break;
      case AspectMode.fill:
        await native.setProperty('video-aspect-override', '-1');
        await native.setProperty('panscan', '1.0');
        break;
      case AspectMode.ratio16x9:
        await native.setProperty('video-aspect-override', '16:9');
        await native.setProperty('panscan', '0.0');
        break;
      case AspectMode.ratio21x9:
        await native.setProperty('video-aspect-override', '21:9');
        await native.setProperty('panscan', '0.0');
        break;
      case AspectMode.ratio4x3:
        await native.setProperty('video-aspect-override', '4:3');
        await native.setProperty('panscan', '0.0');
        break;
    }

    // Parse and inject user raw mpv.conf lines (skip properties that detach embedded video output)
    const blockedKeys = {'vo', 'wid', 'force-window', 'gpu-context'};
    for (final rawLine in preferences.rawMpvConf.split('\n')) {
      final line = rawLine.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      final eqIdx = line.indexOf('=');
      if (eqIdx <= 0) continue;
      final key = line.substring(0, eqIdx).trim();
      final val = line.substring(eqIdx + 1).trim();
      if (key.isNotEmpty && !blockedKeys.contains(key)) {
        try {
          await native.setProperty(key, val);
        } catch (_) {}
      }
    }
  }

  Future<void> updatePreferences(MpvPreferences next) async {
    preferences = next;
    themeConfigNotifier.value = (next.seedColorValue, next.useDarkTheme);
    await _storage.savePreferences(next);
    await applyMpvPreferences();
    await _syncAndroidPipState();
    if (statsOverlayVisible.value) {
      unawaited(_refreshPerformanceStats());
    }
    notifyListeners();
  }

  // --- On-Demand Real-Time Performance Debug Overlay ('i' key) ---

  void toggleStatsOverlay() {
    setStatsOverlayVisible(!statsOverlayVisible.value);
  }

  void setStatsOverlayVisible(bool visible) {
    if (_superDisposed) return;
    if (statsOverlayVisible.value == visible) return;
    statsOverlayVisible.value = visible;
    if (visible && _shutdownFuture == null && !_isDisposed) {
      _startStatsMonitoring();
    } else {
      _stopStatsMonitoring();
    }
  }

  void _startStatsMonitoring() {
    if (!_timingsCallbackRegistered) {
      SchedulerBinding.instance.addTimingsCallback(_onFrameTimings);
      _timingsCallbackRegistered = true;
    }
    _statsTimer?.cancel();
    unawaited(_refreshPerformanceStats());
    _statsTimer = Timer.periodic(
      const Duration(milliseconds: 500),
      (_) => unawaited(_refreshPerformanceStats()),
    );
  }

  void _stopStatsMonitoring() {
    _statsTimer?.cancel();
    _statsTimer = null;
    if (_timingsCallbackRegistered) {
      SchedulerBinding.instance.removeTimingsCallback(_onFrameTimings);
      _timingsCallbackRegistered = false;
    }
    _frameTimingWindow.clear();
  }

  void _onFrameTimings(List<FrameTiming> timings) {
    if (_superDisposed || !statsOverlayVisible.value) return;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    for (final t in timings) {
      _frameTimingWindow.addLast((
        tsMs: nowMs,
        buildUs: t.buildDuration.inMicroseconds,
        rasterUs: t.rasterDuration.inMicroseconds,
      ));
    }
    final cutoff = nowMs - 1000;
    while (_frameTimingWindow.isNotEmpty &&
        _frameTimingWindow.first.tsMs < cutoff) {
      _frameTimingWindow.removeFirst();
    }
  }

  Future<String> _safeGetMpvProperty(NativePlayer native, String key) async {
    try {
      return await native.getProperty(key);
    } catch (_) {
      return '';
    }
  }

  Future<void> _refreshPerformanceStats() async {
    if (_pollingStats ||
        _superDisposed ||
        _isDisposed ||
        _shutdownFuture != null ||
        !statsOverlayVisible.value) {
      return;
    }
    _pollingStats = true;
    try {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final cutoff = nowMs - 1000;
      while (_frameTimingWindow.isNotEmpty &&
          _frameTimingWindow.first.tsMs < cutoff) {
        _frameTimingWindow.removeFirst();
      }

      double uiFps = 0.0;
      double avgBuildMs = 0.0;
      double avgRasterMs = 0.0;
      if (_frameTimingWindow.isNotEmpty) {
        uiFps = _frameTimingWindow.length.toDouble();
        int sumBuild = 0;
        int sumRaster = 0;
        for (final sample in _frameTimingWindow) {
          sumBuild += sample.buildUs;
          sumRaster += sample.rasterUs;
        }
        avgBuildMs = sumBuild / _frameTimingWindow.length / 1000.0;
        avgRasterMs = sumRaster / _frameTimingWindow.length / 1000.0;
      }

      final native = player.platform;
      if (native is! NativePlayer) {
        performanceStats.value = PlayerPerformanceStats(
          hwdecConfigured: preferences.hwdecMode,
          width: videoParams.w,
          height: videoParams.h,
          containerFps: videoFps,
          uiFps: uiFps,
          uiBuildMs: avgBuildMs,
          uiRasterMs: avgRasterMs,
        );
        return;
      }

      final values = await Future.wait<String>([
        _safeGetMpvProperty(native, 'hwdec-current'),
        _safeGetMpvProperty(native, 'hwdec-interop'),
        _safeGetMpvProperty(native, 'current-vo'),
        _safeGetMpvProperty(native, 'video-codec'),
        _safeGetMpvProperty(native, 'video-params/pixelformat'),
        _safeGetMpvProperty(native, 'video-params/hw-pixelformat'),
        _safeGetMpvProperty(native, 'video-out-params/pixelformat'),
        _safeGetMpvProperty(native, 'estimated-vf-fps'),
        _safeGetMpvProperty(native, 'container-fps'),
        _safeGetMpvProperty(native, 'estimated-display-fps'),
        _safeGetMpvProperty(native, 'frame-drop-count'),
        _safeGetMpvProperty(native, 'decoder-frame-drop-count'),
        _safeGetMpvProperty(native, 'vo-delayed-frame-count'),
        _safeGetMpvProperty(native, 'avsync'),
      ]);

      if (_superDisposed || _isDisposed || !statsOverlayVisible.value) return;

      final avSyncSec = double.tryParse(values[13]);
      performanceStats.value = PlayerPerformanceStats(
        hwdecCurrent: values[0].trim(),
        hwdecConfigured: preferences.hwdecMode,
        hwdecInterop: values[1].trim(),
        currentVo: values[2].trim(),
        videoCodec: values[3].trim(),
        pixelFormat: values[4].trim(),
        hwPixelFormat: values[5].trim(),
        outPixelFormat: values[6].trim(),
        decodedFps: double.tryParse(values[7]) ?? 0.0,
        containerFps: double.tryParse(values[8]) ?? videoFps,
        displayFps: double.tryParse(values[9]) ?? 0.0,
        droppedFrames: int.tryParse(values[10]) ?? 0,
        decoderDroppedFrames: int.tryParse(values[11]) ?? 0,
        delayedFrames: int.tryParse(values[12]) ?? 0,
        avSyncMs: avSyncSec != null ? avSyncSec * 1000.0 : null,
        width: videoParams.w,
        height: videoParams.h,
        uiFps: uiFps,
        uiBuildMs: avgBuildMs,
        uiRasterMs: avgRasterMs,
      );
    } finally {
      _pollingStats = false;
    }
  }

  // --- Dandanplay Danmaku ---

  Future<void> matchDandanplayForCurrent() async {
    final item = currentItem;
    if (item == null) return;
    isMatchingDanmaku = true;
    danmakuStatus = '正在计算前 16MB MD5 并匹配弹弹play...';
    notifyListeners();

    try {
      final matches = await _dandanService.matchByFile(item.path);
      dandanCandidates = matches;
      if (matches.isEmpty) {
        danmakuStatus = '未自动匹配到剧集，请尝试关键词搜索或导入本地 XML/JSON 弹幕';
      } else {
        await loadDandanEpisode(matches.first);
      }
    } catch (e) {
      danmakuStatus = '弹弹play 匹配失败: $e';
    } finally {
      isMatchingDanmaku = false;
      notifyListeners();
    }
  }

  Future<void> searchDandanEpisodes(String keyword) async {
    isMatchingDanmaku = true;
    danmakuStatus = '正在检索 "$keyword"...';
    notifyListeners();

    try {
      dandanCandidates = await _dandanService.searchEpisodes(keyword);
      danmakuStatus = dandanCandidates.isEmpty
          ? '未找到相关剧集'
          : '找到 ${dandanCandidates.length} 个匹配剧集';
    } catch (e) {
      danmakuStatus = '检索失败: $e';
    } finally {
      isMatchingDanmaku = false;
      notifyListeners();
    }
  }

  Future<void> loadDandanEpisode(DandanEpisodeMatch ep) async {
    isMatchingDanmaku = true;
    danmakuStatus = '正在拉取 ${ep.animeTitle} - ${ep.episodeTitle} 弹幕...';
    notifyListeners();

    try {
      danmakuList = await _dandanService.fetchComments(ep.episodeId);
      danmakuStatus = '已加载 ${danmakuList.length} 条弹幕 (${ep.animeTitle})';
      if (currentItem != null) {
        currentItem = currentItem!.copyWith(dandanEpisodeId: ep.episodeId);
      }
    } catch (e) {
      danmakuStatus = '弹幕拉取失败: $e';
    } finally {
      isMatchingDanmaku = false;
      notifyListeners();
    }
  }

  Future<void> pickLocalDanmakuFile() async {
    final file = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: ['xml', 'json'],
    );
    final path = file?.path;
    if (path == null) return;

    try {
      danmakuList = await _dandanService.loadLocalDanmakuFile(path);
      danmakuStatus =
          '已加载本地弹幕 ${p.basename(path)} (${danmakuList.length} 条)';
    } catch (e) {
      danmakuStatus = '解析本地弹幕失败: $e';
    }
    notifyListeners();
  }

  void updateDanmakuConfig(DanmakuConfig config) {
    danmakuConfig = config;
    notifyListeners();
  }

  // --- Clip Trimming & GIF/AVIF Export ---

  void setClipPointA() {
    clipStart = position;
    if (clipEnd != null && clipEnd! <= clipStart!) {
      clipEnd = null;
    }
    notifyListeners();
  }

  void setClipPointB() {
    clipEnd = position;
    if (clipStart == null || clipStart! >= clipEnd!) {
      clipStart = Duration.zero;
    }
    notifyListeners();
  }

  void clearClipPoints() {
    clipStart = null;
    clipEnd = null;
    abLoopEnabled = false;
    _wasPlayingBeforePreview = false;
    notifyListeners();
  }

  Future<void> toggleAbLoop() async {
    abLoopEnabled = !abLoopEnabled;
    if (abLoopEnabled) {
      _wasPlayingBeforePreview = playing;
      if (clipStart != null && clipEnd != null && clipEnd! > clipStart!) {
        if (position < clipStart! || position >= clipEnd!) {
          await player.seek(clipStart!);
        }
      }
      if (!playing) {
        await player.play();
      }
    } else {
      final shouldResume = _wasPlayingBeforePreview;
      _wasPlayingBeforePreview = false;
      if (shouldResume) {
        if (!playing) {
          await player.play();
        }
      } else {
        if (playing) {
          await player.pause();
        }
      }
    }
    notifyListeners();
  }

  void setClipFormat(ClipExportFormat format) {
    if (clipFormat == format) return;
    clipFormat = format;
    if (format == ClipExportFormat.losslessCopy) {
      isManualCropSelecting = false;
    }
    final nextPrefs = preferences.copyWith(clipFormat: format);
    preferences = nextPrefs;
    unawaited(_storage.savePreferences(nextPrefs));
    notifyListeners();
  }

  void setManualCropSelecting(bool selecting) {
    if (isManualCropSelecting == selecting) return;
    isManualCropSelecting = selecting;
    notifyListeners();
  }

  static int _normalizeClipDimension(int value) {
    if (value == -2) return -2;
    if (value <= 0) return 0;
    return value.clamp(1, 16384).toInt();
  }

  void setClipAspectLinked(bool linked) {
    if (clipAspectLinked == linked) return;
    clipAspectLinked = linked;
    if (linked) {
      clipTargetHeight = -2;
    } else {
      final srcW = videoParams.w ?? 0;
      final srcH = videoParams.h ?? 0;
      final cropW = srcW - clipCrop.left - clipCrop.right;
      final cropH = srcH - clipCrop.top - clipCrop.bottom;
      final effW = cropW > 0 ? cropW : srcW;
      final effH = cropH > 0 ? cropH : srcH;
      if (effW > 0 && effH > 0) {
        if (clipTargetWidth == -2 && clipTargetHeight == -2) {
          clipTargetWidth = effW.clamp(1, 16384).toInt();
          clipTargetHeight = effH.clamp(1, 16384).toInt();
        } else if (clipTargetWidth > 0 && clipTargetHeight == -2) {
          clipTargetHeight =
              (clipTargetWidth * effH / effW).round().clamp(1, 16384).toInt();
        } else if (clipTargetWidth == -2 && clipTargetHeight > 0) {
          clipTargetWidth =
              (clipTargetHeight * effW / effH).round().clamp(1, 16384).toInt();
        } else if (clipTargetWidth == 0 && clipTargetHeight == -2) {
          clipTargetHeight = effH.clamp(1, 16384).toInt();
        } else if (clipTargetWidth == -2 && clipTargetHeight == 0) {
          clipTargetWidth = effW.clamp(1, 16384).toInt();
        }
      }
    }
    notifyListeners();
  }

  void setClipCrop(ClipCropInsets crop) {
    if (clipCrop == crop) return;
    clipCrop = crop;
    notifyListeners();
  }

  void clearClipCrop() {
    if (clipCrop.isEmpty) return;
    clipCrop = const ClipCropInsets();
    notifyListeners();
  }

  void setClipTargetWidth(int width) {
    final normalized = _normalizeClipDimension(width);
    if (clipTargetWidth == normalized) return;
    clipTargetWidth = normalized;
    notifyListeners();
  }

  void setClipTargetHeight(int height) {
    final normalized = _normalizeClipDimension(height);
    if (clipTargetHeight == normalized) return;
    clipTargetHeight = normalized;
    notifyListeners();
  }

  void setClipTargetDimensions(int width, int height) {
    final normW = _normalizeClipDimension(width);
    final normH = _normalizeClipDimension(height);
    if (clipTargetWidth == normW && clipTargetHeight == normH) return;
    clipTargetWidth = normW;
    clipTargetHeight = normH;
    notifyListeners();
  }

  void clearClipTargetDimensions() {
    if (clipTargetWidth == -2 && clipTargetHeight == -2) return;
    clipTargetWidth = -2;
    clipTargetHeight = -2;
    notifyListeners();
  }

  void setClipCrf(int crf) {
    final clamped = crf.clamp(18, 42);
    if (clipCrf == clamped) return;
    clipCrf = clamped;
    final nextPrefs = preferences.copyWith(clipCrf: clamped);
    preferences = nextPrefs;
    unawaited(_storage.savePreferences(nextPrefs));
    notifyListeners();
  }

  void setClipPreset(int preset) {
    final clamped = preset.clamp(4, 10);
    if (clipPreset == clamped) return;
    clipPreset = clamped;
    final nextPrefs = preferences.copyWith(clipPreset: clamped);
    preferences = nextPrefs;
    unawaited(_storage.savePreferences(nextPrefs));
    notifyListeners();
  }

  void setClipVideoEncThreads(int threads) {
    final normalized = threads <= 0 ? 0 : threads.clamp(1, maxVideoEncThreads);
    if (clipVideoEncThreads == normalized) return;
    clipVideoEncThreads = normalized;
    final nextPrefs = preferences.copyWith(clipVideoEncThreads: normalized);
    preferences = nextPrefs;
    unawaited(_storage.savePreferences(nextPrefs));
    notifyListeners();
  }

  void setClipMoreOptionsExpanded(bool expanded) {
    if (clipMoreOptionsExpanded == expanded) return;
    clipMoreOptionsExpanded = expanded;
    final nextPrefs = preferences.copyWith(clipMoreOptionsExpanded: expanded);
    preferences = nextPrefs;
    unawaited(_storage.savePreferences(nextPrefs));
    notifyListeners();
  }

  String get currentExportDirectoryPath {
    if (customExportDir != null && customExportDir!.isNotEmpty) {
      return customExportDir!;
    }
    if (currentItem != null) {
      return p.dirname(currentItem!.path);
    }
    return '';
  }

  Future<String?> openExportDirectory() async {
    final dirPath = currentExportDirectoryPath.isNotEmpty
        ? currentExportDirectoryPath
        : await getAppDataDirectoryPath();
    return openDirectoryOrFallback(dirPath);
  }

  void setCustomExportDir(String? dirPath) {
    customExportDir = dirPath;
    exportNeedsFolderPick = false;
    notifyListeners();
  }

  Future<String?> pickExportDirectory() async {
    final Uri? dirUri;
    try {
      dirUri = await FilePicker.pickDirectory(dialogTitle: '选择剪辑导出保存目录');
    } catch (_) {
      return null;
    }
    final selected = _resolvePickedDirectoryPath(dirUri);
    if (selected != null && selected.isNotEmpty) {
      customExportDir = selected;
      exportNeedsFolderPick = false;
      notifyListeners();
    }
    return selected;
  }

  Future<bool> _canWriteToDirectory(Directory dir) async {
    try {
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      final probe = File(
        p.join(dir.path, '.aurampv_write_probe_${DateTime.now().microsecondsSinceEpoch}'),
      );
      await probe.writeAsString('ok', flush: true);
      if (await probe.exists()) {
        await probe.delete();
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> cancelClipExport() async {
    if (!isExporting) return;
    exportLog = '正在中止导出...';
    notifyListeners();
    await _ffmpegService.cancelExport();
  }

  Future<void> runClipExport({
    String? overrideOutputDir,
  }) async {
    if (isExporting) return;
    final item = currentItem;
    if (item == null || clipStart == null || clipEnd == null) return;
    if (clipEnd! <= clipStart!) return;

    final srcW = videoParams.w;
    final srcH = videoParams.h;
    if (srcW == null || srcW <= 0 ||  srcH == null || srcH <= 0) {
      exportLog = '无法获取有效的视频画面尺寸，无法导出';
      notifyListeners();
      return;
    }
    if (clipFormat != ClipExportFormat.losslessCopy) {
      final validW = clipTargetWidth == -2 || clipTargetWidth > 0;
      final validH = clipTargetHeight == -2 || clipTargetHeight > 0;
      if (!validW || !validH) {
        exportLog = '输出宽高无效，请输入大于 0 的数值或留空自动计算';
        notifyListeners();
        return;
      }
      if (srcW - clipCrop.left - clipCrop.right <= 0 ||
          srcH - clipCrop.top - clipCrop.bottom <= 0) {
        exportLog = '裁剪后画面尺寸无效，请调整裁剪边距';
        notifyListeners();
        return;
      }
    }

    exportNeedsFolderPick = false;
    final targetDirPath = overrideOutputDir ?? customExportDir ?? p.dirname(item.path);
    final exportDir = Directory(targetDirPath);

    final writable = await _canWriteToDirectory(exportDir);
    if (!writable) {
      exportNeedsFolderPick = true;
      exportLog = '目录 "${exportDir.path}" 没有写入权限，请手动选择保存目录';
      notifyListeners();
      return;
    }

    if (abLoopEnabled) {
      abLoopEnabled = false;
    }
    if (playing) {
      await player.pause();
    }

    isExporting = true;
    exportProgress = 0.0;
    exportLog = '准备 FFmpeg 导出任务...';
    lastExportedFile = null;
    notifyListeners();

    try {
      final baseName = p.basenameWithoutExtension(item.path);
      final ts = DateTime.now().millisecondsSinceEpoch;
      final ext = clipFormat.fileExtension;
      final outputPath = p.join(exportDir.path, '${baseName}_clip_$ts.$ext');

      final req = ClipExportRequest(
        inputPath: item.path,
        outputPath: outputPath,
        start: clipStart!,
        end: clipEnd!,
        format: clipFormat,
        targetWidth: clipTargetWidth,
        targetHeight: clipTargetHeight,
        crop: clipCrop,
        sourceWidth: srcW,
        sourceHeight: srcH,
        crf: clipCrf,
        preset: clipPreset,
        videoEncThreads: clipVideoEncThreads,
      );

      await _ffmpegService.exportClip(
        req,
        onProgress: (prog, line) {
          if (prog >= 0) exportProgress = prog;
          exportLog = line;
          notifyListeners();
        },
      );
      lastExportedFile = outputPath;
    } on ExportCancelledException {
      lastExportedFile = null;
      exportProgress = 0.0;
      exportLog = '已手动中止导出';
    } catch (e) {
      exportLog = '导出错误: $e';
    } finally {
      isExporting = false;
      notifyListeners();
    }
  }

  Future<void> _persistCurrentPosition({bool force = false}) async {
    final item = currentItem;
    if (item == null) return;

    final posMs = position.inMilliseconds;
    final durMs = duration.inMilliseconds;
    final sameFile = _lastPersistedPath == item.path;
    final sameSub = _lastPersistedSubPath == item.externalSubtitlePath;
    final exactSameState = sameFile &&
        sameSub &&
        _lastPersistedPosMs == posMs &&
        _lastPersistedDurMs == durMs;

    if (exactSameState) return;

    if (!force) {
      if (!playing) return;
      if (sameFile &&
          sameSub &&
          (posMs - _lastPersistedPosMs).abs() < 2000 &&
          _lastPersistedDurMs == durMs) {
        return;
      }
    }

    final isNewHistoryPath = !_historyByPath.containsKey(item.path);
    final updated = item.copyWith(
      durationMs: durMs,
      lastPositionMs: posMs,
      lastPlayedAt: DateTime.now(),
    );
    currentItem = updated;
    _upsertHistory(updated);
    await _storage.upsertHistoryItem(updated);
    if (isNewHistoryPath && history.length >= 200) {
      unawaited(_storage.trimHistory(maxEntries: 200));
    }

    _lastPersistedPath = item.path;
    _lastPersistedPosMs = posMs;
    _lastPersistedDurMs = durMs;
    _lastPersistedSubPath = item.externalSubtitlePath;
  }

  void _upsertHistory(MediaItem updated) {
    _historyByPath[updated.path] = updated;
    history.removeWhere((h) => h.path == updated.path);
    history.insert(0, updated);
    if (history.length > 200) {
      final removed = history.sublist(200);
      for (final old in removed) {
        _historyByPath.remove(old.path);
      }
      history = history.sublist(0, 200);
    }
  }

  Future<void> removeFromPlaylist(MediaItem item) async {
    playlist.removeWhere((e) => e.path == item.path);
    _pruneMissingMediaPaths();
    await _storage.removePlaylistItem(item.path);
    notifyListeners();
  }

  Future<void> clearPlaylist() async {
    if (playlist.isEmpty) return;
    playlist.clear();
    _pruneMissingMediaPaths();
    await _storage.clearPlaylist();
    notifyListeners();
  }

  Future<void> clearHistory() async {
    if (history.isEmpty && _historyByPath.isEmpty) return;
    history.clear();
    _historyByPath.clear();
    _pruneMissingMediaPaths();
    await _storage.clearHistory();
    notifyListeners();
  }

  @override
  void notifyListeners() {
    if (_superDisposed) return;
    super.notifyListeners();
  }

  /// Gracefully unmounts video textures, unhooks mpv FFI callbacks,
  /// stops playback, and disposes libmpv before the OS destroys the GL window.
  Future<void> shutdown() {
    if (_isDisposed) return Future.value();
    return _shutdownFuture ??= _performShutdown();
  }

  Future<void> _performShutdown() async {
    _resumeTimer?.cancel();
    _resumeTimer = null;
    _stopStatsMonitoring();
    if (!_superDisposed) {
      statsOverlayVisible.value = false;
    }

    try {
      await _persistCurrentPosition(force: true)
          .timeout(const Duration(milliseconds: 500));
    } catch (_) {}

    final subs = List<StreamSubscription<dynamic>>.from(_subs);
    _subs.clear();
    for (final s in subs) {
      try {
        await s.cancel();
      } catch (_) {}
    }

    // Unmount Video & Danmaku widgets so Flutter releases its FlTexture/GL
    // hooks while the GTK window and OpenGL context are still alive.
    final hadActiveMedia = currentItem != null || playing;
    currentItem = null;
    playing = false;
    _syncStageAvailability();
    notifyListeners();
    if (hadActiveMedia) {
      await Future<void>.delayed(const Duration(milliseconds: 80));
    }

    final native = player.platform;
    if (native is NativePlayer) {
      for (final prop in const ['chapter-list', 'container-fps']) {
        try {
          await native
              .unobserveProperty(prop, waitForInitialization: false)
              .timeout(const Duration(milliseconds: 250));
        } catch (_) {}
      }
    }

    try {
      await player.stop().timeout(const Duration(milliseconds: 600));
    } catch (_) {}

    try {
      await player.dispose().timeout(const Duration(seconds: 2));
    } catch (_) {}

    try {
      await _storage.close().timeout(const Duration(milliseconds: 500));
    } catch (_) {}

    _isDisposed = true;
    _syncStageAvailability();
  }

  @override
  void dispose() {
    _resumeTimer?.cancel();
    _resumeTimer = null;
    _stopStatsMonitoring();
    final subs = List<StreamSubscription<dynamic>>.from(_subs);
    _subs.clear();
    for (final s in subs) {
      s.cancel();
    }
    if (!_isDisposed && _shutdownFuture == null) {
      unawaited(shutdown());
    }
    _superDisposed = true;
    positionNotifier.dispose();
    themeConfigNotifier.dispose();
    hasActiveMediaNotifier.dispose();
    statsOverlayVisible.dispose();
    performanceStats.dispose();
    missingMediaNoticeNotifier.dispose();
    super.dispose();
  }
}
