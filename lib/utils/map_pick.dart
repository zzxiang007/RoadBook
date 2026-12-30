import 'package:latlong2/latlong.dart';

import 'formatters.dart';
import 'geo.dart';

/// 地图取点坐标文本（WGS-84，5 位小数约 1 m 精度）。
String formatPickCoord(LatLng wgs) =>
    '${wgs.latitude.toStringAsFixed(5)}, ${wgs.longitude.toStringAsFixed(5)}';

/// 距离文本：1 km 内取整米，10 km 内两位小数，再远保留一位小数。
String formatMeasureDistance(double meters) {
  if (meters < 1000) return '${meters.round()} m';
  final km = meters / 1000;
  if (km < 10) return '${km.toStringAsFixed(2)} km';
  return '${km.toStringAsFixed(1)} km';
}

/// 取点与轨迹的关系：在轨迹上或偏离多少米，以及对应轨迹里程。
String? pickTrackRelation(TrackProjection? proj) {
  if (proj == null) return null;
  final along = formatKm(proj.distanceFromStart / 1000);
  if (proj.offsetMeters <= 15) return '在轨迹上 · $along 处';
  final offset = formatNearbyDistance(proj.offsetMeters / 1000);
  return '距轨迹 $offset · 最近 $along 处';
}

/// 两点直线距离与方位：如「1.23 km · 东北」。
String measureSummary(LatLng a, LatLng b) {
  final d = distanceMetersBetween(a, b);
  if (d < 0.5) return '0 m';
  final brg = bearingDegrees(a.latitude, a.longitude, b.latitude, b.longitude);
  return '${formatMeasureDistance(d)} · ${compassDirection(brg)}';
}

/// 取点分享文本：WGS-84 坐标、海拔（有则带）与轨迹关系（有则带）。
String buildPickShareText({
  required String trackTitle,
  required LatLng wgs,
  double? elevation,
  TrackProjection? projection,
}) {
  final lines = <String>[
    '【坐标】${formatPickCoord(wgs)}（WGS-84）',
    if (elevation != null && elevation.isFinite) '【海拔】${elevation.round()} m',
  ];
  final rel = pickTrackRelation(projection);
  final title = trackTitle.trim();
  if (title.isNotEmpty && rel != null) {
    lines.add('【轨迹】$title · $rel');
  } else if (title.isNotEmpty) {
    lines.add('【轨迹】$title');
  } else if (rel != null) {
    lines.add('【轨迹关系】$rel');
  }
  return lines.join('\n');
}