import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:jm_manga/network/jm/jm_client.dart';
import 'package:jm_manga/network/jm/jm_constants.dart';
import 'package:jm_manga/network/jm/jm_domain.dart';
import 'package:jm_manga/utils/app_logger.dart';
import 'package:test/test.dart';

const _setCookieHeader = 'set-cookie';

void main() {
  group('JmClient', () {
    test('builds API uri with first configured domain', () {
      final client = JmClient(
        domains: const JmDomainConfig(apiDomains: ['example.test']),
      );

      final uri = client.uriFor(
        '/search',
        queryParameters: {'search_query': 'abc', 'page': 2, 'empty': null},
      );

      expect(
        uri.toString(),
        'https://example.test/search?search_query=abc&page=2',
      );
    });

    test('builds standard mobile headers', () {
      final client = JmClient();

      final headers = client.headersFor(JmClient.searchPath, 1700566805);

      expect(headers['token'], 'cce2cb071cd0cf371a2e34fd5ad66fd6');
      expect(headers['tokenparam'], '1700566805,${JmConstants.appVersion}');
      expect(headers['user-agent'], JmConstants.appUserAgent);
    });

    test('uses content token for chapter view template', () {
      final client = JmClient();

      final headers = client.headersFor(
        JmClient.chapterViewTemplatePath,
        1700566805,
      );

      expect(headers['token'], '68afe23a1ff9e7a3f9c0a846bbf87e6f');
    });

    test('memoizes scramble id requests by chapter id', () async {
      final adapter = _ScramblePageAdapter('var scramble_id = 345678;');
      final client = JmClient(
        dio: Dio()..httpClientAdapter = adapter,
        domains: const JmDomainConfig(apiDomains: ['api.example.test']),
        timestampProvider: () => 1700566805,
        autoUpdateDomains: false,
      );

      final concurrent = await Future.wait([
        client.getScrambleId('10'),
        client.getScrambleId('10'),
      ]);
      final repeated = await client.getScrambleId('10');

      expect(concurrent, [345678, 345678]);
      expect(repeated, 345678);
      expect(adapter.requests.length, 1);
    });

    test('does not memoize failed scramble id requests', () async {
      final adapter = _SequentialScramblePageAdapter([
        const _ScrambleResponse('', 502),
        const _ScrambleResponse('var scramble_id = 456789;', 200),
      ]);
      final client = JmClient(
        dio: Dio()..httpClientAdapter = adapter,
        domains: const JmDomainConfig(apiDomains: ['api.example.test']),
        timestampProvider: () => 1700566805,
        autoUpdateDomains: false,
      );

      await expectLater(
        client.getScrambleId('10'),
        throwsA(isA<DioException>()),
      );
      final recovered = await client.getScrambleId('10');

      expect(recovered, 456789);
      expect(adapter.requests.length, 2);
    });

    test('builds CDN cover and image urls', () {
      final client = JmClient(
        domains: const JmDomainConfig(imageDomains: ['img.example.test']),
      );

      expect(
        client.coverUrl('123'),
        'https://img.example.test/media/albums/123.jpg',
      );
      expect(
        client.imageUrl('456', '00001.webp'),
        'https://img.example.test/media/photos/456/00001.webp',
      );
    });

    test('rejects unsupported ranking type before network call', () {
      final client = JmClient();

      expect(() => client.ranking('yearly'), throwsA(isA<ArgumentError>()));
    });

    test('logs in with form data and stores response cookies', () async {
      final adapter = RecordingAdapter([
        StubResponse(
          encryptedData: _loginData,
          headers: _setCookie('ipcountry=HK'),
        ),
      ]);
      final client = JmClient(
        dio: Dio()..httpClientAdapter = adapter,
        domains: const JmDomainConfig(apiDomains: ['api.example.test']),
        timestampProvider: () => 1700566805,
        autoUpdateDomains: false,
      );

      final result = await client.login('alice', 'secret');

      expect(result.username, 'alice');
      expect(result.favorites, 2);
      expect(client.cookies['ipcountry'], 'HK');
      expect(client.cookies['AVS'], 'session-token');

      final request = adapter.requests.single;
      expect(request.method, 'POST');
      expect(request.uri.path, JmClient.loginPath);
      expect(request.contentType, Headers.formUrlEncodedContentType);
      expect(request.data, {'username': 'alice', 'password': 'secret'});
    });

    test('sends cookies to favorite APIs', () async {
      final adapter = RecordingAdapter([
        const StubResponse(encryptedData: _favoriteData),
        const StubResponse(encryptedData: _toggleData),
      ]);
      final client = JmClient(
        dio: Dio()..httpClientAdapter = adapter,
        domains: const JmDomainConfig(apiDomains: ['api.example.test']),
        timestampProvider: () => 1700566805,
        autoUpdateDomains: false,
      )..setCookies({'AVS': 'session-token'});

      final page = await client.getFavoritePage(page: 2, folderId: '7');
      final toggle = await client.toggleFavorite('123');

      expect(page.total, 1);
      expect(page.items.single.id, '123');
      expect(page.items.single.tags, isEmpty);
      expect(toggle['status'], 'ok');

      final listRequest = adapter.requests.first;
      expect(listRequest.method, 'GET');
      expect(listRequest.uri.path, JmClient.favoritePath);
      expect(listRequest.uri.queryParameters['page'], '2');
      expect(listRequest.uri.queryParameters['folder_id'], '7');
      expect(listRequest.headers['Cookie'], 'AVS=session-token');

      final toggleRequest = adapter.requests.last;
      expect(toggleRequest.method, 'POST');
      expect(toggleRequest.uri.path, JmClient.favoritePath);
      expect(toggleRequest.data, {'aid': '123'});
      expect(toggleRequest.headers['Cookie'], 'AVS=session-token');
    });

    test(
      'cycles through custom API domains then falls back to official',
      () async {
        final adapter = _ConditionalApiAdapter(
          failHosts: const {'api.local'},
          successData: _favoriteData,
        );
        final client = JmClient(
          dio: Dio()..httpClientAdapter = adapter,
          domains: const JmDomainConfig(apiDomains: ['fallback.test']),
          customApiDomains: const ['http://api.local:8080'],
          timestampProvider: () => 1700566805,
          autoUpdateDomains: false,
        );

        // Custom domain fails, then fallback succeeds.
        final result = await client.getFavoritePage(page: 1);
        expect(result.items, isNotEmpty);

        expect(adapter.requests.length, 2);
        expect(adapter.requests.first.uri.host, 'api.local');
        expect(adapter.requests.first.uri.port, 8080);
        expect(adapter.requests.last.uri.host, 'fallback.test');
      },
    );

    test('close shuts down the underlying dio and is idempotent', () async {
      final adapter = _ClosableAdapter();
      final client = JmClient(
        dio: Dio()..httpClientAdapter = adapter,
        domains: const JmDomainConfig(apiDomains: ['api.example.test']),
        autoUpdateDomains: false,
      );

      expect(client.isClosed, isFalse);
      client.close();

      expect(client.isClosed, isTrue);
      expect(adapter.closeCalls, 1);

      client.close();
      expect(adapter.closeCalls, 1);

      await expectLater(
        client.getFavoritePage(),
        throwsA(isA<DioException>()),
      );
    });

    test(
      'album with data as empty list throws JmNotFoundException without retry',
      () async {
        // JM 对不存在/已下架的资源返回 {"code": 200, "data": []}。
        // 属于确定性结果，应立即失败且不切域名重试。
        final adapter = _RawBodyAdapter('{"code": 200, "data": []}');
        final client = JmClient(
          dio: Dio()..httpClientAdapter = adapter,
          domains: const JmDomainConfig(
            apiDomains: ['api1.example.test', 'api2.example.test'],
          ),
          timestampProvider: () => 1700566805,
          autoUpdateDomains: false,
        );

        await expectLater(
          client.getAlbum('99999999'),
          throwsA(isA<JmNotFoundException>()),
        );
        expect(adapter.calls, 1);
      },
    );

    test('debug response logs redact sensitive fields', () async {
      globalLogger.clear();
      final adapter = _RawBodyAdapter(
        '{"code": 401, "password": "sup3r-secret", "uid": 99887766, '
        '"session": "avs-session-value", "errorMsg": "login failed"}',
      );
      final client = JmClient(
        dio: Dio()..httpClientAdapter = adapter,
        domains: const JmDomainConfig(apiDomains: ['api.example.test']),
        timestampProvider: () => 1700566805,
        autoUpdateDomains: false,
      );

      await expectLater(
        client.getFavoritePage(),
        throwsA(isA<JmApiException>()),
      );

      final allMessages = globalLogger.entries.map((e) => e.message).join('\n');
      expect(allMessages, isNot(contains('sup3r-secret')));
      expect(allMessages, isNot(contains('99887766')));
      expect(allMessages, isNot(contains('avs-session-value')));
      expect(allMessages, contains('***'));
    });

    test('debug response logs truncate long bodies', () async {
      globalLogger.clear();
      final adapter = _RawBodyAdapter(
        '{"code": 401, "errorMsg": "bad", "junk": "${'x' * 2000}"}',
      );
      final client = JmClient(
        dio: Dio()..httpClientAdapter = adapter,
        domains: const JmDomainConfig(apiDomains: ['api.example.test']),
        timestampProvider: () => 1700566805,
        autoUpdateDomains: false,
      );

      await expectLater(
        client.getFavoritePage(),
        throwsA(isA<JmApiException>()),
      );

      final bodyEntry = globalLogger.entries.firstWhere(
        (e) => e.message.contains('BODY:'),
      );
      expect(bodyEntry.message, contains('truncated'));
      expect(bodyEntry.message.length, lessThan(700));
    });

    test('includes Bearer authorization header when jwtToken is set', () {
      final client = JmClient()..setJwtToken('jwt.abc.def');

      final headers = client.headersFor(JmClient.favoritePath, 1700566805);
      expect(headers['authorization'], 'Bearer jwt.abc.def');

      client.clearJwtToken();
      final cleared = client.headersFor(JmClient.favoritePath, 1700566805);
      expect(cleared.containsKey('authorization'), isFalse);
    });

    test('strips UTF-8 BOM from JSON envelope response', () async {
      final adapter = _RawBodyAdapter(
        '\ufeff${jsonEncode({'code': 200, 'data': _toggleData})}',
      );
      final client = JmClient(
        dio: Dio()..httpClientAdapter = adapter,
        domains: const JmDomainConfig(apiDomains: ['api.example.test']),
        timestampProvider: () => 1700566805,
        autoUpdateDomains: false,
      );

      final result = await client.toggleFavorite('123');
      expect(result['status'], 'ok');
    });

    test('prefers API domain with lowest failure count across requests', () async {
      final adapter = _ConditionalApiAdapter(
        failHosts: const {'bad.example.test'},
        successData: _favoriteData,
      );
      final client = JmClient(
        dio: Dio()..httpClientAdapter = adapter,
        domains: const JmDomainConfig(
          apiDomains: ['bad.example.test', 'good.example.test'],
        ),
        timestampProvider: () => 1700566805,
        autoUpdateDomains: false,
      );

      await client.getFavoritePage();
      await client.getFavoritePage();

      // 第一次请求: bad -> good (2次); 第二次请求直接选 good (1次)
      expect(
        adapter.requests.map((r) => r.uri.host).toList(),
        ['bad.example.test', 'good.example.test', 'good.example.test'],
      );
    });

    test('registerImageDomain prepends host after custom image domains', () {
      final client = JmClient(
        domains: const JmDomainConfig(
          imageDomains: ['old1.example.test', 'old2.example.test'],
        ),
        customImageDomains: const ['https://custom.example.test'],
      );

      final registered = client.registerImageDomain('https://fresh.example.test/');
      expect(registered, 'fresh.example.test');
      expect(client.imageDomains, [
        'custom.example.test',
        'fresh.example.test',
        'old1.example.test',
        'old2.example.test',
      ]);
    });

    test('getChapter falls back to /comic_read when /chapter fails', () async {
      final adapter = _PathRoutingAdapter({
        JmClient.chapterPath: (502, ''),
        JmClient.comicReadPath: (
          200,
          jsonEncode({'code': 200, 'data': _comicReadData}),
        ),
      });
      final client = JmClient(
        dio: Dio()..httpClientAdapter = adapter,
        domains: const JmDomainConfig(apiDomains: ['api.example.test']),
        timestampProvider: () => 1700566805,
        autoUpdateDomains: false,
      );

      final chapter = await client.getChapter('12345');
      expect(chapter.id, '12345');
      expect(chapter.title, 'Read Chapter');
      expect(chapter.scrambleId, 220980);
      expect(chapter.imageNames, ['00001.webp']);
    });
  });
}

const _loginData =
    'QGQ8+3wLRUn6igO1eRr31o/vv0jv/LaNgpWvlAb1KUmu7WUrPBLh1s8Dv2I/xUSH'
    'Wy/Ftu26QF3H/GehbpAByDFCNA6SfnXcRNP48Cmz6TpRWzbGgD/JpMAR4UxqUwW1'
    'GXoWME729wi5knj99/9bIg==';

const _favoriteData =
    'XFYCx5BLXibxu5tMItAuj5vhsOsOVYw9VjJ546snzd9lpvOl+kGwGjDOHxZYBZH'
    'ZS/jJezYGdmgNa3WnVAoTyNquITZ5QWoOOmwowLzi4SYuCspMkkpAyAPJxfq1u0'
    'fFhoVhKsKeOMt+Om45C4MDDr22ySlfhm3war3ImR8Oh2Q=';

const _toggleData = 'BcIZrbr1mbDHRSwqgKuyJIIkcRrCKVpv4Q0kttVjKtY=';

const _comicReadData =
    'paAWwslGQpejtYhbM3s9k9TdP8EkzbQjaB2/ka3dqrNfNR9wZog7o1r7hCy5PEBb'
    'AQoruZOdaYC4XNriQYl4cspvwlwVthlqxxGJGbgUXdqE9fYA7pBmJMcNZ5kUrvfg'
    'SySMbykX+aLcYQcJAb6q5KVo9mZ+7517Qw1jveSyFvRD28RS5q/AzV77Di+sIpEu'
    'LmrQCBVIR3jPtSoktri/7KFQJmyD5N4XqPcngamrOrEEbpNCYaLNL2N+wmD3419C';

Map<String, List<String>> _setCookie(String value) {
  return {
    _setCookieHeader: ['$value; Path=/; HttpOnly'],
  };
}

class StubResponse {
  final String encryptedData;
  final Map<String, List<String>> headers;

  const StubResponse({required this.encryptedData, this.headers = const {}});
}

class RecordingAdapter implements HttpClientAdapter {
  final List<StubResponse> responses;
  final List<RequestOptions> requests = [];

  RecordingAdapter(this.responses);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final response = responses.removeAt(0);
    return ResponseBody.fromString(
      jsonEncode({'code': 200, 'data': response.encryptedData}),
      200,
      headers: response.headers,
    );
  }

  @override
  void close({bool force = false}) {}
}

class _ConditionalApiAdapter implements HttpClientAdapter {
  final Set<String> failHosts;
  final String successData;
  final List<RequestOptions> requests = [];

  _ConditionalApiAdapter({required this.failHosts, required this.successData});

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    if (failHosts.contains(options.uri.host)) {
      return ResponseBody.fromString('', 502, headers: {});
    }
    return ResponseBody.fromString(
      jsonEncode({'code': 200, 'data': successData}),
      200,
      headers: {},
    );
  }

  @override
  void close({bool force = false}) {}
}

class _ScramblePageAdapter implements HttpClientAdapter {
  final String body;
  final List<RequestOptions> requests = [];

  _ScramblePageAdapter(this.body);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return ResponseBody.fromString(body, 200);
  }

  @override
  void close({bool force = false}) {}
}

class _ScrambleResponse {
  final String body;
  final int statusCode;

  const _ScrambleResponse(this.body, this.statusCode);
}

class _SequentialScramblePageAdapter implements HttpClientAdapter {
  final List<_ScrambleResponse> responses;
  final List<RequestOptions> requests = [];

  _SequentialScramblePageAdapter(this.responses);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final response = responses.removeAt(0);
    return ResponseBody.fromString(response.body, response.statusCode);
  }

  @override
  void close({bool force = false}) {}
}

/// 返回原始 JSON 文本的 adapter，用于验证响应体日志的脱敏与截断。
class _RawBodyAdapter implements HttpClientAdapter {
  final String body;
  int calls = 0;

  _RawBodyAdapter(this.body);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    calls += 1;
    return ResponseBody.fromString(
      body,
      200,
      headers: const {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

/// 记录 close 调用次数的 adapter，用于验证 JmClient.close 释放 Dio。
class _ClosableAdapter implements HttpClientAdapter {
  int closeCalls = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return ResponseBody.fromString('', 200);
  }

  @override
  void close({bool force = false}) {
    closeCalls += 1;
  }
}

class _PathRoutingAdapter implements HttpClientAdapter {
  final Map<String, (int, String)> routes;

  _PathRoutingAdapter(this.routes);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final route = routes[options.uri.path];
    if (route == null) {
      return ResponseBody.fromString('', 404);
    }
    return ResponseBody.fromString(
      route.$2,
      route.$1,
      headers: const {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}
