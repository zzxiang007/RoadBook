import 'dart:convert';

import '../models/track_models.dart';
import '../utils/error_sanitizer.dart';

/// 接口返回体解析（纯 Dart，可放到后台 Isolate 执行，避免大 JSON 阻塞 UI 线程）。

bool looksBlockedPayload(Map<String, dynamic> data) {
  if (data['ok'] == true) return false;
  if (data['blocked'] == true) return true;
  final err = (data['error'] ?? '').toString();
  return err.contains('468') || err.contains('403');
}

List<TrackMarker> parseTrackMarkers(dynamic rawList) {
  final markers = <TrackMarker>[];
  if (rawList is! List) return markers;
  for (final raw in rawList) {
    if (raw is! Map) continue;
    final lat = (raw['lat'] as num?)?.toDouble();
    final lng = (raw['lng'] as num?)?.toDouble();
    if (lat == null || lng == null) continue;
    markers.add(TrackMarker(
      lat: lat,
      lng: lng,
      name: (raw['name'] ?? '标注点').toString(),
      desc: (raw['desc'] ?? '').toString().trim(),
      ele: (raw['ele'] as num?)?.toDouble(),
    ));
  }
  return markers;
}

List<String> parseTrackImages(dynamic rawList) {
  final images = <String>[];
  if (rawList is! List) return images;
  for (final v in rawList) {
    final u = v.toString().trim();
    if (u.isNotEmpty && !images.contains(u)) images.add(u);
  }
  return images;
}

String cleanTrackTitle(String raw) {
  var t = raw.trim();
  if (t.isEmpty) return '';
  for (final cut in ['-GPS导航轨迹下载', 'GPS导航轨迹下载', '|行程线路图']) {
    final i = t.indexOf(cut);
    if (i > 0) {
      t = t.substring(0, i);
      break;
    }
  }
  // 轨迹详情页标题形如“轨迹名-步行-轨迹-两步路”，去掉后面的站点/类型后缀
  t = t.replaceFirst(RegExp(r'-(步行|驾车|骑行|水上|飞行|其他|轨迹|两步路|GPS).*$'), '').trim();
  t = t.replaceAll(RegExp(r'[-_|]\s*两步路.*$'), '').trim();
  return t;
}

/// 轨迹详情接口返回的解析结果（纯数据，可跨 Isolate 传递）。
class TrackApiParse {
  const TrackApiParse({
    this.ok = false,
    this.blocked = false,
    this.needLogin = false,
    this.rateLimited = false,
    this.error,
    this.detail,
  });

  final bool ok;
  final bool blocked;
  final bool needLogin;
  final bool rateLimited;
  final String? error;
  final TrackDetail? detail;
}

/// 解析轨迹详情接口返回的 JSON 字符串（含轨迹点构建与统计计算）。
TrackApiParse parseTrackApiPayload(String raw, String fallbackTitle) {
  dynamic decoded;
  try {
    decoded = jsonDecode(raw);
  } catch (_) {
    return const TrackApiParse(error: '轨迹加载失败，请稍后重试');
  }
  if (decoded is! Map) return const TrackApiParse(error: '轨迹加载失败，请稍后重试');
  final data = Map<String, dynamic>.from(decoded);
  if (data['ok'] != true) {
    final blocked = looksBlockedPayload(data);
    final needLogin = blocked || data['needLogin'] == true;
    final rateLimited = data['rateLimited'] == true;
    String? error;
    if (rateLimited) {
      error = '访问过于频繁，请稍后重试';
    } else if (!needLogin) {
      error = sanitizeError(data['error'], fallback: '轨迹加载失败，请稍后重试');
    }
    return TrackApiParse(
      blocked: blocked,
      needLogin: needLogin,
      rateLimited: rateLimited,
      error: error,
    );
  }

  final segments = <List<TrackPoint>>[];
  final rawSegs = (data['segments'] as List?) ?? const [];
  for (final rawSeg in rawSegs) {
    if (rawSeg is! List) continue;
    final seg = <TrackPoint>[];
    for (final rawPoint in rawSeg) {
      if (rawPoint is! List || rawPoint.length < 2) continue;
      final lat = (rawPoint[0] as num?)?.toDouble();
      final lng = (rawPoint[1] as num?)?.toDouble();
      if (lat == null || lng == null) continue;
      seg.add(TrackPoint(
        lat: lat,
        lng: lng,
        ele: rawPoint.length > 2 ? (rawPoint[2] as num?)?.toDouble() : null,
        timeMs: rawPoint.length > 3 ? (rawPoint[3] as num?)?.toInt() : null,
        speed: rawPoint.length > 4 ? (rawPoint[4] as num?)?.toDouble() : null,
      ));
    }
    if (seg.isNotEmpty) segments.add(seg);
  }
  if (segments.isEmpty) {
    return const TrackApiParse(error: '该轨迹没有可用的轨迹点（可能已删除或设为私有）。');
  }

  final markers = parseTrackMarkers(data['markers']);
  final pageTitle = (data['title'] ?? '').toString();
  final cleaned = cleanTrackTitle(pageTitle);
  final title = cleaned.isNotEmpty ? cleaned : fallbackTitle;
  final images = parseTrackImages(data['images']);

  // 核心接口只取轨迹点，附属模块由 fetchTrackExtras 在首屏展示后补拉
  final detail = TrackDetail(
    trackId: (data['trackId'] ?? '').toString(),
    title: title,
    segments: segments,
    markers: markers,
    images: images,
    markersLoaded: false,
    imagesLoaded: false,
  );
  // 提前初始化懒加载字段，确保跨 Isolate 传递时状态完整
  detail.flatPoints;
  return TrackApiParse(ok: true, detail: detail);
}

/// 附近轨迹接口返回的解析结果（纯数据，可跨 Isolate 传递）。
class NearbyApiParse {
  const NearbyApiParse({
    this.ok = false,
    this.blocked = false,
    this.needLogin = false,
    this.error,
    this.items = const [],
    this.hasMore = false,
  });

  final bool ok;
  final bool blocked;
  final bool needLogin;
  final String? error;
  final List<NearbyTrack> items;
  final bool hasMore;
}

/// 解析附近轨迹接口返回的 JSON 字符串（含每条轨迹的折线点构建）。
NearbyApiParse parseNearbyApiPayload(String raw) {
  dynamic decoded;
  try {
    decoded = jsonDecode(raw);
  } catch (_) {
    return const NearbyApiParse(error: '附近轨迹加载失败，请稍后重试');
  }
  if (decoded is! Map) return const NearbyApiParse(error: '附近轨迹加载失败，请稍后重试');
  final data = Map<String, dynamic>.from(decoded);
  final blocked = looksBlockedPayload(data);
  if (blocked || data['needLogin'] == true) {
    return NearbyApiParse(blocked: blocked, needLogin: true);
  }
  if (data['ok'] != true) {
    return NearbyApiParse(
      error: sanitizeError(data['error'], fallback: '附近轨迹加载失败，请稍后重试'),
    );
  }

  final items = <NearbyTrack>[];
  for (final raw in (data['items'] as List?) ?? const []) {
    if (raw is! Map) continue;
    final paths = <List<TrackPoint>>[];
    for (final rawPath in (raw['paths'] as List?) ?? const []) {
      if (rawPath is! List) continue;
      final path = <TrackPoint>[];
      for (final p in rawPath) {
        if (p is! List || p.length < 2) continue;
        final la = (p[0] as num?)?.toDouble();
        final ln = (p[1] as num?)?.toDouble();
        if (la == null || ln == null) continue;
        path.add(TrackPoint(lat: la, lng: ln));
      }
      if (path.length > 1) paths.add(path);
    }
    items.add(NearbyTrack(
      id: (raw['id'] ?? '').toString(),
      title: (raw['title'] ?? '未命名轨迹').toString(),
      distanceKm: (raw['distanceKm'] as num?)?.toDouble(),
      distanceFromPointKm: (raw['distanceFromPointKm'] as num?)?.toDouble(),
      ascentMeters: (raw['ascentMeters'] as num?)?.toDouble(),
      maxEle: (raw['maxEle'] as num?)?.toDouble(),
      paths: paths,
      publishDate: (raw['publishDate']?.toString() ?? '').isEmpty
          ? null
          : raw['publishDate'].toString(),
      downloads: (raw['downloads'] as num?)?.toInt(),
    ));
  }
  return NearbyApiParse(ok: true, items: items, hasMore: data['hasMore'] == true);
}

/// 解析后补轨迹线任务返回的单条轨迹折线（`[[lat,lng],...]` 分段）；无效返回 null。
List<List<TrackPoint>>? parseNearbyPathsPayload(dynamic raw) {
  if (raw is! List) return null;
  final paths = <List<TrackPoint>>[];
  for (final rawPath in raw) {
    if (rawPath is! List) continue;
    final path = <TrackPoint>[];
    for (final p in rawPath) {
      if (p is! List || p.length < 2) continue;
      if (p[0] is! num || p[1] is! num) continue;
      final la = (p[0] as num).toDouble();
      final ln = (p[1] as num).toDouble();
      path.add(TrackPoint(lat: la, lng: ln));
    }
    if (path.length > 1) paths.add(path);
  }
  return paths.isEmpty ? null : paths;
}
