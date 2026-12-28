import '../models/track_models.dart';

/// 展示用的格式化工具。
String formatKm(double km) {
  if (km >= 100) return '${km.toStringAsFixed(0)} km';
  return '${km.toStringAsFixed(km >= 10 ? 1 : 2)} km';
}

/// 直线距离：1 km 内用米，100 km 内保留一位小数。
String formatNearbyDistance(double km) {
  if (km < 1) return '${(km * 1000).round()} m';
  if (km >= 100) return '${km.toStringAsFixed(0)} km';
  return '${km.toStringAsFixed(1)} km';
}

String formatMeters(double meters) => '${meters.round()} m';

String formatDuration(Duration? d) {
  if (d == null) return '--';
  final minutes = d.inMinutes;
  if (minutes < 1) return '不足 1 分';
  if (minutes < 60) return '$minutes 分';
  final h = minutes ~/ 60;
  final m = minutes % 60;
  return m == 0 ? '$h 小时' : '$h 小时 $m 分';
}

/// 统一用时口径：原生时长优先，缺失时用轨迹点起止时间兜底。
String formatTrackDuration(TrackDetail detail) {
  final name = detail.meta?.durationName?.trim();
  if (name != null && name.isNotEmpty) return name;
  final seconds = detail.meta?.durationSeconds;
  if (seconds != null && seconds > 0) {
    return formatDuration(Duration(seconds: seconds));
  }
  return formatDuration(detail.duration);
}

String two(int n) => n.toString().padLeft(2, '0');

String formatDateTime(int? ms) {
  if (ms == null) return '--';
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  return '${d.year}-${two(d.month)}-${two(d.day)} ${two(d.hour)}:${two(d.minute)}';
}

/// 月-日 时:分（天气更新时间等紧凑场景）。
String formatShortDateTime(DateTime? d) {
  if (d == null) return '--';
  return '${two(d.month)}-${two(d.day)} ${two(d.hour)}:${two(d.minute)}';
}

String formatCount(int? n) {
  if (n == null) return '--';
  if (n >= 10000) return '${(n / 10000).toStringAsFixed(1)}w';
  return '$n';
}
