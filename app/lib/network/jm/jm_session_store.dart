import 'dart:convert';

import '../../utils/secure_storage.dart';

class JmSessionStore {
  const JmSessionStore();

  static String _normalize(String username) => username.trim();

  static String _key(String username) =>
      'jm_session_cookies_${_normalize(username)}';

  static String _jwtKey(String username) =>
      'jm_session_jwt_${_normalize(username)}';

  Future<Map<String, String>> readCookies(String username) async {
    final normalized = _normalize(username);
    if (normalized.isEmpty) return const {};
    final raw = await SecureStorage.read(_key(normalized));
    if (raw == null || raw.isEmpty) return const {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const {};
      return decoded.map(
        (key, value) => MapEntry(key.toString(), value.toString()),
      );
    } catch (_) {
      return const {};
    }
  }

  Future<void> writeCookies(
    String username,
    Map<String, String> cookies,
  ) async {
    final normalized = _normalize(username);
    if (normalized.isEmpty) return;
    await SecureStorage.write(_key(normalized), jsonEncode(cookies));
  }

  Future<void> deleteCookies(String username) async {
    final normalized = _normalize(username);
    if (normalized.isEmpty) return;
    await SecureStorage.delete(_key(normalized));
  }

  Future<String?> readJwtToken(String username) async {
    final normalized = _normalize(username);
    if (normalized.isEmpty) return null;
    final raw = await SecureStorage.read(_jwtKey(normalized));
    if (raw == null || raw.isEmpty) return null;
    return raw;
  }

  Future<void> writeJwtToken(String username, String token) async {
    final normalized = _normalize(username);
    if (normalized.isEmpty) return;
    if (token.isEmpty) {
      await deleteJwtToken(normalized);
      return;
    }
    await SecureStorage.write(_jwtKey(normalized), token);
  }

  Future<void> deleteJwtToken(String username) async {
    final normalized = _normalize(username);
    if (normalized.isEmpty) return;
    await SecureStorage.delete(_jwtKey(normalized));
  }
}
