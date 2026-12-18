import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/track_models.dart';

/// 记录当前浏览的轨迹详情：应用在后台被系统回收后重新打开时，
/// 可以回到原来的轨迹详情页，而不是掉回首页。
class SessionStore {
  static const String _detailKey = 'rb.session.detail';

  static Future<void> saveDetail(TrackSummary summary) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_detailKey, jsonEncode(summary.toJson()));
    } catch (_) {}
  }

  static Future<TrackSummary?> readDetail() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_detailKey);
      if (raw == null || raw.isEmpty) return null;
      final map = jsonDecode(raw);
      if (map is! Map) return null;
      final summary = TrackSummary.fromJson(Map<String, dynamic>.from(map));
      if (summary.href.isEmpty) return null;
      return summary;
    } catch (_) {
      return null;
    }
  }

  static Future<void> clearDetail() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_detailKey);
    } catch (_) {}
  }
}
