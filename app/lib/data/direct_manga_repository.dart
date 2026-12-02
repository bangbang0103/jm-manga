import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import '../local/local_manga_store.dart';
import '../models/album.dart';
import '../models/comment.dart';
import '../models/reading_progress.dart';
import '../network/jm/jm_client.dart';
import '../network/jm/jm_domain.dart';
import '../network/jm/jm_image_service.dart';
import '../network/jm/jm_models.dart';
import '../network/jm/jm_session_store.dart';
import '../utils/app_logger.dart';
import 'direct_manga_mapper.dart';
import 'manga_repository.dart';

class DirectMangaRepository implements MangaRepository {
  static const _maxFavoriteSyncPages = 100;
  static final Map<String, Future<Map<String, dynamic>>> _activeSyncs = {};

  final JmClient client;
  final JmImageService imageService;
  final LocalMangaStore localStore;
  final JmSessionStore sessionStore;
  final String ownerKey;
  final String? username;
  final String? password;
  final String? proxyUrl;

  bool _sessionLoaded = false;
  Future<void>? _ensureSessionFuture;
  Future<void>? _reloginFuture;
  Map<String, String>? _lastSavedCookies;
  String? _lastSavedJwt;

  DirectMangaRepository({
    required this.client,
    required this.ownerKey,
    this.username,
    this.password,
    this.proxyUrl,
    JmImageService? imageService,
    LocalMangaStore? localStore,
    JmSessionStore? sessionStore,
  }) : imageService =
           imageService ?? JmImageService.forClient(client, proxyUrl: proxyUrl),
       localStore = localStore ?? LocalMangaStore(),
       sessionStore = sessionStore ?? const JmSessionStore();

  @override
  Future<List<AlbumItem>> search(String query, {int page = 1}) async {
    final result = await client.search(query, page: page);
    return result.items
        .map((item) => albumItemFromJm(item, coverUrl: coverUrl(item.id)))
        .toList();
  }

  @override
  Future<List<AlbumItem>> getRankings(
    String type, {
    String category = '0',
    int page = 1,
  }) async {
    final result = await client.ranking(type, category: category, page: page);
    return result.items
        .map((item) => albumItemFromJm(item, coverUrl: coverUrl(item.id)))
        .toList();
  }

  @override
  Future<List<AlbumItem>> getCategories({
    String category = '0',
    String orderBy = 'mr',
    int page = 1,
  }) async {
    final result = await client.categoriesFilter(
      category: category,
      orderBy: orderBy,
      page: page,
    );
    return result.items
        .map((item) => albumItemFromJm(item, coverUrl: coverUrl(item.id)))
        .toList();
  }

  @override
  Future<AlbumDetail> getAlbumDetail(String albumId) async {
    final album = await _withSession(() => client.getAlbum(albumId));
    final syncStatus = await localStore.getFavoriteSyncStatus(
      ownerKey,
      albumId,
    );
    final bool effectiveFavorite;
    if (syncStatus == FavoriteSyncStatus.pendingRemove) {
      effectiveFavorite = false;
    } else if (syncStatus != null) {
      effectiveFavorite = true;
    } else {
      effectiveFavorite = album.isFavorite;
    }
    return albumDetailFromJm(
      album,
      coverUrl: coverUrl(album.id, size: ''),
      isFavorite: effectiveFavorite,
    );
  }

  @override
  Future<PhotoDetail> getPhotoDetail(String photoId) async {
    return refreshPhotoDetail(photoId);
  }

  Future<PhotoDetail?> getCachedPhotoDetail(String photoId) async {
    final manifest = await localStore.getChapterManifest(photoId);
    if (manifest == null || manifest.imageNames.isEmpty) return null;
    return _photoDetailFromManifest(manifest);
  }

  Future<PhotoDetail> refreshPhotoDetail(String photoId) async {
    return _withSession(() async {
      final chapter = await client.getChapter(photoId);
      if (chapter.imageNames.isEmpty) {
        throw const JmApiException(
          code: 502,
          message: 'JM chapter returned empty image list',
        );
      }
      await localStore.saveChapterManifest(
        ChapterManifest(
          photoId: chapter.id,
          albumId: chapter.albumId,
          title: chapter.title,
          imageNames: chapter.imageNames,
        ),
      );
      final scrambleId =
          chapter.scrambleId ?? await client.getScrambleId(photoId);
      return _photoDetailFromChapter(chapter, scrambleId: scrambleId);
    });
  }

  PhotoDetail _photoDetailFromManifest(ChapterManifest manifest) {
    return PhotoDetail(
      photoId: manifest.photoId,
      title: manifest.title,
      albumId: manifest.albumId,
      pageCount: manifest.pageCount,
      imageUrls: [
        for (final imageName in manifest.imageNames)
          client.imageUrl(manifest.photoId, imageName),
      ],
    );
  }

  PhotoDetail _photoDetailFromChapter(
    JmChapter chapter, {
    required int scrambleId,
  }) {
    final imageUrls = [
      for (final imageName in chapter.imageNames)
        client.imageUrl(chapter.id, imageName, scrambleId: scrambleId),
    ];
    return photoDetailFromJm(chapter, imageUrls);
  }

  @override
  Future<CommentPage> getComments(String albumId, {int page = 1}) async {
    final result = await client.getComments(albumId, page: page);
    return commentPageFromJm(result, coverUrl: coverUrl);
  }

  @override
  String coverUrl(String albumId, {String size = ''}) {
    return client.coverUrl(albumId, size: size);
  }

  @override
  ImageProvider imageProvider(String url) {
    return JmDecodedImageProvider(url: url, service: imageService);
  }

  ImageProvider preloadImageProvider(String url) {
    return JmDecodedImageProvider(
      url: url,
      service: imageService,
      priority: JmImageService.priorityLow,
      cancellable: true,
    );
  }

  @override
  Future<Uint8List> downloadImage(String url) {
    return imageService.loadDecodedBytes(url);
  }

  @override
  Future<List<AlbumItem>> getFavorites({String folderId = '0', int page = 1}) =>
      localStore.getFavorites(ownerKey, page: page);

  @override
  Future<Set<String>> getFavoriteIds() => localStore.getFavoriteIds(ownerKey);

  @override
  Future<Map<String, dynamic>> syncFavorites({
    String folderId = '0',
    int page = 1,
    bool force = false,
    bool full = false,
  }) {
    if (!_hasAccount) {
      return Future.value({'synced': false, 'reason': 'jm_login_required'});
    }

    if (!full) {
      return _withSession(
        () => client.getFavoritePage(page: page, folderId: folderId),
      ).then(
        (favoritePage) => {
          'synced': true,
          'count': favoritePage.items.length,
          'page': page,
          'total': favoritePage.total,
        },
      );
    }

    // 同一 ownerKey 同时只运行一次全量同步，避免并发双倍 toggleFavorite 相互抵消。
    final lockKey = '$ownerKey::$folderId';
    final inFlight = _activeSyncs[lockKey];
    if (inFlight != null) return inFlight;

    final future = _runFullSync(folderId: folderId).whenComplete(() {
      _activeSyncs.remove(lockKey);
    });
    _activeSyncs[lockKey] = future;
    return future;
  }

  Future<Map<String, dynamic>> _runFullSync({required String folderId}) async {
    final syncStartedAt = DateTime.now().toUtc();
    final remoteItems = await _fetchAllRemoteFavorites(folderId: folderId);
    final merge = await _mergePendingIntoRemote(remoteItems);
    await localStore.replaceFavorites(
      ownerKey,
      merge.items,
      syncStartedAt: syncStartedAt,
    );

    return {
      'synced': true,
      'count': merge.items.length,
      'failed': merge.failedIds,
      'partial': merge.failedIds.isNotEmpty,
    };
  }

  Future<List<AlbumItem>> _fetchAllRemoteFavorites({
    String folderId = '0',
  }) async {
    final items = <AlbumItem>[];
    final seenIds = <String>{};
    var currentPage = 1;
    var total = 0;
    while (currentPage <= _maxFavoriteSyncPages) {
      final favoritePage = await _withSession(
        () => client.getFavoritePage(page: currentPage, folderId: folderId),
      );
      total = favoritePage.total;
      if (favoritePage.items.isEmpty) {
        break;
      }
      var addedOnPage = 0;
      for (final item in favoritePage.items) {
        if (seenIds.add(item.id)) {
          items.add(albumItemFromJm(item, coverUrl: coverUrl(item.id)));
          addedOnPage += 1;
        }
      }
      if (addedOnPage == 0 || items.length >= total) {
        break;
      }
      currentPage += 1;
    }
    return items;
  }

  Future<({List<AlbumItem> items, List<String> failedIds})>
  _mergePendingIntoRemote(List<AlbumItem> remoteItems) async {
    final pending = await localStore.pendingFavorites(ownerKey);
    final remoteIds = remoteItems.map((item) => item.albumId).toSet();
    final failedIds = <String>[];
    final pendingAdds = <AlbumItem>[];
    final finalRemoteItems = remoteItems.toList();

    for (final item in pending) {
      final status = item.syncStatus;
      final existsInRemote = remoteIds.contains(item.albumId);

      if (status == FavoriteSyncStatus.pendingAdd) {
        if (existsInRemote) {
          continue;
        }
        try {
          await _withSession(() => client.toggleFavorite(item.albumId));
          pendingAdds.add(item.copyWith(syncStatus: FavoriteSyncStatus.synced));
        } catch (e, st) {
          globalLogger.w(
            'Failed to add favorite ${item.albumId} to JM',
            error: e,
            stackTrace: st,
          );
          failedIds.add(item.albumId);
          pendingAdds.add(item);
        }
      } else if (status == FavoriteSyncStatus.pendingRemove) {
        if (!existsInRemote) {
          continue;
        }
        try {
          await _withSession(() => client.toggleFavorite(item.albumId));
          finalRemoteItems.removeWhere((i) => i.albumId == item.albumId);
          remoteIds.remove(item.albumId);
        } catch (e, st) {
          globalLogger.w(
            'Failed to remove favorite ${item.albumId} from JM',
            error: e,
            stackTrace: st,
          );
          failedIds.add(item.albumId);
          final index = finalRemoteItems.indexWhere(
            (i) => i.albumId == item.albumId,
          );
          if (index >= 0) {
            finalRemoteItems[index] = finalRemoteItems[index].copyWith(
              syncStatus: FavoriteSyncStatus.pendingRemove,
            );
          }
        }
      }
    }

    final merged = [...pendingAdds, ...finalRemoteItems];
    return (items: merged, failedIds: failedIds);
  }

  @override
  Future<Map<String, dynamic>> toggleFavorite(
    String albumId, {
    AlbumItem? item,
  }) async {
    final willBeFavorited = await localStore.toggleFavorite(
      ownerKey,
      item ?? AlbumItem(albumId: albumId, title: albumId, tags: const []),
    );
    return {'favorited': willBeFavorited};
  }

  @override
  Future<List<ReadingProgress>> getRecentProgress() {
    return localStore.getRecentProgress(ownerKey);
  }

  @override
  Future<List<ReadingProgress>> searchRecentProgress(String query) {
    return localStore.searchRecentProgress(ownerKey, query);
  }

  @override
  Future<List<ReadingProgress>> getAlbumProgress(String albumId) {
    return localStore.getAlbumProgress(ownerKey, albumId);
  }

  @override
  Future<void> syncProgress(ReadingProgress progress) {
    return localStore.saveProgress(ownerKey, progress);
  }

  @override
  Future<void> deleteRecentProgress(List<String> albumIds) async {
    await localStore.deleteRecentProgress(ownerKey, albumIds);
  }

  @override
  Future<Map<String, dynamic>> loginToJm(
    String username,
    String password,
  ) async {
    return _loginToClient(username, password, persist: true);
  }

  @override
  Future<Map<String, dynamic>> testJmLogin(String username, String password) {
    return _loginToClient(username, password, persist: false);
  }

  bool get _hasAccount => username != null && username!.trim().isNotEmpty;

  bool get _canRelogin =>
      _hasAccount && password != null && password!.isNotEmpty;

  Future<void> _ensureSession() {
    if (!_hasAccount || _sessionLoaded) return Future.value();
    return _ensureSessionFuture ??= () async {
      final accountName = username!.trim();
      final cookies = await sessionStore.readCookies(accountName);
      if (cookies.isNotEmpty) {
        client.setCookies(cookies);
        _lastSavedCookies = Map<String, String>.from(cookies);
      }
      final jwtToken = await sessionStore.readJwtToken(accountName);
      if (jwtToken != null && jwtToken.isNotEmpty) {
        client.setJwtToken(jwtToken);
        _lastSavedJwt = jwtToken;
      }
      _sessionLoaded = true;
    }().whenComplete(() {
      _ensureSessionFuture = null;
    });
  }

  Future<void> _reloginCurrentAccount() {
    return _reloginFuture ??= _loginToClient(
      username!,
      password!,
      persist: true,
    ).then((_) {}).whenComplete(() {
      _reloginFuture = null;
    });
  }

  Future<T> _withSession<T>(Future<T> Function() action) async {
    await _ensureSession();
    var retried = false;
    while (true) {
      try {
        final result = await action();
        await _persistSessionCookies();
        return result;
      } on JmApiException catch (e) {
        if (!e.isLoginRequired || !_canRelogin || retried) {
          rethrow;
        }
        await _reloginCurrentAccount();
        retried = true;
      } on DioException catch (e) {
        if (e.response?.statusCode != 401 || !_canRelogin || retried) {
          rethrow;
        }
        await _reloginCurrentAccount();
        retried = true;
      }
    }
  }

  Future<void> _persistSessionCookies() async {
    if (!_hasAccount) return;
    final accountName = username!.trim();
    final currentCookies = client.cookies;
    if (currentCookies.isNotEmpty &&
        !mapEquals(currentCookies, _lastSavedCookies)) {
      await sessionStore.writeCookies(accountName, currentCookies);
      _lastSavedCookies = Map<String, String>.from(currentCookies);
    }
    final currentJwt = client.jwtToken;
    if (currentJwt.isNotEmpty && currentJwt != _lastSavedJwt) {
      await sessionStore.writeJwtToken(accountName, currentJwt);
      _lastSavedJwt = currentJwt;
    }
  }

  Future<Map<String, dynamic>> _loginToClient(
    String targetUsername,
    String targetPassword, {
    required bool persist,
  }) async {
    final normalizedTarget = targetUsername.trim();
    final isSameActiveAccount =
        _hasAccount && username!.trim() == normalizedTarget;

    // 当测试登录或为其他账号登录时，避免污染当前活跃账号的 JmClient Cookie/JWT；
    // 若测试传入了自定义 FakeJmClient 子类，保留走注入客户端以兼容测试替身。
    final useEphemeralClient =
        client.runtimeType == JmClient && (!persist || !isSameActiveAccount);

    final loginClient = useEphemeralClient
        ? JmClient(
            domains: JmDomainConfig(
              apiDomains: client.apiDomains,
              imageDomains: client.imageDomains,
            ),
            autoUpdateDomains: false,
            proxyUrl: proxyUrl,
          )
        : client;

    try {
      if (isSameActiveAccount && persist) {
        loginClient.clearCookies();
        loginClient.clearJwtToken();
      }
      final result = await loginClient.login(normalizedTarget, targetPassword);
      if (persist) {
        await sessionStore.writeCookies(normalizedTarget, loginClient.cookies);
        if (loginClient.jwtToken.isNotEmpty) {
          await sessionStore.writeJwtToken(
            normalizedTarget,
            loginClient.jwtToken,
          );
        }
        if (isSameActiveAccount) {
          _lastSavedCookies = Map<String, String>.from(loginClient.cookies);
          _lastSavedJwt = loginClient.jwtToken;
          _sessionLoaded = true;
        }
      }
      return {
        'status': 'ok',
        'username': result.username.isEmpty
            ? normalizedTarget
            : result.username,
        'uid': result.uid,
        'album_favorites': result.favorites,
        'album_favorites_max': result.favoritesMax,
      };
    } finally {
      if (useEphemeralClient) {
        loginClient.close();
      }
    }
  }
}
