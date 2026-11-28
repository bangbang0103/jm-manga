import '../models/album.dart';
import '../models/reading_progress.dart';
import 'local_database.dart';
import 'local_manga_records.dart';

/// 本地收藏的同步状态。
class FavoriteSyncStatus {
  static const synced = 'synced';
  static const pendingAdd = 'pendingAdd';
  static const pendingRemove = 'pendingRemove';
}

class LocalMangaStore {
  final LocalMangaRecords _records;

  LocalMangaStore({LocalMangaRecords? records})
    : _records = records ?? LocalMangaRecords(LocalDatabase.instance);

  Future<void> saveProgress(String ownerKey, ReadingProgress progress) async {
    await _records.saveProgress(ownerKey, progress);
  }

  Future<List<ReadingProgress>> getRecentProgress(
    String ownerKey, {
    int limit = 20,
  }) async {
    return _records.recentProgress(ownerKey, limit: limit);
  }

  Future<List<ReadingProgress>> getAlbumProgress(
    String ownerKey,
    String albumId,
  ) async {
    return _records.albumProgress(ownerKey, albumId);
  }

  Future<int> deleteRecentProgress(String ownerKey, List<String> albumIds) {
    return _records.deleteAlbumProgressList(ownerKey, albumIds);
  }

  Future<List<ReadingProgress>> searchRecentProgress(
    String ownerKey,
    String query, {
    int limit = 20,
  }) {
    return _records.searchRecentProgress(ownerKey, query, limit: limit);
  }

  Future<void> addFavorite(
    String ownerKey,
    AlbumItem item, {
    String syncStatus = FavoriteSyncStatus.pendingAdd,
  }) async {
    final existing = await _records.findFavorite(ownerKey, item.albumId);
    String targetStatus;

    if (existing != null) {
      final existingStatus = existing.syncStatus;
      if (existingStatus == FavoriteSyncStatus.pendingRemove) {
        targetStatus = FavoriteSyncStatus.synced;
      } else if (existingStatus == null || existingStatus.isEmpty) {
        targetStatus = item.syncStatus ?? syncStatus;
      } else {
        targetStatus = existingStatus;
      }
    } else {
      targetStatus = item.syncStatus ?? syncStatus;
    }

    await _records.upsertFavorite(ownerKey, item, syncStatus: targetStatus);
  }

  Future<bool> removeFavorite(String ownerKey, String albumId) async {
    final existing = await _records.findFavorite(ownerKey, albumId);
    if (existing == null) return false;

    final status = existing.syncStatus;
    if (status == FavoriteSyncStatus.pendingRemove) {
      return true;
    }

    if (status == FavoriteSyncStatus.synced) {
      await _records.upsertFavorite(
        ownerKey,
        existing,
        syncStatus: FavoriteSyncStatus.pendingRemove,
      );
      return true;
    }

    return _records.removeFavorite(ownerKey, albumId);
  }

  Future<bool> toggleFavorite(String ownerKey, AlbumItem item) {
    return _records.toggleFavoriteTransaction(ownerKey, item);
  }

  Future<void> clearFavorites(String ownerKey) {
    return _records.clearFavorites(ownerKey);
  }

  Future<void> clearOwnerData(String ownerKey) {
    return _records.clearOwnerData(ownerKey);
  }

  Future<bool> isFavorite(String ownerKey, String albumId) async {
    final existing = await _records.findFavorite(ownerKey, albumId);
    return existing != null &&
        existing.syncStatus != FavoriteSyncStatus.pendingRemove;
  }

  /// 查询本地收藏记录的同步状态；未收藏记录返回 null。
  Future<String?> getFavoriteSyncStatus(String ownerKey, String albumId) async {
    final existing = await _records.findFavorite(ownerKey, albumId);
    return existing?.syncStatus;
  }

  Future<Set<String>> getFavoriteIds(String ownerKey) {
    return _records.allFavoriteIds(ownerKey);
  }

  Future<List<AlbumItem>> getFavorites(String ownerKey, {int page = 1}) {
    return _records.favoriteRecords(ownerKey, page: page);
  }

  Future<List<AlbumItem>> pendingFavorites(String ownerKey) {
    return _records.pendingFavoriteRecords(ownerKey);
  }

  Future<void> replaceFavorites(
    String ownerKey,
    List<AlbumItem> items, {
    String syncStatus = FavoriteSyncStatus.synced,
    DateTime? syncStartedAt,
  }) async {
    await _records.replaceFavorites(
      ownerKey,
      items,
      syncStatus: syncStatus,
      syncStartedAt: syncStartedAt,
    );
  }

  Future<Map<String, int>> sizes(String ownerKey) => _records.sizes(ownerKey);

  Future<void> saveChapterManifest(ChapterManifest manifest) {
    return _records.upsertChapterManifest(manifest);
  }

  Future<ChapterManifest?> getChapterManifest(String photoId) {
    return _records.chapterManifest(photoId);
  }
}
