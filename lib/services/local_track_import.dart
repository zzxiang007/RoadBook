import '../models/track_models.dart';
import '../utils/geo.dart';
import 'detail_cache.dart';
import 'favorites_store.dart';

/// 本地 GPX / KML 导入结果。
class LocalTrackResult {
  const LocalTrackResult.ok(this.summary, this.detail) : error = null;
  const LocalTrackResult.error(this.error)
      : summary = null,
        detail = null;

  final TrackSummary? summary;
  final TrackDetail? detail;
  final String? error;

  bool get ok => error == null;
}

/// 解析本地 GPX / KML 文件内容为本地轨迹（坐标统一转为高德 GCJ-02）。
///
/// 纯函数，便于测试；不发起任何网络请求。
LocalTrackResult parseLocalTrackFile({
  required String name,
  required String content,
}) {
  if (content.trim().isEmpty) {
    return const LocalTrackResult.error('文件内容为空');
  }
  final lowerName = name.toLowerCase();
  final looksKml = lowerName.endsWith('.kml') ||
      RegExp(r'<(?:[A-Za-z0-9_]+:)?kml[\s>]', caseSensitive: false).hasMatch(content);

  final segments = <List<TrackPoint>>[];
  final markers = <TrackMarker>[];
  if (looksKml) {
    _parseKml(content, segments, markers);
  } else {
    _parseGpx(content, segments, markers);
  }

  // 去掉不足 2 个点的碎段
  segments.removeWhere((s) => s.length < 2);
  final totalPoints = segments.fold<int>(0, (sum, s) => sum + s.length);
  if (totalPoints < 2) {
    return LocalTrackResult.error(
      looksKml ? 'KML 里没有可用的轨迹线（LineString）' : 'GPX 里没有可用的轨迹点',
    );
  }

  var title = name.trim();
  title = title.replaceAll(RegExp(r'\.(gpx|kml)$', caseSensitive: false), '');
  title = title.replaceAll(RegExp(r'[\x00-\x1F]'), '').trim();
  if (title.isEmpty) title = '本地轨迹';

  final id = _stableId('$name\u0000$content');
  final detail = TrackDetail(
    trackId: 'local_$id',
    title: title,
    segments: segments,
    markers: markers,
    // 本地文件没有需要额外补拉的模块
    markersLoaded: true,
    imagesLoaded: true,
  );
  final summary = TrackSummary(
    href: 'local://$id',
    title: title,
    typeLabel: '本地',
    cleanTitle: title,
    distanceKm: detail.distanceKm,
    ascentMeters: detail.ascentMeters,
    maxEle: detail.maxEle,
    publishDate: detail.startTimeMs == null
        ? null
        : () {
            final dt = DateTime.fromMillisecondsSinceEpoch(detail.startTimeMs!);
            return '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
          }(),
  );
  return LocalTrackResult.ok(summary, detail);
}

/// 解析并保存到离线详情缓存，同时确保出现在“我的收藏”里方便再次打开。
Future<LocalTrackResult> importLocalTrackFile({
  required String name,
  required String content,
}) async {
  final parsed = parseLocalTrackFile(name: name, content: content);
  if (!parsed.ok) return parsed;
  final summary = parsed.summary!;
  await DetailCache.saveAndWait(summary.href, parsed.detail!);
  if (!FavoritesStore.contains(summary.href)) {
    await FavoritesStore.toggle(summary);
  }
  return parsed;
}

// ---------------------------------------------------------------- GPX

final RegExp _gpxSegRe = RegExp(
  r'<(?:[A-Za-z0-9_]+:)?trkseg\b[^>]*>([\s\S]*?)</(?:[A-Za-z0-9_]+:)?trkseg>',
);

void _parseGpx(String content, List<List<TrackPoint>> segments, List<TrackMarker> markers) {
  final segMatches = _gpxSegRe.allMatches(content).toList();
  if (segMatches.isNotEmpty) {
    for (final m in segMatches) {
      final pts = _gpxPoints(m.group(1) ?? '', 'trkpt');
      if (pts.isNotEmpty) segments.add(pts);
    }
  }
  if (segments.isEmpty) {
    var pts = _gpxPoints(content, 'trkpt');
    if (pts.isEmpty) pts = _gpxPoints(content, 'rtept');
    if (pts.isNotEmpty) segments.add(pts);
  }

  final wptRe = RegExp(
    r'<(?:[A-Za-z0-9_]+:)?wpt\b([^>]*?)(?:/>|>([\s\S]*?)</(?:[A-Za-z0-9_]+:)?wpt>)',
  );
  for (final m in wptRe.allMatches(content)) {
    final attrs = m.group(1) ?? '';
    final body = m.group(2) ?? '';
    final lat = _attrDouble(attrs, 'lat');
    final lng = _attrDouble(attrs, 'lon');
    if (lat == null || lng == null || !_validLatLng(lat, lng)) continue;
    final g = wgs84ToGcj02(lat, lng);
    final name = _decodeXml(_tagText(body, 'name')).trim();
    final desc = _decodeXml(_tagText(body, 'desc')).trim();
    final ele = double.tryParse(_tagText(body, 'ele').trim());
    markers.add(TrackMarker(
      lat: g.latitude,
      lng: g.longitude,
      name: name.isEmpty ? (desc.isEmpty ? '标注点' : desc) : name,
      desc: desc.isEmpty ? null : desc,
      ele: ele,
    ));
  }
}

List<TrackPoint> _gpxPoints(String text, String tag) {
  final re = RegExp(
    '<(?:[A-Za-z0-9_]+:)?$tag\\b([^>]*?)(?:/>|>([\\s\\S]*?)</(?:[A-Za-z0-9_]+:)?$tag>)',
  );
  final out = <TrackPoint>[];
  for (final m in re.allMatches(text)) {
    final attrs = m.group(1) ?? '';
    final body = m.group(2) ?? '';
    final lat = _attrDouble(attrs, 'lat');
    final lng = _attrDouble(attrs, 'lon');
    if (lat == null || lng == null || !_validLatLng(lat, lng)) continue;
    final g = wgs84ToGcj02(lat, lng);
    final ele = double.tryParse(_tagText(body, 'ele').trim());
    final timeRaw = _tagText(body, 'time').trim();
    final timeMs = timeRaw.isEmpty ? null : DateTime.tryParse(timeRaw)?.millisecondsSinceEpoch;
    out.add(TrackPoint(lat: g.latitude, lng: g.longitude, ele: ele, timeMs: timeMs));
  }
  return out;
}

double? _attrDouble(String attrs, String name) {
  final m = RegExp('$name\\s*=\\s*["\']([^"\']+)["\']', caseSensitive: false).firstMatch(attrs);
  return m == null ? null : double.tryParse(m.group(1)!.trim());
}

// ---------------------------------------------------------------- KML

void _parseKml(String content, List<List<TrackPoint>> segments, List<TrackMarker> markers) {
  final placemarks = RegExp(r'<Placemark\b[^>]*>([\s\S]*?)</Placemark>').allMatches(content).toList();
  if (placemarks.isEmpty) {
    _parseKmlBlock(content, '', segments, markers);
    return;
  }
  for (final pm in placemarks) {
    _parseKmlBlock(pm.group(1) ?? '', '', segments, markers);
  }
}

void _parseKmlBlock(
  String block,
  String outerName,
  List<List<TrackPoint>> segments,
  List<TrackMarker> markers,
) {
  final rawName = _tagText(block, 'name');
  final name = _decodeXml(rawName).trim();
  final effectiveName = name.isNotEmpty ? name : outerName;

  final lineRe = RegExp(r'<LineString\b[^>]*>([\s\S]*?)</LineString>');
  for (final m in lineRe.allMatches(block)) {
    final coords = _tagText(m.group(1) ?? '', 'coordinates');
    final pts = _parseKmlCoords(coords);
    if (pts.length >= 2) segments.add(pts);
  }

  // 去除 LineString 后再找 Point，避免把轨迹线坐标误当标注点
  final withoutLines = block.replaceAll(
    RegExp(r'<LineString\b[^>]*>[\s\S]*?</LineString>'),
    '',
  );
  final pointRe = RegExp(r'<Point\b[^>]*>([\s\S]*?)</Point>');
  for (final m in pointRe.allMatches(withoutLines)) {
    final coords = _tagText(m.group(1) ?? '', 'coordinates');
    final pts = _parseKmlCoords(coords);
    if (pts.isEmpty) continue;
    final p = pts.first;
    markers.add(TrackMarker(
      lat: p.lat,
      lng: p.lng,
      name: effectiveName.isEmpty ? '标注点' : effectiveName,
      ele: p.ele,
    ));
  }
}

List<TrackPoint> _parseKmlCoords(String raw) {
  final text = raw
      .replaceAll('<![CDATA[', '')
      .replaceAll(']]>', '')
      .trim();
  if (text.isEmpty) return const [];
  final out = <TrackPoint>[];
  // KML 坐标格式：lng,lat[,alt]，元组之间以空白分隔
  for (final m in RegExp(r'[^\s]+').allMatches(text)) {
    final parts = m.group(0)!.split(',');
    if (parts.length < 2) continue;
    final lng = double.tryParse(parts[0].trim());
    final lat = double.tryParse(parts[1].trim());
    if (lat == null || lng == null || !_validLatLng(lat, lng)) continue;
    final ele = parts.length > 2 ? double.tryParse(parts[2].trim()) : null;
    final g = wgs84ToGcj02(lat, lng);
    out.add(TrackPoint(lat: g.latitude, lng: g.longitude, ele: ele));
  }
  return out;
}

// ---------------------------------------------------------------- 通用

bool _validLatLng(double lat, double lng) =>
    lat.isFinite && lng.isFinite && lat.abs() <= 90 && lng.abs() <= 180 && !(lat == 0 && lng == 0);

String _tagText(String text, String tag) {
  final m = RegExp(
    '<(?:[A-Za-z0-9_]+:)?$tag\\b[^>]*>([\\s\\S]*?)</(?:[A-Za-z0-9_]+:)?$tag>',
  ).firstMatch(text);
  return m?.group(1) ?? '';
}

String _decodeXml(String s) => s
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll('&apos;', "'")
    .replaceAll('&amp;', '&');

String _stableId(String s) {
  var h = 0x811c9dc5;
  for (final c in s.codeUnits) {
    h ^= c;
    h = (h * 0x01000193) & 0xFFFFFFFF;
  }
  return h.toRadixString(16).padLeft(8, '0');
}
