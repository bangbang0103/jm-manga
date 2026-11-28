import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../local/local_manga_store.dart';
import '../models/jm_account.dart';
import '../utils/account_secret_store.dart';
import '../utils/app_logger.dart';
import '../utils/secure_storage.dart';

final accountListProvider =
    StateNotifierProvider<AccountNotifier, List<JmAccount>>((ref) {
      return AccountNotifier();
    });

final currentAccountIdProvider =
    StateNotifierProvider<CurrentAccountIdNotifier, String?>((ref) {
      return CurrentAccountIdNotifier();
    });

final selectedAccountProvider = Provider<JmAccount?>((ref) {
  final accounts = ref.watch(accountListProvider);
  final id = ref.watch(currentAccountIdProvider);
  if (id == null) return null;
  try {
    return accounts.firstWhere((a) => a.id == id);
  } on StateError {
    return null;
  }
});

class AccountNotifier extends StateNotifier<List<JmAccount>> {
  static const _key = 'jm_accounts';

  late final Future<void> _loadFuture;

  AccountNotifier() : super([]) {
    _loadFuture = _load();
  }

  Future<void> _ensureLoaded() => _loadFuture;

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final json = prefs.getString(_key);
    if (json == null) return;

    final List<dynamic> list;
    try {
      list = jsonDecode(json) as List<dynamic>;
    } catch (e) {
      globalLogger.w(
        'Persisted account list is corrupted, clearing it',
        error: e,
      );
      await prefs.remove(_key);
      if (mounted) state = [];
      return;
    }

    final accounts = <JmAccount>[];
    for (final item in list) {
      try {
        final account = JmAccount.fromJson(item as Map<String, dynamic>);
        final readResult = await SecureStorage.readChecked(
          AccountSecretStore.passwordKey(account.id),
        );
        accounts.add(
          account.copyWith(
            password: readResult.ok ? readResult.value : null,
          ),
        );
      } catch (e) {
        globalLogger.w('Skipping corrupted account entry', error: e);
      }
    }
    if (mounted) {
      state = accounts;
    }
  }

  Future<void> _savePublicList(List<JmAccount> accounts) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _key,
      jsonEncode(accounts.map((a) => a.toPublicJson()).toList()),
    );
  }

  Future<void> addAccount(JmAccount account) async {
    await _ensureLoaded();
    final normalizedUsername = account.username?.trim();
    final normalizedAccount = account.isAnonymous
        ? account
        : account.copyWith(username: normalizedUsername);

    if (state.any(
      (a) =>
          !a.isAnonymous &&
          !normalizedAccount.isAnonymous &&
          a.username?.trim() == normalizedUsername,
    )) {
      throw Exception('Account already exists');
    }

    final updated = [...state, normalizedAccount];
    // 仅持久化新增账号的密码，避免重放读写影响其他账号。
    if (normalizedAccount.password != null &&
        normalizedAccount.password!.isNotEmpty) {
      await SecureStorage.write(
        AccountSecretStore.passwordKey(normalizedAccount.id),
        normalizedAccount.password,
      );
    }
    await _savePublicList(updated);
    if (mounted) {
      state = updated;
    }
  }

  Future<void> removeAccount(String id) async {
    await _ensureLoaded();
    final matches = state.where((a) => a.id == id);
    if (matches.isEmpty) return;
    final account = matches.first;
    final updated = state.where((a) => a.id != id).toList();
    await AccountSecretStore.clearAccountSecrets(account);
    final username = account.username?.trim();
    if (!account.isAnonymous && username != null && username.isNotEmpty) {
      try {
        await LocalMangaStore().clearOwnerData('jm:$username');
      } catch (_) {
        // 清理本地 SQLite 失败不应阻断删号流程。
      }
    }
    await _savePublicList(updated);
    if (mounted) {
      state = updated;
    }
  }
}

class CurrentAccountIdNotifier extends StateNotifier<String?> {
  static const _key = 'current_jm_account_id';

  late final Future<void> _loadFuture;

  CurrentAccountIdNotifier() : super(null) {
    _loadFuture = _load();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    state = prefs.getString(_key);
  }

  Future<void> select(String? id) async {
    await _loadFuture;
    final prefs = await SharedPreferences.getInstance();
    if (id == null) {
      await prefs.remove(_key);
    } else {
      await prefs.setString(_key, id);
    }
    if (mounted) {
      state = id;
    }
  }
}
