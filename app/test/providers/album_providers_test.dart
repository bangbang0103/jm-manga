import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jm_manga/models/album.dart';
import 'package:jm_manga/providers/album_providers.dart';
import 'package:jm_manga/providers/repository_provider.dart';
import 'package:jm_manga/utils/tag_query_parser.dart';

import '../fake_repository.dart';

class _AlbumFakeRepository extends FakeApiRepository {
  final List<AlbumItem> searchResults;
  final List<AlbumItem> rankingResults;
  final List<AlbumItem> categoryResults;
  final List<AlbumItem> favoriteResults;
  final Map<int, List<AlbumItem>> searchPages;
  final Map<int, List<AlbumItem>> rankingPages;
  final Map<int, List<AlbumItem>> categoryPages;
  final AlbumDetail? albumDetail;
  final PhotoDetail? photoDetail;

  _AlbumFakeRepository({
    this.searchResults = const [],
    this.rankingResults = const [],
    this.categoryResults = const [],
    this.favoriteResults = const [],
    this.searchPages = const {},
    this.rankingPages = const {},
    this.categoryPages = const {},
    this.albumDetail,
    this.photoDetail,
  });

  @override
  Future<List<AlbumItem>> search(String query, {int page = 1}) async {
    return searchPages[page] ?? searchResults;
  }

  @override
  Future<List<AlbumItem>> getRankings(
    String type, {
    String category = '0',
    int page = 1,
  }) async {
    return rankingPages[page] ?? rankingResults;
  }

  @override
  Future<List<AlbumItem>> getCategories({
    String category = '0',
    String orderBy = 'mr',
    int page = 1,
  }) async {
    return categoryPages[page] ?? categoryResults;
  }

  @override
  Future<List<AlbumItem>> getFavorites({
    String folderId = '0',
    int page = 1,
  }) async {
    return favoriteResults;
  }

  @override
  Future<AlbumDetail> getAlbumDetail(String albumId) async {
    return albumDetail ??
        AlbumDetail(
          albumId: albumId,
          title: 'Album $albumId',
          description: 'Description',
          author: 'Author',
          tags: const [],
          episodes: const [],
        );
  }

  @override
  Future<PhotoDetail> getPhotoDetail(String photoId) async {
    return photoDetail ??
        PhotoDetail(
          photoId: photoId,
          title: 'Photo $photoId',
          albumId: '1',
          pageCount: 0,
          imageUrls: const [],
        );
  }
}

void main() {
  group('SearchNotifier', () {
    test('returns empty list when query is empty', () async {
      final container = ProviderContainer(
        overrides: [
          apiRepositoryProvider.overrideWithValue(_AlbumFakeRepository()),
        ],
      );
      addTearDown(container.dispose);

      final sub = container.listen(
        searchProvider(const SearchRequest(keywords: '')),
        (_, _) {},
      );
      addTearDown(sub.close);
      final notifier = container.read(
        searchProvider(const SearchRequest(keywords: '')).notifier,
      );
      await Future.delayed(Duration.zero);

      expect(sub.read().valueOrNull, isEmpty);
      expect(notifier.hasMore, isFalse);
    });

    test('searches and returns results', () async {
      final repo = _AlbumFakeRepository(
        searchResults: [
          AlbumItem(albumId: '1', title: 'One', tags: const []),
        ],
      );
      final container = ProviderContainer(
        overrides: [apiRepositoryProvider.overrideWithValue(repo)],
      );
      addTearDown(container.dispose);

      final sub = container.listen(
        searchProvider(const SearchRequest(keywords: 'one')),
        (_, _) {},
      );
      addTearDown(sub.close);
      await Future.delayed(Duration.zero);

      expect(sub.read().valueOrNull?.length, 1);
      expect(sub.read().valueOrNull?.first.albumId, '1');
    });

    test('uses 80 items per page and dedupes albumId', () async {
      final repo = _AlbumFakeRepository(
        searchPages: {
          1: _albums(80),
          2: _albums(50, start: 78),
        },
      );
      final container = ProviderContainer(
        overrides: [apiRepositoryProvider.overrideWithValue(repo)],
      );
      addTearDown(container.dispose);

      final sub = container.listen(
        searchProvider(const SearchRequest(keywords: 'one')),
        (_, _) {},
      );
      addTearDown(sub.close);
      final searchNotifier = container.read(
        searchProvider(const SearchRequest(keywords: 'one')).notifier,
      );
      await _settle();

      expect(searchNotifier.hasMore, isTrue);
      expect(sub.read().valueOrNull?.length, 80);

      await searchNotifier.loadMore();

      // 第二页 50 条（不足 80）说明已是最后一页。
      expect(searchNotifier.hasMore, isFalse);
      final ids = sub.read().valueOrNull!.map((e) => e.albumId).toList();
      // 第二页与第一页重叠 album-78/79，去重后为 128 条。
      expect(ids.length, 128);
      expect(ids.toSet().length, ids.length);
      expect(ids.first, 'album-0');
      expect(ids[80], 'album-80');
      expect(ids.last, 'album-127');
    });
  });

  group('RankingsNotifier', () {
    test('loads rankings', () async {
      final repo = _AlbumFakeRepository(
        rankingResults: [AlbumItem(albumId: '1', title: 'Ranked', tags: const [])],
      );
      final container = ProviderContainer(
        overrides: [apiRepositoryProvider.overrideWithValue(repo)],
      );
      addTearDown(container.dispose);

      final notifier = container.read(
        rankingsProvider(const RankingsKey('daily', '0')).notifier,
      );
      await Future.delayed(Duration.zero);

      expect(notifier.state.valueOrNull?.length, 1);
    });

    test('uses 80 items per page and dedupes albumId', () async {
      final repo = _AlbumFakeRepository(
        rankingPages: {
          1: _albums(80),
          2: _albums(79, start: 79),
        },
      );
      final container = ProviderContainer(
        overrides: [apiRepositoryProvider.overrideWithValue(repo)],
      );
      addTearDown(container.dispose);

      final notifier = container.read(
        rankingsProvider(const RankingsKey('daily', '0')).notifier,
      );
      await _settle();

      expect(notifier.hasMore, isTrue);
      expect(notifier.state.valueOrNull?.length, 80);

      await notifier.loadMore();

      // 第二页 79 条（不足 80）说明已是最后一页；album-79 重复被去除。
      expect(notifier.hasMore, isFalse);
      final ids = notifier.state.valueOrNull!
          .map((e) => e.albumId)
          .toList();
      expect(ids.length, 158);
      expect(ids.toSet().length, ids.length);
      expect(ids.last, 'album-157');
    });
  });

  group('CategoryNotifier', () {
    test('loads categories', () async {
      final repo = _AlbumFakeRepository(
        categoryResults: [AlbumItem(albumId: '1', title: 'Cat', tags: const [])],
      );
      final container = ProviderContainer(
        overrides: [apiRepositoryProvider.overrideWithValue(repo)],
      );
      addTearDown(container.dispose);

      final sub = container.listen(
        categoryProvider(const CategoryKey('doujin', 'mr')),
        (_, _) {},
      );
      addTearDown(sub.close);
      await Future.delayed(Duration.zero);

      expect(sub.read().valueOrNull?.length, 1);
    });

    test('uses 80 items per page and dedupes albumId', () async {
      final repo = _AlbumFakeRepository(
        categoryPages: {
          1: _albums(80),
          2: _albums(50, start: 70),
        },
      );
      final container = ProviderContainer(
        overrides: [apiRepositoryProvider.overrideWithValue(repo)],
      );
      addTearDown(container.dispose);

      final sub = container.listen(
        categoryProvider(const CategoryKey('doujin', 'mr')),
        (_, _) {},
      );
      addTearDown(sub.close);
      final notifier = container.read(
        categoryProvider(const CategoryKey('doujin', 'mr')).notifier,
      );
      await _settle();

      expect(notifier.hasMore, isTrue);
      expect(sub.read().valueOrNull?.length, 80);

      await notifier.loadMore();

      // 第二页 50 条（不足 80）说明已是最后一页；album-70..79 重复被去除。
      expect(notifier.hasMore, isFalse);
      final ids = sub.read().valueOrNull!.map((e) => e.albumId).toList();
      expect(ids.length, 120);
      expect(ids.toSet().length, ids.length);
      expect(ids.last, 'album-119');
    });
  });

  group('FavoritesNotifier', () {
    test('loads favorites', () async {
      final repo = _AlbumFakeRepository(
        favoriteResults: [
          AlbumItem(albumId: '1', title: 'Favorite', tags: const []),
        ],
      );
      final container = ProviderContainer(
        overrides: [apiRepositoryProvider.overrideWithValue(repo)],
      );
      addTearDown(container.dispose);

      final notifier = container.read(favoritesProvider.notifier);
      await Future.delayed(Duration.zero);

      expect(notifier.state.valueOrNull?.length, 1);
    });

    test('search filters favorites', () async {
      final repo = _AlbumFakeRepository(
        favoriteResults: [
          AlbumItem(albumId: '1', title: 'Alpha', tags: const []),
          AlbumItem(albumId: '2', title: 'Beta', tags: const []),
        ],
      );
      final container = ProviderContainer(
        overrides: [apiRepositoryProvider.overrideWithValue(repo)],
      );
      addTearDown(container.dispose);

      final notifier = container.read(favoritesProvider.notifier);
      await Future.delayed(Duration.zero);

      notifier.search('alp');

      expect(notifier.state.valueOrNull?.length, 1);
      expect(notifier.state.valueOrNull?.first.albumId, '1');
    });
  });

  group('albumDetailProvider', () {
    test('returns album detail', () async {
      final repo = _AlbumFakeRepository(
        albumDetail: AlbumDetail(
          albumId: '1',
          title: 'Detailed',
          description: 'Desc',
          author: 'Author',
          tags: const [],
          episodes: const [],
        ),
      );
      final container = ProviderContainer(
        overrides: [apiRepositoryProvider.overrideWithValue(repo)],
      );
      addTearDown(container.dispose);

      final value = await container.read(albumDetailProvider('1').future);
      expect(value.title, 'Detailed');
    });
  });

  group('photoDetailProvider', () {
    test('returns photo detail', () async {
      final repo = _AlbumFakeRepository(
        photoDetail: PhotoDetail(
          photoId: 'p1',
          title: 'Photo',
          albumId: '1',
          pageCount: 5,
          imageUrls: const [],
        ),
      );
      final container = ProviderContainer(
        overrides: [apiRepositoryProvider.overrideWithValue(repo)],
      );
      addTearDown(container.dispose);

      final value = await container.read(photoDetailProvider('p1').future);
      expect(value.pageCount, 5);
    });
  });
}

/// 生成 [count] 个 albumId 为 `album-<start+i>` 的条目。
List<AlbumItem> _albums(int count, {int start = 0}) => List.generate(
  count,
  (i) => AlbumItem(albumId: 'album-${start + i}', title: 'T$i', tags: const []),
);

/// 让 constructor 中未被 await 的首次加载完成。
Future<void> _settle() async {
  for (var i = 0; i < 5; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}
