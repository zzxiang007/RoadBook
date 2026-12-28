import '../models/track_models.dart';
import 'geo.dart';
import 'map_nav.dart';

/// 标注点离轨迹超过该垂距时不参与沿途打卡（只在远处望一眼的支线标注不算“经过”）。
const double kCheckinMaxOffsetMeters = 120;

/// 定位沿轨迹进入标注点前后该半径内即算到达（米）。
const double kCheckinRadiusMeters = 40;

/// 沿途标注点：只保留贴身轨迹（垂距 ≤ [maxOffsetMeters]）的标注点，按沿轨迹距离升序。
List<({int index, double along})> routeMarkersAlongTrack(
  List<TrackPoint> points,
  List<TrackMarker> markers, {
  double maxOffsetMeters = kCheckinMaxOffsetMeters,
}) {
  if (points.length < 2 || markers.isEmpty) return const [];
  final out = <({int index, double along})>[];
  for (var i = 0; i < markers.length; i++) {
    final m = markers[i];
    final proj = projectToTrack(points: points, myLat: m.lat, myLng: m.lng);
    if (proj == null || proj.offsetMeters > maxOffsetMeters) continue;
    out.add((index: i, along: proj.distanceFromStart));
  }
  out.sort((a, b) => a.along.compareTo(b.along));
  return out;
}

/// 本次定位新到达的沿途标注点下标：进入命中半径，或这一步跨过了标注点。
/// 已打卡的不再返回；返回顺序与 [routeMarkers]（沿轨迹顺序）一致。
List<int> newlyPassedMarkers(
  List<({int index, double along})> routeMarkers,
  Set<int> checked,
  double curAlong, {
  double? prevAlong,
  double radiusMeters = kCheckinRadiusMeters,
}) {
  final out = <int>[];
  for (final r in routeMarkers) {
    if (checked.contains(r.index)) continue;
    final near = (curAlong - r.along).abs() <= radiusMeters;
    final crossed =
        prevAlong != null && prevAlong < r.along && r.along <= curAlong;
    if (near || crossed) out.add(r.index);
  }
  return out;
}

/// 公里里程碑播报：本次定位跨过新的整公里时返回该公里数。
/// [lastKm] 为 null 表示首次上轨，只记基线不播报，避免中途进入页面就报数。
int? nextKmMilestone(int? lastKm, double alongMeters) {
  if (alongMeters.isNaN || alongMeters.isInfinite || alongMeters < 0) {
    return null;
  }
  final km = alongMeters ~/ 1000;
  if (km <= 0) return null;
  if (lastKm == null || km <= lastKm) return null;
  return km;
}

/// 拐弯语音文案：距离按 5 米取整，太近只说方向。
String turnHintSpeech(TurnHint hint) {
  final d = (hint.distanceMeters / 5).round() * 5;
  final side = hint.left ? '左转' : '右转';
  return d < 10 ? '准备$side' : '前方 $d 米，$side';
}

/// 标注点打卡语音文案。
String markerArrivalSpeech(String name) {
  final n = name.trim();
  return n.isEmpty ? '已到达标注点' : '已到达标注点，$n';
}
