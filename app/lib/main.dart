import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:jm_manga/l10n/app_localizations.dart';

import 'core/theme/app_theme.dart';
import 'network/http_overrides.dart';
import 'providers/config_provider.dart';
import 'router.dart';
import 'utils/app_logger.dart';
import 'utils/image_cache_cleanup.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  configurePlatformNoProxyHttpOverrides();

  FlutterError.onError = (details) {
    FlutterError.presentError(details);
    globalLogger.e(
      'Unhandled Flutter framework error: ${details.exceptionAsString()}',
      error: details.exception,
      stackTrace: details.stack,
    );
  };

  PlatformDispatcher.instance.onError = (error, stack) {
    globalLogger.e(
      'Unhandled platform error',
      error: error,
      stackTrace: stack,
    );
    return true;
  };

  ErrorWidget.builder = (details) {
    if (kDebugMode) {
      return ErrorWidget(details.exception);
    }
    return const _StartupFallbackErrorWidget();
  };

  // 不在 runApp 前阻塞等待平台通道（如 path_provider），避免冷启动卡死白屏。
  unawaited(globalLogger.init());

  runApp(const ProviderScope(child: JmApp()));

  // 首帧渲染后再异步清理过期/超限图片缓存，避免冷启动抢占 I/O。
  WidgetsBinding.instance.addPostFrameCallback((_) {
    unawaited(evictImageCacheIfNeeded().catchError((Object _) {}));
  });
}

class _StartupFallbackErrorWidget extends StatelessWidget {
  const _StartupFallbackErrorWidget();

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return ColoredBox(
      color: isDark ? const Color(0xFF1A1512) : const Color(0xFFFFF8ED),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            'Something went wrong. Please restart the app.',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: isDark ? const Color(0xFFF5E6D3) : const Color(0xFF1A120B),
              fontSize: 14,
            ),
          ),
        ),
      ),
    );
  }
}

class JmApp extends ConsumerStatefulWidget {
  const JmApp({super.key});

  @override
  ConsumerState<JmApp> createState() => _JmAppState();
}

class _JmAppState extends ConsumerState<JmApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      unawaited(globalLogger.flush());
    }
  }

  @override
  Widget build(BuildContext context) {
    final themeMode = ref.watch(configProvider.select((c) => c.themeMode));
    final locale = ref.watch(configProvider.select((c) => c.locale));
    return MaterialApp.router(
      onGenerateTitle: (context) =>
          AppLocalizations.of(context)?.appTitle ?? 'JM Manga',
      debugShowCheckedModeBanner: false,
      themeMode: themeMode,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      routerConfig: router,
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
    );
  }
}
