import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../models/app_update_info.dart';
import '../models/app_version.dart';
import '../services/app_update_service.dart';
import 'config_provider.dart';

final packageInfoProvider = FutureProvider<PackageInfo>((ref) {
  return PackageInfo.fromPlatform();
});

/// The state of the in-app update check.
class AppUpdateState {
  final bool isChecking;
  final String currentVersion;
  final AppUpdateInfo? latestInfo;
  final Object? error;

  const AppUpdateState({
    this.isChecking = false,
    this.currentVersion = '',
    this.latestInfo,
    this.error,
  });

  /// Whether the fetched release is newer than the current version.
  bool get hasUpdate {
    final info = latestInfo;
    if (info == null || currentVersion.isEmpty) return false;

    try {
      final latest = AppVersion.parse(info.version);
      final current = AppVersion.parse(currentVersion);
      return latest.isNewerThan(current);
    } on FormatException {
      return false;
    }
  }

  AppUpdateState copyWith({
    bool? isChecking,
    String? currentVersion,
    AppUpdateInfo? latestInfo,
    Object? error,
    bool clearLatestInfo = false,
    bool clearError = false,
  }) {
    return AppUpdateState(
      isChecking: isChecking ?? this.isChecking,
      currentVersion: currentVersion ?? this.currentVersion,
      latestInfo: clearLatestInfo ? null : (latestInfo ?? this.latestInfo),
      error: clearError ? null : (error ?? this.error),
    );
  }
}

/// Manages update-check state.
class AppUpdateNotifier extends StateNotifier<AppUpdateState> {
  final AppUpdateService Function() _serviceReader;

  AppUpdateNotifier({
    AppUpdateService? service,
    AppUpdateService Function()? serviceReader,
    String currentVersion = '',
  }) : _serviceReader = serviceReader ?? (() => service!),
       assert(service != null || serviceReader != null),
       super(AppUpdateState(currentVersion: currentVersion));

  void setCurrentVersion(String version) {
    if (!mounted) return;
    state = state.copyWith(currentVersion: version);
  }

  Future<void> checkForUpdates({bool silent = false}) async {
    if (state.isChecking) return;

    var currentVersion = state.currentVersion;
    if (currentVersion.isEmpty) {
      try {
        final packageInfo = await PackageInfo.fromPlatform();
        currentVersion = packageInfo.version;
      } catch (_) {
        // 测试或无平台通道环境下保留现有 currentVersion。
      }
    }
    if (!mounted) return;

    state = state.copyWith(
      isChecking: true,
      currentVersion: currentVersion,
      clearError: true,
    );

    try {
      final info = await _serviceReader().fetchLatestRelease();
      if (!mounted) return;
      state = state.copyWith(
        isChecking: false,
        latestInfo: info,
        clearError: true,
      );
    } catch (e) {
      if (!mounted) return;
      state = state.copyWith(
        isChecking: false,
        error: silent ? null : e,
      );
    }
  }
}

/// Provides the default [AppUpdateService].
final appUpdateServiceProvider = Provider<AppUpdateService>((ref) {
  final proxyUrl = ref.watch(configProvider.select((config) => config.proxyUrl));
  final service = AppUpdateService(proxyUrl: proxyUrl);
  ref.onDispose(service.close);
  return service;
});

/// Provides the in-app update state.
///
/// 不因 `proxyUrl` 变更而重建 notifier，保留已解析的 `currentVersion` 与已有检查结果。
final appUpdateProvider =
    StateNotifierProvider<AppUpdateNotifier, AppUpdateState>((ref) {
      return AppUpdateNotifier(
        serviceReader: () => ref.read(appUpdateServiceProvider),
      );
    });
