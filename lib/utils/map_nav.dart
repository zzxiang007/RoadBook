import 'dart:math' as math;

import 'package:latlong2/latlong.dart';

import '../models/track_models.dart';
import 'geo.dart';

/// 定位超过该年龄视为过期。
const Duration kFixStaleAfter = Duration(seconds: 90);

/// 定位是否已过期。
bool isFixStale(DateTime? fixAt, DateTime now) =>
    fixAt != null && now.difference(fixAt) > kFixStaleAfter;

/// 健康的新鲜定位仍在后台刷新时，不展示“重新定位/定位中”入口。
bool shouldShowLocationRetry({
  required bool hasLocation,
  required bool stale,
  required bool hasError,
}) =>
    !hasLocation || stale || hasError;

String locationRetryLabel(bool locating) => locating ? '定位中…' : '重新定位';

/// 徒步详情页顶部状态条的语义分类。
enum TrackStatusKind {
  locating,
  locFailed,
  stale,
  offTrack,
  onTrack,
  nearTrack,
  away,
}

/// 顶部状态条的主状态标签与说明，保证每个状态都有明确名称和下一步含义。
class TrackStatusInfo {
  const TrackStatusInfo({
    required this.kind,
    required this.label,
    this.detail,
  });

  final TrackStatusKind kind;
  final String label;
  final String? detail;
}

TrackStatusInfo trackStatusInfo({
  required bool hasLocation,
  required bool locating,
  required String? locErr,
  required bool stale,
  required bool nearTrack,
  required bool offTrack,
  required bool onTrack,
  required double? offsetMeters,
  String? rejoinDirection,
}) {
  if (!hasLocation) {
    final rawErr = locErr?.trim();
    if (rawErr != null && rawErr.isNotEmpty) {
      return TrackStatusInfo(
        kind: TrackStatusKind.locFailed,
        label: '定位失败',
        detail: rawErr,
      );
    }
    return TrackStatusInfo(
      kind: TrackStatusKind.locating,
      label: '定位中',
      detail: locating ? '正在获取当前位置…' : '等待获取当前位置',
    );
  }
  if (stale) {
    final rawErr = locErr?.trim();
    return TrackStatusInfo(
      kind: TrackStatusKind.stale,
      label: '定位已过期',
      detail: rawErr != null && rawErr.isNotEmpty
          ? rawErr
          : '位置可能已变化，请重新定位',
    );
  }
  final offset = offsetMeters;
  if (offTrack) {
    final parts = <String>[
      if (offset != null) '距轨迹 ${_fmtStatusDistance(offset)}',
      if (rejoinDirection != null && rejoinDirection.isNotEmpty)
        '往$rejoinDirection方向回轨迹',
    ];
    return TrackStatusInfo(
      kind: TrackStatusKind.offTrack,
      label: '偏离轨迹',
      detail: parts.isEmpty ? null : parts.join(' · '),
    );
  }
  if (nearTrack) {
    if (onTrack) {
      return TrackStatusInfo(
        kind: TrackStatusKind.onTrack,
        label: '在轨迹上',
        detail: (offset != null && offset > 15)
            ? '距轨迹 ${_fmtStatusDistance(offset)}'
            : null,
      );
    }
    return TrackStatusInfo(
      kind: TrackStatusKind.nearTrack,
      label: '轨迹附近',
      detail: offset == null
          ? null
          : '距轨迹 ${_fmtStatusDistance(offset)}',
    );
  }
  return TrackStatusInfo(
    kind: TrackStatusKind.away,
    label: '不在轨迹附近',
    detail: offset == null
        ? null
        : (offset > 100000
            ? '距轨迹 100 km 外'
            : '距轨迹 ${_fmtStatusDistance(offset)}'),
  );
}

String _fmtStatusDistance(double meters) {
  if (meters < 1000) return '${meters.round()} m';
  final km = meters / 1000;
  return '${km >= 10 ? km.toStringAsFixed(1) : km.toStringAsFixed(2)} km';
}

/// 管理一次定位尝试的 `locating` / `error` 收口：旧位置垫底、单点兜底、
/// 超时和异常都必须有明确出口，旧尝试的延迟回调不能覆盖新尝试。
class LocationAttempt {
  bool locating = false;
  String? error;
  int _generation = 0;

  int get generation => _generation;

  bool isCurrent(int gen) => gen == _generation;

  int? start({required bool silent}) {
    if (locating) return null;
    locating = true;
    if (!silent) error = null;
    return ++_generation;
  }

  void primeApplied(int gen, {required bool fresh}) {
    if (!isCurrent(gen)) return;
    if (fresh) {
      locating = false;
      error = null;
    }
  }

  void permissionFailed(
    int gen,
    String? message, {
    required bool silent,
    required bool hasFix,
  }) {
    if (!isCurrent(gen)) return;
    locating = false;
    if (!silent || !hasFix) {
      error = message ?? '无法获取当前位置，请检查系统定位设置';
    }
  }

  void fixArrived(int gen) {
    if (!isCurrent(gen)) return;
    locating = false;
    error = null;
  }

  /// 持续定位回调到达：只有新鲜定位才结束本次定位尝试并清错；
  /// 缓存旧点允许先上图，但继续等待新点（返回 false）。
  bool settleOnFix(
    int gen, {
    required DateTime? fixAt,
    required DateTime now,
  }) {
    if (!isCurrent(gen)) return false;
    if (isFixStale(fixAt ?? now, now)) return false;
    fixArrived(gen);
    return true;
  }

  void watchFailed(int gen, String message) {
    if (!isCurrent(gen)) return;
    locating = false;
    error = message;
  }

  void oneShotSuperseded(int gen, {required bool currentFresh}) {
    if (!isCurrent(gen)) return;
    if (currentFresh) locating = false;
  }

  void oneShotFailed(int gen, String? message, {required bool currentFresh}) {
    if (!isCurrent(gen)) return;
    locating = false;
    error = currentFresh
        ? null
        : (message ?? error ?? '无法获取当前位置，请检查系统定位设置');
  }

  void timedOut(int gen, String message, {required bool currentFresh}) {
    if (!isCurrent(gen) || !locating) return;
    locating = false;
    error = currentFresh ? null : (error ?? message);
  }
}

/// “人在轨迹中（已出发）”的偏差阈值：随 GPS 精度放宽，50–100 m。
double inTrackThresholdMeters(double? accuracy) =>
    ((accuracy ?? 5.0) * 3).clamp(50.0, 100.0).toDouble();

/// “偏离轨迹”告警阈值：随 GPS 精度放宽，30–120 m。
double offTrackThresholdMeters(double? accuracy) =>
    ((accuracy ?? 5.0) * 3).clamp(30.0, 120.0).toDouble();

/// 轨迹展示模式切换动作。
enum FollowAction { keep, zoomToMe, fitOverview }

/// 进入/离开轨迹时地图应执行的视图动作。
FollowAction nextFollowAction({
  required bool wasInTrack,
  required bool nowOnTrack,
}) {
  if (!wasInTrack && nowOnTrack) return FollowAction.zoomToMe;
  if (wasInTrack && !nowOnTrack) return FollowAction.fitOverview;
  return FollowAction.keep;
}

int _lowerBound(List<double> cum, double dist) {
  var lo = 1;
  var hi = cum.length - 1;
  while (lo < hi) {
    final mid = (lo + hi) >> 1;
    if (cum[mid] >= dist) {
      hi = mid;
    } else {
      lo = mid + 1;
    }
  }
  return lo;
}

LatLng _interp(LatLng a, LatLng b, double t) => LatLng(
      a.latitude + (b.latitude - a.latitude) * t,
      a.longitude + (b.longitude - a.longitude) * t,
    );

/// 起点到 [dist] 的已走折线（含插值终点）；无有效长度返回 null。
List<LatLng>? buildWalkedPath(List<LatLng> latLngs, List<double> cum, double dist) {
  if (latLngs.length < 2 || cum.length != latLngs.length) return null;
  final total = cum.last;
  if (total <= 0 || dist <= 0) return null;
  if (dist >= total) return latLngs.sublist(0);
  final i = _lowerBound(cum, dist);
  final seg = cum[i] - cum[i - 1];
  final t = seg > 0 ? ((dist - cum[i - 1]) / seg).clamp(0.0, 1.0) : 0.0;
  return [
    ...latLngs.sublist(0, i),
    _interp(latLngs[i - 1], latLngs[i], t),
  ];
}

/// [dist] 到终点的未走折线（含插值起点）；无有效长度返回 null。
List<LatLng>? buildRemainingPath(List<LatLng> latLngs, List<double> cum, double dist) {
  if (latLngs.length < 2 || cum.length != latLngs.length) return null;
  final total = cum.last;
  if (total <= 0 || dist >= total) return null;
  if (dist <= 0) return latLngs.sublist(0);
  final i = _lowerBound(cum, dist);
  final seg = cum[i] - cum[i - 1];
  final t = seg > 0 ? ((dist - cum[i - 1]) / seg).clamp(0.0, 1.0) : 0.0;
  return [
    _interp(latLngs[i - 1], latLngs[i], t),
    ...latLngs.sublist(i),
  ];
}

/// 每像素对应的地面距离（米，256 瓦片、Web 墨卡托）。
double metersPerPixel(double lat, double zoom) =>
    40075016.686 * math.cos(lat * math.pi / 180) / (256 * math.pow(2, zoom));

String _trimNum(double v) =>
    v == v.roundToDouble() ? v.round().toString() : v.toStringAsFixed(1);

/// 比例尺：返回不超过 [maxWidthPx] 的最大 1/2/5×10ⁿ 米距离。
({double meters, String label, double widthPx})? niceScaleBar(
  double mpp, {
  double maxWidthPx = 84,
}) {
  if (!mpp.isFinite || mpp <= 0 || maxWidthPx <= 0) return null;
  final maxMeters = mpp * maxWidthPx;
  var best = 0.0;
  for (var exp = -1; exp <= 5; exp++) {
    final unit = math.pow(10, exp).toDouble();
    for (final m in const [1.0, 2.0, 5.0]) {
      final v = m * unit;
      if (v <= maxMeters && v > best) best = v;
    }
  }
  if (best <= 0) return null;
  final label = best >= 1000 ? '${_trimNum(best / 1000)} km' : '${_trimNum(best)} m';
  return (meters: best, label: label, widthPx: best / mpp);
}

double _approxMeters(double lat1, double lng1, double lat2, double lng2) {
  const rad = math.pi / 180.0;
  const r = 6371000.0;
  final x = (lng2 - lng1) * rad * math.cos((lat1 + lat2) * 0.5 * rad);
  final y = (lat2 - lat1) * rad;
  return r * math.sqrt(x * x + y * y);
}

/// 前方下一个明显拐弯的预告。
class TurnHint {
  const TurnHint({required this.distanceMeters, required this.left});

  /// 沿轨迹、距当前位置到拐点的距离（米）。
  final double distanceMeters;

  /// 相对行进方向：true 左转，false 右转。
  final bool left;
}

/// 找出沿轨迹前进方向、当前位置前方 [lookAheadMeters] 内的第一个明显拐弯。
/// 以 [armMeters] 为步长采样折线方向，相邻两段夹角超过 [minTurnDegrees] 才算拐点，
/// 并要求拐后的方向至少延续一段，过滤轨迹噪点和小抖动。
TurnHint? nextTurnHint(
  List<TrackPoint> points,
  double fromDistance, {
  double lookAheadMeters = 1500,
  double minTurnDegrees = 40,
  double armMeters = 25,
}) {
  if (points.length < 3 || armMeters <= 0) return null;
  final cum = cumulativeDistances(points);
  final total = cum.last;
  if (total <= 0 || fromDistance >= total) return null;
  final from = fromDistance < 0 ? 0.0 : fromDistance;
  final limit = math.min(total, from + lookAheadMeters);
  if (limit - from < armMeters * 2) return null;

  final pts = <LatLng>[];
  final dists = <double>[];
  var d = from;
  while (d < limit) {
    final p = pointAtDistance(points: points, distance: d);
    pts.add(LatLng(p.lat, p.lng));
    dists.add(d);
    d += armMeters;
  }
  final tail = pointAtDistance(points: points, distance: limit);
  pts.add(LatLng(tail.lat, tail.lng));
  dists.add(limit);
  if (pts.length < 3) return null;

  final bearings = <double>[];
  for (var i = 1; i < pts.length; i++) {
    bearings.add(bearingDegrees(
      pts[i - 1].latitude,
      pts[i - 1].longitude,
      pts[i].latitude,
      pts[i].longitude,
    ));
  }

  double delta(double a, double b) {
    var v = a - b;
    while (v > 180) {
      v -= 360;
    }
    while (v < -180) {
      v += 360;
    }
    return v;
  }

  for (var i = 1; i < bearings.length; i++) {
    final turn = delta(bearings[i], bearings[i - 1]);
    if (turn.abs() < minTurnDegrees) continue;
    // 拐后方向需要延续：下一段不能又折回去，否则只是噪点
    if (i + 1 < bearings.length) {
      final follow = delta(bearings[i + 1], bearings[i]);
      if (follow.abs() > 45 && (follow > 0) != (turn > 0)) continue;
    }
    return TurnHint(distanceMeters: math.max(0, dists[i] - from), left: turn < 0);
  }
  return null;
}

/// 拐弯震动提醒：前方 [alertWithinMeters] 内有明显拐弯时返回该拐点的稳定标识（用于去重），
/// 否则返回 null。标识按拐点沿轨迹的绝对位置量化到 10 m，行进中保持稳定。
int? turnAlertKey(
  List<TrackPoint> points,
  double fromDistance, {
  double alertWithinMeters = 40,
}) {
  final hint = nextTurnHint(
    points,
    fromDistance,
    lookAheadMeters: math.max(alertWithinMeters * 3, 120),
  );
  if (hint == null || hint.distanceMeters > alertWithinMeters) return null;
  return ((fromDistance + hint.distanceMeters) / 10).round();
}

/// 偏离轨迹震动闸门：越过阈值只触发一次，回到阈值 60% 以内后重新布防。
class OffTrackAlertGate {
  bool _alerted = false;

  /// 本次更新是否应触发提醒。
  bool update(double offsetMeters, double thresholdMeters) {
    if (offsetMeters > thresholdMeters) {
      if (_alerted) return false;
      _alerted = true;
      return true;
    }
    if (offsetMeters <= thresholdMeters * 0.6) _alerted = false;
    return false;
  }

  void reset() => _alerted = false;
}

/// 拐弯预告缓存：定位每秒刷新时避免重复全量采样。
/// 同一轨迹列表上按 5 米桶复用 [nextTurnHint]、2 米桶复用 [turnAlertKey]，
/// 预告距离按当前位置相对桶锚点的位移修正。
class TurnHintCache {
  static const double _hintBucketMeters = 5.0;
  static const double _alertBucketMeters = 2.0;

  List<TrackPoint>? _hintPoints;
  double _hintAnchor = 0;
  int _hintBucket = 0;
  TurnHint? _hint;
  bool _hintValid = false;

  List<TrackPoint>? _alertPoints;
  int _alertBucket = 0;
  int? _alertKey;
  bool _alertValid = false;

  /// 实际计算次数（测试验证缓存命中用）。
  int hintComputations = 0;

  /// 实际计算次数（测试验证缓存命中用）。
  int alertComputations = 0;

  TurnHint? hintAt(List<TrackPoint> points, double fromDistance) {
    if (fromDistance.isNaN || fromDistance.isInfinite) return null;
    if (!identical(points, _hintPoints)) {
      _hintPoints = points;
      _hintValid = false;
    }
    final bucket = (fromDistance / _hintBucketMeters).floor();
    if (!_hintValid || bucket != _hintBucket) {
      _hintAnchor = bucket * _hintBucketMeters;
      _hint = nextTurnHint(points, _hintAnchor);
      _hintBucket = bucket;
      _hintValid = true;
      hintComputations++;
    }
    final base = _hint;
    if (base == null) return null;
    final delta = fromDistance - _hintAnchor;
    return TurnHint(
      distanceMeters: math.max(0, base.distanceMeters - delta),
      left: base.left,
    );
  }

  int? alertKeyAt(List<TrackPoint> points, double fromDistance) {
    if (fromDistance.isNaN || fromDistance.isInfinite) return null;
    if (!identical(points, _alertPoints)) {
      _alertPoints = points;
      _alertValid = false;
    }
    final bucket = (fromDistance / _alertBucketMeters).floor();
    if (!_alertValid || bucket != _alertBucket) {
      _alertKey = turnAlertKey(points, bucket * _alertBucketMeters);
      _alertBucket = bucket;
      _alertValid = true;
      alertComputations++;
    }
    return _alertKey;
  }
}

/// 按最小间距贪心抽稀标记点，避免低缩放下挤成一团。
List<TrackMarker> thinMarkers(
  List<TrackMarker> markers,
  double minSeparationMeters,
) {
  if (markers.length <= 1 || minSeparationMeters <= 0) return markers;
  final kept = <TrackMarker>[];
  for (final m in markers) {
    var ok = true;
    for (final k in kept) {
      if (_approxMeters(m.lat, m.lng, k.lat, k.lng) < minSeparationMeters) {
        ok = false;
        break;
      }
    }
    if (ok) kept.add(m);
  }
  return kept;
}