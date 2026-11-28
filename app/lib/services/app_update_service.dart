import 'package:dio/dio.dart';

import '../models/app_update_info.dart';
import '../utils/proxy_config.dart';

/// Fetches the latest release information from GitHub Releases API.
class AppUpdateService {
  final Dio _dio;
  final bool _ownsDio;
  final String repoOwner;
  final String repoName;
  final String? proxyUrl;

  AppUpdateService({
    Dio? dio,
    this.repoOwner = 'bangbang0103',
    this.repoName = 'jm-manga',
    this.proxyUrl,
  }) : _dio = dio ?? Dio(),
       _ownsDio = dio == null {
    _dio.options = _dio.options.copyWith(
      baseUrl: 'https://api.github.com',
      connectTimeout: const Duration(seconds: 8),
      sendTimeout: const Duration(seconds: 8),
      receiveTimeout: const Duration(seconds: 15),
      headers: {
        ..._dio.options.headers,
        'Accept': 'application/vnd.github+json',
        'User-Agent': 'jm-manga-app',
      },
    );
    configureDioProxy(_dio, proxyUrl);
  }

  void close() {
    if (_ownsDio) {
      _dio.close();
    }
  }

  /// Returns the latest release from `releases/latest`.
  ///
  /// Throws if the response is invalid or the request fails.
  Future<AppUpdateInfo> fetchLatestRelease() async {
    final response = await _dio.get<Map<String, dynamic>>(
      '/repos/$repoOwner/$repoName/releases/latest',
    );

    if (response.statusCode != 200 || response.data == null) {
      throw Exception('Failed to fetch latest release: ${response.statusCode}');
    }

    final data = response.data!;
    final tagName = data['tag_name'];
    final htmlUrl = data['html_url'];

    if (tagName is! String ||
        tagName.isEmpty ||
        htmlUrl is! String ||
        htmlUrl.isEmpty) {
      throw const FormatException(
        'Invalid release response: missing tag_name or html_url',
      );
    }

    final parsedUrl = Uri.tryParse(htmlUrl);
    if (parsedUrl == null ||
        parsedUrl.scheme.toLowerCase() != 'https' ||
        parsedUrl.host.isEmpty) {
      throw const FormatException('Invalid release URL');
    }

    final body = data['body'];
    final publishedAtRaw = data['published_at'];

    return AppUpdateInfo(
      version: tagName,
      releaseNotes: body is String ? body : '',
      releaseUrl: htmlUrl,
      publishedAt: publishedAtRaw is String
          ? DateTime.tryParse(publishedAtRaw)
          : null,
    );
  }
}
