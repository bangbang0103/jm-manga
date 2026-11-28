import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart';
import 'package:path_provider/path_provider.dart';

import '../../utils/image_cache_lru_store.dart';
import 'jm_image_metadata.dart';
import 'jm_image_semaphore.dart';

class JmImageCache {
  static const _maxCoverBytes = 256 * 1024 * 1024;
  static const _maxImageBytes = 512 * 1024 * 1024;
  static const _coverStaleDays = 14;
  static const _imageStaleDays = 7;

  static const _evictMinInterval = Duration(minutes: 10);
  static const _evictWriteThreshold = 20;

  final ImageCacheLruStore _lru;
  Directory? _decodedDir;
  Directory? _coverDir;

  final _evictLock = JmImageSemaphore(1);
  final _lastEvictAt = <bool, DateTime>{};
  final _writesSinceEvict = <bool, int>{};

  JmImageCache({ImageCacheLruStore? lru})
    : _lru = lru ?? ImageCacheLruStore.shared;

  String pendingKeyFor(String key) {
    return _lruKeyForStorageKey(_primaryStorageKeyFor(key));
  }

  Future<Uint8List?> read(String key) async {
    final primaryStorageKey = _primaryStorageKeyFor(key);
    for (final candidate in _storageKeysForRead(key)) {
      final file = await _fileForStorageKey(
        candidate.storageKey,
        candidate.cover,
      );
      try {
        if (!await file.exists()) continue;
        final bytes = await file.readAsBytes();
        if (bytes.isEmpty) continue;
        unawaited(
          _lru
              .touch(_lruKeyForStorageKey(candidate.storageKey))
              .catchError((_) {}),
        );
        if (candidate.storageKey != primaryStorageKey) {
          unawaited(write(key, bytes).catchError((_) {}));
        }
        return bytes;
      } on FileSystemException {
        continue;
      }
    }
    return null;
  }

  Future<void> write(String key, Uint8List bytes) async {
    if (bytes.isEmpty) return;
    final storageKey = _primaryStorageKeyFor(key);
    final cover = _isCoverUrl(key);
    final file = await _fileForStorageKey(storageKey, cover);
    await file.parent.create(recursive: true);
    final temp = File('${file.path}.${DateTime.now().microsecondsSinceEpoch}.tmp');
    try {
      await temp.writeAsBytes(bytes, flush: true);
      await temp.rename(file.path);
    } catch (_) {
      try {
        if (await temp.exists()) await temp.delete();
      } catch (_) {}
      rethrow;
    }
    await _lru.touch(_lruKeyForStorageKey(storageKey));
    await _evictIfNeeded(cover);
  }

  /// 主动触发缓存清理（绕过写入路径的节流）。应用冷启动时调用一次即可。
  Future<void> evictIfNeeded() async {
    await _evictIfNeeded(true, force: true);
    await _evictIfNeeded(false, force: true);
  }

  Future<void> _evictIfNeeded(bool cover, {bool force = false}) async {
    await _evictLock.acquire();
    try {
      final writes = (_writesSinceEvict[cover] ?? 0) + 1;
      _writesSinceEvict[cover] = writes;
      final lastEvictAt = _lastEvictAt[cover];
      final intervalElapsed =
          lastEvictAt == null ||
          DateTime.now().difference(lastEvictAt) >= _evictMinInterval;
      if (!force && !intervalElapsed && writes < _evictWriteThreshold) {
        return;
      }
      await _evict(cover);
      _lastEvictAt[cover] = DateTime.now();
      _writesSinceEvict[cover] = 0;
    } finally {
      _evictLock.release();
    }
  }

  Future<void> _evict(bool cover) async {
    final dir = await _directoryFor(cover);
    if (!await dir.exists()) return;

    final maxBytes = cover ? _maxCoverBytes : _maxImageBytes;
    final staleDays = cover ? _coverStaleDays : _imageStaleDays;
    final staleThreshold = DateTime.now()
        .subtract(Duration(days: staleDays))
        .millisecondsSinceEpoch;

    final lru = await _lru.readAll();
    final lruPrefix = cover ? 'cover:' : 'image:';
    final entries = <_CacheEntry>[];
    final presentKeys = <String>{};
    final keysToRemove = <String>{};
    final addedMissing = <String, int>{};
    var totalSize = 0;

    await for (final entity in dir.list(recursive: false, followLinks: false)) {
      if (entity is! File) continue;
      if (entity.path.endsWith('.tmp') || !entity.path.endsWith('.jpg')) {
        continue;
      }
      final int size;
      try {
        size = await entity.length();
      } on FileSystemException {
        continue;
      }
      final url = _lruKeyForFile(entity, cover);
      presentKeys.add(url);
      totalSize += size;
      final lastAccess = lru[url];
      if (lastAccess == null) {
        final now = DateTime.now().millisecondsSinceEpoch;
        addedMissing[url] = now;
        entries.add(_CacheEntry(url, entity, size, now));
      } else {
        entries.add(_CacheEntry(url, entity, size, lastAccess));
      }
    }

    // 清理已不存在文件的孤儿 LRU key。
    for (final key in lru.keys) {
      if (key.startsWith(lruPrefix) && !presentKeys.contains(key)) {
        keysToRemove.add(key);
      }
    }

    // 过期清理：删除超时未访问文件。
    entries.sort((a, b) => a.lastAccess.compareTo(b.lastAccess));
    final remaining = <_CacheEntry>[];
    for (final entry in entries) {
      if (entry.lastAccess < staleThreshold) {
        try {
          await entry.file.delete();
          totalSize -= entry.size;
          keysToRemove.add(entry.url);
          addedMissing.remove(entry.url);
        } catch (_) {
          remaining.add(entry);
        }
      } else {
        remaining.add(entry);
      }
    }

    // 容量清理：超过上限时按 LRU 删除至上限的 80%（滞回，避免频繁触发）。
    if (totalSize > maxBytes) {
      final targetBytes = (maxBytes * 0.8).round();
      var idx = 0;
      while (totalSize > targetBytes && idx < remaining.length) {
        final oldest = remaining[idx];
        idx += 1;
        try {
          await oldest.file.delete();
          totalSize -= oldest.size;
          keysToRemove.add(oldest.url);
          addedMissing.remove(oldest.url);
        } catch (_) {
          // ignore
        }
      }
    }

    await _lru.applyDelta(
      addIfMissing: addedMissing,
      removeKeys: keysToRemove,
    );
  }

  String _primaryStorageKeyFor(String url) {
    try {
      final metadata = JmImageMetadata.fromUrl(url);
      if (metadata.isCover) {
        return 'albums/${metadata.filename}';
      }
      return 'photos/${metadata.photoId}/${metadata.filename}';
    } catch (_) {
      return url;
    }
  }

  List<({String storageKey, bool cover})> _storageKeysForRead(String url) {
    final cover = _isCoverUrl(url);
    final primary = _primaryStorageKeyFor(url);
    if (primary == url) {
      return [(storageKey: url, cover: cover)];
    }
    return [
      (storageKey: primary, cover: cover),
      (storageKey: url, cover: cover),
    ];
  }

  String _lruKeyForStorageKey(String storageKey) {
    final digest = md5.convert(utf8.encode(storageKey)).toString();
    return _isCoverUrl(storageKey) ? 'cover:$digest' : 'image:$digest';
  }

  String _lruKeyForFile(File file, bool cover) {
    final digest = basename(file.path).replaceAll('.jpg', '');
    return cover ? 'cover:$digest' : 'image:$digest';
  }

  Future<File> _fileForStorageKey(String storageKey, bool cover) async {
    final directory = await _directoryFor(cover);
    final digest = md5.convert(utf8.encode(storageKey)).toString();
    return File('${directory.path}/$digest.jpg');
  }

  Future<Directory> _directoryFor(bool cover) async {
    if (cover) {
      return _coverDir ??= Directory(
        '${(await getTemporaryDirectory()).path}/jm_covers',
      );
    }
    return _decodedDir ??= Directory(
      '${(await getTemporaryDirectory()).path}/jm_decoded_images',
    );
  }

  static bool _isCoverUrl(String url) {
    try {
      return JmImageMetadata.fromUrl(url).isCover;
    } catch (_) {
      return false;
    }
  }
}

class _CacheEntry {
  final String url;
  final File file;
  final int size;
  final int lastAccess;

  _CacheEntry(this.url, this.file, this.size, this.lastAccess);
}
