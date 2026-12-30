import 'dart:math' as math;

import 'package:latlong2/latlong.dart';

import '../models/track_models.dart';

/// 把 GPS 的 WGS-84 坐标转换为 GCJ-02（高德底图所用坐标系）。
/// 不做转换会在高德底图上产生约 300~600 米的偏移。
LatLng wgs84ToGcj02(double lat, double lng) {
  if (_outOfChina(lat, lng)) return LatLng(lat, lng);
  final dLat = _transformLat(lng - 105.0, lat - 35.0);
  final dLng = _transformLng(lng - 105.0, lat - 35.0);
  final radLat = lat / 180.0 * math.pi;
  var magic = math.sin(radLat);
  magic = 1 - _ee * magic * magic;
  final sqrtMagic = math.sqrt(magic);
  final mgLat = lat + (dLat * 180.0) / ((_a * (1 - _ee)) / (magic * sqrtMagic) * math.pi);
  final mgLng = lng + (dLng * 180.0) / (_a / sqrtMagic * math.cos(radLat) * math.pi);
  return LatLng(mgLat, mgLng);
}

/// GCJ-02 → WGS-84（GPX 等标准格式使用 WGS-84）。
/// 迭代反算，几步即可收敛到厘米级。
LatLng gcj02ToWgs84(double lat, double lng) {
  if (_outOfChina(lat, lng)) return LatLng(lat, lng);
  var wLat = lat;
  var wLng = lng;
  for (var i = 0; i < 3; i++) {
    final g = wgs84ToGcj02(wLat, wLng);
    wLat -= g.latitude - lat;
    wLng -= g.longitude - lng;
  }
  return LatLng(wLat, wLng);
}

/// 整条轨迹（点、标注点）WGS-84 → GCJ-02。
TrackDetail trackDetailWgs84ToGcj02(TrackDetail detail) => TrackDetail(
  trackId: detail.trackId,
  title: detail.title,
  segments: [
    for (final seg in detail.segments)
      [for (final p in seg) _trackPointWgs84ToGcj02(p)],
  ],
  markers: [
    for (final m in detail.markers) _trackMarkerWgs84ToGcj02(m),
  ],
  images: detail.images,
  markersLoaded: detail.markersLoaded,
  imagesLoaded: detail.imagesLoaded,
  meta: detail.meta,
);

TrackPoint _trackPointWgs84ToGcj02(TrackPoint p) {
  final g = wgs84ToGcj02(p.lat, p.lng);
  return TrackPoint(
    lat: g.latitude,
    lng: g.longitude,
    ele: p.ele,
    timeMs: p.timeMs,
    speed: p.speed,
  );
}

TrackMarker _trackMarkerWgs84ToGcj02(TrackMarker m) {
  final g = wgs84ToGcj02(m.lat, m.lng);
  return TrackMarker(
    lat: g.latitude,
    lng: g.longitude,
    name: m.name,
    desc: m.desc,
    ele: m.ele,
    photos: m.photos,
  );
}

const double _a = 6378245.0;
const double _ee = 0.00669342162296594323;

bool _outOfChina(double lat, double lng) =>
    lng < 73.66 || lng > 135.05 || lat < 3.86 || lat > 53.55;

double _transformLat(double x, double y) {
  var ret = -100.0 + 2.0 * x + 3.0 * y + 0.2 * y * y + 0.1 * x * y +
      0.2 * math.sqrt(x.abs());
  ret += (20.0 * math.sin(6.0 * x * math.pi) + 20.0 * math.sin(2.0 * x * math.pi)) * 2.0 / 3.0;
  ret += (20.0 * math.sin(y * math.pi) + 40.0 * math.sin(y / 3.0 * math.pi)) * 2.0 / 3.0;
  ret += (160.0 * math.sin(y / 12.0 * math.pi) + 320 * math.sin(y * math.pi / 30.0)) * 2.0 / 3.0;
  return ret;
}

double _transformLng(double x, double y) {
  var ret = 300.0 + x + 2.0 * y + 0.1 * x * x + 0.1 * x * y +
      0.1 * math.sqrt(x.abs());
  ret += (20.0 * math.sin(6.0 * x * math.pi) + 20.0 * math.sin(2.0 * x * math.pi)) * 2.0 / 3.0;
  ret += (20.0 * math.sin(x * math.pi) + 40.0 * math.sin(x / 3.0 * math.pi)) * 2.0 / 3.0;
  ret += (150.0 * math.sin(x / 12.0 * math.pi) + 300.0 * math.sin(x / 30.0 * math.pi)) * 2.0 / 3.0;
  return ret;
}

/// 我在轨迹上的位置投影结果。
class TrackProjection {
  const TrackProjection({
    required this.point,
    required this.distanceFromStart,
    required this.distanceToEnd,
    required this.offsetMeters,
    required this.progress,
  });

  /// 轨迹上离我最近的点（GCJ-02，可直接画到高德底图）。
  final TrackPoint point;

  /// 从轨迹起点沿轨迹到该点的累计距离（米）—— 即“我已经走了多远”。
  final double distanceFromStart;

  /// 从该点到轨迹终点的剩余距离（米）。
  final double distanceToEnd;

  /// 我的真实位置与最近轨迹点的直线距离（米）—— 偏离轨迹多远。
  final double offsetMeters;

  /// 全程进度 0~1。
  final double progress;
}

// ---------------------------------------------------------------- 累计距离缓存
// 同一轨迹在拖动剖面图 / 定位更新时会被反复查询；累计距离只算一次，
// 后续取点用二分查找，避免每帧对几千个点做三角函数运算。

final Expando<List<double>> _cumulativeCache = Expando<List<double>>('rb.cum');

const double _earthRadius = 6371000.0;

double _haversine(double lat1, double lng1, double lat2, double lng2) {
  final rad = math.pi / 180.0;
  final dLat = (lat2 - lat1) * rad;
  final dLng = (lng2 - lng1) * rad;
  final h = math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(lat1 * rad) * math.cos(lat2 * rad) *
          math.sin(dLng / 2) * math.sin(dLng / 2);
  return 2 * _earthRadius * math.atan2(math.sqrt(h), math.sqrt(1 - h));
}

/// 两点间球面距离（米）。
double distanceMetersBetween(LatLng a, LatLng b) =>
    _haversine(a.latitude, a.longitude, b.latitude, b.longitude);

/// 返回每个点的累计距离数组（首元素 0）。按 points 列表身份缓存。
List<double> _cumulative(List<TrackPoint> points) {
  final cached = _cumulativeCache[points];
  if (cached != null && cached.length == points.length) return cached;
  final cum = List<double>.filled(points.length, 0);
  var total = 0.0;
  for (var i = 1; i < points.length; i++) {
    final a = points[i - 1];
    final b = points[i];
    total += _haversine(a.lat, a.lng, b.lat, b.lng);
    cum[i] = total;
  }
  _cumulativeCache[points] = cum;
  return cum;
}

/// 轨迹总长度（米）。重复调用直接命中缓存。
double trackDistanceMeters(List<TrackPoint> points) {
  if (points.length < 2) return 0;
  return _cumulative(points).last;
}

/// 把我的位置投影到轨迹折线上，计算我在轨迹哪里、已走多远。
///
/// [myLat]/[myLng] 必须是 GCJ-02 坐标（调用方先用 wgs84ToGcj02 转换）。
/// [hintAlong] 为上次投影的累计距离：先只扫其附近 ±60 个点，偏远时退回全量扫描。
TrackProjection? projectToTrack({
  required List<TrackPoint> points,
  required double myLat,
  required double myLng,
  double? hintAlong,
}) {
  if (points.length < 2) return null;
  final cum = _cumulative(points);
  final total = cum.last;
  if (total <= 0) return null;

  const rad = math.pi / 180.0;
  // 以我的位置为原点做局部平面近似，避免逐段 haversine（三角函数）；
  // 仅最后对最近点算一次真实球面距离。
  final cosMy = math.cos(myLat * rad);

  ({double dist2, double along, double lat, double lng, double? ele}) scan(
    int from,
    int to,
  ) {
    var bestDist2 = double.infinity;
    var bestAlong = 0.0;
    var bestLat = points.first.lat;
    var bestLng = points.first.lng;
    double? bestEle = points.first.ele;
    for (var i = from; i <= to; i++) {
      final a = points[i - 1];
      final b = points[i];
      final dxMeters = (b.lng - a.lng) * rad * _earthRadius * cosMy;
      final dyMeters = (b.lat - a.lat) * rad * _earthRadius;
      final pxMeters = (myLng - a.lng) * rad * _earthRadius * cosMy;
      final pyMeters = (myLat - a.lat) * rad * _earthRadius;
      final len2 = dxMeters * dxMeters + dyMeters * dyMeters;
      var t = 0.0;
      if (len2 > 0) {
        t = ((pxMeters * dxMeters + pyMeters * dyMeters) / len2).clamp(0.0, 1.0);
      }
      final ex = pxMeters - dxMeters * t;
      final ey = pyMeters - dyMeters * t;
      final d2 = ex * ex + ey * ey;
      if (d2 < bestDist2) {
        bestDist2 = d2;
        bestAlong = cum[i - 1] + (cum[i] - cum[i - 1]) * t;
        bestLat = a.lat + (b.lat - a.lat) * t;
        bestLng = a.lng + (b.lng - a.lng) * t;
        bestEle = t < 0.5 ? a.ele : b.ele;
      }
    }
    return (dist2: bestDist2, along: bestAlong, lat: bestLat, lng: bestLng, ele: bestEle);
  }

  ({double dist2, double along, double lat, double lng, double? ele})? best;
  if (hintAlong != null &&
      hintAlong >= 0 &&
      hintAlong <= total &&
      points.length > 160) {
    var lo = 1;
    var hi = points.length - 1;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (cum[mid] >= hintAlong) {
        hi = mid;
      } else {
        lo = mid + 1;
      }
    }
    final from = math.max(1, lo - 60);
    final to = math.min(points.length - 1, lo + 60);
    final near = scan(from, to);
    if (_haversine(myLat, myLng, near.lat, near.lng) <= 60) best = near;
  }
  best ??= scan(1, points.length - 1);

  final offset = _haversine(myLat, myLng, best.lat, best.lng);
  return TrackProjection(
    point: TrackPoint(lat: best.lat, lng: best.lng, ele: best.ele),
    distanceFromStart: best.along,
    distanceToEnd: math.max(0.0, total - best.along),
    offsetMeters: offset,
    progress: (best.along / total).clamp(0.0, 1.0),
  );
}

final Expando<List<double>> _suffixAscentCache = Expando<List<double>>('rb.suffixAsc');

/// 后缀累计爬升：suffix[i] 为从点 i 起（含 i → 下一个非空高程点的正向高差）
/// 到终点的累计爬升，按 points 列表身份缓存，定位刷新时 O(1) 查询。
List<double> _suffixAscent(List<TrackPoint> points) {
  final cached = _suffixAscentCache[points];
  if (cached != null && cached.length == points.length) return cached;
  final n = points.length;
  final suffix = List<double>.filled(n, 0);
  var acc = 0.0;
  double? nextEle;
  for (var i = n - 1; i >= 0; i--) {
    final e = points[i].ele;
    if (e != null) {
      if (nextEle != null) {
        final diff = nextEle - e;
        if (diff >= 0.5) acc += diff;
      }
      nextEle = e;
    }
    suffix[i] = acc;
  }
  _suffixAscentCache[points] = suffix;
  return suffix;
}

/// 轨迹每个点的累计距离（米），结果按轨迹对象缓存复用。
List<double> cumulativeDistances(List<TrackPoint> points) => _cumulative(points);

final Expando<List<double>> _retreatAscentCache = Expando<List<double>>('rb.retreatAsc');

/// 从当前累计距离沿原路撤回起点需要爬升的高度（米）：即正向累计下降的部分。
double retreatAscentMeters(List<TrackPoint> points, double fromDistance) {
  if (points.length < 2) return 0;
  final cum = _cumulative(points);
  final total = cum.last;
  final d = fromDistance.clamp(0.0, total);
  if (d <= 0) return 0;
  var arr = _retreatAscentCache[points];
  if (arr == null || arr.length != points.length) {
    final n = points.length;
    arr = List<double>.filled(n, 0);
    double? prev;
    var acc = 0.0;
    for (var i = 0; i < n; i++) {
      final e = points[i].ele;
      if (e != null) {
        if (prev != null) {
          final drop = prev - e;
          if (drop >= 0.5) acc += drop;
        }
        prev = e;
      }
      arr[i] = acc;
    }
    _retreatAscentCache[points] = arr;
  }
  var lo = 1;
  var hi = points.length - 1;
  while (lo < hi) {
    final mid = (lo + hi) >> 1;
    if (cum[mid] >= d) {
      hi = mid;
    } else {
      lo = mid + 1;
    }
  }
  final i = lo;
  final seg = cum[i] - cum[i - 1];
  final t = seg > 0 ? ((d - cum[i - 1]) / seg).clamp(0.0, 1.0) : 0.0;
  return arr[i - 1] + (arr[i] - arr[i - 1]) * t;
}

/// 默认保守步行速度（km/h）；爬升附加耗时固定为每 300 m 加 1 小时。
const double defaultHikeSpeedKmh = 3.0;

/// 保守耗时估算（分钟）：按 [speedKmh] 平路 + 每 300 m 爬升 1 小时。
int conservativeMinutes(
  double distanceMeters,
  double ascentMeters, {
  double speedKmh = defaultHikeSpeedKmh,
}) {
  if (distanceMeters <= 0 && ascentMeters <= 0) return 0;
  final speed = speedKmh > 0 ? speedKmh : defaultHikeSpeedKmh;
  final minutes =
      (distanceMeters / 1000.0) / speed * 60.0 + ascentMeters / 300.0 * 60.0;
  return math.max(1, minutes.ceil());
}

/// 从当前累计距离（米）到终点的剩余累计爬升（米）。
/// 统计口径与 TrackDetail 总爬升一致：只累计相邻点正向高差 ≥ 0.5 m 的部分。
double remainingAscentMeters(List<TrackPoint> points, double fromDistance) {
  if (points.length < 2) return 0;
  final cum = _cumulative(points);
  final total = cum.last;
  if (fromDistance >= total) return 0;

  final d = fromDistance.clamp(0.0, total);
  final startPoint = pointAtDistance(points: points, distance: d);
  final prev = startPoint.ele;
  // 找到 fromDistance 所在的点索引，从下一个点开始累计（避免重复计算起点段）
  var lo = 1;
  var hi = points.length - 1;
  while (lo < hi) {
    final mid = (lo + hi) >> 1;
    if (cum[mid] >= d) {
      hi = mid;
    } else {
      lo = mid + 1;
    }
  }
  final suffix = _suffixAscent(points);
  var asc = suffix[lo];
  if (prev != null) {
    for (var i = lo; i < points.length; i++) {
      final e = points[i].ele;
      if (e == null) continue;
      final diff = e - prev;
      if (diff >= 0.5) asc += diff;
      break;
    }
  }
  return asc;
}

/// 计算 A → B 的方位角（度，正北为 0，顺时针 0~360）。
double bearingDegrees(double lat1, double lng1, double lat2, double lng2) {
  final phi1 = lat1 * math.pi / 180.0;
  final phi2 = lat2 * math.pi / 180.0;
  final dLng = (lng2 - lng1) * math.pi / 180.0;
  final y = math.sin(dLng) * math.cos(phi2);
  final x = math.cos(phi1) * math.sin(phi2) -
      math.sin(phi1) * math.cos(phi2) * math.cos(dLng);
  final theta = math.atan2(y, x) * 180.0 / math.pi;
  return (theta + 360.0) % 360.0;
}

/// 方位角转 8 方位中文：北 / 东北 / 东 / 东南 / 南 / 西南 / 西 / 西北。
String compassDirection(double degrees) {
  const labels = ['北', '东北', '东', '东南', '南', '西南', '西', '西北'];
  final idx = (((degrees % 360) + 360) % 360 + 22.5) ~/ 45 % 8;
  return labels[idx];
}

/// 按累计距离（米）在轨迹折线上取点，二分查找 + 线性插值。
/// 用于剖面图点击/拖动时定位到轨迹上的对应位置（高频调用，O(log n)）。
TrackPoint pointAtDistance({
  required List<TrackPoint> points,
  required double distance,
}) {
  if (points.isEmpty) return const TrackPoint(lat: 0, lng: 0);
  if (points.length == 1) return points.first;
  final cum = _cumulative(points);
  final total = cum.last;
  if (distance <= 0) {
    final a = points.first;
    return TrackPoint(lat: a.lat, lng: a.lng, ele: a.ele);
  }
  if (distance >= total) return points.last;

  // 二分找到第一个 cum[i] >= distance 的点
  var lo = 1;
  var hi = points.length - 1;
  while (lo < hi) {
    final mid = (lo + hi) >> 1;
    if (cum[mid] >= distance) {
      hi = mid;
    } else {
      lo = mid + 1;
    }
  }
  final i = lo;
  final a = points[i - 1];
  final b = points[i];
  final seg = cum[i] - cum[i - 1];
  final t = seg > 0 ? ((distance - cum[i - 1]) / seg).clamp(0.0, 1.0) : 0.0;
  final ele = (a.ele != null && b.ele != null)
      ? a.ele! + (b.ele! - a.ele!) * t
      : (a.ele ?? b.ele);
  return TrackPoint(
    lat: a.lat + (b.lat - a.lat) * t,
    lng: a.lng + (b.lng - a.lng) * t,
    ele: ele,
  );
}
