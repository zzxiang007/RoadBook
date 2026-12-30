import 'dart:math' as math;

import '../models/track_models.dart';
import '../services/weather_service.dart';
import 'formatters.dart';
import 'geo.dart';

/// 沿线天气采样点：沿轨迹按保守耗时推算到达时刻。
class RouteWeatherSample {
  const RouteWeatherSample({
    required this.distanceMeters,
    required this.lat,
    required this.lng,
    required this.ele,
    required this.label,
    required this.isSummit,
    required this.elapsedMinutes,
  });

  final double distanceMeters;
  final double lat;
  final double lng;
  final double? ele;

  /// 展示名：起点 / 终点 / 最高点 / 3.5 km。
  final String label;
  final bool isSummit;

  /// 从起点按保守耗时估算的到达所需分钟数。
  final int elapsedMinutes;
}

/// 某采样点按出发时刻推算的到达时间与对应逐时天气（无预报时 [hour] 为 null）。
class RouteWeatherEntry {
  const RouteWeatherEntry({
    required this.sample,
    required this.arrival,
    required this.hour,
  });

  final RouteWeatherSample sample;
  final DateTime arrival;
  final HourWeather? hour;
}

enum RouteWeatherAdviceKind { rain, wind, stable }

class RouteWeatherAdvice {
  const RouteWeatherAdvice(this.kind, this.text);

  final RouteWeatherAdviceKind kind;
  final String text;
}

/// 沿轨迹取最多 [maxSamples] 个天气采样点：起点、终点、最高点必选，再按里程均匀补点。
/// 轨迹短于 500 m 或采样上限不足 3 个时返回空列表。
List<RouteWeatherSample> routeWeatherSamples(
  List<TrackPoint> points, {
  int maxSamples = 5,
  double speedKmh = defaultHikeSpeedKmh,
}) {
  if (points.length < 2 || maxSamples < 2) return const [];
  final cum = cumulativeDistances(points);
  final total = cum.last;
  if (!total.isFinite || total < 500) return const [];

  // 每个点的累计爬升（相邻正向高差 ≥ 0.5 m），与轨迹总爬升口径一致
  final asc = List<double>.filled(points.length, 0);
  var acc = 0.0;
  double? prev;
  var summitIdx = -1;
  var maxEle = double.negativeInfinity;
  for (var i = 0; i < points.length; i++) {
    final e = points[i].ele;
    if (e != null && e.isFinite) {
      if (prev != null) {
        final diff = e - prev;
        if (diff >= 0.5) acc += diff;
      }
      prev = e;
      if (e > maxEle) {
        maxEle = e;
        summitIdx = i;
      }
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

  final desired = math.min(total >= 6000 ? 5 : (total >= 2500 ? 4 : 3), maxSamples);
  final gap = math.max(total * 0.12, 600.0);
  final drafts = <({
    double d,
    double lat,
    double lng,
    double? ele,
    String? label,
    bool summit,
  })>[];

  void add(
    double d,
    double lat,
    double lng,
    double? ele,
    String? label, {
    bool summit = false,
  }) {
    if (drafts.any((e) => (e.d - d).abs() < 1)) return;
    drafts.add((d: d, lat: lat, lng: lng, ele: ele, label: label, summit: summit));
  }

  add(0, points.first.lat, points.first.lng, points.first.ele, '起点');
  add(total, points.last.lat, points.last.lng, points.last.ele, '终点');
  if (summitIdx > 0 && maxEle.isFinite) {
    final sd = cum[summitIdx];
    if (sd > 0 && sd < total && drafts.every((e) => (e.d - sd).abs() >= gap)) {
      add(sd, points[summitIdx].lat, points[summitIdx].lng, maxEle, '最高点', summit: true);
    }
  }
  if (drafts.length < desired) {
    final slots = desired - 1;
    for (var i = 1; i < slots && drafts.length < desired; i++) {
      final d = total * i / slots;
      if (drafts.every((e) => (e.d - d).abs() >= gap)) {
        final p = pointAtDistance(points: points, distance: d);
        add(d, p.lat, p.lng, p.ele, null);
      }
    }
  }
  drafts.sort((a, b) => a.d.compareTo(b.d));
  return [
    for (final e in drafts)
      RouteWeatherSample(
        distanceMeters: e.d,
        lat: e.lat,
        lng: e.lng,
        ele: e.ele,
        label: e.label ?? '${(e.d / 1000).toStringAsFixed(1)} km',
        isSummit: e.summit,
        elapsedMinutes: conservativeMinutes(e.d, ascentAt(e.d), speedKmh: speedKmh),
      ),
  ];
}

/// 取某时刻所在整点的逐小时天气，缺失返回 null（不编造）。
HourWeather? hourWeatherAt(List<HourWeather> hours, DateTime at) {
  for (final h in hours) {
    final t = h.time;
    if (t.year == at.year &&
        t.month == at.month &&
        t.day == at.day &&
        t.hour == at.hour) {
      return h;
    }
  }
  return null;
}

/// 按出发时刻给每个采样点推算到达时间并匹配逐时天气。
List<RouteWeatherEntry> resolveRouteWeather({
  required List<RouteWeatherSample> samples,
  required List<WeatherSnapshot?> snapshots,
  required DateTime departure,
}) {
  final out = <RouteWeatherEntry>[];
  for (var i = 0; i < samples.length; i++) {
    final s = samples[i];
    final arrival = departure.add(Duration(minutes: s.elapsedMinutes));
    final snap = i < snapshots.length ? snapshots[i] : null;
    out.add(
      RouteWeatherEntry(
        sample: s,
        arrival: arrival,
        hour: snap == null ? null : hourWeatherAt(snap.hours, arrival),
      ),
    );
  }
  return out;
}

/// 沿线天气一句话结论：优先提示降雨，其次大风，最后温度范围；无有效数据返回 null。
RouteWeatherAdvice? routeWeatherAdvice(List<RouteWeatherEntry> entries) {
  final valid = [
    for (final e in entries)
      if (e.hour != null) e,
  ];
  if (valid.isEmpty) return null;
  var maxPop = 0;
  RouteWeatherEntry? popEntry;
  var rainCode = false;
  var maxWind = 0.0;
  RouteWeatherEntry? windEntry;
  var minT = double.infinity;
  var maxT = double.negativeInfinity;
  for (final e in valid) {
    final h = e.hour!;
    if (h.precipProb > maxPop) {
      maxPop = h.precipProb;
      popEntry = e;
    }
    if (DayWeather.isRainCode(h.code)) rainCode = true;
    if (h.wind > maxWind) {
      maxWind = h.wind;
      windEntry = e;
    }
    if (h.temp < minT) minT = h.temp;
    if (h.temp > maxT) maxT = h.temp;
  }
  String hm(DateTime t) => '${two(t.hour)}:${two(t.minute)}';
  final popAt = popEntry ?? valid.first;
  if (maxPop >= 60 || (rainCode && maxPop >= 40)) {
    return RouteWeatherAdvice(
      RouteWeatherAdviceKind.rain,
      '${popAt.sample.label} ${hm(popAt.arrival)} 前后有雨（$maxPop%），带好雨具',
    );
  }
  if (maxPop >= 30 || rainCode) {
    final pct = maxPop > 0 ? '（$maxPop%）' : '';
    return RouteWeatherAdvice(
      RouteWeatherAdviceKind.rain,
      '${popAt.sample.label} ${hm(popAt.arrival)} 前后可能有零星降雨$pct',
    );
  }
  if (maxWind >= 8 && windEntry != null) {
    return RouteWeatherAdvice(
      RouteWeatherAdviceKind.wind,
      '${windEntry.sample.label} 风力较大（${maxWind.round()} m/s），注意保暖',
    );
  }
  final range = (maxT - minT).abs() < 2
      ? '${maxT.round()}°'
      : '${minT.round()}~${maxT.round()}°';
  return RouteWeatherAdvice(
    RouteWeatherAdviceKind.stable,
    '沿线${valid.first.hour!.label}，$range',
  );
}