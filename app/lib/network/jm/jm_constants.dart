class JmConstants {
  const JmConstants._();

  static const appTokenSecret = '185Hcomic3PAPP7R';
  static const appTokenSecretForContent = '18comicAPPContent';
  static const appDataSecret = '185Hcomic3PAPP7R';
  // 2026-12-05 对齐 jmcomic v2.7.13 / JMComic-qt v1.3.8 内置版本。
  static const appVersion = '2.1.14';

  static const scramble220980 = 220980;
  static const scramble268850 = 268850;
  static const scramble421926 = 421926;

  /// 移动端 API 域名，顺序即尝试优先级。
  static const apiDomains = <String>[
    // 2026-12-05 对齐 jmcomic v2.7.13 内置列表（当前 APK 内置域名）
    'www.cdnbtd.cc',
    'www.cdnutc.cc',
    'www.cdngwc.net',
    'www.cdngwc.club',
    // 历史 fallback，上游已移除，仅作为兜底保留
    'www.cdngwc.cc',
    'www.cdnhjk.net',
    'www.cdnutc.me',
    'www.cdnaspa.club',
    'www.cdnaspa.vip',
    'www.cdnplaystation6.cc',
    'www.cdnplaystation6.vip',
  ];

  /// 移动端图床域名，顺序即尝试优先级。
  static const imageDomains = <String>[
    // 2026-12-05 对齐 jmcomic v2.7.13 内置列表（当前 APK 内置图床）
    'cdn-msp.jmdanjonproxy.vip',
    'cdn-msp2.jmdanjonproxy.vip',
    'cdn-msp.jmdanjonproxy.xyz',
    'cdn-msp12.jmdanjonproxy.xyz',
    'cdn-msp.jmapiproxy3.cc',
    'cdn-msp2.jmapiproxy3.cc',
    'cdn-msp.jmapiproxy1.cc',
    'cdn-msp.jmapiproxy2.cc',
    // 已废弃（上游 v2.7.13 移除，长期不可用，不再作为 fallback）
    // cdn-msp2.jmapiproxy2.cc / cdn-msp3.jmapiproxy2.cc
    // cdn-msp.jmapinodeudzn.net / cdn-msp3.jmapinodeudzn.net
  ];

  static const appUserAgent =
      'Mozilla/5.0 (Linux; Android 9; V1938CT Build/PQ3A.190705.11211812; wv) '
      'AppleWebKit/537.36 (KHTML, like Gecko) Version/4.0 '
      'Chrome/91.0.4472.114 Safari/537.36';

  /// 域名服务器下发配置时使用的解密密钥。
  static const apiDomainServerSecret = 'diosfjckwpqpdfjkvnqQjsik';

  /// 域名服务器地址列表，用于动态获取当前可用的 JM API 域名。
  static const apiDomainUpdateUrls = <String>[
    'https://rup4a04-c01.tos-ap-southeast-1.bytepluses.com/newsvr-2025.txt',
    'https://rup4a04-c02.tos-cn-hongkong.bytepluses.com/newsvr-2025.txt',
    'https://rup4a04-c03.tos-cn-beijing.bytepluses.com.cn/newsvr-2025.txt',
  ];
}
