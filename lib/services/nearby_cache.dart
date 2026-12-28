import 'dart:convert';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/track_models.dart';
import '../utils/geo.dart';
import 'file_json_store.dart';

/// 大 JSON 超过该长度时放到后台 Isolate 解析，避免阻塞 UI 线程。
const int _isolateThreshold = 65536;

/// 解析一条附近缓存载荷（纯函数，可跨 Isolate 调用）。
({List<NearbyTrack> items, bool hasMore})? decodeNearbyCachePayload(String raw) {
  try {
    final map = jsonDecode(raw);
    if (map is! Map) return null;
    final legacy = map['v'] != 2;
    final items = <NearbyTrack>[];
    for (final t in (map['items'] as List?) ?? const []) {
      final parsed = _nearbyTrackFromJson(t);
      if (parsed != null) {
        items.add(legacy ? _migrateLegacyTrack(parsed) : parsed);
      }
    }
    if (items.isEmpty) return null;
    return (items: items, hasMore: map['hasMore'] == true);
  } catch (_) {
    return null;
  }
}

/// 路网页选点结果的本地缓存：无网/弱网时先显示上次查到的轨迹。
/// 按 0.01° 网格（约 1 km）归档，最多保留 8 个点位。
///
/// 大载荷落文件（[FileJsonStore]），SharedPreferences 只保留一条指向最近点位的轻量元数据。
class NearbyCache {
  NearbyCache._();

  static const String _prefix = 'rb.nearby.v1.';
  static const String _keysKey = 'rb.nearby.v1.keys';
  static const String _lastKey = 'rb.nearby.v1.last';
  static const int _maxEntries = 8;

  static final FileJsonStore _store = FileJsonStore('nearby_cache', maxEntries: _maxEntries);

  static String _key(double lat, double lng) =>
      '${lat.toStringAsFixed(2)}_${lng.toStringAsFixed(2)}';

  @visibleForTesting
  static void resetForTest() => _store.resetForTest();

  /// 最近一次成功加载的附近轨迹（含查询点）：进入路网页先秒开，再等定位/网络刷新。
  static Future<({double lat, double lng, List<NearbyTrack> items, bool hasMore})?>
      readLast() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_lastKey);
      if (raw == null) return null;
      final meta = jsonDecode(raw);
      if (meta is! Map) return null;
      final lat = (meta['lat'] as num?)?.toDouble();
      final lng = (meta['lng'] as num?)?.toDouble();
      final key = meta['key']?.toString();
      if (lat == null || lng == null || key == null) return null;
      final payload = await _readPayload(key);
      if (payload == null) return null;
      return (lat: lat, lng: lng, items: payload.items, hasMore: payload.hasMore);
    } catch (_) {
      return null;
    }
  }

  static Future<({List<NearbyTrack> items, bool hasMore})?> read(
    double lat,
    double lng,
  ) =>
      _readPayload(_key(lat, lng));

  static Future<void> save(
    double lat,
    double lng,
    List<NearbyTrack> items,
    bool hasMore,
  ) async {
    if (items.isEmpty) return;
    try {
      final key = _key(lat, lng);
      final payload = jsonEncode({
        'v': 2,
        'at': DateTime.now().millisecondsSinceEpoch,
        'hasMore': hasMore,
        'items': [for (final t in items) _trackToJson(t)],
      });
      await _store.write(key, payload);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _lastKey,
        jsonEncode({'lat': lat, 'lng': lng, 'key': key}),
      );
    } catch (_) {}
  }

  /// 一次性把旧版 SharedPreferences 里的点位载荷迁入文件并清理。
  static Future<void> migrateLegacyPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final keys = prefs.getStringList(_keysKey) ?? const <String>[];
      for (final key in keys) {
        final legacyKey = '$_prefix$key';
        final raw = prefs.getString(legacyKey);
        if (raw != null) await _store.write(key, raw, at: _atOf(raw));
        await prefs.remove(legacyKey);
      }
      if (keys.isNotEmpty) await prefs.remove(_keysKey);
    } catch (_) {}
  }

  static Future<({List<NearbyTrack> items, bool hasMore})?> _readPayload(String key) async {
    try {
      String? raw;
      final hit = await _store.read(key);
      if (hit != null) {
        raw = hit.value;
      } else {
        raw = await _migrateLegacy(key);
      }
      if (raw == null) return null;
      if (raw.length >= _isolateThreshold) {
        final payload = raw;
        return await Isolate.run(() => decodeNearbyCachePayload(payload));
      }
      return decodeNearbyCachePayload(raw);
    } catch (_) {
      return null;
    }
  }

  /// 旧版 SharedPreferences 里的点位载荷：读到后迁入文件并清理旧 key。
  static Future<String?> _migrateLegacy(String key) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final legacyKey = '$_prefix$key';
      final raw = prefs.getString(legacyKey);
      if (raw == null) return null;
      await _store.write(key, raw, at: _atOf(raw));
      await prefs.remove(legacyKey);
      final keys = prefs.getStringList(_keysKey);
      if (keys != null && keys.remove(key)) await prefs.setStringList(_keysKey, keys);
      return raw;
    } catch (_) {
      return null;
    }
  }

  static int _atOf(String raw) {
    try {
      final m = jsonDecode(raw);
      if (m is Map && m['at'] is num) return (m['at'] as num).toInt();
    } catch (_) {}
    return DateTime.now().millisecondsSinceEpoch;
  }

  static Map<String, dynamic> _trackToJson(NearbyTrack t) => {
        'id': t.id,
        'title': t.title,
        if (t.distanceKm != null) 'distanceKm': t.distanceKm,
        if (t.distanceFromPointKm != null)
          'distanceFromPointKm': t.distanceFromPointKm,
        if (t.ascentMeters != null) 'ascentMeters': t.ascentMeters,
        if (t.maxEle != null) 'maxEle': t.maxEle,
        if (t.publishDate != null) 'publishDate': t.publishDate,
        if (t.downloads != null) 'downloads': t.downloads,
        if (t.summary != null) 'summary': t.summary!.toJson(),
        'paths': [
          for (final seg in t.paths)
            [
              for (final p in seg) [p.lat, p.lng, p.ele, p.timeMs, p.speed],
            ],
        ],
      };
}

/// 旧版附近缓存（v1）的轨迹线是两步路 WGS-84，转 GCJ-02 并丢弃按旧坐标算的距离。
NearbyTrack _migrateLegacyTrack(NearbyTrack t) => NearbyTrack(
  id: t.id,
  title: t.title,
  distanceKm: t.distanceKm,
  ascentMeters: t.ascentMeters,
  maxEle: t.maxEle,
  paths: [
    for (final seg in t.paths) [for (final p in seg) _pointWgsToGcj(p)],
  ],
  publishDate: t.publishDate,
  downloads: t.downloads,
  summary: t.summary,
);

TrackPoint _pointWgsToGcj(TrackPoint p) {
  final g = wgs84ToGcj02(p.lat, p.lng);
  return TrackPoint(
    lat: g.latitude,
    lng: g.longitude,
    ele: p.ele,
    timeMs: p.timeMs,
    speed: p.speed,
  );
}

NearbyTrack? _nearbyTrackFromJson(dynamic raw) {
  if (raw is! Map) return null;
  try {
    final paths = <List<TrackPoint>>[];
    for (final rawSeg in (raw['paths'] as List?) ?? const []) {
      if (rawSeg is! List) continue;
      final seg = <TrackPoint>[];
      for (final rawPt in rawSeg) {
        if (rawPt is! List || rawPt.length < 2) continue;
        final lat = (rawPt[0] as num?)?.toDouble();
        final lng = (rawPt[1] as num?)?.toDouble();
        if (lat == null || lng == null) continue;
        seg.add(TrackPoint(
          lat: lat,
          lng: lng,
          ele: rawPt.length > 2 ? (rawPt[2] as num?)?.toDouble() : null,
          timeMs: rawPt.length > 3 ? (rawPt[3] as num?)?.toInt() : null,
          speed: rawPt.length > 4 ? (rawPt[4] as num?)?.toDouble() : null,
        ));
      }
      if (seg.isNotEmpty) paths.add(seg);
    }
    final rawSummary = raw['summary'];
    return NearbyTrack(
      id: (raw['id'] ?? '').toString(),
      title: (raw['title'] ?? '').toString(),
      distanceKm: (raw['distanceKm'] as num?)?.toDouble(),
      distanceFromPointKm: (raw['distanceFromPointKm'] as num?)?.toDouble(),
      ascentMeters: (raw['ascentMeters'] as num?)?.toDouble(),
      maxEle: (raw['maxEle'] as num?)?.toDouble(),
      paths: paths,
      publishDate: raw['publishDate']?.toString(),
      downloads: (raw['downloads'] as num?)?.toInt(),
      summary: rawSummary is Map
          ? TrackSummary.fromJson(Map<String, dynamic>.from(rawSummary))
          : null,
    );
  } catch (_) {
    return null;
  }
}