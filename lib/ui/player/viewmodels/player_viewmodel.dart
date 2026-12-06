import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:path/path.dart' as p;
import '../../../models/media_models.dart';
import '../../../services/dandanplay_service.dart';
import '../../../services/ffmpeg_service.dart';
import '../../home/viewmodels/home_viewmodel.dart';

/// Dedicated playback-session ViewModel scoped to the active PlayerScreen.
/// Created when entering playback and disposed when stopping/exiting to home.
class PlayerViewModel extends ChangeNotifier {
  final HomeViewModel app;

  late final Player player;
  late final VideoController videoController;

  final DandanplayService _dandanService = const DandanplayService();
  final FfmpegService _ffmpegService = FfmpegService();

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

  final ValueNotifier<bool> statsOverlayVisible = ValueNotifier<bool>(false);
  final ValueNotifier<PlayerPerformanceStats> performanceStats =
      ValueNotifier<PlayerPerformanceStats>(const PlayerPerformanceStats());
  final ValueNotifier<({int seq, bool openQueueDrawer})?>
      playerAlertNoticeNotifier = ValueNotifier(null);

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

  Timer? _resumeTimer;
  Timer? _statsTimer;
  bool _timingsCallbackRegistered = false;
  bool _pollingStats = false;
  final Queue<({int tsMs, int buildUs, int rasterUs})> _frameTimingWindow =
      Queue();
  final List<StreamSubscription<dynamic>> _subs = [];

  bool _isClosing = false;
  bool _engineDisposed = false;
  bool _superDisposed = false;

  String? _lastPersistedPath;
  int _lastPersistedPosMs = -1;
  int _lastPersistedDurMs = -1;
  String? _lastPersistedSubPath;

  int _playerAlertNoticeSeq = 0;
  int _openAttemptSeq = 0;
  int? _handledErrorSeq;
  bool _isOpeningMedia = false;
  final Random _random = Random();
  double _lastNonZeroVolume = 100.0;

  MpvPreferences get preferences => app.preferences;
  List<MediaItem> get playlist => app.playlist;
  bool get isMuted => volume <= 0.01;
  bool get isClosing => _isClosing;
  bool get isDisposed => _engineDisposed || _superDisposed;

  int get maxVideoEncThreads =>
      Platform.numberOfProcessors > 0 ? Platform.numberOfProcessors : 4;

  int get defaultVideoEncThreads =>
      (maxVideoEncThreads ~/ 2).clamp(1, maxVideoEncThreads);

  bool get isClipCropPreviewActive =>
      abLoopEnabled &&
      !isManualCropSelecting &&
      clipFormat != ClipExportFormat.losslessCopy &&
      clipCrop.hasCrop;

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

  PlayerViewModel({required this.app}) {
    final prefs = app.preferences;
    clipFormat = prefs.clipFormat;
    clipCrf = prefs.clipCrf.clamp(18, 42);
    clipPreset = prefs.clipPreset.clamp(4, 10);
    final savedThreads = prefs.clipVideoEncThreads;
    clipVideoEncThreads = savedThreads == null
        ? defaultVideoEncThreads
        : (savedThreads == 0 ? 0 : savedThreads.clamp(1, maxVideoEncThreads));
    clipMoreOptionsExpanded = prefs.clipMoreOptionsExpanded;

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
    unawaited(applyMpvPreferences());
    unawaited(_observeMpvProperties());

    _resumeTimer = Timer.periodic(const Duration(seconds: 10), (_) {
      _persistCurrentPosition();
    });
  }

  void _bindStreams() {
    _subs.add(player.stream.playing.listen((v) {
      final wasPlaying = playing;
      playing = v;
      if (wasPlaying && !v) {
        unawaited(_persistCurrentPosition(force: true));
      }
      notifyListeners();
    }));

    _subs.add(player.stream.position.listen((v) {
      if (_superDisposed || _isClosing) return;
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

    _subs.add(player.stream.completed.listen((completed) {
      if (!completed ||
          _isOpeningMedia ||
          _isClosing ||
          _engineDisposed ||
          currentItem == null) {
        return;
      }
      unawaited(_handlePlaybackCompleted());
    }));

    _subs.add(player.stream.error.listen((msg) {
      final item = currentItem;
      if (item == null || _isClosing || _engineDisposed || _isOpeningMedia) {
        return;
      }
      if (_handledErrorSeq == _openAttemptSeq) return;
      final localPath = app.resolveLocalFilePath(item.path);
      final missingOnDisk =
          localPath != null && !File(localPath).existsSync();
      final lowerMsg = msg.toLowerCase();
      final looksFatal = missingOnDisk ||
          (!playing &&
              (lowerMsg.contains('failed to open') ||
                  lowerMsg.contains('no such file') ||
                  lowerMsg.contains('cannot open') ||
                  lowerMsg.contains('error opening') ||
                  lowerMsg.contains('unrecognized file format') ||
                  lowerMsg.contains('loading failed')));
      if (looksFatal) {
        _handledErrorSeq = _openAttemptSeq;
        unawaited(
          _handleRuntimePlaybackFailure(
            item,
            isMissingFile: missingOnDisk,
          ),
        );
      }
    }));
  }

  void _emitPlayerAlertNotice({bool openQueueDrawer = true}) {
    if (_superDisposed || _isClosing || _engineDisposed) return;
    playerAlertNoticeNotifier.value = (
      seq: ++_playerAlertNoticeSeq,
      openQueueDrawer: openQueueDrawer,
    );
  }

  Future<void> _handleRuntimePlaybackFailure(
    MediaItem item, {
    required bool isMissingFile,
  }) async {
    if (_superDisposed || _isClosing || _engineDisposed) return;
    if (isMissingFile) {
      await app.setMediaMissingState(item.path, true);
    }
    try {
      await player.pause();
    } catch (_) {}
    playing = false;
    app.emitMissingMediaNotice(item.path, fileName: item.title);
    await _handlePlaybackFailure(
      failedItem: item,
      isMissingFile: isMissingFile,
    );
  }

  Future<void> _observeMpvProperties() async {
    final native = player.platform;
    if (native is! NativePlayer || _isClosing || _engineDisposed) {
      return;
    }
    try {
      await native.waitForPlayerInitialization;
      if (_isClosing || _engineDisposed) return;

      await native.observeProperty('chapter-list', (value) async {
        if (_isClosing || _engineDisposed) return;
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
          if (_isClosing || _engineDisposed) return;
          chapters = parsed;
          notifyListeners();
        } catch (_) {}
      });

      if (_isClosing || _engineDisposed) return;
      await native.observeProperty('container-fps', (value) async {
        if (_isClosing || _engineDisposed) return;
        final parsed = double.tryParse(value);
        if (parsed != null && parsed > 0) {
          videoFps = parsed;
          notifyListeners();
        }
      });
    } catch (_) {}
  }

  Future<void> enterPictureInPicture() async {
    if (!Platform.isAndroid || _isClosing || _engineDisposed) return;
    try {
      await const MethodChannel('com.aurampv.player/pip').invokeMethod(
        'enterPip',
        {
          'width': videoParams.dw ?? 16,
          'height': videoParams.dh ?? 9,
        },
      );
    } catch (_) {}
  }

  Future<void> onPreferencesUpdated() async {
    if (_isClosing || _engineDisposed) return;
    await applyMpvPreferences();
    if (statsOverlayVisible.value) {
      unawaited(_refreshPerformanceStats());
    }
    notifyListeners();
  }

  Future<void> updatePreferences(MpvPreferences next) async {
    await app.updatePreferences(next);
  }

  Future<void> setPlaybackLoopMode(PlaybackLoopMode mode) async {
    await app.setPlaybackLoopMode(mode);
  }

  Future<String?> openAppDataDirectory() => app.openAppDataDirectory();

  Future<void> stopAndCloseMedia() => app.closePlayerSession();

  double normalizeRate(double r) {
    final tenths = (r * 10).round().clamp(1, 70);
    return tenths / 10.0;
  }

  Future<void> setPlaybackRate(double r) async {
    if (_isClosing || _engineDisposed) return;
    await player.setRate(normalizeRate(r));
  }

  Future<void> setVolumeLevel(double v) async {
    if (_isClosing || _engineDisposed) return;
    final clamped = v.clamp(0.0, 150.0);
    if (clamped > 0.01) {
      _lastNonZeroVolume = clamped;
    }
    await player.setVolume(clamped);
  }

  Future<void> toggleMute() async {
    if (_isClosing || _engineDisposed) return;
    if (!isMuted) {
      _lastNonZeroVolume = volume > 0.01 ? volume : _lastNonZeroVolume;
      await player.setVolume(0.0);
    } else {
      final restore = _lastNonZeroVolume > 0.01 ? _lastNonZeroVolume : 100.0;
      await player.setVolume(restore);
    }
  }

  Future<bool> openMediaInternal(
    MediaItem item, {
    bool resume = true,
    bool fromQueueDrawer = false,
    Set<String>? triedFailedPaths,
  }) async {
    if (_isClosing || _engineDisposed) return false;
    final attemptSeq = ++_openAttemptSeq;
    _handledErrorSeq = null;
    _isOpeningMedia = true;

    await _persistCurrentPosition(force: true);
    if (attemptSeq != _openAttemptSeq || _isClosing || _engineDisposed) {
      return false;
    }

    currentItem = item.copyWith(lastPlayedAt: DateTime.now());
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
    notifyListeners();

    final exists = await app.checkLocalMediaExists(item.path);
    if (attemptSeq != _openAttemptSeq || _isClosing || _engineDisposed) {
      return false;
    }

    if (!exists) {
      _isOpeningMedia = false;
      await app.setMediaMissingState(item.path, true);
      try {
        await player.stop();
      } catch (_) {}
      playing = false;
      app.emitMissingMediaNotice(item.path, fileName: item.title);
      notifyListeners();
      return _handlePlaybackFailure(
        failedItem: item,
        isMissingFile: true,
        fromQueueDrawer: fromQueueDrawer,
        triedFailedPaths: triedFailedPaths,
      );
    }

    await app.setMediaMissingState(item.path, false);
    if (attemptSeq != _openAttemptSeq || _isClosing || _engineDisposed) {
      return false;
    }
    currentItem = currentItem?.copyWith(isMissing: false);

    try {
      await player.open(Media(item.path), play: true);
    } catch (_) {
      _isOpeningMedia = false;
      try {
        await player.pause();
      } catch (_) {}
      playing = false;
      app.emitMissingMediaNotice(item.path, fileName: item.title);
      notifyListeners();
      return _handlePlaybackFailure(
        failedItem: item,
        isMissingFile: false,
        fromQueueDrawer: fromQueueDrawer,
        triedFailedPaths: triedFailedPaths,
      );
    }
    if (attemptSeq != _openAttemptSeq || _isClosing || _engineDisposed) {
      return false;
    }

    await applyMpvPreferences();

    final histEntry = app.historyEntryForPath(item.path);
    final isAlreadyCompleted =
        (histEntry?.isCompleted ?? false) ||
        (histEntry == null && item.isCompleted);
    final shouldResume = resume &&
        !isAlreadyCompleted &&
        histEntry != null &&
        histEntry.lastPositionMs > 3000;
    if (shouldResume) {
      await Future.delayed(const Duration(milliseconds: 250));
      if (attemptSeq == _openAttemptSeq && !_isClosing && !_engineDisposed) {
        await player.seek(Duration(milliseconds: histEntry.lastPositionMs));
      }
    }

    if (item.externalSubtitlePath != null) {
      await player.setSubtitleTrack(
        SubtitleTrack.uri(item.externalSubtitlePath!),
      );
    }

    app.audioHandler?.updateCurrentMedia(
      id: item.path,
      title: item.title,
      duration: item.durationMs > 0
          ? Duration(milliseconds: item.durationMs)
          : null,
    );

    if (currentItem != null) {
      final activeDurMs = currentItem!.durationMs > 0
          ? currentItem!.durationMs
          : (histEntry?.durationMs ?? 0);
      currentItem = currentItem!.copyWith(
        durationMs: activeDurMs,
        lastPositionMs: shouldResume ? histEntry.lastPositionMs : 0,
        isCompleted: false,
        lastPlayedAt: DateTime.now(),
      );
      await app.persistHistoryItem(currentItem!);
      _lastPersistedPath = currentItem!.path;
      _lastPersistedPosMs = currentItem!.lastPositionMs;
      _lastPersistedDurMs = currentItem!.durationMs;
      _lastPersistedSubPath = currentItem!.externalSubtitlePath;
    }
    if (statsOverlayVisible.value) {
      unawaited(_refreshPerformanceStats());
    }
    _isOpeningMedia = false;
    notifyListeners();
    return true;
  }

  MediaItem? _selectNextQueueCandidate({
    required String currentPath,
    required PlaybackLoopMode mode,
    Set<String> excludedPaths = const <String>{},
  }) {
    final queue = app.playlist;
    if (queue.isEmpty) return null;
    switch (mode) {
      case PlaybackLoopMode.singleOnce:
      case PlaybackLoopMode.singleLoop:
        return null;
      case PlaybackLoopMode.queueOnce:
        final idx = queue.indexWhere((e) => e.path == currentPath);
        final start = idx >= 0 ? idx + 1 : 0;
        for (int i = start; i < queue.length; i++) {
          final cand = queue[i];
          if (!excludedPaths.contains(cand.path)) return cand;
        }
        return null;
      case PlaybackLoopMode.queueLoop:
        final idx = queue.indexWhere((e) => e.path == currentPath);
        final base = idx >= 0 ? idx : -1;
        for (int offset = 1; offset <= queue.length; offset++) {
          final cand = queue[(base + offset) % queue.length];
          if (!excludedPaths.contains(cand.path)) return cand;
        }
        return null;
      case PlaybackLoopMode.queueShuffle:
        var candidates = queue
            .where(
              (e) =>
                  !excludedPaths.contains(e.path) &&
                  (queue.length == 1 || e.path != currentPath),
            )
            .toList();
        if (candidates.isEmpty) {
          candidates =
              queue.where((e) => !excludedPaths.contains(e.path)).toList();
        }
        if (candidates.isEmpty) return null;
        return candidates[_random.nextInt(candidates.length)];
    }
  }

  Future<bool> _handlePlaybackFailure({
    required MediaItem failedItem,
    required bool isMissingFile,
    bool fromQueueDrawer = false,
    Set<String>? triedFailedPaths,
  }) async {
    final mode = preferences.playbackLoopMode;
    final shouldPause =
        !mode.isQueueLoopMode || preferences.pauseOnPlaybackFailure;

    if (shouldPause) {
      try {
        await player.pause();
      } catch (_) {}
      playing = false;
      _emitPlayerAlertNotice(openQueueDrawer: true);
      notifyListeners();
      return false;
    }

    final tried = triedFailedPaths ?? <String>{};
    tried.add(failedItem.path);
    final nextItem = _selectNextQueueCandidate(
      currentPath: failedItem.path,
      mode: mode,
      excludedPaths: tried,
    );
    if (nextItem == null) {
      try {
        await player.pause();
      } catch (_) {}
      playing = false;
      _emitPlayerAlertNotice(openQueueDrawer: true);
      notifyListeners();
      return false;
    }

    return openMediaInternal(
      nextItem,
      resume: true,
      fromQueueDrawer: fromQueueDrawer,
      triedFailedPaths: tried,
    );
  }

  Future<void> _markCurrentItemCompleted() async {
    final item = currentItem;
    if (item == null) return;
    final durMs =
        duration.inMilliseconds > 0 ? duration.inMilliseconds : item.durationMs;
    final completedItem = item.copyWith(
      durationMs: durMs,
      lastPositionMs: 0,
      isCompleted: true,
      lastPlayedAt: DateTime.now(),
    );
    currentItem = completedItem;
    _lastPersistedPath = completedItem.path;
    _lastPersistedPosMs = 0;
    _lastPersistedDurMs = durMs;
    _lastPersistedSubPath = completedItem.externalSubtitlePath;
    final isNewHistoryPath = app.historyEntryForPath(item.path) == null;
    await app.persistHistoryItem(completedItem, trim: isNewHistoryPath);
  }

  Future<void> _handlePlaybackCompleted() async {
    final item = currentItem;
    if (item == null || _isClosing || _engineDisposed) return;

    await _markCurrentItemCompleted();

    final mode = preferences.playbackLoopMode;
    switch (mode) {
      case PlaybackLoopMode.singleOnce:
        playing = false;
        notifyListeners();
        return;
      case PlaybackLoopMode.singleLoop:
        await player.seek(Duration.zero);
        await player.play();
        return;
      case PlaybackLoopMode.queueOnce:
      case PlaybackLoopMode.queueLoop:
      case PlaybackLoopMode.queueShuffle:
        final next = _selectNextQueueCandidate(
          currentPath: item.path,
          mode: mode,
        );
        if (next == null) {
          playing = false;
          _emitPlayerAlertNotice(openQueueDrawer: true);
          notifyListeners();
          return;
        }
        await openMediaInternal(next, resume: true);
        return;
    }
  }

  Future<void> playNext({bool fromQueueDrawer = false}) async {
    final queue = app.playlist;
    if (queue.isEmpty || currentItem == null) return;
    final mode = preferences.playbackLoopMode;
    final next = _selectNextQueueCandidate(
      currentPath: currentItem!.path,
      mode: mode == PlaybackLoopMode.queueShuffle
          ? PlaybackLoopMode.queueShuffle
          : (mode == PlaybackLoopMode.queueLoop
              ? PlaybackLoopMode.queueLoop
              : PlaybackLoopMode.queueOnce),
    );
    if (next != null) {
      await openMediaInternal(next, fromQueueDrawer: fromQueueDrawer);
    }
  }

  Future<void> playPrevious({bool fromQueueDrawer = false}) async {
    final queue = app.playlist;
    if (queue.isEmpty || currentItem == null) return;
    final idx = queue.indexWhere((e) => e.path == currentItem!.path);
    if (idx > 0) {
      await openMediaInternal(
        queue[idx - 1],
        fromQueueDrawer: fromQueueDrawer,
      );
    }
  }

  Future<void> loadExternalSubtitlePath(String path) async {
    if (_isClosing || _engineDisposed) return;
    await player.setSubtitleTrack(
      SubtitleTrack.uri(path, title: p.basename(path)),
    );
    if (currentItem != null) {
      currentItem = currentItem!.copyWith(externalSubtitlePath: path);
      await app.persistHistoryItem(currentItem!);
    }
    notifyListeners();
  }

  Future<void> pickExternalSubtitle() async {
    final file = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: ['srt', 'ass', 'ssa', 'vtt', 'sub'],
    );
    final path = file?.path;
    if (path == null) return;
    await loadExternalSubtitlePath(path);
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
    if (_isClosing || _engineDisposed) return;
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
    if (_isClosing || _engineDisposed) return false;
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
    if (_isClosing || _engineDisposed) return;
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

    try {
      await native.setProperty(
        'loop-file',
        preferences.playbackLoopMode == PlaybackLoopMode.singleLoop
            ? 'inf'
            : 'no',
      );
    } catch (_) {}
  }

  // --- On-Demand Real-Time Performance Debug Overlay ('i' key) ---

  void toggleStatsOverlay() {
    setStatsOverlayVisible(!statsOverlayVisible.value);
  }

  void setStatsOverlayVisible(bool visible) {
    if (_superDisposed) return;
    if (statsOverlayVisible.value == visible) return;
    statsOverlayVisible.value = visible;
    if (visible && !_isClosing && !_engineDisposed) {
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
        _isClosing ||
        _engineDisposed ||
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

      if (_superDisposed || _isClosing || _engineDisposed || !statsOverlayVisible.value) {
        return;
      }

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

  Future<void> loadLocalDanmakuPath(String path) async {
    try {
      danmakuList = await _dandanService.loadLocalDanmakuFile(path);
      danmakuStatus =
          '已加载本地弹幕 ${p.basename(path)} (${danmakuList.length} 条)';
    } catch (e) {
      danmakuStatus = '解析本地弹幕失败: $e';
    }
    notifyListeners();
  }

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
    await loadLocalDanmakuPath(path);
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
    unawaited(
      app.updatePreferences(preferences.copyWith(clipFormat: format)),
    );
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
    unawaited(app.updatePreferences(preferences.copyWith(clipCrf: clamped)));
    notifyListeners();
  }

  void setClipPreset(int preset) {
    final clamped = preset.clamp(4, 10);
    if (clipPreset == clamped) return;
    clipPreset = clamped;
    unawaited(app.updatePreferences(preferences.copyWith(clipPreset: clamped)));
    notifyListeners();
  }

  void setClipVideoEncThreads(int threads) {
    final normalized = threads <= 0 ? 0 : threads.clamp(1, maxVideoEncThreads);
    if (clipVideoEncThreads == normalized) return;
    clipVideoEncThreads = normalized;
    unawaited(
      app.updatePreferences(
        preferences.copyWith(clipVideoEncThreads: normalized),
      ),
    );
    notifyListeners();
  }

  void setClipMoreOptionsExpanded(bool expanded) {
    if (clipMoreOptionsExpanded == expanded) return;
    clipMoreOptionsExpanded = expanded;
    unawaited(
      app.updatePreferences(
        preferences.copyWith(clipMoreOptionsExpanded: expanded),
      ),
    );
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
        : await app.getAppDataDirectoryPath();
    return app.openDirectoryOrFallback(dirPath);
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
    final selected = app.resolvePickedDirectoryPath(dirUri);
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
        p.join(
          dir.path,
          '.aurampv_write_probe_${DateTime.now().microsecondsSinceEpoch}',
        ),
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
    if (srcW == null || srcW <= 0 || srcH == null || srcH <= 0) {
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
    final targetDirPath =
        overrideOutputDir ?? customExportDir ?? p.dirname(item.path);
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

    if (item.isCompleted) {
      final movedBackToMiddle =
          playing && posMs > 3000 && (durMs <= 0 || posMs < durMs - 1500);
      if (!movedBackToMiddle) {
        return;
      }
    }

    final sameFile = _lastPersistedPath == item.path;
    final sameSub = _lastPersistedSubPath == item.externalSubtitlePath;
    final exactSameState = sameFile &&
        sameSub &&
        !item.isCompleted &&
        _lastPersistedPosMs == posMs &&
        _lastPersistedDurMs == durMs;

    if (exactSameState) return;

    if (!force) {
      if (!playing) return;
      if (sameFile &&
          sameSub &&
          !item.isCompleted &&
          (posMs - _lastPersistedPosMs).abs() < 2000 &&
          _lastPersistedDurMs == durMs) {
        return;
      }
    }

    final isNewHistoryPath = app.historyEntryForPath(item.path) == null;
    final updated = item.copyWith(
      durationMs: durMs,
      lastPositionMs: posMs,
      isCompleted: false,
      lastPlayedAt: DateTime.now(),
    );
    currentItem = updated;
    await app.persistHistoryItem(updated, trim: isNewHistoryPath);

    _lastPersistedPath = item.path;
    _lastPersistedPosMs = posMs;
    _lastPersistedDurMs = durMs;
    _lastPersistedSubPath = item.externalSubtitlePath;
  }

  @override
  void notifyListeners() {
    if (_superDisposed) return;
    super.notifyListeners();
  }

  Future<void> prepareForUnmount() async {
    if (_isClosing || _engineDisposed) return;
    _isClosing = true;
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

    try {
      await player.stop().timeout(const Duration(milliseconds: 500));
    } catch (_) {}

    currentItem = null;
    playing = false;
    notifyListeners();
  }

  Future<void> disposeEngine() async {
    if (_engineDisposed) return;
    _engineDisposed = true;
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
      await player.dispose().timeout(const Duration(seconds: 2));
    } catch (_) {}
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
    _superDisposed = true;
    positionNotifier.dispose();
    statsOverlayVisible.dispose();
    performanceStats.dispose();
    playerAlertNoticeNotifier.dispose();
    super.dispose();
  }
}
