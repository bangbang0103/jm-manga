import 'dart:io';

import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:jm_manga/utils/app_logger.dart';

const _pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempRoot;

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('jm_logger_test_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_pathProviderChannel, (call) async {
          if (call.method == 'getApplicationSupportDirectory' ||
              call.method == 'getTemporaryDirectory') {
            return tempRoot.path;
          }
          return null;
        });
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_pathProviderChannel, null);
    if (await tempRoot.exists()) {
      await tempRoot.delete(recursive: true);
    }
  });

  group('AppLogger', () {
    test('redacts tokens, passwords, and cookies in memory and exports', () async {
      final logger = AppLogger();
      logger.minLevel = LogLevel.debug;
      await logger.init();

      logger.i(
        'login payload password=mysecret jwttoken=abc.def.ghi authorization: Bearer tok123',
      );
      expect(logger.entries, hasLength(1));
      final msg = logger.entries.first.message;
      expect(msg, isNot(contains('mysecret')));
      expect(msg, isNot(contains('abc.def.ghi')));
      expect(msg, isNot(contains('tok123')));

      await logger.flush();
      final exportPath = await logger.exportToTempFile();
      final exported = await File(exportPath).readAsString();
      expect(exported, isNot(contains('mysecret')));
      expect(exported, isNot(contains('abc.def.ghi')));
      expect(exported, isNot(contains('tok123')));
    });
  });
}
