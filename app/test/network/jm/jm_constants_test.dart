import 'package:jm_manga/network/jm/jm_constants.dart';
import 'package:test/test.dart';

void main() {
  group('JmConstants', () {
    test('app version matches the upstream mobile client version', () {
      // 对齐 jmcomic v2.7.13 / JMComic-qt v1.3.8 内置版本。
      expect(JmConstants.appVersion, '2.1.14');
    });

    test('api domains start with the upstream built-in order', () {
      expect(JmConstants.apiDomains.take(4).toList(), [
        'www.cdnbtd.cc',
        'www.cdnutc.cc',
        'www.cdngwc.net',
        'www.cdngwc.club',
      ]);
      expect(
        JmConstants.apiDomains.toSet().length,
        JmConstants.apiDomains.length,
      );
    });

    test('image domains match the upstream built-in list', () {
      expect(JmConstants.imageDomains.take(8).toList(), [
        'cdn-msp.jmdanjonproxy.vip',
        'cdn-msp2.jmdanjonproxy.vip',
        'cdn-msp.jmdanjonproxy.xyz',
        'cdn-msp12.jmdanjonproxy.xyz',
        'cdn-msp.jmapiproxy3.cc',
        'cdn-msp2.jmapiproxy3.cc',
        'cdn-msp.jmapiproxy1.cc',
        'cdn-msp.jmapiproxy2.cc',
      ]);
      // 上游 v2.7.13 已移除的图床域名不应再作为 fallback。
      expect(
        JmConstants.imageDomains,
        isNot(contains('cdn-msp2.jmapiproxy2.cc')),
      );
      expect(
        JmConstants.imageDomains,
        isNot(contains('cdn-msp3.jmapiproxy2.cc')),
      );
      expect(
        JmConstants.imageDomains,
        isNot(contains('cdn-msp.jmapinodeudzn.net')),
      );
      expect(
        JmConstants.imageDomains,
        isNot(contains('cdn-msp3.jmapinodeudzn.net')),
      );
    });
  });
}
