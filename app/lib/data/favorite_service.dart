import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/manga_repository.dart';
import '../models/album.dart';
import '../providers/album_providers.dart';
import '../providers/repository_provider.dart';

final favoriteServiceProvider = Provider<FavoriteService>((ref) {
  return FavoriteService(ref.watch(apiRepositoryProvider));
});

/// 轻量 Provider：返回指定漫画是否被本地收藏。
/// 基于全量收藏 ID 集合，不受收藏列表分页或搜索过滤影响。
final favoriteStatusProvider = Provider.autoDispose
    .family<AsyncValue<bool>, String>((ref, albumId) {
      final idsAsync = ref.watch(favoriteAlbumIdsProvider);
      return idsAsync.when(
        data: (ids) => AsyncValue.data(ids.contains(albumId)),
        loading: () => const AsyncValue.loading(),
        error: (e, st) => AsyncValue.error(e, st),
      );
    });

/// 封装收藏相关操作。
class FavoriteService {
  final MangaRepository _repo;

  FavoriteService(this._repo);

  Future<bool> toggle(AlbumItem item) async {
    final result = await _repo.toggleFavorite(item.albumId, item: item);
    return result['favorited'] == true;
  }
}
