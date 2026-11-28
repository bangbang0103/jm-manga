import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// 管理图片缓存的 LRU 元数据。
///
/// 以 `cover:<md5>` / `image:<md5>` 为 key，最后一次访问时间戳（毫秒）为 value
/// 存到 SharedPreferences。
class ImageCacheLruStore {
  static const _prefsKey = 'jm_image_cache_lru_v1';
  static const _flushDebounce = Duration(milliseconds: 500);

  /// 应用内共享的默认实例，避免冷启动清理、运行期缓存与 CacheScreen 各自持有
  /// 独立内存副本互相覆盖。
  static final ImageCacheLruStore shared = ImageCacheLruStore();

  Map<String, int>? _values;
  Future<Map<String, int>>? _loading;
  Timer? _flushTimer;
  bool _dirty = false;

  Future<SharedPreferences> get _prefs async => SharedPreferences.getInstance();

  /// 懒加载内存缓存。并发的首次访问共享同一次磁盘读取；失败时重置以便下次重试。
  Future<Map<String, int>> _load() {
    final cached = _values;
    if (cached != null) return Future.value(cached);
    return _loading ??= _readFromDisk()
        .then((values) {
          _values = values;
          return values;
        })
        .whenComplete(() {
          _loading = null;
        });
  }

  Future<Map<String, int>> _readFromDisk() async {
    final prefs = await _prefs;
    final raw = prefs.getString(_prefsKey);
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      return {
        for (final entry in decoded.entries)
          if (entry.value is int) entry.key: entry.value as int,
      };
    } catch (_) {
      return {};
    }
  }

  /// 返回内存数据的副本，调用方可以自由修改返回值。
  Future<Map<String, int>> readAll() async {
    return Map<String, int>.of(await _load());
  }

  Future<void> writeAll(Map<String, int> values) async {
    await _load();
    _values = Map<String, int>.of(values);
    _scheduleFlush();
  }

  Future<void> touch(String url) async {
    final values = await _load();
    values[url] = DateTime.now().millisecondsSinceEpoch;
    _scheduleFlush();
  }

  Future<void> remove(String url) async {
    final values = await _load();
    if (values.remove(url) != null) {
      _scheduleFlush();
    }
  }

  Future<void> removeAll(Iterable<String> urls) async {
    final values = await _load();
    var changed = false;
    for (final url in urls) {
      if (values.remove(url) != null) {
        changed = true;
      }
    }
    if (changed) {
      _scheduleFlush();
    }
  }

  /// 增量应用淘汰结果：仅添加仍缺失的新发现项并删除已淘汰项，
  /// 不覆盖淘汰扫描期间并发 `touch()` 更新的时间戳。
  Future<void> applyDelta({
    Map<String, int> addIfMissing = const {},
    Iterable<String> removeKeys = const [],
  }) async {
    final values = await _load();
    var changed = false;
    for (final entry in addIfMissing.entries) {
      if (!values.containsKey(entry.key)) {
        values[entry.key] = entry.value;
        changed = true;
      }
    }
    for (final key in removeKeys) {
      if (values.remove(key) != null) {
        changed = true;
      }
    }
    if (changed) {
      _scheduleFlush();
    }
  }

  Future<void> clearByPrefix(String prefix) async {
    final values = await _load();
    final toRemove = values.keys.where((k) => k.startsWith(prefix)).toList();
    if (toRemove.isEmpty) return;
    for (final k in toRemove) {
      values.remove(k);
    }
    _dirty = true;
    await flush();
  }

  void _scheduleFlush() {
    _dirty = true;
    _flushTimer?.cancel();
    _flushTimer = Timer(_flushDebounce, () {
      _flushTimer = null;
      unawaited(_persistIfDirty());
    });
  }

  Future<void> flush() async {
    _flushTimer?.cancel();
    _flushTimer = null;
    await _persistIfDirty();
  }

  Future<void> dispose() => flush();

  Future<void> _persistIfDirty() async {
    if (!_dirty) return;
    final values = _values;
    _dirty = false;
    if (values == null) return;
    try {
      final prefs = await _prefs;
      await prefs.setString(_prefsKey, jsonEncode(values));
    } catch (_) {
      _dirty = true;
    }
  }
}
