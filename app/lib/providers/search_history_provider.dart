import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

class SearchHistoryNotifier extends StateNotifier<List<String>> {
  static const _historyKey = 'searchHistory';
  static const _maxCount = 30;

  final Completer<void> _ready = Completer<void>();

  Future<void> get ready => _ready.future;

  SearchHistoryNotifier() : super(const []) {
    load();
  }

  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_historyKey);
      if (!mounted) return;
      if (raw == null || raw.isEmpty) {
        state = const [];
      } else {
        try {
          final decoded = jsonDecode(raw) as List<dynamic>;
          state = decoded.whereType<String>().toList();
        } catch (_) {
          state = const [];
        }
      }
    } finally {
      if (!_ready.isCompleted) {
        _ready.complete();
      }
    }
  }

  Future<void> add(String query) async {
    await ready;
    final trimmed = query.trim();
    if (trimmed.isEmpty || !mounted) return;

    final updated = [...state];
    updated.remove(trimmed);
    updated.insert(0, trimmed);
    if (updated.length > _maxCount) {
      updated.removeLast();
    }
    state = updated;
    await _persist(updated);
  }

  Future<void> remove(String query) async {
    await ready;
    if (!mounted) return;
    final updated = state.where((q) => q != query).toList();
    if (updated.length == state.length) return;
    state = updated;
    await _persist(updated);
  }

  Future<void> clear() async {
    await ready;
    if (!mounted) return;
    state = const [];
    await _persist(const []);
  }

  Future<void> _persist(List<String> history) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_historyKey, jsonEncode(history));
  }
}

final searchHistoryProvider =
    StateNotifierProvider<SearchHistoryNotifier, List<String>>((ref) {
      return SearchHistoryNotifier();
    });
