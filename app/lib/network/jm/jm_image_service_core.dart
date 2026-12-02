import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

import '../../utils/app_logger.dart';
import '../../utils/proxy_config.dart';
import 'jm_client.dart';
import 'jm_constants.dart';
import 'jm_image_cache.dart';
import 'jm_image_decoder.dart';
import 'jm_image_interceptors.dart';
import 'jm_image_metadata.dart';
import 'jm_image_semaphore.dart';

// ignore_for_file: prefer_initializing_formals

class JmImageService {
  final Dio dio;
  final JmImageCache cache;
  final int maxConcurrent;
  final JmClient? _client;
  final bool _ownsDio;
  bool _closed = false;
  final _preferredHosts = <String, _PreferredHost>{};
  final _backoffHosts = <String, _BackoffEntry>{};
  final JmImageSemaphore _semaphore;
  final _pending = <String, Future<Uint8List>>{};

  static const int priorityHigh = 10;
  static const int priorityLow = 0;

  static const _preferredTtl = Duration(minutes: 10);
  static const _backoffDuration = Duration(minutes: 5);
  static const _maxBackoffFailures = 2;
  static const _raceBatchSize = 2;

  JmImageService({
    required this.dio,
    JmImageCache? cache,
    this.maxConcurrent = 5,
    JmClient? client,
  }) : _client = client,
       _ownsDio = false,
       cache = cache ?? JmImageCache(),
       _semaphore = JmImageSemaphore(maxConcurrent);

  JmImageService._owned({
    required this.dio,
    JmImageCache? cache,
    this.maxConcurrent = 5,
    JmClient? client,
  }) : _client = client,
       _ownsDio = true,
       cache = cache ?? JmImageCache(),
       _semaphore = JmImageSemaphore(maxConcurrent);

  bool _isPreferredExpired(_PreferredHost host) {
    return DateTime.now().difference(host.selectedAt) > _preferredTtl;
  }

  bool _isInBackoff(String host) {
    final entry = _backoffHosts[host];
    if (entry == null) return false;
    if (entry.failureCount < _maxBackoffFailures) return false;
    if (DateTime.now().difference(entry.lastFailedAt) > _backoffDuration) {
      _backoffHosts.remove(host);
      return false;
    }
    return true;
  }

  void _recordFailure(String host) {
    final entry = _backoffHosts[host];
    if (entry == null) {
      _backoffHosts[host] = _BackoffEntry(failureCount: 1);
    } else {
      _backoffHosts[host] = _BackoffEntry(
        failureCount: entry.failureCount + 1,
        lastFailedAt: DateTime.now(),
      );
    }
  }

  void _recordSuccess(String host) {
    _backoffHosts.remove(host);
  }

  void clearBackoff() {
    _backoffHosts.clear();
  }

  @visibleForTesting
  bool get isClosed => _closed;

  void close() {
    if (_closed) return;
    _closed = true;
    if (!_ownsDio) return;
    dio.close();
  }

  List<String> _availableImageDomains({String? exclude}) {
    final domains = _client?.imageDomains ?? const <String>[];
    return domains.where((d) => d != exclude && !_isInBackoff(d)).toList();
  }

  factory JmImageService.forClient(JmClient client, {String? proxyUrl}) {
    final imageDio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 8),
        receiveTimeout: const Duration(seconds: 25),
        sendTimeout: const Duration(seconds: 8),
        persistentConnection: true,
        headers: {
          'user-agent': JmConstants.appUserAgent,
          'Accept': '*/*',
          'Accept-Encoding': 'gzip, deflate',
        },
      ),
    );

    configureDioProxy(imageDio, proxyUrl);

    imageDio.interceptors.addAll([
      JmImageCookieInterceptor(client),
      JmImageLoggingInterceptor(),
    ]);

    return JmImageService._owned(dio: imageDio, client: client);
  }

  int cancelPendingPreloads() {
    return _semaphore.cancelPendingPreloads(onCancel: _pending.remove);
  }

  Future<Uint8List> loadDecodedBytes(
    String url, {
    int priority = priorityHigh,
    bool cancellable = false,
  }) async {
    final pendingKey = cache.pendingKeyFor(url);
    final existing = _pending[pendingKey];
    if (existing != null) {
      _semaphore.promote(
        pendingKey,
        priority: priority,
        cancellable: cancellable,
      );
      return existing;
    }

    final cached = await cache.read(url);
    if (cached != null) return cached;

    final inFlight = _pending[pendingKey];
    if (inFlight != null) {
      _semaphore.promote(
        pendingKey,
        priority: priority,
        cancellable: cancellable,
      );
      return inFlight;
    }

    final future = _fetchAndDecode(
      url,
      pendingKey: pendingKey,
      priority: priority,
      cancellable: cancellable,
    );
    _pending[pendingKey] = future;
    try {
      return await future;
    } finally {
      if (identical(_pending[pendingKey], future)) {
        unawaited(_pending.remove(pendingKey));
      }
    }
  }

  Future<Uint8List> _fetchAndDecode(
    String url, {
    required String pendingKey,
    required int priority,
    required bool cancellable,
  }) async {
    final Uint8List decoded;
    await _semaphore.acquire(
      priority: priority,
      cancellable: cancellable,
      key: pendingKey,
    );
    try {
      final metadata = JmImageMetadata.fromUrl(url);
      final rawBytes = await _fetchImageBytes(metadata.requestUri);
      if (rawBytes.isEmpty) {
        throw StateError('JM image response is empty');
      }
      if (_looksLikeTextOrHtml(rawBytes)) {
        throw const FormatException('JM image response is HTML/text instead of image');
      }
      final scrambleId = metadata.isCover || metadata.hasScrambleId
          ? metadata.scrambleId
          : await _scrambleIdFor(metadata.photoId);

      // 封面图不需要做 JM 切割，直接缓存原字节。
      decoded = metadata.isCover
          ? rawBytes
          : await compute(_decodeImageBytes, (
              bytes: rawBytes,
              photoId: metadata.photoId,
              filename: metadata.filenameWithoutExtension,
              scrambleId: scrambleId,
              isGif: metadata.isGif,
            ));
    } finally {
      _semaphore.release();
    }

    await cache.write(url, decoded);
    return decoded;
  }

  Future<int> _scrambleIdFor(int photoId) {
    final client = _client;
    if (client == null) {
      return Future.value(JmConstants.scramble220980);
    }
    return client.getScrambleId(photoId.toString());
  }

  Future<Uint8List> _fetchImageBytes(Uri uri) async {
    if (_client != null && _isKnownImageHost(uri.host)) {
      final prefix = _imagePathPrefix(uri);

      final preferred = _preferredHosts[prefix];
      if (preferred != null && !_isPreferredExpired(preferred)) {
        final host = preferred.host;
        try {
          final bytes = await _fetchWithRetry(
            _uriForImageDomain(uri, host),
            maxRetries: 1,
          );
          _recordSuccess(host);
          return bytes;
        } on DioException catch (e) {
          if (!_isNotFound(e)) {
            _recordFailure(host);
          }
          globalLogger.w(
            'JM IMG preferred host $host failed for ${uri.path}, '
            'trying other domains',
          );
          final fallback = await _fetchFromOtherDomains(uri, exclude: host);
          if (fallback != null) {
            globalLogger.i(
              'JM IMG fallback succeeded: ${fallback.host} for ${uri.path}',
            );
            return fallback.bytes;
          }
          _preferredHosts.remove(prefix);
          throw StateError(
            'JM image download failed on all domains for ${uri.path}',
          );
        } catch (_) {
          _recordFailure(host);
          globalLogger.w(
            'JM IMG preferred host $host failed for ${uri.path}, '
            'trying other domains',
          );
          final fallback = await _fetchFromOtherDomains(uri, exclude: host);
          if (fallback != null) {
            globalLogger.i(
              'JM IMG fallback succeeded: ${fallback.host} for ${uri.path}',
            );
            return fallback.bytes;
          }
          _preferredHosts.remove(prefix);
          throw StateError(
            'JM image download failed on all domains for ${uri.path}',
          );
        }
      } else if (preferred != null) {
        _preferredHosts.remove(prefix);
      }

      final winner = await _raceImageDomains(uri);
      _preferredHosts[prefix] = _PreferredHost(host: winner.host);
      globalLogger.i(
        'JM IMG selected fastest host: ${winner.host} for $prefix',
      );
      return winner.bytes;
    }

    return _fetchWithRetry(uri, maxRetries: 2);
  }

  static bool _isNotFound(DioException e) {
    final status = e.response?.statusCode;
    return status == 404 || status == 410;
  }

  Future<({Uint8List bytes, String host})?> _fetchFromOtherDomains(
    Uri uri, {
    required String exclude,
  }) async {
    final domains = _availableImageDomains(exclude: exclude);
    for (final domain in domains) {
      try {
        final bytes = await _fetchWithRetry(
          _uriForImageDomain(uri, domain),
          maxRetries: 1,
        );
        if (bytes.isNotEmpty) {
          _recordSuccess(domain);
          return (bytes: bytes, host: domain);
        }
      } on DioException catch (e) {
        if (!_isNotFound(e)) {
          _recordFailure(domain);
        }
      } catch (_) {
        _recordFailure(domain);
      }
    }
    return null;
  }

  String _imagePathPrefix(Uri uri) {
    final segments = uri.pathSegments;
    final mediaIndex = segments.indexOf('media');
    if (mediaIndex >= 0 && mediaIndex + 1 < segments.length) {
      return segments[mediaIndex + 1];
    }
    return 'default';
  }

  Future<({Uint8List bytes, String host})> _raceDomainBatches(
    Uri originalUri,
    List<String> domains,
  ) async {
    for (var i = 0; i < domains.length; i += _raceBatchSize) {
      final batch = domains.sublist(
        i,
        (i + _raceBatchSize).clamp(0, domains.length),
      );
      final tokens = <CancelToken>[];
      final futures = batch.map((domain) {
        final token = CancelToken();
        tokens.add(token);
        final uri = _uriForImageDomain(originalUri, domain);
        return _fetchOne(uri, cancelToken: token, receiveTimeoutMs: 8000)
            .then<({Uint8List bytes, String host})?>((bytes) {
              if (bytes.isNotEmpty && !_looksLikeTextOrHtml(bytes)) {
                for (final t in tokens) {
                  if (!t.isCancelled) t.cancel();
                }
                _recordSuccess(domain);
                return (bytes: bytes, host: domain);
              }
              return null;
            })
            .catchError((Object err) {
              final isCanceled = err is DioException && CancelToken.isCancel(err);
              final isMissing = err is DioException && _isNotFound(err);
              if (!isCanceled && !isMissing) {
                _recordFailure(domain);
              }
              return null;
            });
      }).toList();

      try {
        final winner = await Stream.fromFutures(
          futures,
        ).firstWhere((result) => result != null, orElse: () => null);
        if (winner != null) return winner;
      } finally {
        for (final t in tokens) {
          if (!t.isCancelled) t.cancel();
        }
        unawaited(
          Future.wait(futures).catchError(
            (_) => <({Uint8List bytes, String host})?>[],
          ),
        );
      }
    }

    throw StateError(
      'JM image download failed on domains: ${domains.join(", ")}',
    );
  }

  Future<({Uint8List bytes, String host})> _raceImageDomains(
    Uri originalUri,
  ) async {
    var available = _availableImageDomains();
    if (available.isEmpty) {
      // 若所有域名都在退避期，先清退避兜底，避免永久不可用。
      available = _client?.imageDomains ?? const <String>[];
      if (available.isEmpty) {
        throw StateError('JM image domains are empty');
      }
    }
    return _raceDomainBatches(originalUri, available);
  }

  bool _isKnownImageHost(String host) {
    return _client?.imageDomains.contains(host) ?? false;
  }

  Uri _uriForImageDomain(Uri original, String domain) {
    return Uri(
      scheme: 'https',
      host: domain,
      path: original.path,
      queryParameters: original.queryParameters.isEmpty
          ? null
          : original.queryParameters,
    );
  }

  Future<Uint8List> _fetchOne(
    Uri uri, {
    CancelToken? cancelToken,
    int? receiveTimeoutMs,
  }) async {
    final options = Options(responseType: ResponseType.bytes);
    if (receiveTimeoutMs != null) {
      options.receiveTimeout = Duration(milliseconds: receiveTimeoutMs);
    }
    final response = await dio.getUri<List<int>>(
      uri,
      options: options,
      cancelToken: cancelToken,
    );
    return Uint8List.fromList(response.data ?? const []);
  }

  Future<Uint8List> _fetchWithRetry(Uri uri, {int maxRetries = 2}) async {
    var attempt = 0;
    while (true) {
      attempt++;
      try {
        final bytes = await _fetchOne(uri);
        if (bytes.isEmpty) {
          throw DioException(
            requestOptions: RequestOptions(path: uri.path),
            type: DioExceptionType.unknown,
            error: 'Empty image response',
          );
        }
        if (_looksLikeTextOrHtml(bytes)) {
          throw DioException(
            requestOptions: RequestOptions(path: uri.path),
            type: DioExceptionType.unknown,
            error: 'HTML/text response instead of image',
          );
        }
        return bytes;
      } on DioException catch (e) {
        final statusCode = e.response?.statusCode;
        final shouldRetry =
            attempt <= maxRetries &&
            (e.type == DioExceptionType.connectionTimeout ||
                e.type == DioExceptionType.receiveTimeout ||
                e.type == DioExceptionType.connectionError ||
                statusCode == null ||
                statusCode >= 500);
        if (!shouldRetry) rethrow;
        globalLogger.w('JM IMG retry ($attempt/$maxRetries) $uri -> ${e.type}');
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
    }
  }
}

bool _looksLikeTextOrHtml(Uint8List bytes) {
  if (bytes.length < 5) return false;
  // Skip leading ASCII whitespace
  var i = 0;
  while (i < bytes.length && i < 16 && (bytes[i] <= 0x20)) {
    i++;
  }
  if (i >= bytes.length) return true;
  final first = bytes[i];
  // '<' (HTML/XML error page) or '{' (JSON error payload)
  return first == 0x3C || first == 0x7B;
}

Uint8List decodeJmImageBytesForTest({
  required Uint8List bytes,
  required int photoId,
  required String filename,
  required int scrambleId,
  bool isGif = false,
}) {
  return _decodeImageBytes((
    bytes: bytes,
    photoId: photoId,
    filename: filename,
    scrambleId: scrambleId,
    isGif: isGif,
  ));
}

Uint8List _decodeImageBytes(
  ({Uint8List bytes, int photoId, String filename, int scrambleId, bool isGif})
  input,
) {
  if (input.isGif) {
    return input.bytes;
  }

  final segmentCount = JmImageDecoder.segmentationCount(
    scrambleId: input.scrambleId,
    aid: input.photoId,
    filename: input.filename,
  );
  if (segmentCount <= 1) {
    return input.bytes;
  }

  var source = img.decodeImage(input.bytes);
  if (source == null) {
    throw const FormatException('Failed to decode scrambled JM image');
  }

  if (source.hasPalette || source.format != img.Format.uint8) {
    source = source.convert(
      format: img.Format.uint8,
      numChannels: source.hasAlpha ? 4 : 3,
    );
  }

  final restoredBytes = JmImageDecoder.restoreVerticalSegments(
    pixels: source.getBytes(),
    rowStride: source.rowStride,
    height: source.height,
    segmentCount: segmentCount,
  );
  final restored = img.Image.fromBytes(
    width: source.width,
    height: source.height,
    bytes: restoredBytes.buffer,
    numChannels: source.numChannels,
    rowStride: source.rowStride,
    format: source.format,
  );

  return Uint8List.fromList(img.encodeJpg(restored, quality: 95));
}

class _PreferredHost {
  final String host;
  final DateTime selectedAt;

  _PreferredHost({required this.host, DateTime? selectedAt})
    : selectedAt = selectedAt ?? DateTime.now();
}

class _BackoffEntry {
  final int failureCount;
  final DateTime lastFailedAt;

  _BackoffEntry({required this.failureCount, DateTime? lastFailedAt})
    : lastFailedAt = lastFailedAt ?? DateTime.now();
}
