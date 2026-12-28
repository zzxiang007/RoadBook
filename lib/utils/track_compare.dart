import 'dart:math' as math;

import '../models/track_models.dart';
import 'formatters.dart';
import 'geo.dart';

/// 两条轨迹相距超过该直线距离时，地图叠加会缩成跨省小图，改为分开预览。
const double compareMapFallbackDistanceKm = 180;

/// 同一路线反向走：起终点互换且里程接近。
const double _reverseEndpointToleranceMeters = 450;

class TrackCompareVerdict {
  const TrackCompareVerdict({
    required this.headline,
    required this.points,
    this.sameRouteReversed = false,
  });

  final String headline;
  final List<String> points;
  final bool sameRouteReversed;
}

class _Endpoints {
  const _Endpoints(this.start, this.end);
  final TrackPoint start;
  final TrackPoint end;
}

_Endpoints? _endpointsOf(TrackDetail d) {
  final pts = d.flatPoints;
  if (pts.length < 2) return null;
  final first = pts.first;
  final last = pts.last;
  if (!_valid(first) || !_valid(last)) return null;
  return _Endpoints(first, last);
}

bool _valid(TrackPoint p) =>
    p.lat.isFinite &&
    p.lng.isFinite &&
    p.lat.abs() <= 90 &&
    p.lng.abs() <= 180 &&
    !(p.lat == 0 && p.lng == 0);

double _pointDistanceMeters(TrackPoint a, TrackPoint b) {
  const r = 6371000.0;
  double rad(double v) => v * math.pi / 180;
  final dLat = rad(b.lat - a.lat);
  final dLng = rad(b.lng - a.lng);
  final s =
      math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(rad(a.lat)) *
          math.cos(rad(b.lat)) *
          math.sin(dLng / 2) *
          math.sin(dLng / 2);
  return 2 * r * math.atan2(math.sqrt(s), math.sqrt(1 - s));
}

double? _distanceMeters(TrackDetail d) {
  final m = d.meta?.distanceMeters;
  final v = (m != null && m > 0) ? m : d.distanceMeters;
  return v > 0 ? v : null;
}

double? _ascentMeters(TrackDetail d) {
  final v = d.meta?.climbMeters ?? d.ascentMeters;
  return v > 0 ? v : null;
}

String _shortLabel(String name, String fallback) {
  final t = name.trim();
  if (t.isEmpty) return fallback;
  return t.runes.length <= 6 ? t : fallback;
}

bool _sameRouteReversed(TrackDetail a, TrackDetail b) {
  final ea = _endpointsOf(a);
  final eb = _endpointsOf(b);
  if (ea == null || eb == null) return false;
  // 起终点重合的往返/环线不按反向路线处理
  if (_pointDistanceMeters(ea.start, ea.end) < 800) return false;
  final swapped =
      _pointDistanceMeters(ea.start, eb.end) <= _reverseEndpointToleranceMeters &&
      _pointDistanceMeters(ea.end, eb.start) <= _reverseEndpointToleranceMeters;
  if (!swapped) return false;
  final da = _distanceMeters(a);
  final db = _distanceMeters(b);
  if (da == null || db == null) return true;
  final ratio = da / db;
  return ratio >= 0.82 && ratio <= 1.22;
}

/// 两条轨迹的最近边缘直线距离超过 [compareMapFallbackDistanceKm] 时，不再共用一张地图。
bool compareNeedsSplitMap(TrackDetail a, TrackDetail b) {
  final pa = a.flatPoints.where(_valid).toList();
  final pb = b.flatPoints.where(_valid).toList();
  if (pa.isEmpty || pb.isEmpty) return false;
  double minLatA = double.infinity, maxLatA = -double.infinity;
  double minLngA = double.infinity, maxLngA = -double.infinity;
  double minLatB = double.infinity, maxLatB = -double.infinity;
  double minLngB = double.infinity, maxLngB = -double.infinity;
  for (final p in pa) {
    minLatA = math.min(minLatA, p.lat);
    maxLatA = math.max(maxLatA, p.lat);
    minLngA = math.min(minLngA, p.lng);
    maxLngA = math.max(maxLngA, p.lng);
  }
  for (final p in pb) {
    minLatB = math.min(minLatB, p.lat);
    maxLatB = math.max(maxLatB, p.lat);
    minLngB = math.min(minLngB, p.lng);
    maxLngB = math.max(maxLngB, p.lng);
  }
  // 先用包围盒最近点估算下界距离，足够近就不必逐点算
  final nearLatA = minLatA.clamp(minLatB, maxLatB).toDouble();
  final nearLngA = minLngA.clamp(minLngB, maxLngB).toDouble();
  final nearLatB = minLatB.clamp(minLatA, maxLatA).toDouble();
  final nearLngB = minLngB.clamp(minLngA, maxLngA).toDouble();
  final lower = math.max(
    _pointDistanceMeters(TrackPoint(lat: nearLatA, lng: nearLngA), TrackPoint(lat: nearLatB, lng: nearLngB)),
    0,
  );
  if (lower > compareMapFallbackDistanceKm * 1000) return true;
  // 包围盒贴近时再粗采样轨迹点，避免两条长路线跨区但包围盒相交的误判
  List<TrackPoint> sample(List<TrackPoint> pts) {
    if (pts.length <= 40) return pts;
    final step = (pts.length / 40).ceil();
    return [for (var i = 0; i < pts.length; i += step) pts[i], pts.last];
  }

  final sa = sample(pa);
  final sb = sample(pb);
  var nearest = double.infinity;
  for (final x in sa) {
    for (final y in sb) {
      final d = _pointDistanceMeters(x, y);
      if (d < nearest) nearest = d;
      if (nearest <= compareMapFallbackDistanceKm * 1000) return false;
    }
  }
  return nearest > compareMapFallbackDistanceKm * 1000;
}

/// 生成两条路线的一句话结论与要点，仅陈述可计算的事实差异。
TrackCompareVerdict buildTrackCompareVerdict(
  TrackDetail a,
  TrackDetail b, {
  required String nameA,
  required String nameB,
  double speedKmh = defaultHikeSpeedKmh,
}) {
  final reversed = _sameRouteReversed(a, b);
  final labelA = _shortLabel(nameA, 'A');
  final labelB = _shortLabel(nameB, 'B');
  final distA = _distanceMeters(a);
  final distB = _distanceMeters(b);
  final climbA = _ascentMeters(a);
  final climbB = _ascentMeters(b);

  final points = <String>[];
  if (distA != null && distB != null) {
    final diff = (distA - distB).abs() / 1000;
    if (diff >= 0.3) {
      final text = diff >= 10
          ? '${diff.toStringAsFixed(0)} km'
          : '${diff.toStringAsFixed(1)} km';
      points.add('${distA < distB ? labelA : labelB} 短 $text');
    }
  }
  if (climbA != null && climbB != null) {
    final diff = (climbA - climbB).abs();
    if (diff >= 40) {
      points.add('${climbA < climbB ? labelA : labelB} 少爬 ${diff.round()} m');
    }
  }
  final maxA = a.meta?.maxEle ?? a.maxEle;
  final maxB = b.meta?.maxEle ?? b.maxEle;
  if (maxA != null && maxB != null) {
    final diff = (maxA - maxB).abs();
    if (diff >= 30) {
      points.add('${maxA > maxB ? labelA : labelB} 最高海拔高 ${diff.round()} m');
    }
  }

  final estA = distA != null ? conservativeMinutes(distA, climbA ?? 0, speedKmh: speedKmh) : null;
  final estB = distB != null ? conservativeMinutes(distB, climbB ?? 0, speedKmh: speedKmh) : null;

  String headline;
  if (reversed) {
    headline = '两条是同一路线，方向相反';
  } else if (estA != null && estB != null) {
    final diff = (estA - estB).abs();
    if (diff >= 10) {
      final easier = estA < estB ? labelA : labelB;
      headline = '$easier 更省力，约少 ${formatDuration(Duration(minutes: diff.round()))}';
    } else {
      headline = '两条路线体力消耗接近';
    }
  } else if (points.isNotEmpty) {
    headline = '两条路线各有差异';
  } else {
    headline = '两条路线关键数据接近';
  }
  return TrackCompareVerdict(
    headline: headline,
    points: points,
    sameRouteReversed: reversed,
  );
}