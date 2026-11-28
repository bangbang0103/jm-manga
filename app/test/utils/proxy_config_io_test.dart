import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jm_manga/utils/proxy_config_io.dart';

void main() {
  group('proxy_config_io', () {
    test('parseHttpProxyUri accepts http and https URLs and host:port', () {
      expect(parseHttpProxyUri('127.0.0.1:7890'), (
        scheme: 'http',
        host: '127.0.0.1',
        port: 7890,
      ));
      expect(parseHttpProxyUri('https://proxy.example.com:8443/'), (
        scheme: 'https',
        host: 'proxy.example.com',
        port: 8443,
      ));
      expect(parseHttpProxyUri('  http://[::1]:7890  '), (
        scheme: 'http',
        host: '::1',
        port: 7890,
      ));
    });

    test('parseHttpProxyUri rejects socks, credentials, paths, bad ports', () {
      expect(parseHttpProxyUri('socks5://127.0.0.1:1080'), isNull);
      expect(parseHttpProxyUri('socks5h://127.0.0.1:1080'), isNull);
      expect(parseHttpProxyUri('http://user:pass@127.0.0.1:7890'), isNull);
      expect(parseHttpProxyUri('http://127.0.0.1'), isNull);
      expect(parseHttpProxyUri('http://127.0.0.1:0'), isNull);
      expect(parseHttpProxyUri('http://127.0.0.1:7890/pac'), isNull);
      expect(parseHttpProxyUri('http://127.0.0.1:7890?a=1'), isNull);
    });

    test('isValidHttpProxyInput allows empty to clear, rejects non-HTTP', () {
      expect(isValidHttpProxyInput(''), isTrue);
      expect(isValidHttpProxyInput('   '), isTrue);
      expect(isValidHttpProxyInput('127.0.0.1:7890'), isTrue);
      expect(isValidHttpProxyInput('socks5://127.0.0.1:1080'), isFalse);
    });

    test('proxyDirectiveForUrl formats IPv4 and brackets IPv6', () {
      expect(proxyDirectiveForUrl('127.0.0.1:7890'), 'PROXY 127.0.0.1:7890');
      expect(proxyDirectiveForUrl('http://[::1]:7890'), 'PROXY [::1]:7890');
      expect(proxyDirectiveForUrl('socks5://127.0.0.1:1080'), isNull);
    });

    test('configureDioProxy leaves adapter untouched when URL is invalid', () {
      final dio = Dio();
      final originalAdapter = dio.httpClientAdapter;
      configureDioProxy(dio, 'socks5://127.0.0.1:1080');
      expect(identical(dio.httpClientAdapter, originalAdapter), isTrue);
    });
  });
}
