import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// 一次徒步页的临时进度：沿途已打卡标注点与走过留下的脚印。
class HikeSession {
  const HikeSession({
    required this.checkedMarkers,
    required this.breadcrumbs,
    required this.updatedAt,
    this.lastKm,
  });

  final List<int> checkedMarkers;

  /// 脚印坐标，每项为 `[lat, lng]`（GCJ-02）。
  final List<List<double>> breadcrumbs;
  final DateTime updatedAt;
  final int? lastKm;
}

/// 持久化徒步进度，应用被系统回收或用户暂时退出后可继续上次行程。
class HikeSessionStore {
  /// 超过该时长未活动的会话自动作废，避免隔天误恢复。
  static const Duration maxAge = Duration(hours: 24);

  static Future<void> _pending = Future.value();

  static String _keyFor(String href) =>
      'rb.hike.session.${base64Url.encode(utf8.encode(href))}';

  static Future<void> save(
    String href, {
    required List<int> checkedMarkers,
    required List<List<double>> breadcrumbs,
    int? lastKm,
    DateTime? now,
  }) {
    if (href.isEmpty) return Future.value();
    if (checkedMarkers.isEmpty && breadcrumbs.length < 2) {
      return clear(href);
    }
    final payload = jsonEncode({
      'checked': checkedMarkers,
      'crumbs': breadcrumbs,
      'lastKm': lastKm,
      'updatedAt': (now ?? DateTime.now()).millisecondsSinceEpoch,
    });
    final key = _keyFor(href);
    // 串行写入，避免高频更新时旧快照后完成覆盖新快照
    _pending = _pending.then((_) async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(key, payload);
      } catch (_) {}
    });
    return _pending;
  }

  static Future<HikeSession?> read(String href, {DateTime? now}) async {
    if (href.isEmpty) return null;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_keyFor(href));
      if (raw == null || raw.isEmpty) return null;
      final map = jsonDecode(raw);
      if (map is! Map) return null;
      final updatedMs = (map['updatedAt'] as num?)?.toInt();
      if (updatedMs == null) return null;
      final updatedAt = DateTime.fromMillisecondsSinceEpoch(updatedMs);
      final reference = now ?? DateTime.now();
      if (reference.difference(updatedAt) > maxAge) {
        await prefs.remove(_keyFor(href));
        return null;
      }
      final checked = <int>[];
      final rawChecked = map['checked'];
      if (rawChecked is List) {
        for (final v in rawChecked) {
          if (v is int && v >= 0) checked.add(v);
        }
      }
      final crumbs = <List<double>>[];
      final rawCrumbs = map['crumbs'];
      if (rawCrumbs is List) {
        for (final v in rawCrumbs) {
          if (v is List && v.length == 2) {
            final lat = (v[0] as num?)?.toDouble();
            final lng = (v[1] as num?)?.toDouble();
            if (lat != null &&
                lng != null &&
                lat.isFinite &&
                lng.isFinite &&
                lat.abs() <= 90 &&
                lng.abs() <= 180) {
              crumbs.add([lat, lng]);
            }
          }
        }
      }
      final lastKm = (map['lastKm'] as num?)?.toInt();
      return HikeSession(
        checkedMarkers: checked,
        breadcrumbs: crumbs,
        updatedAt: updatedAt,
        lastKm: lastKm,
      );
    } catch (_) {
      return null;
    }
  }

  static Future<void> clear(String href) {
    if (href.isEmpty) return Future.value();
    final key = _keyFor(href);
    _pending = _pending.then((_) async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove(key);
      } catch (_) {}
    });
    return _pending;
  }
}