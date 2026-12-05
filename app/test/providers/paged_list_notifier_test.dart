import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jm_manga/providers/paged_list_notifier.dart';

class _IntListNotifier extends ListPagedNotifier<int> {
  /// page -> items；缺省返回空列表。
  final Map<int, List<int>> pages;
  final requestedPages = <int>[];

  _IntListNotifier(this.pages);

  @override
  Future<List<int>> fetchPage(int page) async {
    requestedPages.add(page);
    return pages[page] ?? const [];
  }
}

class _SmallPageNotifier extends _IntListNotifier {
  _SmallPageNotifier(super.pages);

  @override
  int get pageSize => 2;
}

/// 以自身数值作为去重 key 的分页 Notifier。
class _KeyedListNotifier extends _IntListNotifier {
  _KeyedListNotifier(super.pages);

  @override
  int get pageSize => 2;

  @override
  Object? itemKey(int item) => item;
}

void main() {
  group('PagedListNotifier', () {
    test('load fetches first page and exposes data', () async {
      final notifier = _IntListNotifier({
        1: [1, 2, 3],
      });
      addTearDown(notifier.dispose);

      await notifier.load();

      expect(notifier.state.valueOrNull, [1, 2, 3]);
      expect(notifier.hasMore, isFalse);
      expect(notifier.requestedPages, [1]);
    });

    test('full page keeps hasMore true', () async {
      final notifier = _IntListNotifier({
        1: List.generate(PagedListNotifier.defaultPageSize, (i) => i),
      });
      addTearDown(notifier.dispose);

      await notifier.load();

      expect(notifier.hasMore, isTrue);
    });

    test('loadMore appends next page and advances', () async {
      final notifier = _IntListNotifier({
        1: List.generate(PagedListNotifier.defaultPageSize, (i) => i),
        2: [100, 101],
      });
      addTearDown(notifier.dispose);
      await notifier.load();

      await notifier.loadMore();

      expect(notifier.requestedPages, [1, 2]);
      expect(notifier.state.valueOrNull?.length, 22);
      expect(notifier.state.valueOrNull?.last, 101);
      // 第二页不满，没有更多数据。
      expect(notifier.hasMore, isFalse);
    });

    test('loadMore is a no-op when there is no more data', () async {
      final notifier = _IntListNotifier({
        1: [1],
      });
      addTearDown(notifier.dispose);
      await notifier.load();

      await notifier.loadMore();

      expect(notifier.requestedPages, [1]);
      expect(notifier.state.valueOrNull, [1]);
    });

    test('concurrent loadMore only fetches once', () async {
      final notifier = _IntListNotifier({
        1: List.generate(PagedListNotifier.defaultPageSize, (i) => i),
        2: [100],
      });
      addTearDown(notifier.dispose);
      await notifier.load();

      await Future.wait([notifier.loadMore(), notifier.loadMore()]);

      expect(notifier.requestedPages, [1, 2]);
    });

    test('reload resets to first page', () async {
      final notifier = _IntListNotifier({
        1: List.generate(PagedListNotifier.defaultPageSize, (i) => i),
        2: [100],
      });
      addTearDown(notifier.dispose);
      await notifier.load();
      await notifier.loadMore();

      await notifier.load();

      expect(notifier.requestedPages, [1, 2, 1]);
      expect(
        notifier.state.valueOrNull?.length,
        PagedListNotifier.defaultPageSize,
      );
      expect(notifier.hasMore, isTrue);
    });

    test('fetch failure surfaces as AsyncValue.error', () async {
      final notifier = _FailingNotifier();
      addTearDown(notifier.dispose);

      await notifier.load();

      expect(notifier.state.hasError, isTrue);
    });

    test('custom pageSize drives hasMore', () async {
      final notifier = _SmallPageNotifier({
        1: [1, 2],
      });
      addTearDown(notifier.dispose);

      await notifier.load();

      expect(notifier.hasMore, isTrue);
    });

    test('completeWithoutResults sets empty data and disables paging', () {
      final notifier = _EmptyNotifier();
      addTearDown(notifier.dispose);

      expect(notifier.state.valueOrNull, isEmpty);
      expect(notifier.hasMore, isFalse);
    });

    test('merge dedupes across pages and keeps order', () async {
      final notifier = _KeyedListNotifier({
        1: [1, 2],
        2: [2, 3],
      });
      addTearDown(notifier.dispose);
      await notifier.load();

      await notifier.loadMore();

      expect(notifier.requestedPages, [1, 2]);
      expect(notifier.state.valueOrNull, [1, 2, 3]);
      // 新页仍有新增项，因此继续允许翻页。
      expect(notifier.hasMore, isTrue);
    });

    test('dedupes duplicates inside the first page', () async {
      final notifier = _KeyedListNotifier({
        1: [1, 1, 2],
      });
      addTearDown(notifier.dispose);

      await notifier.load();

      expect(notifier.state.valueOrNull, [1, 2]);
      // hasMore 基于原始返回条数（3 >= pageSize 2）。
      expect(notifier.hasMore, isTrue);
    });

    test('append page made only of duplicates stops paging', () async {
      final notifier = _KeyedListNotifier({
        1: [1, 2],
        2: [1, 2],
        3: [3, 4],
      });
      addTearDown(notifier.dispose);
      await notifier.load();

      await notifier.loadMore();

      expect(notifier.state.valueOrNull, [1, 2]);
      expect(notifier.hasMore, isFalse);

      // 已无更多数据，再次触发不应继续请求越界页。
      await notifier.loadMore();
      expect(notifier.requestedPages, [1, 2]);
    });

    test('loadMore is a no-op after initial load error', () async {
      final notifier = _FlakyNotifier(failFirstLoad: true);
      addTearDown(notifier.dispose);

      await notifier.load();
      expect(notifier.state.hasError, isTrue);

      await notifier.loadMore();

      expect(notifier.requestedPages, [1]);
      expect(notifier.state.hasError, isTrue);
    });

    test('empty append page after full first page stops paging', () async {
      final notifier = _KeyedListNotifier({
        1: [1, 2],
        2: const [],
      });
      addTearDown(notifier.dispose);
      await notifier.load();
      expect(notifier.hasMore, isTrue);

      await notifier.loadMore();

      expect(notifier.requestedPages, [1, 2]);
      expect(notifier.state.valueOrNull, [1, 2]);
      expect(notifier.hasMore, isFalse);
    });

    test('first page with all duplicates keeps single item', () async {
      final notifier = _KeyedListNotifier({
        1: [7, 7],
      });
      addTearDown(notifier.dispose);

      await notifier.load();

      expect(notifier.state.valueOrNull, [7]);
      expect(notifier.hasMore, isTrue);
    });

    test('append failure preserves items and retries same page', () async {
      final notifier = _FlakyNotifier(failSecondPageOnce: true);
      addTearDown(notifier.dispose);
      await notifier.load();
      expect(notifier.state.valueOrNull, [1, 2]);

      await notifier.loadMore();
      expect(notifier.state.valueOrNull, [1, 2]);
      expect(notifier.hasMore, isTrue);

      await notifier.loadMore();
      expect(notifier.requestedPages, [1, 2, 2]);
      expect(notifier.state.valueOrNull, [1, 2, 3]);
      expect(notifier.hasMore, isFalse);
    });
  });
}

class _FlakyNotifier extends ListPagedNotifier<int> {
  final bool failFirstLoad;
  bool failSecondPageOnce;
  final requestedPages = <int>[];

  _FlakyNotifier({
    this.failFirstLoad = false,
    this.failSecondPageOnce = false,
  });

  @override
  int get pageSize => 2;

  @override
  Object? itemKey(int item) => item;

  @override
  Future<List<int>> fetchPage(int page) async {
    requestedPages.add(page);
    if (page == 1 && failFirstLoad) {
      throw StateError('page 1 failed');
    }
    if (page == 2 && failSecondPageOnce) {
      failSecondPageOnce = false;
      throw StateError('page 2 failed');
    }
    return page == 1 ? [1, 2] : [3];
  }
}

class _FailingNotifier extends ListPagedNotifier<int> {
  @override
  Future<List<int>> fetchPage(int page) => Future.error(StateError('boom'));
}

class _EmptyNotifier extends ListPagedNotifier<int> {
  _EmptyNotifier() {
    completeWithoutResults(const []);
  }

  @override
  Future<List<int>> fetchPage(int page) async => const [];
}
