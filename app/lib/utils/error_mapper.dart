import 'dart:io';

import 'package:dio/dio.dart';

import '../network/jm/jm_client.dart';
import '../l10n/app_localizations.dart';
import 'app_logger.dart';

/// 把异常映射为用户友好的本地化文案。
///
/// 详细异常会被记录到日志，返回的字符串只用于 UI 展示。
String mapErrorToUserMessage(Object error, AppLocalizations l10n) {
  if (error is DioException) {
    switch (error.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
      case DioExceptionType.connectionError:
      case DioExceptionType.badCertificate:
        return l10n.errorNetworkUnavailable;
      case DioExceptionType.badResponse:
        final statusCode = error.response?.statusCode;
        if (statusCode == 401) {
          return l10n.errorLoginExpired;
        }
        return l10n.errorServerResponse;
      case DioExceptionType.cancel:
        return l10n.errorGeneric;
      case DioExceptionType.unknown:
        final inner = error.error;
        if (inner is SocketException ||
            inner is HttpException ||
            inner is HandshakeException) {
          return l10n.errorNetworkUnavailable;
        }
        break;
    }
  }

  if (error is SocketException ||
      error is HttpException ||
      error is HandshakeException) {
    return l10n.errorNetworkUnavailable;
  }

  if (error is FormatException) {
    return l10n.errorLocalDataCorrupted;
  }

  if (error is JmNotFoundException) {
    return l10n.errorContentNotFound;
  }

  if (error is JmApiException) {
    if (error.isLoginRequired) {
      return l10n.errorLoginExpired;
    }
    return l10n.errorServerResponse;
  }

  // 兜底：记录未知异常类型，不在 UI 或持久化日志中暴露敏感原始内容。
  globalLogger.w('Unhandled UI error: ${error.runtimeType}');
  return l10n.errorGeneric;
}
