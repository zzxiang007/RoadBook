import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/track_models.dart';

/// 本地收藏（纯本地持久化，离线可用，不走两步路接口）。
class FavoritesStore {
  static const String _key = 'rb.favorites';

  /// 收藏列表变化通知（最新收藏排在最前）。
  static final ValueNotifier<List<TrackSummary>> changes =
      ValueNotifier<List<TrackSummary>>(const []);

  static Future<void>? _loadFuture;

  static List<TrackSummary> get items => changes.value;

  static bool contains(String href) =>
      changes.value.any((e) => e.href == href);

  static Future<void> load() => _loadFuture ??= _load();

  static Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! List) return;
      final list = <TrackSummary>[];
      for (final e in decoded) {
        if (e is! Map) continue;
        final s = TrackSummary.fromJson(Map<String, dynamic>.from(e));
        if (s.href.isEmpty) continue;
        list.add(s);
      }
      changes.value = List<TrackSummary>.unmodifiable(list);
    } catch (_) {}
  }

  /// 切换收藏状态，返回 true 表示已收藏。
  static Future<bool> toggle(TrackSummary item) async {
    await load();
    final list = List<TrackSummary>.from(changes.value);
    final idx = list.indexWhere((e) => e.href == item.href);
    final bool added;
    if (idx >= 0) {
      list.removeAt(idx);
      added = false;
    } else {
      list.insert(0, item);
      added = true;
    }
    changes.value = List<TrackSummary>.unmodifiable(list);
    await _persist(list);
    return added;
  }

  static Future<void> remove(String href) async {
    await load();
    final list = List<TrackSummary>.from(changes.value);
    final before = list.length;
    list.removeWhere((e) => e.href == href);
    if (list.length == before) return;
    changes.value = List<TrackSummary>.unmodifiable(list);
    await _persist(list);
  }

  static Future<void> _persist(List<TrackSummary> list) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _key,
        jsonEncode([for (final e in list) e.toJson()]),
      );
    } catch (_) {}
  }

  @visibleForTesting
  static void resetForTest() {
    _loadFuture = null;
    changes.value = const [];
  }
}
