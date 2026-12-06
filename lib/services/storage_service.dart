import 'dart:convert';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import '../models/media_models.dart';

class StorageService {
  static const _prefsKey = 'aurampv_prefs_v1';
  static const _dbFileName = 'aurampv.db';

  Database? _db;
  Future<Database>? _openingDbFuture;

  Future<Database> _getDb() {
    final existing = _db;
    if (existing != null && existing.isOpen) {
      return Future.value(existing);
    }
    return _openingDbFuture ??= _openDb();
  }

  Future<Database> _openDb() async {
    try {
      final dir = await getApplicationSupportDirectory();
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      final dbPath = p.join(dir.path, _dbFileName);

      final db = await openDatabase(
        dbPath,
        version: 5,
        onConfigure: (db) async {
          try {
            await db.rawQuery('PRAGMA journal_mode = WAL;');
            await db.rawQuery('PRAGMA synchronous = NORMAL;');
          } catch (_) {}
        },
        onCreate: (db, version) async {
          await _createTables(db);
        },
        onUpgrade: (db, oldVersion, newVersion) async {
          await _createTables(db);
          if (oldVersion < 4) {
            await _ensureIsMissingColumns(db);
          }
          if (oldVersion < 5) {
            await _ensureIsCompletedColumns(db);
          }
        },
      );

      _db = db;
      return db;
    } finally {
      _openingDbFuture = null;
    }
  }

  Future<void> _createTables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS media_queues (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        updated_at INTEGER NOT NULL DEFAULT 0,
        sort_order INTEGER NOT NULL DEFAULT 0
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS media_queue_items (
        queue_id TEXT NOT NULL,
        path TEXT NOT NULL,
        id TEXT NOT NULL,
        title TEXT NOT NULL,
        kind TEXT NOT NULL,
        folder_path TEXT NOT NULL,
        duration_ms INTEGER NOT NULL DEFAULT 0,
        last_position_ms INTEGER NOT NULL DEFAULT 0,
        last_played_at INTEGER,
        external_subtitle_path TEXT,
        dandan_episode_id INTEGER,
        sort_order INTEGER NOT NULL DEFAULT 0,
        is_missing INTEGER NOT NULL DEFAULT 0,
        is_completed INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (queue_id, path)
      )
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_media_queue_items_order
      ON media_queue_items (queue_id, sort_order ASC)
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS history (
        path TEXT PRIMARY KEY,
        id TEXT NOT NULL,
        title TEXT NOT NULL,
        kind TEXT NOT NULL,
        folder_path TEXT NOT NULL,
        duration_ms INTEGER NOT NULL DEFAULT 0,
        last_position_ms INTEGER NOT NULL DEFAULT 0,
        last_played_at INTEGER NOT NULL DEFAULT 0,
        external_subtitle_path TEXT,
        dandan_episode_id INTEGER,
        is_missing INTEGER NOT NULL DEFAULT 0,
        is_completed INTEGER NOT NULL DEFAULT 0
      )
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_history_last_played
      ON history (last_played_at DESC)
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS settings (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      )
    ''');
  }

  Future<void> _ensureIsMissingColumns(Database db) async {
    for (final table in const ['media_queue_items', 'history']) {
      final columns = await db.rawQuery('PRAGMA table_info($table)');
      final hasCol = columns.any((col) => col['name'] == 'is_missing');
      if (!hasCol) {
        await db.execute(
          'ALTER TABLE $table ADD COLUMN is_missing INTEGER NOT NULL DEFAULT 0',
        );
      }
    }
  }

  Future<void> _ensureIsCompletedColumns(Database db) async {
    for (final table in const ['media_queue_items', 'history']) {
      final columns = await db.rawQuery('PRAGMA table_info($table)');
      final hasCol = columns.any((col) => col['name'] == 'is_completed');
      if (!hasCol) {
        await db.execute(
          'ALTER TABLE $table ADD COLUMN is_completed INTEGER NOT NULL DEFAULT 0',
        );
      }
    }
  }

  // --- Multi-Queue Persistence (SQLite, saved custom queues only) ---

  Future<List<MediaQueue>> loadSavedQueues() async {
    final db = await _getDb();
    final queueRows = await db.query(
      'media_queues',
      orderBy: 'sort_order ASC, updated_at DESC',
    );
    if (queueRows.isEmpty) return [];

    final itemRows = await db.query(
      'media_queue_items',
      orderBy: 'queue_id ASC, sort_order ASC',
    );
    final itemsByQueueId = <String, List<MediaItem>>{};
    for (final row in itemRows) {
      final qid = row['queue_id'] as String?;
      if (qid == null || qid.isEmpty) continue;
      itemsByQueueId.putIfAbsent(qid, () => []).add(_fromRow(row));
    }

    final queues = <MediaQueue>[];
    for (final qRow in queueRows) {
      final id = qRow['id'] as String;
      final name = qRow['name'] as String? ?? '未命名队列';
      final updatedMs = (qRow['updated_at'] as num?)?.toInt() ?? 0;
      queues.add(
        MediaQueue(
          id: id,
          name: name,
          items: itemsByQueueId[id] ?? const <MediaItem>[],
          isTemporary: false,
          updatedAt: updatedMs > 0
              ? DateTime.fromMillisecondsSinceEpoch(updatedMs)
              : DateTime.now(),
        ),
      );
    }
    return queues;
  }

  Future<void> saveQueue(MediaQueue queue) async {
    if (queue.isTemporary) return;
    final db = await _getDb();
    await db.transaction((txn) async {
      final existing = await txn.query(
        'media_queues',
        columns: const ['sort_order'],
        where: 'id = ?',
        whereArgs: [queue.id],
        limit: 1,
      );
      int sortOrder;
      if (existing.isNotEmpty) {
        sortOrder = (existing.first['sort_order'] as num?)?.toInt() ?? 0;
      } else {
        final maxRows = await txn.rawQuery(
          'SELECT COALESCE(MAX(sort_order), -1) + 1 AS next_order FROM media_queues',
        );
        sortOrder = (maxRows.first['next_order'] as num?)?.toInt() ?? 0;
      }

      await txn.insert(
        'media_queues',
        {
          'id': queue.id,
          'name': queue.name,
          'updated_at': queue.updatedAt.millisecondsSinceEpoch,
          'sort_order': sortOrder,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );

      await txn.delete(
        'media_queue_items',
        where: 'queue_id = ?',
        whereArgs: [queue.id],
      );

      final batch = txn.batch();
      final seenPaths = <String>{};
      int itemOrder = 0;
      for (final item in queue.items) {
        if (!seenPaths.add(item.path)) continue;
        batch.insert(
          'media_queue_items',
          _toQueueItemRow(
            item,
            queueId: queue.id,
            sortOrder: itemOrder++,
          ),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      await batch.commit(noResult: true);
    });
  }

  Future<void> deleteSavedQueue(String queueId) async {
    final db = await _getDb();
    await db.transaction((txn) async {
      await txn.delete(
        'media_queue_items',
        where: 'queue_id = ?',
        whereArgs: [queueId],
      );
      await txn.delete(
        'media_queues',
        where: 'id = ?',
        whereArgs: [queueId],
      );
    });
  }

  // --- History & Resume Position (SQLite) ---

  Future<List<MediaItem>> loadHistory({int limit = 200}) async {
    final db = await _getDb();
    final rows = await db.query(
      'history',
      orderBy: 'last_played_at DESC',
      limit: limit,
    );
    return rows.map(_fromRow).toList();
  }

  Future<void> upsertHistoryItem(MediaItem item) async {
    final db = await _getDb();
    await db.insert(
      'history',
      _toHistoryRow(item),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> clearHistory() async {
    final db = await _getDb();
    await db.delete('history');
  }

  Future<void> trimHistory({int maxEntries = 200}) async {
    final db = await _getDb();
    await db.rawDelete(
      '''
      DELETE FROM history
      WHERE path NOT IN (
        SELECT path FROM history
        ORDER BY last_played_at DESC
        LIMIT ?
      )
      ''',
      [maxEntries],
    );
  }

  Future<void> setMediaMissingState(String path, bool isMissing) async {
    final db = await _getDb();
    final value = isMissing ? 1 : 0;
    await db.transaction((txn) async {
      await txn.update(
        'media_queue_items',
        {'is_missing': value},
        where: 'path = ?',
        whereArgs: [path],
      );
      await txn.update(
        'history',
        {'is_missing': value},
        where: 'path = ?',
        whereArgs: [path],
      );
    });
  }

  // --- Preferences (SQLite) ---

  Future<MpvPreferences> loadPreferences() async {
    final db = await _getDb();
    final rows = await db.query(
      'settings',
      columns: const ['value'],
      where: 'key = ?',
      whereArgs: const [_prefsKey],
      limit: 1,
    );
    if (rows.isEmpty) return const MpvPreferences();
    final raw = rows.first['value'] as String?;
    if (raw == null || raw.isEmpty) return const MpvPreferences();
    try {
      return MpvPreferences.fromJsonString(raw);
    } catch (_) {
      return const MpvPreferences();
    }
  }

  Future<void> savePreferences(MpvPreferences mpvPrefs) async {
    final db = await _getDb();
    await db.insert(
      'settings',
      {
        'key': _prefsKey,
        'value': jsonEncode(mpvPrefs.toJson()),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> close() async {
    final db = _db;
    _db = null;
    if (db != null && db.isOpen) {
      await db.close();
    }
  }

  Map<String, Object?> _toQueueItemRow(
    MediaItem item, {
    required String queueId,
    required int sortOrder,
  }) {
    return {
      'queue_id': queueId,
      'path': item.path,
      'id': item.id,
      'title': item.title,
      'kind': item.kind.name,
      'folder_path': item.folderPath,
      'duration_ms': item.durationMs,
      'last_position_ms': item.lastPositionMs,
      'last_played_at': item.lastPlayedAt?.millisecondsSinceEpoch,
      'external_subtitle_path': item.externalSubtitlePath,
      'dandan_episode_id': item.dandanEpisodeId,
      'sort_order': sortOrder,
      'is_missing': item.isMissing ? 1 : 0,
      'is_completed': item.isCompleted ? 1 : 0,
    };
  }

  Map<String, Object?> _toHistoryRow(MediaItem item) {
    return {
      'path': item.path,
      'id': item.id,
      'title': item.title,
      'kind': item.kind.name,
      'folder_path': item.folderPath,
      'duration_ms': item.durationMs,
      'last_position_ms': item.lastPositionMs,
      'last_played_at':
          (item.lastPlayedAt ?? DateTime.now()).millisecondsSinceEpoch,
      'external_subtitle_path': item.externalSubtitlePath,
      'dandan_episode_id': item.dandanEpisodeId,
      'is_missing': item.isMissing ? 1 : 0,
      'is_completed': item.isCompleted ? 1 : 0,
    };
  }

  MediaItem _fromRow(Map<String, Object?> row) {
    final lastPlayedMs = row['last_played_at'] as int?;
    final kindName = row['kind'] as String? ?? 'video';
    return MediaItem(
      id: row['id'] as String,
      path: row['path'] as String,
      title: row['title'] as String,
      kind: MediaKind.values.firstWhere(
        (e) => e.name == kindName,
        orElse: () => MediaKind.video,
      ),
      folderPath: row['folder_path'] as String? ?? '',
      durationMs: (row['duration_ms'] as num?)?.toInt() ?? 0,
      lastPositionMs: (row['last_position_ms'] as num?)?.toInt() ?? 0,
      lastPlayedAt: (lastPlayedMs != null && lastPlayedMs > 0)
          ? DateTime.fromMillisecondsSinceEpoch(lastPlayedMs)
          : null,
      externalSubtitlePath: row['external_subtitle_path'] as String?,
      dandanEpisodeId: (row['dandan_episode_id'] as num?)?.toInt(),
      isMissing: ((row['is_missing'] as num?)?.toInt() ?? 0) != 0,
      isCompleted: ((row['is_completed'] as num?)?.toInt() ?? 0) != 0,
    );
  }
}
