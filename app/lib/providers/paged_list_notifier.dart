import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 通用分页列表 Notifier 基类。
abstract class PagedListNotifier<T> extends StateNotifier<AsyncValue<T>> {
  static const defaultPageSize = 20;

  int _page = 1;
  bool _loadingMore = false;
  bool _hasMore = true;
  int _requestId = 0;
  final ValueNotifier<bool> loadingMoreListenable = ValueNotifier<bool>(false);

  PagedListNotifier() : super(const AsyncValue.loading());

  bool get hasMore => _hasMore;
  bool get isLoadingMore => _loadingMore;

  int get pageSize => defaultPageSize;

  Future<T> fetchPage(int page);

  List<Object?> itemsOf(T pageData);

  T merge(T? current, T next);

  Future<void> load() async {
    if (!mounted) return;
    _requestId += 1;
    _page = 1;
    _hasMore = true;
    _setLoadingMore(false);
    state = const AsyncValue.loading();
    await _fetch(page: _page, requestId: _requestId);
  }

  Future<void> refresh() => load();

  Future<void> loadMore() async {
    if (_loadingMore || !_hasMore || !state.hasValue) return;
    final requestId = _requestId;
    _setLoadingMore(true);
    try {
      await _fetch(page: _page + 1, append: true, requestId: requestId);
    } finally {
      if (requestId == _requestId) {
        _setLoadingMore(false);
      }
    }
  }

  void _setLoadingMore(bool value) {
    _loadingMore = value;
    if (mounted) {
      loadingMoreListenable.value = value;
    }
  }

  @protected
  void completeWithoutResults(T empty) {
    _requestId += 1;
    _hasMore = false;
    _setLoadingMore(false);
    if (mounted) {
      state = AsyncValue.data(empty);
    }
  }

  Future<void> _fetch({
    required int page,
    required int requestId,
    bool append = false,
  }) async {
    try {
      final results = await fetchPage(page);
      if (!mounted || requestId != _requestId) return;
      final items = itemsOf(results);
      final current = append ? state.valueOrNull : null;
      final merged = merge(current, results);
      if (items.isEmpty) {
        _hasMore = false;
      } else {
        _page = page;
        _hasMore = items.length >= pageSize;
        if (append) {
          final previousCount = current == null ? 0 : itemsOf(current).length;
          // 追加页没有任何实际新增项（例如服务端越界页码返回重复页），
          // 继续翻页只会重复请求同样的数据，直接停止分页。
          if (itemsOf(merged).length <= previousCount) {
            _hasMore = false;
          }
        }
      }

      state = AsyncValue.data(merged);
    } catch (e, st) {
      if (!mounted || requestId != _requestId) return;
      // 分页追加失败时不销毁已有列表，仅在首屏加载失败时置为 error 态。
      if (!append || !state.hasValue) {
        state = AsyncValue.error(e, st);
      }
    }
  }

  @override
  void dispose() {
    loadingMoreListenable.dispose();
    super.dispose();
  }
}

/// 状态本身就是 `List<Item>` 的分页 Notifier。
abstract class ListPagedNotifier<Item> extends PagedListNotifier<List<Item>> {
  @override
  List<Item> itemsOf(List<Item> pageData) => pageData;

  /// 去重键；返回 `null` 表示该项不参与去重。
  ///
  /// 子类覆盖后，[merge] 会按 key 保序去重：既消除 [next] 内部重复，
  /// 也过滤掉已在 [current] 出现过的项。
  Object? itemKey(Item item) => null;

  @override
  List<Item> merge(List<Item>? current, List<Item> next) {
    final previous = current ?? <Item>[];
    final merged = <Item>[];
    final seen = <Object>{};
    for (final item in [...previous, ...next]) {
      final key = itemKey(item);
      if (key == null || seen.add(key)) {
        merged.add(item);
      }
    }
    return merged;
  }
}
