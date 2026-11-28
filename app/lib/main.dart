import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:jm_manga/l10n/app_localizations.dart';

import 'core/theme/app_theme.dart';
import 'network/http_overrides.dart';
import 'providers/config_provider.dart';
import 'router.dart';
import 'utils/app_logger.dart';
import 'utils/image_cache_cleanup.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  configurePlatformNoProxyHttpOverrides();
  await globalLogger.init();

  // 冷启动时异步清理过期/超限图片缓存，不阻塞 UI。
  unawaited(evictImageCacheIfNeeded().catchError((Object _) {}));

  runApp(const ProviderScope(child: JmApp()));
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
