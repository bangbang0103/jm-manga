import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../utils/app_logger.dart';
import '../../utils/proxy_config.dart';
import 'jm_constants.dart';
import 'jm_crypto.dart';
import 'jm_domain.dart';
import 'jm_domain_updater.dart';
import 'jm_models.dart';

typedef TimestampProvider = int Function();

const _setCookieHeader = 'set-cookie';

class JmClient {
  static const searchPath = '/search';
  static const albumPath = '/album';
  static const chapterPath = '/chapter';
  static const comicReadPath = '/comic_read';
  static const chapterViewTemplatePath = '/chapter_view_template';
  static const categoriesFilterPath = '/categories/filter';
  static const loginPath = '/login';
  static const favoritePath = '/favorite';
  static const forumPath = '/forum';

  static const _domainRetryCooldown = Duration(seconds: 60);

  final Dio dio;
  final TimestampProvider timestampProvider;
  final JmDomainUpdater? _domainUpdater;
  final bool _autoUpdateDomains;
  final Map<String, String> _cookies = {};
  String _jwtToken = '';
  final Map<String, int> _apiDomainFailCounts = {};

  List<String> _apiDomains;
  List<String> _imageDomains;
  int _apiDomainIndex = 0;
  int _imageDomainIndex = 0;
  bool _domainsUpdated = false;
  DateTime? _lastDomainUpdateFailedAt;
  bool _closed = false;
  Future<void>? _domainUpdateFuture;
  final _scrambleIdFutures = <String, Future<int>>{};

  JmDomainConfig get domains => _currentDomainConfig();

  List<String> get apiDomains => _apiDomains;

  List<String> get imageDomains => _imageDomains;

  int get currentApiDomainIndex => _apiDomainIndex;

  void selectApiDomain(int index) {
    if (index >= 0 && index < _apiDomains.length) {
      _apiDomainIndex = index;
    }
  }

  JmClient({
    Dio? dio,
    JmDomainConfig? domains,
    TimestampProvider? timestampProvider,
    JmDomainUpdater? domainUpdater,
    bool autoUpdateDomains = true,
    String? proxyUrl,
  }) : dio = dio ?? Dio(),
       timestampProvider =
           timestampProvider ??
           (() => DateTime.now().millisecondsSinceEpoch ~/ 1000),
       // ignore: prefer_initializing_formals
       _domainUpdater = domainUpdater,
       // ignore: prefer_initializing_formals
       _autoUpdateDomains = autoUpdateDomains,
       _apiDomains = List.unmodifiable(
         _dedupeDomains(domains?.apiDomains ?? JmConstants.apiDomains),
       ),
       _imageDomains = List.unmodifiable(
         _dedupeDomains(domains?.imageDomains ?? JmConstants.imageDomains),
       ) {
    this.dio.interceptors.add(_JmLoggingInterceptor());
    this.dio.options = this.dio.options.copyWith(
      connectTimeout: const Duration(seconds: 8),
      receiveTimeout: const Duration(seconds: 15),
      sendTimeout: const Duration(seconds: 8),
      persistentConnection: true,
    );
    configureDioProxy(this.dio, proxyUrl);
  }

  static List<String> _dedupeDomains(Iterable<String> domains) {
    final result = <String>[];
    final seen = <String>{};
    for (final domain in domains) {
      final trimmed = domain.trim();
      if (trimmed.isNotEmpty && seen.add(trimmed)) {
        result.add(trimmed);
      }
    }
    return result;
  }

  /// 确保域名列表已经过动态更新。
  ///
  /// 首次调用时会从域名服务器拉取最新可用域名并缓存；若上次全部失败，
  /// 经过 [_domainRetryCooldown] 后允许重试。
  Future<void> ensureDomainsUpdated() async {
    if (_domainsUpdated || !_autoUpdateDomains) return;
    final failedAt = _lastDomainUpdateFailedAt;
    if (failedAt != null &&
        DateTime.now().difference(failedAt) < _domainRetryCooldown) {
      return;
    }

    _domainUpdateFuture ??= _fetchDomainConfigOnce();
    await _domainUpdateFuture;
  }

  Future<void> _fetchDomainConfigOnce() async {
    final ownsUpdater = _domainUpdater == null;
    final updater = _domainUpdater ?? JmDomainUpdater(dio: dio);
    try {
      final config = await updater.fetchDomainConfig();
      _applyDomainConfig(config);
      if (updater.lastFetchUsedFallback) {
        _lastDomainUpdateFailedAt = DateTime.now();
      } else {
        _domainsUpdated = true;
        _lastDomainUpdateFailedAt = null;
      }
    } catch (_) {
      _lastDomainUpdateFailedAt = DateTime.now();
    } finally {
      if (ownsUpdater) {
        updater.close();
      }
      _domainUpdateFuture = null;
    }
  }

  void _applyDomainConfig(JmDomainConfig config) {
    if (config.apiDomains.isNotEmpty) {
      _apiDomains = List.unmodifiable(_dedupeDomains(config.apiDomains));
      _apiDomainIndex = 0;
    }
    if (config.imageDomains.isNotEmpty) {
      _imageDomains = List.unmodifiable(_dedupeDomains(config.imageDomains));
      _imageDomainIndex = 0;
    }
  }

  JmDomainConfig _currentDomainConfig() {
    return JmDomainConfig(
      apiDomains: [_apiDomains[_apiDomainIndex]],
      imageDomains: [_imageDomains[_imageDomainIndex]],
      scheme: 'https',
    );
  }

  Uri _buildApiUri(
    String path, {
    String? host,
    Map<String, Object?> queryParameters = const {},
  }) {
    final normalizedPath = path.startsWith('/') ? path : '/$path';
    return Uri(
      scheme: 'https',
      host: host ?? _apiDomains[_apiDomainIndex],
      path: normalizedPath,
      queryParameters: JmDomainConfig.cleanQuery(queryParameters),
    );
  }

  String _buildImageUrl(
    String path, {
    Map<String, Object?> queryParameters = const {},
  }) {
    return domains.imageUri(path, queryParameters: queryParameters).toString();
  }

  Map<String, String> headersFor(String path, int timestamp) {
    final token = JmCrypto.tokenAndTokenParam(
      timestamp,
      secret: path == chapterViewTemplatePath
          ? JmConstants.appTokenSecretForContent
          : JmConstants.appTokenSecret,
    );
    final headers = {
      'Accept-Encoding': 'gzip, deflate',
      'user-agent': JmConstants.appUserAgent,
      'token': token.token,
      'tokenparam': token.tokenParam,
    };
    final cookie = cookieHeader;
    if (cookie.isNotEmpty) {
      headers['Cookie'] = cookie;
    }
    if (_jwtToken.isNotEmpty) {
      headers['authorization'] = 'Bearer $_jwtToken';
    }
    return headers;
  }

  String get jwtToken => _jwtToken;

  void setJwtToken(String token) {
    _jwtToken = token.trim();
  }

  void clearJwtToken() {
    _jwtToken = '';
  }

  Map<String, String> get cookies => Map.unmodifiable(_cookies);

  String get cookieHeader {
    if (_cookies.isEmpty) return '';
    return _cookies.entries
        .map((entry) => '${entry.key}=${entry.value}')
        .join('; ');
  }

  void setCookies(Map<String, String> cookies) {
    _cookies
      ..clear()
      ..addAll(cookies);
  }

  void clearCookies() {
    _cookies.clear();
  }

  @visibleForTesting
  bool get isClosed => _closed;

  void close() {
    if (_closed) return;
    _closed = true;
    dio.close();
  }

  Uri uriFor(String path, {Map<String, Object?> queryParameters = const {}}) {
    return _buildApiUri(path, queryParameters: queryParameters);
  }

  Future<JmSearchPage> search(String query, {int page = 1}) async {
    final data = await _getDecodedJson(searchPath, {
      'main_tag': 0,
      'search_query': query,
      'page': page,
      'o': 'mr',
      't': 'a',
    });
    final redirectAid = data['redirect_aid']?.toString().trim() ?? '';
    if (redirectAid.isNotEmpty && redirectAid != '0') {
      final album = await getAlbum(redirectAid);
      return JmSearchPage(
        total: 1,
        items: [JmListItem(id: album.id, title: album.title, tags: album.tags)],
      );
    }
    return JmSearchPage.fromJson(data);
  }

  Future<JmAlbum> getAlbum(String albumId) async {
    final data = await _getDecodedJson(albumPath, {
      'comicName': '',
      'id': albumId,
    });
    return JmAlbum.fromJson(data);
  }

  Future<JmSearchPage> categoriesFilter({
    int page = 1,
    String time = 'a',
    String category = '0',
    String orderBy = 'mr',
  }) async {
    final order = time == 'a' ? orderBy : '${orderBy}_$time';
    final data = await _getDecodedJson(categoriesFilterPath, {
      'page': page,
      'order': '',
      'c': category,
      'o': order,
    });
    return JmSearchPage.fromJson(data);
  }

  Future<JmSearchPage> ranking(
    String type, {
    int page = 1,
    String category = '0',
  }) {
    final time = switch (type) {
      'daily' => 't',
      'weekly' => 'w',
      'monthly' => 'm',
      _ => throw ArgumentError.value(type, 'type', 'Unsupported ranking type'),
    };
    return categoriesFilter(
      page: page,
      time: time,
      category: category,
      orderBy: 'mv',
    );
  }

  Future<JmChapter> getChapter(String chapterId) async {
    await ensureDomainsUpdated();
    final emptyHosts = <String>{};
    final totalDomains = math.max(1, _apiDomains.length);

    while (emptyHosts.length < totalDomains) {
      try {
        final res = await _getDecodedJsonWithHost(
          chapterPath,
          {'comicName': '', 'skip': '', 'id': chapterId},
          excludeHosts: emptyHosts,
        );
        final chapter = JmChapter.fromJson(res.data);
        if (chapter.imageNames.isNotEmpty) {
          return chapter;
        }

        globalLogger.w(
          'JM chapter $chapterId returned empty images on ${res.host}, '
          'trying /comic_read and fallback domains',
        );

        try {
          final fallbackRes = await _getDecodedJsonWithHost(
            comicReadPath,
            {'id': chapterId},
            excludeHosts: emptyHosts,
          );
          final fallback = JmChapter.fromComicReadJson(fallbackRes.data);
          if (fallback.imageNames.isNotEmpty) {
            return fallback;
          }
          globalLogger.w(
            'JM comic_read $chapterId returned empty images on ${fallbackRes.host}',
          );
          emptyHosts.add(fallbackRes.host);
          _recordApiDomainFailure(fallbackRes.host);
        } on JmNotFoundException {
          rethrow;
        } on JmApiException catch (e) {
          if (e.isLoginRequired) rethrow;
          globalLogger.w(
            'JM comic_read $chapterId fallback failed (${e.code}): ${e.message}',
          );
        } on DioException catch (e) {
          if (e.response?.statusCode == 401) rethrow;
          globalLogger.w(
            'JM comic_read $chapterId fallback failed '
            '(${e.response?.statusCode ?? e.type})',
          );
        }

        emptyHosts.add(res.host);
        _recordApiDomainFailure(res.host);
      } on JmNotFoundException {
        rethrow;
      } on JmApiException catch (e) {
        if (e.isLoginRequired) rethrow;
        final fallbackRes = await _getDecodedJsonWithHost(
          comicReadPath,
          {'id': chapterId},
          excludeHosts: emptyHosts,
        );
        final fallback = JmChapter.fromComicReadJson(fallbackRes.data);
        if (fallback.imageNames.isNotEmpty) {
          return fallback;
        }
        globalLogger.w(
          'JM comic_read $chapterId returned empty images on ${fallbackRes.host}',
        );
        emptyHosts.add(fallbackRes.host);
        _recordApiDomainFailure(fallbackRes.host);
      } on DioException catch (e) {
        if (e.response?.statusCode == 401) rethrow;
        final fallbackRes = await _getDecodedJsonWithHost(
          comicReadPath,
          {'id': chapterId},
          excludeHosts: emptyHosts,
        );
        final fallback = JmChapter.fromComicReadJson(fallbackRes.data);
        if (fallback.imageNames.isNotEmpty) {
          return fallback;
        }
        globalLogger.w(
          'JM comic_read $chapterId returned empty images on ${fallbackRes.host}',
        );
        emptyHosts.add(fallbackRes.host);
        _recordApiDomainFailure(fallbackRes.host);
      }
    }

    globalLogger.e(
      'JM chapter $chapterId returned empty images on all domains: '
      '${emptyHosts.join(", ")}',
    );
    throw const JmApiException(
      code: 502,
      message: 'JM chapter returned empty image list',
    );
  }

  /// 使用新版 `/comic_read` 接口获取章节图片列表与混淆参数。
  Future<JmChapter> getComicRead(String chapterId) async {
    final data = await _getDecodedJson(comicReadPath, {'id': chapterId});
    return JmChapter.fromComicReadJson(data);
  }

  /// 将最新图床域名去重并置前加入图片域名列表。
  String? registerImageDomain(String? imgHost) {
    final raw = imgHost?.trim() ?? '';
    if (raw.isEmpty) return null;
    final parsed = Uri.tryParse(raw.contains('://') ? raw : 'https://$raw');
    final host = parsed?.host.trim() ?? '';
    if (host.isEmpty) return null;
    _imageDomains = List.unmodifiable(_dedupeDomains([host, ..._imageDomains]));
    _imageDomainIndex = 0;
    return host;
  }

  Future<JmLoginResult> login(String username, String password) async {
    final data = await _postDecodedJson(loginPath, {
      'username': username,
      'password': password,
    });
    final result = JmLoginResult.fromJson(data);
    if (result.session.isNotEmpty) {
      _cookies['AVS'] = result.session;
    }
    if (result.jwtToken.isNotEmpty) {
      _jwtToken = result.jwtToken;
    }
    return result;
  }

  Future<JmFavoritePage> getFavoritePage({
    int page = 1,
    String folderId = '0',
    String orderBy = 'mr',
  }) async {
    final data = await _getDecodedJson(favoritePath, {
      'page': page,
      'folder_id': folderId,
      'o': orderBy,
    });
    return JmFavoritePage.fromJson(data);
  }

  Future<Map<String, dynamic>> toggleFavorite(String albumId) {
    return _postDecodedJson(favoritePath, {'aid': albumId});
  }

  Future<JmCommentPage> getComments(String albumId, {int page = 1}) async {
    final data = await _getDecodedJson(forumPath, {
      'mode': 'manhua',
      'aid': albumId,
      'page': page,
    });
    return JmCommentPage.fromJson(data);
  }

  String coverUrl(String albumId, {String size = ''}) {
    return _buildImageUrl('/media/albums/$albumId$size.jpg');
  }

  String imageUrl(String photoId, String imageName, {int? scrambleId}) {
    return _buildImageUrl(
      '/media/photos/$photoId/$imageName',
      queryParameters: {'scramble_id': ?scrambleId},
    );
  }

  Future<String> getScramblePage(String chapterId) async {
    await ensureDomainsUpdated();
    final candidates = _orderedApiDomains();
    for (var i = 0; i < candidates.length; i++) {
      final host = candidates[i];
      final timestamp = timestampProvider();
      final options = Options(
        headers: headersFor(chapterViewTemplatePath, timestamp),
      );
      final uri = _buildApiUri(
        chapterViewTemplatePath,
        host: host,
        queryParameters: {
          'id': chapterId,
          'mode': 'vertical',
          'page': '0',
          'app_img_shunt': 'NaN',
        },
      );
      try {
        final response = await dio.getUri<String>(uri, options: options);
        _recordApiDomainSuccess(host);
        return response.data ?? '';
      } on DioException catch (e) {
        final hasNext = i + 1 < candidates.length;
        if (_shouldRetryRequest(e) && hasNext) {
          _recordApiDomainFailure(host);
          globalLogger.w(
            'JM domain failover: $host failed '
            '(${e.response?.statusCode ?? e.type}), trying ${candidates[i + 1]}',
          );
          continue;
        }
        rethrow;
      }
    }
    throw StateError('No API domains configured');
  }

  Future<int> getScrambleId(String chapterId) async {
    final cached = _scrambleIdFutures[chapterId];
    if (cached != null) return cached;

    final future = _fetchScrambleId(chapterId);
    _scrambleIdFutures[chapterId] = future;
    try {
      return await future;
    } catch (_) {
      unawaited(_scrambleIdFutures.remove(chapterId));
      rethrow;
    }
  }

  Future<int> _fetchScrambleId(String chapterId) async {
    final page = await getScramblePage(chapterId);
    final match = RegExp(r'var scramble_id = (\d+)').firstMatch(page);
    return int.tryParse(match?.group(1) ?? '') ?? JmConstants.scramble220980;
  }

  Future<Map<String, dynamic>> _getDecodedJson(
    String path,
    Map<String, Object?> queryParameters,
  ) {
    return _requestDecodedJson(
      path,
      method: 'GET',
      queryParameters: queryParameters,
    );
  }

  Future<({Map<String, dynamic> data, String host})> _getDecodedJsonWithHost(
    String path,
    Map<String, Object?> queryParameters, {
    Set<String> excludeHosts = const {},
  }) {
    return _requestDecodedJsonWithHost(
      path,
      method: 'GET',
      queryParameters: queryParameters,
      excludeHosts: excludeHosts,
    );
  }

  Future<Map<String, dynamic>> _postDecodedJson(
    String path,
    Map<String, Object?> data,
  ) {
    return _requestDecodedJson(path, method: 'POST', data: data);
  }

  Future<Map<String, dynamic>> _requestDecodedJson(
    String path, {
    required String method,
    Map<String, Object?> queryParameters = const {},
    Map<String, Object?>? data,
  }) async {
    final result = await _requestDecodedJsonWithHost(
      path,
      method: method,
      queryParameters: queryParameters,
      data: data,
    );
    return result.data;
  }

  Future<({Map<String, dynamic> data, String host})>
  _requestDecodedJsonWithHost(
    String path, {
    required String method,
    Map<String, Object?> queryParameters = const {},
    Map<String, Object?>? data,
    Set<String> excludeHosts = const {},
  }) async {
    await ensureDomainsUpdated();
    final isNonIdempotent = method == 'POST' && path == favoritePath;
    final maxAttempts = excludeHosts.isEmpty
        ? 5
        : math.min(5, math.max(1, _apiDomains.length - excludeHosts.length));
    final triedHosts = <String>{...excludeHosts};

    for (var attempt = 1; attempt <= maxAttempts; attempt++) {
      final host = _pickBestApiDomain(exclude: triedHosts);
      final timestamp = timestampProvider();
      final uri = _buildApiUri(
        path,
        host: host,
        queryParameters: queryParameters,
      );
      final options = Options(headers: headersFor(path, timestamp));
      try {
        late final Response<dynamic> response;
        if (method == 'POST') {
          response = await dio.postUri<dynamic>(
            uri,
            data: data,
            options: options.copyWith(
              contentType: Headers.formUrlEncodedContentType,
            ),
          );
        } else {
          response = await dio.getUri<dynamic>(uri, options: options);
        }
        _captureCookies(response);
        _recordApiDomainSuccess(host);
        final envelope = _responseAsMap(response.data);
        final code = _asInt(envelope['code']);
        if (code != 200) {
          final message =
              (envelope['errorMsg'] ?? envelope['message'] ?? 'JM API error')
                  .toString();
          globalLogger.w('JM API business error: code=$code message=$message');
          throw JmApiException(code: code, message: message);
        }
        final encodedData = envelope['data'];
        if (encodedData is List) {
          // JM 对不存在/已下架的本子或章节返回 data: []（code 仍为 200）。
          throw const JmNotFoundException();
        }
        if (encodedData is! String) {
          throw const FormatException('JM API response is missing encrypted data');
        }
        final decoded = JmCrypto.decodeResponseData(encodedData, timestamp);
        final parsed = jsonDecode(_cleanJsonText(decoded));
        if (parsed is! Map) {
          throw const FormatException('JM API decrypted payload is not a JSON object');
        }
        return (data: parsed.cast<String, dynamic>(), host: host);
      } on DioException catch (e) {
        final allowRetry =
            _shouldRetryRequest(e) &&
            !(isNonIdempotent && e.type == DioExceptionType.receiveTimeout);
        if (!allowRetry || attempt >= maxAttempts) {
          rethrow;
        }
        triedHosts.add(host);
        _recordApiDomainFailure(host);
        globalLogger.w(
          'JM request retry $attempt/$maxAttempts: '
          '$host failed (${e.response?.statusCode ?? e.type})',
        );
        if (_apiDomains.length <= 1) {
          await Future<void>.delayed(const Duration(milliseconds: 200));
        }
      } on FormatException catch (e) {
        if (isNonIdempotent || attempt >= maxAttempts) {
          globalLogger.e(
            'JM API response is not valid JSON after $attempt attempts: ${e.message}',
          );
          throw const JmApiException(
            code: 502,
            message: 'JM API returned an invalid response, please retry later',
          );
        }
        triedHosts.add(host);
        _recordApiDomainFailure(host);
        globalLogger.w(
          'JM request retry $attempt/$maxAttempts: '
          '$host returned invalid response (${e.message})',
        );
      }
    }

    throw JmApiException(
      code: 502,
      message: 'JM API request failed after $maxAttempts attempts',
    );
  }

  static bool _shouldRetryRequest(DioException e) {
    final status = e.response?.statusCode;
    if (status != null) {
      if (status == 404 ||
          status == 403 ||
          status == 408 ||
          status == 429 ||
          status >= 500) {
        return true;
      }
    }
    return e.type == DioExceptionType.connectionError ||
        e.type == DioExceptionType.connectionTimeout ||
        e.type == DioExceptionType.receiveTimeout ||
        e.type == DioExceptionType.sendTimeout ||
        (e.type == DioExceptionType.unknown &&
            (e.error is FormatException ||
                e.error is SocketException ||
                e.error is HttpException ||
                e.error is HandshakeException));
  }

  List<String> _orderedApiDomains() {
    final indexed = _apiDomains.asMap().entries.toList();
    indexed.sort((a, b) {
      final failCompare = (_apiDomainFailCounts[a.value] ?? 0).compareTo(
        _apiDomainFailCounts[b.value] ?? 0,
      );
      return failCompare != 0 ? failCompare : a.key.compareTo(b.key);
    });
    return indexed.map((e) => e.value).toList();
  }

  void _recordApiDomainFailure(String host) {
    _apiDomainFailCounts[host] = (_apiDomainFailCounts[host] ?? 0) + 1;
  }

  void _recordApiDomainSuccess(String host) {
    _apiDomainFailCounts.remove(host);
    final idx = _apiDomains.indexOf(host);
    if (idx >= 0) {
      _apiDomainIndex = idx;
    }
  }

  String _pickBestApiDomain({Set<String> exclude = const {}}) {
    final ordered = _orderedApiDomains();
    for (final host in ordered) {
      if (!exclude.contains(host)) {
        final idx = _apiDomains.indexOf(host);
        if (idx >= 0) _apiDomainIndex = idx;
        return host;
      }
    }
    // 若所有域名都在本轮尝试过，重置排除集合并选最健康节点。
    final fallback = ordered.first;
    final idx = _apiDomains.indexOf(fallback);
    if (idx >= 0) _apiDomainIndex = idx;
    return fallback;
  }

  static String _cleanJsonText(String text) {
    var cleaned = text.trimLeft();
    while (cleaned.startsWith('\ufeff')) {
      cleaned = cleaned.substring(1).trimLeft();
    }
    return cleaned;
  }

  void _captureCookies(Response<dynamic> response) {
    final values = response.headers[_setCookieHeader] ?? const [];
    for (final value in values) {
      final segments = value.split(';');
      final cookie = segments.first.trim();
      final separator = cookie.indexOf('=');
      if (separator <= 0) continue;
      final name = cookie.substring(0, separator).trim();
      final val = cookie.substring(separator + 1).trim();
      if (name.isEmpty) continue;
      final isDeleted =
          val.isEmpty ||
          val == 'deleted' ||
          segments.skip(1).any(
            (attr) => attr.trim().toLowerCase() == 'max-age=0',
          );
      if (isDeleted) {
        _cookies.remove(name);
      } else {
        _cookies[name] = val;
      }
    }
  }

  static Map<String, dynamic> _responseAsMap(dynamic data) {
    if (data is Map<String, dynamic>) {
      return data;
    }
    if (data is Map) {
      return data.cast<String, dynamic>();
    }
    if (data is String) {
      final decoded = jsonDecode(_cleanJsonText(data));
      if (decoded is Map) {
        return decoded.cast<String, dynamic>();
      }
      throw const FormatException('JM API envelope is not a JSON object');
    }
    throw FormatException(
      'Unsupported JM API response type: ${data.runtimeType}',
    );
  }

  static int _asInt(dynamic value) {
    if (value is int) return value;
    if (value is double) return value.toInt();
    if (value is String) return int.tryParse(value) ?? 0;
    return 0;
  }
}

class JmApiException implements Exception {
  final int code;
  final String message;

  const JmApiException({required this.code, required this.message});

  bool get isLoginRequired {
    return code == 401 ||
        message.contains('請先登入會員') ||
        message.contains('请先登入会员') ||
        message.toLowerCase().contains('please login');
  }

  @override
  String toString() => 'JmApiException($code): $message';
}

/// 请求的资源不存在或已下架（JM 返回 code=200 但 data 为 []）。
class JmNotFoundException implements Exception {
  const JmNotFoundException();

  @override
  String toString() => 'JmNotFoundException: resource not found or removed';
}

/// JM 直连请求的日志拦截器。
class _JmLoggingInterceptor extends Interceptor {
  static const _startKey = 'jm_req_start_ms';

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    options.extra[_startKey] = DateTime.now().millisecondsSinceEpoch;
    final sanitizedUri = _redactUri(options.uri);
    globalLogger.d('JM REQ ${options.method} $sanitizedUri');
    handler.next(options);
  }

  @override
  void onResponse(Response response, ResponseInterceptorHandler handler) {
    final req = response.requestOptions;
    final elapsed = _elapsedMs(req);
    final srvTs = response.headers.value('X-JM-Timestamp');
    final sanitizedUri = _redactUri(req.uri);
    if (kReleaseMode || req.uri.path == JmClient.loginPath) {
      globalLogger.d(
        'JM RES ${req.method} $sanitizedUri -> ${response.statusCode} (${elapsed}ms, srv_ts=$srvTs)',
      );
    } else {
      final body = _formatResponseBody(response.data);
      globalLogger.d(
        'JM RES ${req.method} $sanitizedUri -> ${response.statusCode} (${elapsed}ms, srv_ts=$srvTs)\n'
        'BODY: $body',
      );
    }
    handler.next(response);
  }

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) {
    final req = err.requestOptions;
    final status = err.response?.statusCode;
    final elapsed = _elapsedMs(req);
    final sanitizedUri = _redactUri(req.uri);
    if (kReleaseMode || req.uri.path == JmClient.loginPath) {
      globalLogger.e(
        'JM ERR ${req.method} $sanitizedUri -> ${status ?? err.type} (${elapsed}ms)',
        error: err.message,
      );
    } else {
      final body = _formatResponseBody(err.response?.data);
      globalLogger.e(
        'JM ERR ${req.method} $sanitizedUri -> ${status ?? err.type} (${elapsed}ms)\n'
        'BODY: $body',
        error: err.message,
        stackTrace: err.stackTrace,
      );
    }
    handler.next(err);
  }

  Uri _redactUri(Uri uri) {
    if (!uri.queryParameters.containsKey('search_query')) return uri;
    final redacted = Map<String, String>.from(uri.queryParameters);
    redacted['search_query'] = '***';
    return uri.replace(queryParameters: redacted);
  }

  String _formatResponseBody(dynamic data) {
    if (data == null) return '<empty>';
    String raw;
    if (data is Map || data is List) {
      try {
        raw = const JsonEncoder.withIndent('  ').convert(data);
      } catch (_) {
        raw = data.toString();
      }
    } else {
      raw = data.toString();
    }
    return _truncateForLog(_redactSensitiveFields(raw));
  }

  static const _maxBodyLogLength = 500;

  static final _quotedSensitivePattern = RegExp(
    r'((?:^|[\s,{&;?])"?(?:password|passwd|cookie|set-cookie|authorization|jwttoken|jwt|token|session|uid|avs|s)"?\s*[:=]\s*")(?:Bearer\s+)?[^"\r\n]*',
    caseSensitive: false,
  );

  static final _unquotedSensitivePattern = RegExp(
    r'((?:^|[\s,{&;?])"?(?:password|passwd|cookie|set-cookie|authorization|jwttoken|jwt|token|session|uid|avs|s)"?\s*[:=]\s*)(?:Bearer\s+)?[^"&,;\s}\r\n]+',
    caseSensitive: false,
  );

  static String _redactSensitiveFields(String text) {
    return text
        .replaceAllMapped(_quotedSensitivePattern, (m) => '${m[1]}***')
        .replaceAllMapped(_unquotedSensitivePattern, (m) => '${m[1]}***');
  }

  static String _truncateForLog(String body) {
    if (body.length <= _maxBodyLogLength) return body;
    return '${body.substring(0, _maxBodyLogLength)}'
        '...<truncated, ${body.length} chars total>';
  }

  int _elapsedMs(RequestOptions options) {
    final start = options.extra[_startKey] as int?;
    if (start == null) return -1;
    return DateTime.now().millisecondsSinceEpoch - start;
  }
}
