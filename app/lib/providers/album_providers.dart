import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/direct_manga_repository.dart';
import '../data/manga_repository.dart';
import '../models/album.dart';
import '../models/comment.dart';
import '../models/reading_progress.dart';
import '../utils/tag_query_parser.dart';
import 'paged_list_notifier.dart';
import 'repository_provider.dart';

/// JM `/categories/filter` 与 `/search` 每页实际返回的条目数。
const jmSearchPageSize = 80;

final searchProvider = StateNotifierProvider.autoDispose
    .family<SearchNotifier, AsyncValue<List<AlbumItem>>, SearchRequest>((
      ref,
      request,
    ) {
      final repo = ref.watch(apiRepositoryProvider);
      return SearchNotifier(repo, request);
    });

class SearchNotifier extends ListPagedNotifier<AlbumItem> {
  final MangaRepository repo;
  final SearchRequest request;

  SearchNotifier(this.repo, this.request) {
    if (request.hasSearchTerms) {
      search();
    } else {
      completeWithoutResults(const []);
    }
  }

  @override
  int get pageSize => jmSearchPageSize;

  @override
  Object? itemKey(AlbumItem item) => item.albumId;

  Future<void> search() => load();

  @override
  Future<List<AlbumItem>> fetchPage(int page) =>
      repo.search(request.effectiveQuery, page: page);
}

class RankingsKey {
  final String type;
  final String category;

  const RankingsKey(this.type, this.category);

  @override
  bool operator ==(Object other) =>
      other is RankingsKey && other.type == type && other.category == category;

  @override
  int get hashCode => Object.hash(type, category);
}

final rankingsProvider =
    StateNotifierProvider.family<
      RankingsNotifier,
      AsyncValue<List<AlbumItem>>,
      RankingsKey
    >((ref, key) {
      final repo = ref.watch(apiRepositoryProvider);
      return RankingsNotifier(repo, key);
    });

class RankingsNotifier extends ListPagedNotifier<AlbumItem> {
  final MangaRepository repo;
  final RankingsKey key;

  RankingsNotifier(this.repo, this.key) {
    load();
  }

  @override
  int get pageSize => jmSearchPageSize;

  @override
  Object? itemKey(AlbumItem item) => item.albumId;

  @override
  Future<List<AlbumItem>> fetchPage(int page) =>
      repo.getRankings(key.type, category: key.category, page: page);
}

class CategoryKey {
  final String category;
  final String orderBy;

  const CategoryKey(this.category, this.orderBy);

  @override
  bool operator ==(Object other) =>
      other is CategoryKey &&
      other.category == category &&
      other.orderBy == orderBy;

  @override
  int get hashCode => Object.hash(category, orderBy);
}

final categoryProvider = StateNotifierProvider.autoDispose
    .family<CategoryNotifier, AsyncValue<List<AlbumItem>>, CategoryKey>((
      ref,
      key,
    ) {
      final repo = ref.watch(apiRepositoryProvider);
      // 分类数据在首次加载后保持存活，避免 Home 滚动出视口再滑回时重复请求。
      ref.keepAlive();
      return CategoryNotifier(repo, key);
    });

class CategoryNotifier extends ListPagedNotifier<AlbumItem> {
  final MangaRepository repo;
  final CategoryKey key;

  CategoryNotifier(this.repo, this.key) {
    load();
  }

  @override
  int get pageSize => jmSearchPageSize;

  @override
  Object? itemKey(AlbumItem item) => item.albumId;

  @override
  Future<List<AlbumItem>> fetchPage(int page) => repo.getCategories(
    category: key.category,
    orderBy: key.orderBy,
    page: page,
  );
}

final albumDetailProvider = FutureProvider.autoDispose
    .family<AlbumDetail, String>((ref, albumId) async {
      final repo = ref.watch(apiRepositoryProvider);
      return repo.getAlbumDetail(albumId);
    });

final photoDetailProvider = StreamProvider.autoDispose
    .family<PhotoDetail, String>((ref, photoId) async* {
      final repo = ref.watch(apiRepositoryProvider);
      if (repo is DirectMangaRepository) {
        final cached = await repo.getCachedPhotoDetail(photoId);
        if (cached != null) {
          yield cached;
          try {
            final refreshed = await repo.refreshPhotoDetail(photoId);
            if (refreshed.imageUrls.isNotEmpty) {
              yield refreshed;
            }
          } catch (_) {
            // 已经有本地 manifest 时，后台刷新失败不应该打断阅读。
          }
          return;
        }
      }
      yield await repo.getPhotoDetail(photoId);
    });

final favoritesProvider =
    StateNotifierProvider<FavoritesNotifier, AsyncValue<List<AlbumItem>>>((
      ref,
    ) {
      final repo = ref.watch(apiRepositoryProvider);
      return FavoritesNotifier(repo);
    });

/// 全量收藏 albumId 集合，独立于 [FavoritesNotifier] 的分页与搜索过滤状态。
final favoriteAlbumIdsProvider = Provider<AsyncValue<Set<String>>>((ref) {
  final favoritesAsync = ref.watch(favoritesProvider);
  final notifier = ref.read(favoritesProvider.notifier);
  return favoritesAsync.when(
    data: (_) => AsyncValue.data(notifier.allFavoriteIds),
    loading: () => const AsyncValue.loading(),
    error: (e, st) => AsyncValue.error(e, st),
  );
});

class FavoritesNotifier extends StateNotifier<AsyncValue<List<AlbumItem>>> {
  final MangaRepository repo;
  int _page = 1;
  bool _loadingMore = false;
  bool _hasMore = true;
  int _requestId = 0;
  String _query = '';
  List<AlbumItem> _allItems = [];
  Set<String> _allFavoriteIds = const {};

  Set<String> get allFavoriteIds => _allFavoriteIds;

  FavoritesNotifier(this.repo) : super(const AsyncValue.loading()) {
    load();
  }

  Future<void> load() async {
    if (!mounted) return;
    _requestId += 1;
    _page = 1;
    _hasMore = true;
    _loadingMore = false;
    _query = '';
    _allItems = [];
    state = const AsyncValue.loading();
    await _fetchLocal(page: _page, requestId: _requestId);
  }

  Future<void> refresh() => load();

  Future<Map<String, dynamic>> sync() async {
    if (!mounted) return {'synced': false, 'reason': 'not_mounted'};
    state = const AsyncValue.loading();
    try {
      final result = await repo.syncFavorites(force: true, full: true);
      await load();
      return result;
    } catch (e) {
      await load();
      rethrow;
    }
  }

  void search(String query) {
    _query = query.trim().toLowerCase();
    _applyFilter();
  }

  /// 就地同步单次收藏/取消收藏结果，无需销毁列表分页或搜索态。
  void applyLocalToggle(
    String albumId,
    bool favorited, {
    AlbumItem? item,
  }) {
    if (!mounted) return;
    final nextIds = Set<String>.from(_allFavoriteIds);
    if (favorited) {
      nextIds.add(albumId);
      if (item != null && !_allItems.any((e) => e.albumId == albumId)) {
        _allItems = [item, ..._allItems];
      }
    } else {
      nextIds.remove(albumId);
      _allItems = _allItems.where((e) => e.albumId != albumId).toList();
    }
    _allFavoriteIds = Set.unmodifiable(nextIds);
    _applyFilter();
  }

  Future<void> loadMore() async {
    if (_loadingMore || !_hasMore) return;
    final requestId = _requestId;
    _loadingMore = true;
    try {
      await _fetchLocal(
        page: _page + 1,
        append: true,
        requestId: requestId,
      );
    } finally {
      if (requestId == _requestId) {
        _loadingMore = false;
      }
    }
  }

  Future<void> _fetchLocal({
    required int page,
    required int requestId,
    bool append = false,
  }) async {
    try {
      late final List<AlbumItem> results;
      if (append) {
        results = await repo.getFavorites(page: page);
      } else {
        final pageFuture = repo.getFavorites(page: page);
        final idsFuture = repo.getFavoriteIds();
        results = await pageFuture;
        final ids = await idsFuture;
        if (!mounted || requestId != _requestId) return;
        _allFavoriteIds = Set.unmodifiable(ids);
      }
      if (!mounted || requestId != _requestId) return;

      if (results.isEmpty) {
        _hasMore = false;
      } else {
        _page = page;
        _hasMore = results.length >= 50;
      }
      if (append) {
        _allItems = [..._allItems, ...results];
      } else {
        _allItems = results;
      }
      _applyFilter();
    } catch (e, st) {
      if (!mounted || requestId != _requestId) return;
      if (!append || !state.hasValue) {
        state = AsyncValue.error(e, st);
      }
    }
  }

  void _applyFilter() {
    if (!mounted) return;
    if (_query.isEmpty) {
      state = AsyncValue.data(_allItems);
      return;
    }
    final filtered = _allItems
        .where((item) => item.title.toLowerCase().contains(_query))
        .toList();
    state = AsyncValue.data(filtered);
  }
}

final readingProgressProvider =
    StateNotifierProvider<
      RecentReadNotifier,
      AsyncValue<List<ReadingProgress>>
    >((ref) {
      final repo = ref.watch(apiRepositoryProvider);
      return RecentReadNotifier(repo);
    });

/// Home 最近阅读使用独立的 FutureProvider，避免被 Library 的搜索状态污染。
final homeRecentProgressProvider = FutureProvider<List<ReadingProgress>>((
  ref,
) async {
  final repo = ref.watch(apiRepositoryProvider);
  return repo.getRecentProgress();
});

class RecentReadNotifier
    extends StateNotifier<AsyncValue<List<ReadingProgress>>> {
  final MangaRepository _repo;
  String _query = '';
  Timer? _debounceTimer;
  int _requestId = 0;

  RecentReadNotifier(this._repo) : super(const AsyncValue.loading()) {
    unawaited(load());
  }

  String get query => _query;

  Future<void> load() async {
    _query = '';
    _cancelDebounce();
    if (!mounted) return;
    _requestId += 1;
    final requestId = _requestId;
    state = const AsyncValue.loading();
    await _fetch((repo) => repo.getRecentProgress(), requestId: requestId);
  }

  void search(String query) {
    final trimmed = query.trim();
    _query = query;
    _cancelDebounce();
    if (trimmed.isEmpty) {
      unawaited(load());
      return;
    }
    _debounceTimer = Timer(const Duration(milliseconds: 300), () async {
      _requestId += 1;
      await _fetch(
        (repo) => repo.searchRecentProgress(trimmed),
        requestId: _requestId,
      );
    });
  }

  Future<void> refresh() async {
    _cancelDebounce();
    _requestId += 1;
    final requestId = _requestId;
    final trimmed = _query.trim();
    if (trimmed.isEmpty) {
      await _fetch((repo) => repo.getRecentProgress(), requestId: requestId);
    } else {
      await _fetch(
        (repo) => repo.searchRecentProgress(trimmed),
        requestId: requestId,
      );
    }
  }

  Future<void> delete(List<String> albumIds) async {
    _cancelDebounce();
    await _repo.deleteRecentProgress(albumIds);
    await refresh();
  }

  Future<void> _fetch(
    Future<List<ReadingProgress>> Function(MangaRepository repo) fetch, {
    required int requestId,
  }) async {
    try {
      final results = await fetch(_repo);
      if (mounted && requestId == _requestId) {
        state = AsyncValue.data(results);
      }
    } catch (e, st) {
      if (mounted && requestId == _requestId) {
        state = AsyncValue.error(e, st);
      }
    }
  }

  void _cancelDebounce() {
    _debounceTimer?.cancel();
    _debounceTimer = null;
  }

  @override
  void dispose() {
    _cancelDebounce();
    super.dispose();
  }
}

final albumProgressProvider = FutureProvider.autoDispose
    .family<List<ReadingProgress>, String>((ref, albumId) async {
      final repo = ref.watch(apiRepositoryProvider);
      return repo.getAlbumProgress(albumId);
    });

final albumCommentsProvider = StateNotifierProvider.autoDispose
    .family<AlbumCommentsNotifier, AsyncValue<CommentPage>, String>((
      ref,
      albumId,
    ) {
      final repo = ref.watch(apiRepositoryProvider);
      return AlbumCommentsNotifier(repo, albumId);
    });

class AlbumCommentsNotifier extends PagedListNotifier<CommentPage> {
  static const _pageSize = 10;

  final MangaRepository repo;
  final String albumId;

  AlbumCommentsNotifier(this.repo, this.albumId) {
    load();
  }

  @override
  int get pageSize => _pageSize;

  @override
  Future<CommentPage> fetchPage(int page) =>
      repo.getComments(albumId, page: page);

  @override
  List<Comment> itemsOf(CommentPage pageData) => pageData.items;

  @override
  CommentPage merge(CommentPage? current, CommentPage next) {
    if (current == null) return next;
    return CommentPage(
      total: next.total,
      items: [...current.items, ...next.items],
    );
  }
}
