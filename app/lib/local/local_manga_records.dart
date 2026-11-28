import 'dart:convert';
import 'dart:io';

import 'package:sqflite/sqflite.dart';

import '../models/album.dart';
import '../models/reading_progress.dart';

class LocalMangaRecords {
  static const favoritePageSize = 50;
  static const maxChapterManifests = 200;

  final Future<Database> _dbFuture;

  LocalMangaRecords(this._dbFuture);

  Future<Database> get _db async => await _dbFuture;

  // Progress

  Future<void> saveProgress(String ownerKey, ReadingProgress progress) async {
    final db = await _db;
    await db.insert(
      'reading_progress',
      _progressToRow(ownerKey, progress),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<ReadingProgress>> recentProgress(
    String ownerKey, {
    int limit = 20,
  }) async {
    final db = await _db;
    final rows = await db.rawQuery(
      '''
      SELECT r.*
      FROM reading_progress r
      WHERE r.owner_key = ?
        AND NOT EXISTS (
          SELECT 1 FROM reading_progress r2
          WHERE r2.owner_key = r.owner_key
            AND r2.album_id = r.album_id
            AND (
              r2.last_read_at > r.last_read_at
              OR (r2.last_read_at = r.last_read_at AND r2.id > r.id)
            )
        )
      ORDER BY r.last_read_at DESC, r.id DESC
      LIMIT ?
    ''',
      [ownerKey, limit],
    );
    return rows.map(_rowToProgress).toList();
  }

  Future<List<ReadingProgress>> albumProgress(
    String ownerKey,
    String albumId,
  ) async {
    final db = await _db;
    final rows = await db.query(
      'reading_progress',
      where: 'owner_key = ? AND album_id = ?',
      whereArgs: [ownerKey, albumId],
      orderBy: 'last_read_at DESC, id DESC',
    );
    return rows.map(_rowToProgress).toList();
  }

  Future<int> deleteAlbumProgress(String ownerKey, String albumId) async {
    final db = await _db;
    return db.delete(
      'reading_progress',
      where: 'owner_key = ? AND album_id = ?',
      whereArgs: [ownerKey, albumId],
    );
  }

  Future<int> deleteAlbumProgressList(
    String ownerKey,
    List<String> albumIds,
  ) async {
    if (albumIds.isEmpty) return 0;
    final db = await _db;
    var total = 0;
    await db.transaction((txn) async {
      final batch = txn.batch();
      for (final albumId in albumIds) {
        batch.delete(
          'reading_progress',
          where: 'owner_key = ? AND album_id = ?',
          whereArgs: [ownerKey, albumId],
        );
      }
      final results = await batch.commit(continueOnError: false);
      for (final result in results) {
        if (result is int) total += result;
      }
    });
    return total;
  }

  static String _escapeLike(String input) {
    return input
        .replaceAll(r'\', r'\\')
        .replaceAll('%', r'\%')
        .replaceAll('_', r'\_');
  }

  Future<List<ReadingProgress>> searchRecentProgress(
    String ownerKey,
    String query, {
    int limit = 20,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      return recentProgress(ownerKey, limit: limit);
    }
    final db = await _db;
    final pattern = '%${_escapeLike(trimmed)}%';
    final rows = await db.rawQuery(
      '''
      SELECT r.*
      FROM reading_progress r
      WHERE r.owner_key = ?
        AND r.title IS NOT NULL
        AND LOWER(r.title) LIKE LOWER(?) ESCAPE '\\'
        AND NOT EXISTS (
          SELECT 1 FROM reading_progress r2
          WHERE r2.owner_key = r.owner_key
            AND r2.album_id = r.album_id
            AND r2.title IS NOT NULL
            AND LOWER(r2.title) LIKE LOWER(?) ESCAPE '\\'
            AND (
              r2.last_read_at > r.last_read_at
              OR (r2.last_read_at = r.last_read_at AND r2.id > r.id)
            )
        )
      ORDER BY r.last_read_at DESC, r.id DESC
      LIMIT ?
    ''',
      [ownerKey, pattern, pattern, limit],
    );
    return rows.map(_rowToProgress).toList();
  }

  // Favorites

  Future<void> upsertFavorite(
    String ownerKey,
    AlbumItem item, {
    String syncStatus = '',
  }) async {
    final db = await _db;
    await db.insert(
      'favorites',
      _favoriteToRow(ownerKey, item, syncStatus: syncStatus),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<AlbumItem?> findFavorite(String ownerKey, String albumId) async {
    final db = await _db;
    final rows = await db.query(
      'favorites',
      where: 'owner_key = ? AND album_id = ?',
      whereArgs: [ownerKey, albumId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return _rowToFavorite(rows.first);
  }

  Future<bool> removeFavorite(String ownerKey, String albumId) async {
    final db = await _db;
    final count = await db.delete(
      'favorites',
      where: 'owner_key = ? AND album_id = ?',
      whereArgs: [ownerKey, albumId],
    );
    return count > 0;
  }

  Future<void> clearFavorites(String ownerKey) async {
    final db = await _db;
    await db.delete('favorites', where: 'owner_key = ?', whereArgs: [ownerKey]);
  }

  Future<void> clearOwnerData(String ownerKey) async {
    final db = await _db;
    await db.transaction((txn) async {
      await txn.delete(
        'favorites',
        where: 'owner_key = ?',
        whereArgs: [ownerKey],
      );
      await txn.delete(
        'reading_progress',
        where: 'owner_key = ?',
        whereArgs: [ownerKey],
      );
    });
  }

  Future<bool> favoriteExists(String ownerKey, String albumId) async {
    final db = await _db;
    final rows = await db.query(
      'favorites',
      columns: ['1'],
      where: 'owner_key = ? AND album_id = ?',
      whereArgs: [ownerKey, albumId],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  Future<Set<String>> allFavoriteIds(String ownerKey) async {
    final db = await _db;
    final rows = await db.query(
      'favorites',
      columns: ['album_id'],
      where: "owner_key = ? AND (sync_status IS NULL OR sync_status != 'pendingRemove')",
      whereArgs: [ownerKey],
    );
    return {
      for (final row in rows)
        if ((row['album_id']?.toString() ?? '').isNotEmpty)
          row['album_id'].toString(),
    };
  }

  Future<List<AlbumItem>> allFavorites(String ownerKey) async {
    final db = await _db;
    final rows = await db.query(
      'favorites',
      where: 'owner_key = ?',
      whereArgs: [ownerKey],
      orderBy: 'cached_at DESC, id DESC',
    );
    return rows.map(_rowToFavorite).toList();
  }

  Future<List<AlbumItem>> pendingFavoriteRecords(String ownerKey) async {
    final db = await _db;
    final rows = await db.query(
      'favorites',
      where: "owner_key = ? AND sync_status IN ('pendingAdd', 'pendingRemove')",
      whereArgs: [ownerKey],
      orderBy: 'cached_at DESC, id DESC',
    );
    return rows.map(_rowToFavorite).toList();
  }

  Future<List<AlbumItem>> favoriteRecords(
    String ownerKey, {
    int page = 1,
  }) async {
    final db = await _db;
    final safePage = page < 1 ? 1 : page;
    final offset = (safePage - 1) * favoritePageSize;
    final rows = await db.query(
      'favorites',
      where: "owner_key = ? AND (sync_status IS NULL OR sync_status != 'pendingRemove')",
      whereArgs: [ownerKey],
      orderBy: 'cached_at DESC, id DESC',
      limit: favoritePageSize,
      offset: offset,
    );
    return rows.map(_rowToFavorite).toList();
  }

  /// 在单个数据库事务内原子切换收藏状态，返回切换后的收藏状态。
  Future<bool> toggleFavoriteTransaction(
    String ownerKey,
    AlbumItem item,
  ) async {
    final db = await _db;
    return db.transaction((txn) async {
      final rows = await txn.query(
        'favorites',
        where: 'owner_key = ? AND album_id = ?',
        whereArgs: [ownerKey, item.albumId],
        limit: 1,
      );
      final existing = rows.isEmpty ? null : _rowToFavorite(rows.first);
      final existingStatus = existing?.syncStatus;

      if (existing != null && existingStatus != 'pendingRemove') {
        // 当前为已收藏 -> 取消收藏
        if (existingStatus == 'synced') {
          await txn.insert(
            'favorites',
            _favoriteToRow(ownerKey, existing, syncStatus: 'pendingRemove'),
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        } else {
          await txn.delete(
            'favorites',
            where: 'owner_key = ? AND album_id = ?',
            whereArgs: [ownerKey, item.albumId],
          );
        }
        return false;
      }

      // 当前未收藏或处于 pendingRemove -> 收藏
      final targetStatus =
          existingStatus == 'pendingRemove'
              ? 'synced'
              : (item.syncStatus ?? 'pendingAdd');
      await txn.insert(
        'favorites',
        _favoriteToRow(ownerKey, item, syncStatus: targetStatus),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      return true;
    });
  }

  Future<void> replaceFavorites(
    String ownerKey,
    List<AlbumItem> items, {
    String syncStatus = '',
    DateTime? syncStartedAt,
  }) async {
    final db = await _db;
    final baseCachedAt = DateTime.now().toUtc();
    await db.transaction((txn) async {
      // 如果传入了 syncStartedAt，保留同步期间用户本地新修改的 pending 记录，避免丢失操作。
      final preservedPending = <String, AlbumItem>{};
      if (syncStartedAt != null) {
        final cutoff = syncStartedAt.toUtc().toIso8601String();
        final recentPendingRows = await txn.query(
          'favorites',
          where:
              "owner_key = ? AND cached_at > ? AND sync_status IN ('pendingAdd', 'pendingRemove')",
          whereArgs: [ownerKey, cutoff],
        );
        for (final row in recentPendingRows) {
          final item = _rowToFavorite(row);
          if (item.albumId.isNotEmpty) {
            preservedPending[item.albumId] = item;
          }
        }
      }

      await txn.delete(
        'favorites',
        where: 'owner_key = ?',
        whereArgs: [ownerKey],
      );

      final merged = <AlbumItem>[];
      final seen = <String>{};
      for (final item in preservedPending.values) {
        if (seen.add(item.albumId)) {
          merged.add(item);
        }
      }
      for (final item in items) {
        if (seen.add(item.albumId)) {
          merged.add(item);
        }
      }

      final batch = txn.batch();
      for (var i = 0; i < merged.length; i++) {
        final row = _favoriteToRow(
          ownerKey,
          merged[i],
          syncStatus: merged[i].syncStatus ?? syncStatus,
          // 使用递减时间戳保持列表原始顺序，且不写入未来时间。
          cachedAt: baseCachedAt.subtract(Duration(milliseconds: i)),
        );
        batch.insert(
          'favorites',
          row,
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      await batch.commit(noResult: true);
    });
  }

  // Metadata

  Future<void> upsertChapterManifest(ChapterManifest manifest) async {
    final db = await _db;
    await db.transaction((txn) async {
      await txn.insert(
        'chapter_manifests',
        _chapterManifestToRow(manifest),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      await txn.rawDelete(
        '''
        DELETE FROM chapter_manifests
        WHERE photo_id NOT IN (
          SELECT photo_id FROM chapter_manifests
          ORDER BY cached_at DESC
          LIMIT ?
        )
      ''',
        [maxChapterManifests],
      );
    });
  }

  Future<ChapterManifest?> chapterManifest(String photoId) async {
    final db = await _db;
    final rows = await db.query(
      'chapter_manifests',
      where: 'photo_id = ?',
      whereArgs: [photoId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return _rowToChapterManifest(rows.first);
  }

  Future<Map<String, int>> sizes(String ownerKey) async {
    final db = await _db;
    final path = db.path;
    var fileSize = 0;
    if (path != ':memory:' && path.isNotEmpty) {
      for (final suffix in const ['', '-wal', '-shm']) {
        try {
          final file = File('$path$suffix');
          if (await file.exists()) {
            fileSize += await file.length();
          }
        } catch (_) {
          // ignore
        }
      }
    }
    return {'covers': 0, 'images': 0, 'database': fileSize};
  }

  // Helpers

  Map<String, dynamic> _progressToRow(
    String ownerKey,
    ReadingProgress progress,
  ) {
    final now = DateTime.now().toUtc().toIso8601String();
    return {
      'owner_key': ownerKey,
      'album_id': progress.albumId,
      'photo_id': progress.photoId,
      'title': progress.title,
      'image_index': progress.imageIndex,
      'is_finished': progress.isFinished ? 1 : 0,
      'last_read_at': progress.lastReadAt,
      'episode_index': progress.episodeIndex,
      'page_count': progress.pageCount,
      'cached_at': now,
    };
  }

  ReadingProgress _rowToProgress(Map<String, dynamic> row) {
    return ReadingProgress.fromJson({
      'album_id': row['album_id'],
      'photo_id': row['photo_id'],
      'title': row['title'],
      'image_index': row['image_index'],
      'is_finished': row['is_finished'] == 1,
      'last_read_at': row['last_read_at'],
      'episode_index': row['episode_index'],
      'page_count': row['page_count'],
    });
  }

  Map<String, dynamic> _favoriteToRow(
    String ownerKey,
    AlbumItem item, {
    required String syncStatus,
    DateTime? cachedAt,
  }) {
    final timestamp = (cachedAt ?? DateTime.now().toUtc()).toIso8601String();
    return {
      'owner_key': ownerKey,
      'album_id': item.albumId,
      'title': item.title,
      'cover_url': item.coverUrl,
      'sync_status': syncStatus,
      'cached_at': timestamp,
    };
  }

  AlbumItem _rowToFavorite(Map<String, dynamic> row) {
    return AlbumItem(
      albumId: row['album_id']?.toString() ?? '',
      title: row['title']?.toString() ?? '',
      tags: const [],
      coverUrl: row['cover_url']?.toString(),
      syncStatus: row['sync_status']?.toString(),
    );
  }

  Map<String, dynamic> _chapterManifestToRow(ChapterManifest manifest) {
    return {
      'photo_id': manifest.photoId,
      'album_id': manifest.albumId,
      'title': manifest.title,
      'image_names': jsonEncode(manifest.imageNames),
      'page_count': manifest.pageCount,
      'cached_at': DateTime.now().toUtc().toIso8601String(),
    };
  }

  ChapterManifest _rowToChapterManifest(Map<String, dynamic> row) {
    final rawImages = row['image_names']?.toString() ?? '';
    final imageNames = <String>[];
    var listValid = false;
    try {
      final decoded = jsonDecode(rawImages);
      if (decoded is List) {
        imageNames.addAll(decoded.map((item) => item.toString()));
        listValid = true;
      }
    } catch (_) {
      // ignore corrupted manifest image list; pageCount falls back to 0.
    }

    return ChapterManifest(
      photoId: row['photo_id']?.toString() ?? '',
      albumId: row['album_id']?.toString() ?? '',
      title: row['title']?.toString() ?? '',
      imageNames: imageNames,
      pageCount: listValid
          ? _asInt(row['page_count'], fallback: imageNames.length)
          : 0,
    );
  }

  int _asInt(Object? value, {int fallback = 0}) {
    if (value is int) return value;
    if (value is double) return value.toInt();
    if (value is String) return int.tryParse(value) ?? fallback;
    return fallback;
  }
}
