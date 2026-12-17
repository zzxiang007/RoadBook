/// 展示用的格式化工具。
String formatKm(double km) {
  if (km >= 100) return '${km.toStringAsFixed(0)} km';
  return '${km.toStringAsFixed(km >= 10 ? 1 : 2)} km';
}

String formatMeters(double meters) => '${meters.round()} m';

String formatDuration(Duration? d) {
  if (d == null) return '--';
  return '${d.inHours}:${two(d.inMinutes % 60)}';
}

String two(int n) => n.toString().padLeft(2, '0');

String formatDateTime(int? ms) {
  if (ms == null) return '--';
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  return '${d.year}-${two(d.month)}-${two(d.day)} ${two(d.hour)}:${two(d.minute)}';
}

String formatCount(int? n) {
  if (n == null) return '--';
  if (n >= 10000) return '${(n / 10000).toStringAsFixed(1)}w';
  return '$n';
}
