import 'package:flutter_test/flutter_test.dart';
import 'package:jm_manga/providers/config_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('ConfigNotifier proxy and equality', () {
    test('initial state has null proxyUrl and equality works', () {
      final notifier = ConfigNotifier();
      addTearDown(notifier.dispose);

      expect(notifier.state.proxyUrl, isNull);
      expect(const AppConfig(), equals(const AppConfig()));
      expect(
        const AppConfig(proxyUrl: 'http://127.0.0.1:7890'),
        isNot(equals(const AppConfig())),
      );
    });

    test('setProxyUrl trims and persists, null/empty clears', () async {
      final notifier = ConfigNotifier();
      addTearDown(notifier.dispose);

      await notifier.setProxyUrl('  http://127.0.0.1:7890  ');
      expect(notifier.state.proxyUrl, 'http://127.0.0.1:7890');

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('proxyUrl'), 'http://127.0.0.1:7890');

      await notifier.setProxyUrl('');
      expect(notifier.state.proxyUrl, isNull);
      expect(prefs.containsKey('proxyUrl'), isFalse);
    });
  });

  group('ConfigNotifier grid density', () {
    test('defaults to standard density', () async {
      final notifier = ConfigNotifier();
      addTearDown(notifier.dispose);
      await notifier.load();

      expect(notifier.state.gridDensity, GridDensity.standard);
    });

    // 列数越少封面越大：2 列 → loose，3 列 → standard，4 列 → compact。
    for (final (columns, expected) in [
      (2, GridDensity.loose),
      (3, GridDensity.standard),
      (4, GridDensity.compact),
    ]) {
      test(
        'migrates legacy gridColumns=$columns to ${expected.name}',
        () async {
          SharedPreferences.setMockInitialValues({'gridColumns': columns});
          final notifier = ConfigNotifier();
          addTearDown(notifier.dispose);
          await notifier.load();

          expect(notifier.state.gridDensity, expected);
        },
      );
    }

    test('setGridDensity persists and clears legacy key', () async {
      SharedPreferences.setMockInitialValues({'gridColumns': 4});
      final notifier = ConfigNotifier();
      addTearDown(notifier.dispose);

      await notifier.setGridDensity(GridDensity.loose);

      expect(notifier.state.gridDensity, GridDensity.loose);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('gridDensity'), 'loose');
      expect(prefs.containsKey('gridColumns'), false);
    });
  });

  group('ConfigNotifier reader mode', () {
    test('defaults to scroll mode', () async {
      final notifier = ConfigNotifier();
      addTearDown(notifier.dispose);
      await notifier.load();

      expect(notifier.state.readerMode, ReaderMode.scroll);
    });

    test('setReaderMode persists', () async {
      final notifier = ConfigNotifier();
      addTearDown(notifier.dispose);

      await notifier.setReaderMode(ReaderMode.paged);

      expect(notifier.state.readerMode, ReaderMode.paged);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('readerMode'), 'paged');
    });

    test('loads reader mode from SharedPreferences', () async {
      SharedPreferences.setMockInitialValues({'readerMode': 'paged'});
      final notifier = ConfigNotifier();
      addTearDown(notifier.dispose);
      await notifier.load();

      expect(notifier.state.readerMode, ReaderMode.paged);
    });
  });
}
