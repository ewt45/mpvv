import 'dart:async';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../../../models/media_models.dart';
import '../../../services/audio_handler.dart';
import '../../../services/storage_service.dart';
import '../../player/viewmodels/player_viewmodel.dart';

class HomeViewModel extends ChangeNotifier {
  static const videoExts = <String>{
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
  static const audioExts = <String>{
    '.mp3',
    '.flac',
    '.aac',
    '.ogg',
    '.opus',
    '.wav',
    '.m4a',
  };
  static const subtitleExts = <String>{
    '.srt',
    '.ass',
    '.ssa',
    '.vtt',
    '.sub',
  };
  static const danmakuExts = <String>{'.xml', '.json'};

  final StorageService _storage = StorageService();
  AuraAudioHandler? audioHandler;

  List<MediaItem> playlist = [];
  List<MediaQueue> savedQueues = [];
  String? activeSavedQueueId;
  List<MediaItem> history = [];
  MpvPreferences preferences = const MpvPreferences();

  final ValueNotifier<(int, bool)> themeConfigNotifier =
      ValueNotifier<(int, bool)>((0xFFC83E4D, true));
  final ValueNotifier<PlayerViewModel?> activePlayerNotifier =
      ValueNotifier<PlayerViewModel?>(null);
  final ValueNotifier<({int seq, String path, String fileName})?>
      missingMediaNoticeNotifier = ValueNotifier(null);

  final Map<String, MediaItem> _historyByPath = {};
  final Set<String> _missingMediaPaths = {};
  int _missingMediaNoticeSeq = 0;

  Future<void>? _closingSessionFuture;
  Future<void>? _shutdownFuture;
  bool _isDisposed = false;
  bool _superDisposed = false;

  PlayerViewModel? get activePlayer => activePlayerNotifier.value;
  bool get hasActivePlayer =>
      activePlayerNotifier.value != null &&
      _shutdownFuture == null &&
      !_isDisposed;
  bool get isShuttingDown => _shutdownFuture != null && !_isDisposed;
  bool get isDisposed => _isDisposed;

  MediaItem? get currentPlayingItem => activePlayer?.currentItem;

  MediaQueue? get activeSavedQueue {
    final id = activeSavedQueueId;
    if (id == null) return null;
    for (final q in savedQueues) {
      if (q.id == id) return q;
    }
    return null;
  }

  MediaItem? historyEntryForPath(String path) => _historyByPath[path];
  bool isMediaMissing(String path) => _missingMediaPaths.contains(path);

  Future<void> initialize() async {
    preferences = await _storage.loadPreferences();
    themeConfigNotifier.value = (
      preferences.seedColorValue,
      preferences.useDarkTheme,
    );
    playlist = [];
    activeSavedQueueId = null;
    savedQueues = await _storage.loadSavedQueues();
    history = await _storage.loadHistory();
    _historyByPath
      ..clear()
      ..addEntries(history.map((e) => MapEntry(e.path, e)));
    _missingMediaPaths
      ..clear()
      ..addAll(
        savedQueues
            .expand((q) => q.items)
            .where((e) => e.isMissing)
            .map((e) => e.path),
      )
      ..addAll(history.where((e) => e.isMissing).map((e) => e.path));
    notifyListeners();
  }

  PlayerViewModel _ensurePlayerSession() {
    final existing = activePlayerNotifier.value;
    if (existing != null && !existing.isClosing && !existing.isDisposed) {
      return existing;
    }
    final session = PlayerViewModel(app: this);
    audioHandler?.attachPlayer(session.player);
    audioHandler?.onSkipNext = () => unawaited(session.playNext());
    audioHandler?.onSkipPrevious = () => unawaited(session.playPrevious());
    audioHandler?.onStopRequested = () => unawaited(closePlayerSession());
    activePlayerNotifier.value = session;
    notifyListeners();
    return session;
  }

  Future<void> closePlayerSession() {
    final existingFuture = _closingSessionFuture;
    if (existingFuture != null) return existingFuture;
    final session = activePlayerNotifier.value;
    if (session == null) return Future.value();
    final future = _performCloseSession(session);
    _closingSessionFuture = future;
    return future.whenComplete(() {
      if (identical(_closingSessionFuture, future)) {
        _closingSessionFuture = null;
      }
    });
  }

  Future<void> _performCloseSession(PlayerViewModel session) async {
    await session.prepareForUnmount();
    if (!_superDisposed) {
      if (identical(activePlayerNotifier.value, session)) {
        activePlayerNotifier.value = null;
      }
      notifyListeners();
    }
    audioHandler?.attachPlayer(null);
    audioHandler?.onSkipNext = null;
    audioHandler?.onSkipPrevious = null;
    audioHandler?.onStopRequested = null;

    // Allow one frame for Flutter to unmount the Video texture widget cleanly
    // before destroying libmpv & its GL context on Linux.
    await Future<void>.delayed(const Duration(milliseconds: 80));
    await session.disposeEngine();
    session.dispose();
  }

  String? resolveLocalFilePath(String rawPath) {
    final trimmed = rawPath.trim();
    if (trimmed.isEmpty) return '';
    if (trimmed.startsWith('file://')) {
      final uri = Uri.tryParse(trimmed);
      if (uri != null && uri.scheme == 'file') {
        try {
          return uri.toFilePath(windows: Platform.isWindows);
        } catch (_) {}
      }
      final rawAfterScheme = trimmed.substring('file://'.length);
      try {
        return Uri.decodeFull(rawAfterScheme);
      } catch (_) {
        return rawAfterScheme;
      }
    }
    final schemeMatch = RegExp(r'^([a-zA-Z][a-zA-Z0-9+.-]*):').firstMatch(trimmed);
    if (schemeMatch != null && schemeMatch.group(1)!.length > 1) {
      return null;
    }
    return trimmed;
  }

  Future<bool> checkLocalMediaExists(String rawPath) async {
    final localPath = resolveLocalFilePath(rawPath);
    if (localPath == null) return true;
    if (localPath.isEmpty) return false;
    return File(localPath).exists();
  }

  void emitMissingMediaNotice(String path, {String? fileName}) {
    if (_superDisposed || _isDisposed) return;
    final resolvedName =
        (fileName != null && fileName.isNotEmpty) ? fileName : p.basename(path);
    missingMediaNoticeNotifier.value = (
      seq: ++_missingMediaNoticeSeq,
      path: path,
      fileName: resolvedName,
    );
  }

  Future<void> setMediaMissingState(String path, bool isMissing) async {
    var anyChanged = isMissing
        ? _missingMediaPaths.add(path)
        : _missingMediaPaths.remove(path);

    for (int i = 0; i < playlist.length; i++) {
      if (playlist[i].path == path && playlist[i].isMissing != isMissing) {
        playlist[i] = playlist[i].copyWith(isMissing: isMissing);
        anyChanged = true;
      }
    }
    for (int qIdx = 0; qIdx < savedQueues.length; qIdx++) {
      final q = savedQueues[qIdx];
      var qChanged = false;
      final nextItems = q.items.map((item) {
        if (item.path == path && item.isMissing != isMissing) {
          qChanged = true;
          return item.copyWith(isMissing: isMissing);
        }
        return item;
      }).toList();
      if (qChanged) {
        savedQueues[qIdx] = q.copyWith(items: nextItems);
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

    if (anyChanged) {
      await _storage.setMediaMissingState(path, isMissing);
      notifyListeners();
    }
  }

  void _pruneMissingMediaPaths() {
    if (_missingMediaPaths.isEmpty) return;
    final activePaths = <String>{
      ...playlist.map((e) => e.path),
      ...savedQueues.expand((q) => q.items).map((e) => e.path),
      ...history.map((e) => e.path),
    };
    _missingMediaPaths.removeWhere((p) => !activePaths.contains(p));
  }

  Future<bool> pickFiles() async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: [
        ...videoExts.map((e) => e.substring(1)),
        ...audioExts.map((e) => e.substring(1)),
      ],
    );
    if (files.isEmpty) return false;
    final newItems = <MediaItem>[];
    for (final f in files) {
      final path = f.path;
      if (path == null) continue;
      newItems.add(createMediaItem(path));
    }
    if (newItems.isEmpty) return false;
    if (newItems.length == 1) {
      final target = newItems.first;
      final queue = await buildSiblingDirectoryQueue(target.path);
      return openMediaWithQueue(target, queue, resume: true);
    }
    newItems.sort((a, b) => a.title.compareTo(b.title));
    return openMediaWithQueue(newItems.first, newItems, resume: true);
  }

  String? resolvePickedDirectoryPath(Uri? uri) {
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
    final dirPath = resolvePickedDirectoryPath(dirUri);
    if (dirPath == null || dirPath.isEmpty) return false;
    final dir = Directory(dirPath);
    if (!await dir.exists()) return false;

    final scanned = <MediaItem>[];
    try {
      await for (final entity
          in dir.list(recursive: true, followLinks: false)) {
        if (entity is File) {
          final ext = p.extension(entity.path).toLowerCase();
          if (videoExts.contains(ext) || audioExts.contains(ext)) {
            scanned.add(createMediaItem(entity.path));
          }
        }
      }
    } catch (_) {
      return false;
    }
    scanned.sort((a, b) => a.title.compareTo(b.title));
    if (scanned.isEmpty) return false;
    return openMediaWithQueue(scanned.first, scanned, resume: true);
  }

  Future<List<MediaItem>> buildSiblingDirectoryQueue(String rawPath) async {
    final localPath = resolveLocalFilePath(rawPath);
    if (localPath == null || localPath.isEmpty) return const <MediaItem>[];
    final dir = Directory(p.dirname(localPath));
    try {
      if (!await dir.exists()) return const <MediaItem>[];
      final siblings = <MediaItem>[];
      await for (final entity
          in dir.list(recursive: false, followLinks: false)) {
        if (entity is File) {
          final ext = p.extension(entity.path).toLowerCase();
          if (videoExts.contains(ext) || audioExts.contains(ext)) {
            siblings.add(createMediaItem(entity.path));
          }
        }
      }
      siblings.sort(
        (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
      );
      return siblings;
    } catch (_) {
      // No directory read permission or unreadable -> empty non-null list
      return const <MediaItem>[];
    }
  }

  Future<bool> resumeLastPlayback() async {
    if (history.isEmpty) return false;
    final target = history.first;
    final queue = await buildSiblingDirectoryQueue(target.path);
    return openMediaWithQueue(
      target,
      queue,
      resume: true,
      fromQueueDrawer: false,
    );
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

  Future<bool> handleDroppedPaths(
    List<String> paths, {
    Future<bool> Function(List<String> unknownPaths)? confirmOpenUnknownFiles,
  }) async {
    final mediaItems = <MediaItem>[];
    final seenMediaPaths = <String>{};
    final unknownFilePaths = <String>[];
    final seenUnknownPaths = <String>{};
    var sawDirectory = false;

    for (final rawPath in paths) {
      final path = resolveLocalFilePath(rawPath) ?? rawPath.trim();
      if (path.isEmpty) continue;

      FileSystemEntityType type;
      try {
        type = FileSystemEntity.typeSync(path, followLinks: true);
      } catch (_) {
        continue;
      }

      if (type == FileSystemEntityType.directory) {
        sawDirectory = true;
        final dir = Directory(path);
        try {
          await for (final entity
              in dir.list(recursive: true, followLinks: false)) {
            if (entity is File) {
              final ext = p.extension(entity.path).toLowerCase();
              if ((videoExts.contains(ext) || audioExts.contains(ext)) &&
                  seenMediaPaths.add(entity.path)) {
                mediaItems.add(createMediaItem(entity.path));
              }
            }
          }
        } catch (_) {}
      } else if (type == FileSystemEntityType.file) {
        final ext = p.extension(path).toLowerCase();
        if (videoExts.contains(ext) || audioExts.contains(ext)) {
          if (seenMediaPaths.add(path)) {
            mediaItems.add(createMediaItem(path));
          }
        } else if (subtitleExts.contains(ext)) {
          await activePlayer?.loadExternalSubtitlePath(path);
        } else if (danmakuExts.contains(ext)) {
          await activePlayer?.loadLocalDanmakuPath(path);
        } else if (seenUnknownPaths.add(path)) {
          unknownFilePaths.add(path);
        }
      }
    }

    if (unknownFilePaths.isNotEmpty && confirmOpenUnknownFiles != null) {
      final confirmed = await confirmOpenUnknownFiles(
        List<String>.unmodifiable(unknownFilePaths),
      );
      if (confirmed) {
        for (final path in unknownFilePaths) {
          if (seenMediaPaths.add(path)) {
            mediaItems.add(createMediaItem(path));
          }
        }
      }
    }

    if (mediaItems.isNotEmpty) {
      if (!sawDirectory && mediaItems.length == 1) {
        final target = mediaItems.first;
        final queue = await buildSiblingDirectoryQueue(target.path);
        if (queue.isNotEmpty && !queue.any((e) => e.path == target.path)) {
          queue.add(target);
          queue.sort(
            (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
          );
        }
        return openMediaWithQueue(target, queue, resume: true);
      }
      mediaItems.sort(
        (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
      );
      return openMediaWithQueue(mediaItems.first, mediaItems, resume: true);
    }
    return false;
  }

  MediaItem createMediaItem(String filePath) {
    final ext = p.extension(filePath).toLowerCase();
    final kind = audioExts.contains(ext) ? MediaKind.audio : MediaKind.video;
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

  Future<bool> openStartupMediaPath(String rawPath) async {
    final normalized = (resolveLocalFilePath(rawPath) ?? rawPath).trim();
    if (normalized.isEmpty) return false;
    final target = createMediaItem(normalized);
    final queue = await buildSiblingDirectoryQueue(target.path);
    return openMediaWithQueue(target, queue, resume: true);
  }

  /// Unified player entry point accepting a current media item and a non-null
  /// queue list (empty list if directory read permission is unavailable).
  /// Future custom persisted queues can directly reuse this method.
  Future<bool> openMediaWithQueue(
    MediaItem target,
    List<MediaItem> queue, {
    bool resume = true,
    String? savedQueueId,
    bool fromQueueDrawer = false,
  }) async {
    if (_closingSessionFuture != null) {
      await _closingSessionFuture;
    }
    if (_shutdownFuture != null || _isDisposed) return false;

    playlist = List<MediaItem>.from(queue);
    activeSavedQueueId = savedQueueId;
    _pruneMissingMediaPaths();
    notifyListeners();

    final session = _ensurePlayerSession();
    return session.openMediaInternal(
      target,
      resume: resume,
      fromQueueDrawer: fromQueueDrawer,
    );
  }

  Future<bool> openMedia(
    MediaItem item, {
    bool resume = true,
    bool fromQueueDrawer = false,
  }) async {
    if (_closingSessionFuture != null) {
      await _closingSessionFuture;
    }
    if (_shutdownFuture != null || _isDisposed) return false;

    final session = _ensurePlayerSession();
    return session.openMediaInternal(
      item,
      resume: resume,
      fromQueueDrawer: fromQueueDrawer,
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
        await setMediaMissingState(item.path, false);
      }
    }
    if (addedItems.isNotEmpty) {
      await _syncActiveSavedQueue();
    }
    if (playFirst && items.isNotEmpty) {
      final target = addedItems.isNotEmpty ? addedItems.first : items.first;
      await openMedia(target);
    } else {
      notifyListeners();
    }
  }

  Future<void> updatePreferences(MpvPreferences next) async {
    preferences = next;
    themeConfigNotifier.value = (next.seedColorValue, next.useDarkTheme);
    await _storage.savePreferences(next);
    final session = activePlayerNotifier.value;
    if (session != null && !session.isClosing && !session.isDisposed) {
      await session.onPreferencesUpdated();
    }
    notifyListeners();
  }

  Future<void> setPlaybackLoopMode(PlaybackLoopMode mode) async {
    await updatePreferences(preferences.copyWith(playbackLoopMode: mode));
  }

  void upsertHistoryMemory(MediaItem updated) {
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

  Future<void> persistHistoryItem(MediaItem updated, {bool trim = false}) async {
    upsertHistoryMemory(updated);
    await _storage.upsertHistoryItem(updated);
    if (trim && history.length >= 200) {
      unawaited(_storage.trimHistory(maxEntries: 200));
    }
    notifyListeners();
  }

  Future<void> _syncActiveSavedQueue() async {
    final id = activeSavedQueueId;
    if (id == null) return;
    final idx = savedQueues.indexWhere((q) => q.id == id);
    if (idx < 0) return;
    final updated = savedQueues[idx].copyWith(
      items: List<MediaItem>.from(playlist),
      updatedAt: DateTime.now(),
    );
    savedQueues[idx] = updated;
    await _storage.saveQueue(updated);
  }

  Future<MediaQueue> saveCurrentAsQueue(String name) async {
    final trimmed = name.trim();
    final queueName =
        trimmed.isEmpty ? '自定义队列 ${savedQueues.length + 1}' : trimmed;
    final existingId = activeSavedQueueId;
    final id = existingId ?? 'queue_${DateTime.now().microsecondsSinceEpoch}';
    final saved = MediaQueue(
      id: id,
      name: queueName,
      items: List<MediaItem>.from(playlist),
      isTemporary: false,
      updatedAt: DateTime.now(),
    );
    final idx = savedQueues.indexWhere((q) => q.id == id);
    if (idx >= 0) {
      savedQueues[idx] = saved;
    } else {
      savedQueues.add(saved);
    }
    activeSavedQueueId = id;
    await _storage.saveQueue(saved);
    notifyListeners();
    return saved;
  }

  Future<void> switchToSavedQueue(
    MediaQueue queue, {
    bool playFirst = false,
  }) async {
    if (playFirst && queue.items.isNotEmpty) {
      await openMediaWithQueue(
        queue.items.first,
        queue.items,
        resume: true,
        savedQueueId: queue.id,
        fromQueueDrawer: true,
      );
      return;
    }
    playlist = List<MediaItem>.from(queue.items);
    activeSavedQueueId = queue.id;
    _pruneMissingMediaPaths();
    notifyListeners();
  }

  Future<void> switchToTemporaryQueue() async {
    activeSavedQueueId = null;
    notifyListeners();
  }

  Future<void> deleteSavedQueue(String queueId) async {
    savedQueues.removeWhere((q) => q.id == queueId);
    if (activeSavedQueueId == queueId) {
      activeSavedQueueId = null;
    }
    _pruneMissingMediaPaths();
    await _storage.deleteSavedQueue(queueId);
    notifyListeners();
  }

  Future<void> removeFromPlaylist(MediaItem item) async {
    playlist.removeWhere((e) => e.path == item.path);
    _pruneMissingMediaPaths();
    await _syncActiveSavedQueue();
    notifyListeners();
  }

  Future<void> clearPlaylist() async {
    if (playlist.isEmpty) return;
    playlist.clear();
    _pruneMissingMediaPaths();
    await _syncActiveSavedQueue();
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

  Future<void> shutdown() {
    if (_isDisposed) return Future.value();
    return _shutdownFuture ??= _performShutdown();
  }

  Future<void> _performShutdown() async {
    try {
      await closePlayerSession().timeout(const Duration(seconds: 3));
    } catch (_) {}

    try {
      await _storage.close().timeout(const Duration(milliseconds: 500));
    } catch (_) {}

    _isDisposed = true;
    notifyListeners();
  }

  @override
  void dispose() {
    if (!_isDisposed && _shutdownFuture == null) {
      unawaited(shutdown());
    }
    _superDisposed = true;
    themeConfigNotifier.dispose();
    activePlayerNotifier.dispose();
    missingMediaNoticeNotifier.dispose();
    super.dispose();
  }
}
