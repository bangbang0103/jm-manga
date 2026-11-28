import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/app_logger.dart';
import '../utils/proxy_config.dart';

/// 封面网格密度。列数由屏幕宽度决定，密度决定单格最大宽度。
enum GridDensity { compact, standard, loose }

extension GridDensityLayout on GridDensity {
  double get maxCrossAxisExtent => switch (this) {
    GridDensity.compact => 100,
    GridDensity.standard => 150,
    GridDensity.loose => 240,
  };

  String get prefValue => switch (this) {
    GridDensity.compact => 'compact',
    GridDensity.standard => 'standard',
    GridDensity.loose => 'loose',
  };

  static GridDensity parse(String? value) => switch (value) {
    'compact' => GridDensity.compact,
    'loose' => GridDensity.loose,
    _ => GridDensity.standard,
  };

  static GridDensity fromLegacyColumns(int columns) => switch (columns) {
    2 => GridDensity.loose,
    4 => GridDensity.compact,
    _ => GridDensity.standard,
  };
}

/// 阅读器翻页模式：竖向滚动 / 点击翻页。
enum ReaderMode { scroll, paged }

extension ReaderModePref on ReaderMode {
  String get prefValue => switch (this) {
    ReaderMode.scroll => 'scroll',
    ReaderMode.paged => 'paged',
  };

  static ReaderMode parse(String? value) => switch (value) {
    'paged' => ReaderMode.paged,
    _ => ReaderMode.scroll,
  };
}

class AppConfig {
  final ThemeMode themeMode;
  final int preloadCount;
  final Locale locale;
  final GridDensity gridDensity;
  final ReaderMode readerMode;
  final bool autoSelectJmDomain;
  final String? proxyUrl;
  final LogLevel logLevel;

  const AppConfig({
    this.themeMode = ThemeMode.system,
    this.preloadCount = 5,
    this.locale = const Locale('en'),
    this.gridDensity = GridDensity.standard,
    this.readerMode = ReaderMode.scroll,
    this.autoSelectJmDomain = true,
    this.proxyUrl,
    this.logLevel = LogLevel.info,
  });

  AppConfig copyWith({
    ThemeMode? themeMode,
    int? preloadCount,
    Locale? locale,
    GridDensity? gridDensity,
    ReaderMode? readerMode,
    bool? autoSelectJmDomain,
    String? proxyUrl,
    LogLevel? logLevel,
    bool clearProxyUrl = false,
  }) {
    return AppConfig(
      themeMode: themeMode ?? this.themeMode,
      preloadCount: preloadCount ?? this.preloadCount,
      locale: locale ?? this.locale,
      gridDensity: gridDensity ?? this.gridDensity,
      readerMode: readerMode ?? this.readerMode,
      autoSelectJmDomain: autoSelectJmDomain ?? this.autoSelectJmDomain,
      proxyUrl: clearProxyUrl ? null : (proxyUrl ?? this.proxyUrl),
      logLevel: logLevel ?? this.logLevel,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is AppConfig &&
            other.themeMode == themeMode &&
            other.preloadCount == preloadCount &&
            other.locale == locale &&
            other.gridDensity == gridDensity &&
            other.readerMode == readerMode &&
            other.autoSelectJmDomain == autoSelectJmDomain &&
            other.proxyUrl == proxyUrl &&
            other.logLevel == logLevel;
  }

  @override
  int get hashCode => Object.hash(
    themeMode,
    preloadCount,
    locale,
    gridDensity,
    readerMode,
    autoSelectJmDomain,
    proxyUrl,
    logLevel,
  );
}

class ConfigNotifier extends StateNotifier<AppConfig> {
  static const _themeModeKey = 'themeMode';
  static const _preloadCountKey = 'preloadCount';
  static const _localeKey = 'locale';
  static const _gridDensityKey = 'gridDensity';
  static const _legacyGridColumnsKey = 'gridColumns';
  static const _readerModeKey = 'readerMode';
  static const _autoSelectJmDomainKey = 'autoSelectJmDomain';
  static const _proxyUrlKey = 'proxyUrl';
  static const _logLevelKey = 'logLevel';

  ConfigNotifier() : super(const AppConfig()) {
    load();
  }

  static LogLevel _parseLogLevel(String? value) {
    return switch (value) {
      'info' => LogLevel.info,
      'warning' => LogLevel.warning,
      'error' => LogLevel.error,
      'debug' => LogLevel.debug,
      _ => kDebugMode ? LogLevel.debug : LogLevel.info,
    };
  }

  static String _logLevelToString(LogLevel level) {
    return switch (level) {
      LogLevel.debug => 'debug',
      LogLevel.info => 'info',
      LogLevel.warning => 'warning',
      LogLevel.error => 'error',
    };
  }

  static ThemeMode _parseThemeMode(String? value) {
    return switch (value) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };
  }

  static String _themeModeToString(ThemeMode mode) {
    return switch (mode) {
      ThemeMode.light => 'light',
      ThemeMode.dark => 'dark',
      ThemeMode.system => 'system',
    };
  }

  static Locale _parseLocale(String? value) {
    return switch (value) {
      'zh' => const Locale('zh'),
      _ => const Locale('en'),
    };
  }

  static String _localeToString(Locale locale) {
    return switch (locale.languageCode) {
      'zh' => 'zh',
      _ => 'en',
    };
  }

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    final preloadCount = prefs.getInt(_preloadCountKey);
    final themeMode = _parseThemeMode(prefs.getString(_themeModeKey));
    final locale = _parseLocale(prefs.getString(_localeKey));
    final gridDensityPref = prefs.getString(_gridDensityKey);
    final legacyGridColumns = prefs.getInt(_legacyGridColumnsKey);
    final gridDensity = gridDensityPref != null
        ? GridDensityLayout.parse(gridDensityPref)
        : (legacyGridColumns == null
              ? state.gridDensity
              : GridDensityLayout.fromLegacyColumns(legacyGridColumns));
    final readerMode = ReaderModePref.parse(prefs.getString(_readerModeKey));
    final autoSelectJmDomain = prefs.getBool(_autoSelectJmDomainKey);
    final rawProxyUrl = prefs.getString(_proxyUrlKey);
    final proxyUrl =
        rawProxyUrl != null && parseHttpProxyUri(rawProxyUrl) != null
            ? rawProxyUrl.trim()
            : null;
    final logLevel = _parseLogLevel(prefs.getString(_logLevelKey));

    globalLogger.minLevel = logLevel;

    state = AppConfig(
      themeMode: themeMode,
      preloadCount: (preloadCount ?? state.preloadCount).clamp(0, 20),
      locale: locale,
      gridDensity: gridDensity,
      readerMode: readerMode,
      autoSelectJmDomain: autoSelectJmDomain ?? state.autoSelectJmDomain,
      proxyUrl: proxyUrl,
      logLevel: logLevel,
    );
  }

  Future<void> setPreloadCount(int count) async {
    final clamped = count.clamp(0, 20);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_preloadCountKey, clamped);
    if (!mounted) return;
    state = state.copyWith(preloadCount: clamped);
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_themeModeKey, _themeModeToString(mode));
    if (!mounted) return;
    state = state.copyWith(themeMode: mode);
  }

  Future<void> setLocale(Locale locale) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_localeKey, _localeToString(locale));
    if (!mounted) return;
    state = state.copyWith(locale: locale);
  }

  Future<void> setGridDensity(GridDensity density) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_gridDensityKey, density.prefValue);
    await prefs.remove(_legacyGridColumnsKey);
    if (!mounted) return;
    state = state.copyWith(gridDensity: density);
  }

  Future<void> setReaderMode(ReaderMode mode) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_readerModeKey, mode.prefValue);
    if (!mounted) return;
    state = state.copyWith(readerMode: mode);
  }

  Future<void> setProxyUrl(String? url) async {
    final prefs = await SharedPreferences.getInstance();
    final normalized = url?.trim();
    if (normalized == null || normalized.isEmpty) {
      await prefs.remove(_proxyUrlKey);
      if (!mounted) return;
      state = state.copyWith(clearProxyUrl: true);
      return;
    }
    if (parseHttpProxyUri(normalized) == null) {
      throw ArgumentError('Invalid HTTP proxy URL');
    }
    await prefs.setString(_proxyUrlKey, normalized);
    if (!mounted) return;
    state = state.copyWith(proxyUrl: normalized);
  }

  Future<void> setLogLevel(LogLevel level) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_logLevelKey, _logLevelToString(level));
    globalLogger.minLevel = level;
    if (!mounted) return;
    state = state.copyWith(logLevel: level);
  }
}

final configProvider = StateNotifierProvider<ConfigNotifier, AppConfig>((ref) {
  return ConfigNotifier();
});
