import 'dart:async';
import 'dart:collection';
import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';

import 'app_log_storage.dart';

enum LogLevel {
  debug('D', 'DEBUG'),
  info('I', 'INFO'),
  warning('W', 'WARN'),
  error('E', 'ERROR');

  final String short;
  final String label;

  const LogLevel(this.short, this.label);
}

class LogEntry {
  final DateTime time;
  final LogLevel level;
  final String message;
  final Object? error;
  final StackTrace? stackTrace;

  const LogEntry({
    required this.time,
    required this.level,
    required this.message,
    this.error,
    this.stackTrace,
  });

  String get formattedTime {
    final t = time;
    final ms = t.millisecond.toString().padLeft(3, '0');
    return '${t.year.toString().padLeft(4, '0')}-'
        '${t.month.toString().padLeft(2, '0')}-'
        '${t.day.toString().padLeft(2, '0')} '
        '${t.hour.toString().padLeft(2, '0')}:'
        '${t.minute.toString().padLeft(2, '0')}:'
        '${t.second.toString().padLeft(2, '0')}.$ms';
  }
}

/// 客户端日志记录器。
///
/// 日志会同时写入内存（最多保留 500 条）和本地文件，方便在页面上查看和导出。
class AppLogger extends ChangeNotifier {
  static const _maxInMemory = 500;

  final ListQueue<LogEntry> _entries = ListQueue<LogEntry>();
  final _storage = AppLogStorage();
  bool _initialized = false;
  bool _notifyScheduled = false;
  LogLevel minLevel = kDebugMode ? LogLevel.debug : LogLevel.info;

  List<LogEntry> get entries => List.unmodifiable(_entries);

  Future<void> init() async {
    if (_initialized) return;
    await _storage.init();
    _initialized = true;
  }

  Future<void> flush() => _storage.flush();

  static final _quotedSecretPattern = RegExp(
    r'((?:^|[\s,{&;?])"?(?:password|passwd|cookie|set-cookie|authorization|jwttoken|jwt|token|session|avs)"?\s*[:=]\s*")(?:Bearer\s+)?[^"\r\n]*',
    caseSensitive: false,
  );
  static final _unquotedSecretPattern = RegExp(
    r'((?:^|[\s,{&;?])(?:password|passwd|cookie|set-cookie|authorization|jwttoken|jwt|token|session|avs)\s*[:=]\s*)(?:Bearer\s+)?[^"&,;\s}\r\n]+',
    caseSensitive: false,
  );

  static String _redact(String input) {
    return input
        .replaceAllMapped(_quotedSecretPattern, (m) => '${m[1]}***')
        .replaceAllMapped(_unquotedSecretPattern, (m) => '${m[1]}***');
  }

  void _write(LogEntry entry) {
    final buffer = StringBuffer()
      ..write('[${entry.formattedTime}] ')
      ..write('[${entry.level.label}] ')
      ..writeln(_redact(entry.message));
    if (entry.error != null) {
      buffer.writeln('ERROR_OBJECT: ${_redact(entry.error.toString())}');
    }
    if (entry.stackTrace != null) {
      buffer.writeln(entry.stackTrace);
    }
    _storage.append(buffer.toString());
  }

  void _scheduleNotify() {
    if (_notifyScheduled) return;
    _notifyScheduled = true;
    scheduleMicrotask(() {
      _notifyScheduled = false;
      notifyListeners();
    });
  }

  void _emit(
    LogLevel level,
    String message, {
    Object? error,
    StackTrace? stackTrace,
  }) {
    if (level.index < minLevel.index) return;

    final entry = LogEntry(
      time: DateTime.now(),
      level: level,
      message: _redact(message),
      error: error,
      stackTrace: stackTrace,
    );
    _entries.addLast(entry);
    while (_entries.length > _maxInMemory) {
      _entries.removeFirst();
    }
    _write(entry);
    if (level == LogLevel.error) {
      unawaited(_storage.flush());
    }
    developer.log(
      entry.message,
      name: 'JM Manga',
      error: error,
      stackTrace: stackTrace,
    );
    _scheduleNotify();
  }

  void d(String message, {Object? error, StackTrace? stackTrace}) =>
      _emit(LogLevel.debug, message, error: error, stackTrace: stackTrace);

  void i(String message, {Object? error, StackTrace? stackTrace}) =>
      _emit(LogLevel.info, message, error: error, stackTrace: stackTrace);

  void w(String message, {Object? error, StackTrace? stackTrace}) =>
      _emit(LogLevel.warning, message, error: error, stackTrace: stackTrace);

  void e(String message, {Object? error, StackTrace? stackTrace}) =>
      _emit(LogLevel.error, message, error: error, stackTrace: stackTrace);

  void clear() {
    _entries.clear();
    _storage.clear();
    notifyListeners();
  }

  /// 将落盘日志与内存日志导出到临时文件并返回路径。
  Future<String> exportToTempFile() async {
    final persisted = await _storage.readAllPersisted();
    if (persisted.trim().isNotEmpty) {
      return _storage.export(_redact(persisted));
    }
    final buffer = StringBuffer();
    for (final entry in _entries) {
      buffer.write('[${entry.formattedTime}] ');
      buffer.write('[${entry.level.label}] ');
      buffer.writeln(_redact(entry.message));
      if (entry.error != null) {
        buffer.writeln('ERROR_OBJECT: ${_redact(entry.error.toString())}');
      }
      if (entry.stackTrace != null) buffer.writeln(entry.stackTrace);
    }
    return _storage.export(buffer.toString());
  }
}

/// 全局日志记录器，方便在不需要 BuildContext 的地方调用。
final globalLogger = AppLogger();
