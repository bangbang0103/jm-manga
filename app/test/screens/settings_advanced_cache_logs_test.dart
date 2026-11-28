import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:jm_manga/providers/config_provider.dart';
import 'package:jm_manga/providers/owner_key_provider.dart';
import 'package:jm_manga/screens/cache_screen.dart';
import 'package:jm_manga/screens/logs_screen.dart';
import 'package:jm_manga/screens/proxy_settings_screen.dart';
import 'package:jm_manga/utils/app_logger.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../testable_app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tempDir = await Directory.systemTemp.createTemp('jm_screens_extra_test_');
    const channels = [
      'plugins.flutter.io/path_provider',
      'plugins.flutter.io/path_provider_macos',
    ];
    for (final name in channels) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(MethodChannel(name), (call) async {
            return tempDir.path;
          });
    }
  });

  tearDown(() async {
    const channels = [
      'plugins.flutter.io/path_provider',
      'plugins.flutter.io/path_provider_macos',
    ];
    for (final name in channels) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(MethodChannel(name), null);
    }
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('ProxySettingsScreen', () {
    testWidgets('disables test when empty and rejects socks5 URL', (
      tester,
    ) async {
      await tester.pumpWidget(
        testable(
          const ProxySettingsScreen(),
          overrides: [configProvider.overrideWith((_) => ConfigNotifier())],
        ),
      );
      await tester.pumpAndSettle();

      final testButtonFinder = find.widgetWithText(
        FilledButton,
        'Test connection',
      );
      expect(tester.widget<FilledButton>(testButtonFinder).onPressed, isNull);

      await tester.enterText(
        find.byType(TextField),
        'socks5://127.0.0.1:1080',
      );
      await tester.pump();
      expect(
        tester.widget<FilledButton>(testButtonFinder).onPressed,
        isNotNull,
      );

      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pump();
      expect(
        find.text('Please enter a valid HTTP proxy address'),
        findsOneWidget,
      );
    });
  });

  group('CacheScreen', () {
    testWidgets('shows sizes and clears cover and image caches', (
      tester,
    ) async {
      final coverDir = Directory('${tempDir.path}/jm_covers')..createSync();
      File('${coverDir.path}/c.jpg').writeAsBytesSync(List.filled(2048, 1));
      final imageDir = Directory('${tempDir.path}/jm_decoded_images')
        ..createSync();
      File('${imageDir.path}/p.jpg').writeAsBytesSync(List.filled(4096, 2));

      await tester.pumpWidget(
        testable(
          const CacheScreen(),
          overrides: [ownerKeyProvider.overrideWithValue('device:test')],
        ),
      );
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
        if (find.text('Calculating…').evaluate().isEmpty) break;
      }
      await tester.pumpAndSettle();

      expect(find.text('2.0 KB'), findsOneWidget);
      expect(find.text('4.0 KB'), findsOneWidget);

      await tester.tap(find.text('Clear cover cache'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pumpAndSettle();
      expect(coverDir.existsSync(), isFalse);
      expect(find.text('Clear image cache'), findsOneWidget);

      // Dismiss TopToast timer cleanly if still active.
      await tester.pump(const Duration(seconds: 3));
    });
  });

  group('LogsScreen', () {
    testWidgets('filters logs and clears search query', (tester) async {
      globalLogger.minLevel = LogLevel.debug;
      globalLogger.clear();
      globalLogger.i('alpha request ok');
      globalLogger.e('beta failure');

      await tester.pumpWidget(testable(const LogsScreen()));
      await tester.pumpAndSettle();

      expect(find.text('alpha request ok'), findsOneWidget);
      expect(find.text('beta failure'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'beta');
      await tester.pump();
      expect(find.text('alpha request ok'), findsNothing);
      expect(find.text('beta failure'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.clear));
      await tester.pump();
      expect(find.text('alpha request ok'), findsOneWidget);
    });
  });
}
