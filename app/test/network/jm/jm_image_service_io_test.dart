import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:jm_manga/network/jm/jm_domain.dart';
import 'package:jm_manga/network/jm/jm_image_service_io.dart';
import 'package:jm_manga/network/jm/jm_client.dart';
import 'package:jm_manga/network/jm/jm_constants.dart';
import 'package:jm_manga/utils/image_cache_lru_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _CountingLruStore extends ImageCacheLruStore {
  int readAllCalls = 0;

  @override
  Future<Map<String, int>> readAll() async {
    readAllCalls += 1;
    return super.readAll();
  }
}

class _MemoryImageCache extends JmImageCache {
  final _store = <String, Uint8List>{};

  void seed(String key, Uint8List bytes) {
    _store[key] = bytes;
  }

  @override
  Future<Uint8List?> read(String key) async => _store[key];

  @override
  Future<void> write(String key, Uint8List bytes) async {
    _store[key] = bytes;
  }
}

class _ScrambleClient extends JmClient {
  int scrambleCalls = 0;

  _ScrambleClient()
    : super(
        domains: const JmDomainConfig(
          apiDomains: ['api.test'],
          imageDomains: ['cdn.test'],
        ),
        autoUpdateDomains: false,
      );

  @override
  Future<int> getScrambleId(String chapterId) async {
    scrambleCalls += 1;
    return JmConstants.scramble220980;
  }
}

const _pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempRoot;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tempRoot = await Directory.systemTemp.createTemp('jm_image_cache_test_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_pathProviderChannel, (call) async {
          if (call.method == 'getTemporaryDirectory') {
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

  group('JmImageCache canonical keys', () {
    test(
      'uses the same pending key for photo urls with different scramble ids',
      () {
        final cache = JmImageCache();
        final first = cache.pendingKeyFor(
          'https://cdn.test/media/photos/10/00001.webp?scramble_id=1',
        );
        final second = cache.pendingKeyFor(
          'https://cdn.test/media/photos/10/00001.webp?scramble_id=2',
        );

        expect(first, second);
      },
    );

    test('reads canonical photo bytes across scramble ids', () async {
      final cache = JmImageCache();
      final bytes = Uint8List.fromList([1, 2, 3]);

      await cache.write(
        'https://cdn.test/media/photos/10/00001.webp?scramble_id=1',
        bytes,
      );

      final cached = await cache.read(
        'https://cdn.test/media/photos/10/00001.webp?scramble_id=2',
      );

      expect(cached, equals(bytes));
    });

    test('falls back to legacy full-url key and migrates it', () async {
      final cache = JmImageCache();
      final legacyUrl =
          'https://cdn.test/media/photos/11/00001.webp?scramble_id=1';
      final canonicalUrl = 'https://cdn.test/media/photos/11/00001.webp';
      final bytes = Uint8List.fromList([4, 5, 6]);
      final legacyFile = _legacyDecodedImageFile(tempRoot.path, legacyUrl);
      await legacyFile.parent.create(recursive: true);
      await legacyFile.writeAsBytes(bytes);

      final legacyCached = await cache.read(legacyUrl);
      final canonicalCached = await _readEventually(cache, canonicalUrl);

      expect(legacyCached, equals(bytes));
      expect(canonicalCached, equals(bytes));
    });
  });

  group('JmImageCache eviction throttling', () {
    String photoUrl(int index) =>
        'https://cdn.test/media/photos/${1000 + index}/00001.webp';

    test(
      'skips full scans for consecutive writes below the threshold',
      () async {
        final store = _CountingLruStore();
        final cache = JmImageCache(lru: store);
        final bytes = Uint8List.fromList([1]);

        for (var i = 0; i < 20; i++) {
          await cache.write(photoUrl(i), bytes);
        }

        // 只有首次写入触发完整清理，其余 19 次被节流跳过。
        expect(store.readAllCalls, 1);
        await store.dispose();
      },
    );

    test('runs eviction again once the write threshold is reached', () async {
      final store = _CountingLruStore();
      final cache = JmImageCache(lru: store);
      final bytes = Uint8List.fromList([1]);

      for (var i = 0; i < 21; i++) {
        await cache.write(photoUrl(i), bytes);
      }

      // 首次写入一次 + 第 21 次写入达到阈值后再触发一次。
      expect(store.readAllCalls, 2);
      await store.dispose();
    });

    test('tracks cover and image eviction independently', () async {
      final store = _CountingLruStore();
      final cache = JmImageCache(lru: store);
      final bytes = Uint8List.fromList([1]);

      await cache.write(photoUrl(0), bytes);
      expect(store.readAllCalls, 1);

      // cover 类型的首次写入不受 image 计数影响，会各自清理一次。
      await cache.write('https://cdn.test/media/albums/100.jpg', bytes);
      expect(store.readAllCalls, 2);
      await store.dispose();
    });

    test('evictIfNeeded forces a scan regardless of throttling', () async {
      final store = _CountingLruStore();
      final cache = JmImageCache(lru: store);

      await cache.write(photoUrl(0), Uint8List.fromList([1]));
      final scansAfterWrite = store.readAllCalls;

      await cache.evictIfNeeded();

      expect(store.readAllCalls, greaterThan(scansAfterWrite));
      await store.dispose();
    });
  });

  group('JmImageService domain fallback', () {
    late Dio dio;
    late JmClient client;
    late JmImageService service;

    setUp(() {
      client = JmClient(
        domains: const JmDomainConfig(
          apiDomains: ['api.test'],
          imageDomains: ['cdn-bad.test', 'cdn-good.test'],
        ),
        autoUpdateDomains: false,
      );

      dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            final host = options.uri.host;
            final path = options.uri.path;

            // 第一张图：bad 成功，good 失败 => 赛马选出 bad 作为优选域名。
            if (path.contains('/albums/100')) {
              if (host == 'cdn-bad.test') {
                handler.resolve(
                  Response<dynamic>(
                    requestOptions: options,
                    data: <int>[1],
                    statusCode: 200,
                  ),
                );
              } else {
                handler.reject(
                  DioException(
                    requestOptions: options,
                    type: DioExceptionType.connectionError,
                  ),
                );
              }
              return;
            }

            // 第二张图：bad 失败，good 成功 => 触发优选域名失败后的兜底重试。
            if (path.contains('/albums/101')) {
              if (host == 'cdn-bad.test') {
                handler.reject(
                  DioException(
                    requestOptions: options,
                    type: DioExceptionType.connectionError,
                  ),
                );
              } else {
                handler.resolve(
                  Response<dynamic>(
                    requestOptions: options,
                    data: <int>[2],
                    statusCode: 200,
                  ),
                );
              }
              return;
            }

            handler.reject(
              DioException(
                requestOptions: options,
                type: DioExceptionType.connectionError,
              ),
            );
          },
        ),
      );

      service = JmImageService(
        dio: dio,
        client: client,
        cache: _MemoryImageCache(),
      );
    });

    test(
      'falls back to other image domains when preferred host fails',
      () async {
        final first = await service.loadDecodedBytes(
          'https://cdn-bad.test/media/albums/100.jpg',
        );
        expect(first, equals(Uint8List.fromList([1])));

        final second = await service.loadDecodedBytes(
          'https://cdn-bad.test/media/albums/101.jpg',
        );
        expect(second, equals(Uint8List.fromList([2])));
      },
    );
  });

  group('JmImageService cache-first photo loading', () {
    test(
      'returns cached no-scramble photo bytes without fetching key',
      () async {
        final client = _ScrambleClient();
        final cache = _MemoryImageCache();
        final cachedBytes = Uint8List.fromList([9, 9, 9]);
        cache.seed('https://cdn.test/media/photos/10/00001.webp', cachedBytes);
        var requests = 0;
        final dio = Dio();
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              requests += 1;
              handler.resolve(
                Response<dynamic>(
                  requestOptions: options,
                  data: <int>[1],
                  statusCode: 200,
                ),
              );
            },
          ),
        );

        final service = JmImageService(dio: dio, client: client, cache: cache);

        final bytes = await service.loadDecodedBytes(
          'https://cdn.test/media/photos/10/00001.webp',
        );

        expect(bytes, cachedBytes);
        expect(requests, 0);
        expect(client.scrambleCalls, 0);
      },
    );

    test('coalesces concurrent loads with the same canonical key', () async {
      final client = _ScrambleClient();
      var requests = 0;
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) async {
            requests += 1;
            await Future<void>.delayed(const Duration(milliseconds: 10));
            handler.resolve(
              Response<dynamic>(
                requestOptions: options,
                data: <int>[7],
                statusCode: 200,
              ),
            );
          },
        ),
      );

      final service = JmImageService(
        dio: dio,
        client: client,
        cache: _MemoryImageCache(),
      );

      final results = await Future.wait([
        service.loadDecodedBytes(
          'https://cdn.test/media/photos/10/00001.gif?scramble_id=1',
        ),
        service.loadDecodedBytes(
          'https://cdn.test/media/photos/10/00001.gif?scramble_id=2',
        ),
      ]);

      expect(results, [
        Uint8List.fromList([7]),
        Uint8List.fromList([7]),
      ]);
      expect(requests, 1);
      expect(client.scrambleCalls, 0);
    });

    test(
      'fetches scramble id only when a no-scramble photo url misses cache',
      () async {
        final client = _ScrambleClient();
        final dio = Dio();
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              handler.resolve(
                Response<dynamic>(
                  requestOptions: options,
                  data: <int>[1],
                  statusCode: 200,
                ),
              );
            },
          ),
        );

        final service = JmImageService(
          dio: dio,
          client: client,
          cache: _MemoryImageCache(),
        );

        final bytes = await service.loadDecodedBytes(
          'https://cdn.test/media/photos/10/00001.webp',
        );

        expect(bytes, equals(Uint8List.fromList([1])));
        expect(client.scrambleCalls, 1);
      },
    );
  });

  group('JmImageService.close', () {
    test('forClient 创建的内部 Dio 被关闭，且 close 幂等', () {
      final client = JmClient(
        domains: const JmDomainConfig(
          apiDomains: ['api.test'],
          imageDomains: ['cdn.test'],
        ),
        autoUpdateDomains: false,
      );
      addTearDown(client.close);

      final service = JmImageService.forClient(client);
      expect(service.isClosed, isFalse);

      service.close();
      expect(service.isClosed, isTrue);
      expect(
        () => service.dio.getUri<List<int>>(
          Uri.parse('https://cdn.test/media/albums/300.jpg'),
        ),
        throwsA(isA<DioException>()),
      );

      // 重复 close 不抛异常，状态保持关闭。
      service.close();
      expect(service.isClosed, isTrue);
    });

    test('外部注入的 dio 不被 close 关闭', () async {
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            handler.resolve(
              Response<dynamic>(
                requestOptions: options,
                data: <int>[1],
                statusCode: 200,
              ),
            );
          },
        ),
      );

      final service = JmImageService(dio: dio, cache: _MemoryImageCache());
      service.close();
      expect(service.isClosed, isTrue);

      // 注入的 dio 由调用方持有，close 后仍可正常加载。
      final bytes = await service.loadDecodedBytes(
        'https://cdn.test/media/albums/301.jpg',
      );
      expect(bytes, equals(Uint8List.fromList([1])));
    });
  });

  group('JmImageSemaphore priority & cancellation', () {
    test('wakes higher priority waiters before lower priority ones', () async {
      final sem = JmImageSemaphore(1);
      await sem.acquire();

      final order = <String>[];
      final low1 = sem.acquire(priority: 0, cancellable: true, key: 'low1').then((_) {
        order.add('low1');
      });
      final low2 = sem.acquire(priority: 0, cancellable: true, key: 'low2').then((_) {
        order.add('low2');
      });
      final high = sem.acquire(priority: 10, cancellable: false, key: 'high').then((_) {
        order.add('high');
      });

      sem.release();
      await high;
      sem.release();
      await low1;
      sem.release();
      await low2;
      sem.release();

      expect(order, ['high', 'low1', 'low2']);
    });

    test('promote elevates priority and prevents preload cancellation', () async {
      final sem = JmImageSemaphore(1);
      await sem.acquire();

      final order = <String>[];
      final preload1 = sem
          .acquire(priority: 0, cancellable: true, key: 'k1')
          .then((_) => order.add('k1'))
          .catchError((Object e) => order.add('cancel:$e'));
      final preload2 = sem
          .acquire(priority: 0, cancellable: true, key: 'k2')
          .then((_) => order.add('k2'));

      sem.promote('k2', priority: 10, cancellable: false);
      final cancelled = sem.cancelPendingPreloads();
      expect(cancelled, 1);

      sem.release();
      await Future.wait([preload1, preload2]);
      sem.release();

      expect(order, ['cancel:JmImagePreloadCancelledException', 'k2']);
    });

    test('JmDecodedImageProvider equality ignores priority and cancellable', () {
      final service = JmImageService(dio: Dio(), cache: _MemoryImageCache());
      final visible = JmDecodedImageProvider(
        url: 'https://cdn.test/media/photos/1/00001.jpg',
        service: service,
        priority: JmImageService.priorityHigh,
        cancellable: false,
      );
      final preload = JmDecodedImageProvider(
        url: 'https://cdn.test/media/photos/1/00001.jpg',
        service: service,
        priority: JmImageService.priorityLow,
        cancellable: true,
      );

      expect(visible, equals(preload));
      expect(visible.hashCode, equals(preload.hashCode));
    });
  });
}

File _legacyDecodedImageFile(String tempPath, String key) {
  final digest = md5.convert(Uint8List.fromList(key.codeUnits)).toString();
  return File('$tempPath/jm_decoded_images/$digest.jpg');
}

Future<Uint8List?> _readEventually(JmImageCache cache, String key) async {
  for (var i = 0; i < 20; i++) {
    final bytes = await cache.read(key);
    if (bytes != null) return bytes;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  return null;
}
