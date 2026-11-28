import 'dart:io';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

/// 解析 HTTP / HTTPS 代理地址；无效或非 HTTP(S) 协议（如 SOCKS5）返回 null。
({String scheme, String host, int port})? parseHttpProxyUri(String? url) {
  final trimmed = url?.trim();
  if (trimmed == null || trimmed.isEmpty) return null;
  final candidate = trimmed.contains('://') ? trimmed : 'http://$trimmed';
  final uri = Uri.tryParse(candidate);
  if (uri == null) return null;

  final scheme = uri.scheme.toLowerCase();
  if (scheme != 'http' && scheme != 'https') return null;
  if (uri.userInfo.isNotEmpty) return null;
  if (uri.host.isEmpty || !uri.hasPort || uri.port <= 0 || uri.port > 65535) {
    return null;
  }
  if (uri.hasQuery || uri.hasFragment) return null;
  if (uri.path.isNotEmpty && uri.path != '/') return null;

  return (scheme: scheme, host: uri.host, port: uri.port);
}

/// 校验代理输入框内容：允许空串（表示清除代理），非空时必须为有效的 HTTP 代理。
bool isValidHttpProxyInput(String value) {
  if (value.trim().isEmpty) return true;
  return parseHttpProxyUri(value) != null;
}

@visibleForTesting
String? proxyDirectiveForUrl(String? url) {
  final parsed = parseHttpProxyUri(url);
  if (parsed == null) return null;
  final formattedHost =
      parsed.host.contains(':') ? '[${parsed.host}]' : parsed.host;
  return 'PROXY $formattedHost:${parsed.port}';
}

void configureDioProxy(Dio dio, String? proxyUrl) {
  final directive = proxyDirectiveForUrl(proxyUrl);
  if (directive == null) return;
  dio.httpClientAdapter = IOHttpClientAdapter(
    createHttpClient: () {
      final client = HttpClient();
      client.findProxy = (_) => directive;
      return client;
    },
  );
}

/// 测试能否直接连上代理的 TCP 端口。
/// 返回 true 表示端口可连；false 表示无法连接、DNS 失败或地址无效。
Future<bool> testProxyConnection(
  String? proxyUrl, {
  Duration timeout = const Duration(seconds: 3),
}) async {
  final parsed = parseHttpProxyUri(proxyUrl);
  if (parsed == null) return false;
  Socket? socket;
  try {
    socket = await Socket.connect(
      parsed.host,
      parsed.port,
      timeout: timeout,
    );
    await socket.close();
    return true;
  } catch (_) {
    return false;
  } finally {
    socket?.destroy();
  }
}
