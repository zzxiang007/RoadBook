import '../models/track_models.dart';
import 'geo.dart';

/// 沿轨迹的一个里程里程碑：从起点到该点的保守耗时。
class HikeMilestone {
  const HikeMilestone({
    required this.distanceMeters,
    required this.elapsedMinutes,
  });

  final double distanceMeters;
  final int elapsedMinutes;
}

/// 按保守耗时估算（[speedKmh] 平路 + 每 300 m 爬升 1 小时）沿轨迹每 [stepMeters] 生成里程碑，
/// 最后一项恒为终点。无有效长度或有高程可算时返回空列表。
List<HikeMilestone> hikeMilestones(
  List<TrackPoint> points, {
  double stepMeters = 1000,
  double speedKmh = defaultHikeSpeedKmh,
}) {
  if (points.length < 2 || stepMeters <= 0) return const [];
  final cum = cumulativeDistances(points);
  final total = cum.last;
  if (total <= 0) return const [];

  // 每个点的累计爬升（相邻正向高差 ≥ 0.5 m），与 TrackDetail 口径一致
  final asc = List<double>.filled(points.length, 0);
  var acc = 0.0;
  double? prev;
  for (var i = 0; i < points.length; i++) {
    final e = points[i].ele;
    if (e != null) {
      if (prev != null) {
        final diff = e - prev;
        if (diff >= 0.5) acc += diff;
      }
      prev = e;
    }
    asc[i] = acc;
  }

  double ascentAt(double d) {
    if (d <= 0) return 0;
    if (d >= total) return asc.last;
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
    final seg = cum[lo] - cum[lo - 1];
    final t = seg > 0 ? ((d - cum[lo - 1]) / seg).clamp(0.0, 1.0) : 0.0;
    return asc[lo - 1] + (asc[lo] - asc[lo - 1]) * t;
  }

  final out = <HikeMilestone>[];
  // 距离终点不足半个步长时不再单列里程碑，避免终点前多出一个几乎重叠的点
  for (var d = stepMeters; d < total - stepMeters * 0.5; d += stepMeters) {
    out.add(HikeMilestone(
      distanceMeters: d,
      elapsedMinutes: conservativeMinutes(
        d,
        ascentAt(d),
        speedKmh: speedKmh,
      ),
    ));
  }
  out.add(HikeMilestone(
    distanceMeters: total,
    elapsedMinutes: conservativeMinutes(total, asc.last, speedKmh: speedKmh),
  ));
  return out;
}