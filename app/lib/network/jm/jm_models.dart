class JmListItem {
  final String id;
  final String title;
  final List<String> tags;

  const JmListItem({
    required this.id,
    required this.title,
    this.tags = const [],
  });

  factory JmListItem.fromJson(Map<String, dynamic> json) {
    return JmListItem(
      id: (json['id'] ?? json['album_id'] ?? '').toString(),
      title: (json['name'] ?? json['title'] ?? '').toString(),
      tags:
          (json['tags'] as List<dynamic>?)
              ?.map((tag) => tag.toString())
              .toList() ??
          const [],
    );
  }
}

class JmSearchPage {
  final int total;
  final List<JmListItem> items;

  const JmSearchPage({required this.total, required this.items});

  factory JmSearchPage.fromJson(Map<String, dynamic> json) {
    return JmSearchPage(
      total: _asInt(json['total']),
      items:
          (json['content'] as List<dynamic>?)
              ?.whereType<Map>()
              .map((item) => JmListItem.fromJson(item.cast<String, dynamic>()))
              .toList() ??
          const [],
    );
  }
}

class JmLoginResult {
  final String uid;
  final String username;
  final String session;
  final String jwtToken;
  final int favorites;
  final int favoritesMax;

  const JmLoginResult({
    required this.uid,
    required this.username,
    required this.session,
    this.jwtToken = '',
    required this.favorites,
    required this.favoritesMax,
  });

  factory JmLoginResult.fromJson(Map<String, dynamic> json) {
    return JmLoginResult(
      uid: (json['uid'] ?? '').toString(),
      username: (json['username'] ?? '').toString(),
      session: (json['s'] ?? '').toString(),
      jwtToken: (json['jwttoken'] ?? '').toString(),
      favorites: _asInt(json['album_favorites']),
      favoritesMax: _asInt(json['album_favorites_max']),
    );
  }
}

class JmFavoritePage {
  final int total;
  final int count;
  final List<JmListItem> items;

  const JmFavoritePage({
    required this.total,
    required this.count,
    required this.items,
  });

  factory JmFavoritePage.fromJson(Map<String, dynamic> json) {
    return JmFavoritePage(
      total: _asInt(json['total']),
      count: _asInt(json['count']),
      items:
          (json['list'] as List<dynamic>?)
              ?.whereType<Map>()
              .map((item) => JmListItem.fromJson(item.cast<String, dynamic>()))
              .toList() ??
          const [],
    );
  }
}

class JmAlbum {
  final String id;
  final String title;
  final String description;
  final List<String> authors;
  final List<String> tags;
  final String? likes;
  final String? views;
  final List<JmEpisode> episodes;
  final bool isFavorite;

  const JmAlbum({
    required this.id,
    required this.title,
    required this.description,
    this.authors = const [],
    this.tags = const [],
    this.likes,
    this.views,
    this.episodes = const [],
    this.isFavorite = false,
  });

  factory JmAlbum.fromJson(Map<String, dynamic> json) {
    return JmAlbum(
      id: (json['id'] ?? '').toString(),
      title: (json['name'] ?? '').toString(),
      description: (json['description'] ?? '').toString(),
      authors: _asStringList(json['author']),
      tags:
          (json['tags'] as List<dynamic>?)
              ?.map((tag) => tag.toString())
              .toList() ??
          const [],
      likes: json['likes']?.toString(),
      views: json['total_views']?.toString() ?? json['views']?.toString(),
      episodes:
          (json['series'] as List<dynamic>?)
              ?.whereType<Map>()
              .map((item) => JmEpisode.fromJson(item.cast<String, dynamic>()))
              .toList() ??
          const [],
      isFavorite: _asBool(json['is_favorite']),
    );
  }
}

class JmEpisode {
  final String id;
  final int index;
  final String title;

  const JmEpisode({required this.id, required this.index, required this.title});

  factory JmEpisode.fromJson(Map<String, dynamic> json) {
    final index = _asInt(json['sort']) - 1;
    final rawName = (json['name'] ?? '').toString();
    final title = rawName.isEmpty ? 'Episode ${index + 1}' : rawName;
    return JmEpisode(
      id: (json['id'] ?? '').toString(),
      index: index < 0 ? 0 : index,
      title: title,
    );
  }
}

class JmChapter {
  final String id;
  final String albumId;
  final String title;
  final List<String> imageNames;
  final int? scrambleId;

  const JmChapter({
    required this.id,
    required this.albumId,
    required this.title,
    this.imageNames = const [],
    this.scrambleId,
  });

  factory JmChapter.fromJson(Map<String, dynamic> json) {
    final id = (json['id'] ?? '').toString();
    final seriesId = (json['series_id'] ?? '').toString();
    // JM 单本（无系列）时 series_id 为 0，album id 即本章 id。
    final albumId = (seriesId.isEmpty || seriesId == '0') ? id : seriesId;
    return JmChapter(
      id: id,
      albumId: albumId,
      title: (json['name'] ?? '').toString(),
      imageNames:
          (json['images'] as List<dynamic>?)
              ?.map((image) => image.toString())
              .toList() ??
          const [],
      scrambleId: _asNullableInt(json['scramble_id']),
    );
  }

  /// 解析 `/comic_read` 新版章节接口响应。
  ///
  /// 该接口的 `images` 为 `[{"page": 1, "image": "https://.../media/photos/<id>/<name>?..."}]`
  /// 对象数组，需按 `page` 排序并提取文件名。
  factory JmChapter.fromComicReadJson(Map<String, dynamic> json) {
    final id = (json['id'] ?? '').toString();
    final seriesId = (json['series_id'] ?? '').toString();
    final albumId = (seriesId.isEmpty || seriesId == '0') ? id : seriesId;
    final rawImages = json['images'] as List<dynamic>? ?? const [];

    final entries = <({int page, int index, String name})>[];
    for (var i = 0; i < rawImages.length; i++) {
      final item = rawImages[i];
      if (item is Map) {
        final imageUrl = (item['image'] ?? '').toString();
        final name = _extractPhotoFileName(imageUrl, id);
        if (name.isNotEmpty) {
          entries.add((page: _asInt(item['page']), index: i, name: name));
        }
      } else if (item != null) {
        final name = _extractPhotoFileName(item.toString(), id);
        if (name.isNotEmpty) {
          entries.add((page: i, index: i, name: name));
        }
      }
    }

    entries.sort((a, b) {
      final pageCmp = a.page.compareTo(b.page);
      return pageCmp != 0 ? pageCmp : a.index.compareTo(b.index);
    });

    return JmChapter(
      id: id,
      albumId: albumId,
      title: (json['name'] ?? '').toString(),
      imageNames: entries.map((e) => e.name).toList(),
      scrambleId: _asNullableInt(json['scramble_id']),
    );
  }

  static String _extractPhotoFileName(String imageUrl, String chapterId) {
    final trimmed = imageUrl.trim();
    if (trimmed.isEmpty) return '';
    final marker = 'media/photos/$chapterId/';
    final markerIdx = trimmed.indexOf(marker);
    final rawTail = markerIdx >= 0
        ? trimmed.substring(markerIdx + marker.length)
        : (Uri.tryParse(trimmed)?.pathSegments.lastOrNull ?? trimmed);
    final queryIdx = rawTail.indexOf('?');
    return (queryIdx >= 0 ? rawTail.substring(0, queryIdx) : rawTail).trim();
  }
}

class JmCommentPage {
  final String total;
  final List<JmComment> items;

  const JmCommentPage({required this.total, required this.items});

  factory JmCommentPage.fromJson(Map<String, dynamic> json) {
    return JmCommentPage(
      total: (json['total'] ?? '0').toString(),
      items:
          (json['list'] as List<dynamic>?)
              ?.whereType<Map>()
              .map((item) => JmComment.fromJson(item.cast<String, dynamic>()))
              .toList() ??
          const [],
    );
  }
}

class JmComment {
  final String id;
  final String uid;
  final String username;
  final int level;
  final String levelName;
  final String content;
  final String likes;
  final String addTime;
  final String? photo;
  final bool isSpoiler;
  final List<JmComment> replies;

  const JmComment({
    required this.id,
    required this.uid,
    required this.username,
    required this.level,
    required this.levelName,
    required this.content,
    required this.likes,
    required this.addTime,
    this.photo,
    this.isSpoiler = false,
    this.replies = const [],
  });

  factory JmComment.fromJson(Map<String, dynamic> json) {
    final rawExp = json['expinfo'];
    final exp = rawExp is Map ? rawExp.cast<String, dynamic>() : null;
    final photo = json['photo']?.toString();
    final isDefaultAvatar =
        photo == null ||
        photo.isEmpty ||
        photo == 'nopic-Male.gif' ||
        photo == 'nopic-Female.gif';

    return JmComment(
      id: json['CID']?.toString() ?? '',
      uid: json['UID']?.toString() ?? '',
      username: json['username']?.toString() ?? '',
      level: _asInt(exp?['level']),
      levelName: exp?['level_name']?.toString() ?? '',
      content: json['content']?.toString() ?? '',
      likes: json['likes']?.toString() ?? '0',
      addTime: json['addtime']?.toString() ?? '',
      photo: isDefaultAvatar ? null : photo,
      // 与 jmcomic 一致：spoiler == '2' 表示剧透评论。
      isSpoiler: json['spoiler']?.toString() == '2',
      replies:
          (json['replys'] as List<dynamic>?)
              ?.whereType<Map>()
              .map((item) => JmComment.fromJson(item.cast<String, dynamic>()))
              .toList() ??
          const [],
    );
  }
}

int _asInt(dynamic value) {
  if (value is int) return value;
  if (value is double) return value.toInt();
  if (value is String) return int.tryParse(value) ?? 0;
  return 0;
}

int? _asNullableInt(dynamic value) {
  if (value == null) return null;
  if (value is int) return value;
  if (value is double) return value.toInt();
  if (value is String) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return null;
    return int.tryParse(trimmed);
  }
  return null;
}

bool _asBool(dynamic value) {
  if (value is bool) return value;
  if (value is int) return value != 0;
  if (value is String) {
    final lower = value.toLowerCase();
    return lower == 'true' || lower == '1';
  }
  return false;
}

List<String> _asStringList(dynamic value) {
  if (value is List<dynamic>) {
    return value.map((item) => item.toString()).toList();
  }
  if (value == null) {
    return const [];
  }
  final text = value.toString();
  return text.isEmpty ? const [] : [text];
}
