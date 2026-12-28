import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 全局步行节奏：日落倒推、预计到达与撤回耗时共用同一套保守估算。
enum HikingPace { relaxed, standard, brisk }

extension HikingPaceInfo on HikingPace {
  String get label => switch (this) {
    HikingPace.relaxed => '从容',
    HikingPace.standard => '标准',
    HikingPace.brisk => '快',
  };

  double get speedKmh => switch (this) {
    HikingPace.relaxed => 2.5,
    HikingPace.standard => 3.0,
    HikingPace.brisk => 4.0,
  };

  String get speedLabel {
    final s = speedKmh;
    return '${s == s.roundToDouble() ? s.toStringAsFixed(0) : s.toStringAsFixed(1)} km/h';
  }

  String get storageKey => name;
}

class PaceSettings {
  static const String _key = 'rb.hike.pace';

  static final ValueNotifier<HikingPace> pace = ValueNotifier(
    HikingPace.standard,
  );

  static Future<void>? _loadFuture;

  static double get speedKmh => pace.value.speedKmh;

  static Future<void> load() => _loadFuture ??= _load();

  static Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      for (final p in HikingPace.values) {
        if (p.storageKey == raw) {
          pace.value = p;
          return;
        }
      }
    } catch (_) {}
  }

  static Future<void> set(HikingPace next) async {
    if (pace.value == next) return;
    pace.value = next;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key, next.storageKey);
    } catch (_) {}
  }

  @visibleForTesting
  static void resetForTest() {
    _loadFuture = null;
    pace.value = HikingPace.standard;
  }
}