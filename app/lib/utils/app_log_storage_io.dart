import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

class AppLogStorage {
  static const _logFileName = 'jm_manga_app.log';
  static const _maxFileBytes = 1024 * 1024; // 1 MB
  static const _maxBackupCount = 3;
  static const _flushThreshold = 50;
  static const _maxPending = 500;
  static const _flushInterval = Duration(seconds: 2);

  File? _logFile;
  final List<String> _pending = [];
  Timer? _flushTimer;
  Future<void>? _flushFuture;
  bool _flushScheduled = false;

  Future<void> init() async {
    try {
      final dir = await getApplicationSupportDirectory().timeout(
        const Duration(seconds: 5),
      );
      _logFile = File('${dir.path}/$_logFileName');
      if (_pending.isNotEmpty && !_flushScheduled) {
        _flushScheduled = true;
        unawaited(flush());
      }
    } catch (_) {
      // 日志目录初始化失败不应阻断应用启动或后续运行。
    }
  }

  void append(String content) {
    if (_pending.length >= _maxPending) {
      _pending.removeAt(0);
    }
    _pending.add(content);
    if (_logFile == null) return;
    if (_pending.length >= _flushThreshold) {
      if (!_flushScheduled) {
        _flushScheduled = true;
        unawaited(flush());
      }
    } else {
      _flushTimer ??= Timer(_flushInterval, () => unawaited(flush()));
    }
  }

  Future<void> flush() {
    _flushTimer?.cancel();
    _flushTimer = null;
    final task = (_flushFuture ?? Future<void>.value()).then((_) => _drain());
    _flushFuture = task;
    return task;
  }

  Future<void> _drain() async {
    _flushScheduled = false;
    final file = _logFile;
    if (file == null || _pending.isEmpty) return;
    final batch = _pending.join();
    _pending.clear();
    try {
      final batchBytes = utf8.encode(batch).length;
      await _rotateIfNeeded(file, incomingBytes: batchBytes);
      await file.parent.create(recursive: true);
      await file.writeAsString(batch, mode: FileMode.append);
    } catch (_) {
      // 日志写入失败不应影响主流程。
    }
  }

  void clear() {
    _flushTimer?.cancel();
    _flushTimer = null;
    _flushScheduled = false;
    _pending.clear();
    _flushFuture = (_flushFuture ?? Future<void>.value()).then((_) async {
      try {
        final file = _logFile;
        if (file != null && await file.exists()) {
          await file.writeAsString('', mode: FileMode.write);
        }
        await _deleteBackupFiles(file);
      } catch (_) {
        // ignore
      }
    });
  }

  /// 读取已落盘的历史日志（按从旧到新顺序拼接）。
  Future<String> readAllPersisted() async {
    await flush();
    final file = _logFile;
    if (file == null) return '';
    final buffer = StringBuffer();
    final base = file.path;
    for (var i = _maxBackupCount; i >= 1; i--) {
      final backup = File('$base.$i');
      try {
        if (await backup.exists()) {
          buffer.write(await backup.readAsString());
        }
      } catch (_) {}
    }
    try {
      if (await file.exists()) {
        buffer.write(await file.readAsString());
      }
    } catch (_) {}
    return buffer.toString();
  }

  Future<String> export(String content) async {
    final tempDir = await getTemporaryDirectory();
    final outFile = File('${tempDir.path}/jm_manga_logs.txt');
    await outFile.writeAsString(content);
    return outFile.path;
  }

  Future<void> _rotateIfNeeded(File file, {int incomingBytes = 0}) async {
    if (!await file.exists()) return;
    if (await file.length() + incomingBytes <= _maxFileBytes) return;

    final base = file.path;

    final oldest = File('$base.$_maxBackupCount');
    if (await oldest.exists()) {
      await oldest.delete();
    }

    for (var i = _maxBackupCount - 1; i >= 1; i--) {
      final current = File('$base.$i');
      if (await current.exists()) {
        await current.rename('$base.${i + 1}');
      }
    }

    await file.rename('$base.1');
  }

  Future<void> _deleteBackupFiles(File? file) async {
    if (file == null) return;
    final base = file.path;
    for (var i = 1; i <= _maxBackupCount; i++) {
      final backup = File('$base.$i');
      if (await backup.exists()) {
        await backup.delete();
      }
    }
  }
}

AppLogStorage createPlatformAppLogStorage() => AppLogStorage();
