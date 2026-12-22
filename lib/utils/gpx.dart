import '../models/track_models.dart';
import 'geo.dart';

/// 把轨迹导出为标准 GPX 1.1（WGS-84 坐标，适配两步路/户外手表/专业导航）。
String buildGpx({
  required String title,
  required TrackDetail detail,
  bool reverse = false,
}) {
  final name = title.trim().isEmpty ? '轨迹' : title.trim();
  final buf = StringBuffer()
    ..writeln('<?xml version="1.0" encoding="UTF-8"?>')
    ..writeln('<gpx version="1.1" creator="找轨迹" xmlns="http://www.topografix.com/GPX/1/1">')
    ..writeln('  <metadata>')
    ..writeln('    <name>${_esc(name)}</name>')
    ..writeln('    <time>${DateTime.now().toUtc().toIso8601String()}</time>')
    ..writeln('  </metadata>');

  for (final m in detail.markers) {
    final n = m.name.trim();
    final desc = (m.desc ?? '').trim();
    if (n.isEmpty && desc.isEmpty) continue;
    final p = gcj02ToWgs84(m.lat, m.lng);
    buf.write('  <wpt lat="${p.latitude.toStringAsFixed(6)}" lon="${p.longitude.toStringAsFixed(6)}">');
    if (m.ele != null) buf.write('<ele>${m.ele!.toStringAsFixed(1)}</ele>');
    if (n.isNotEmpty) buf.write('<name>${_esc(n)}</name>');
    if (desc.isNotEmpty) buf.write('<desc>${_esc(desc)}</desc>');
    buf.writeln('</wpt>');
  }

  buf
    ..writeln('  <trk>')
    ..writeln('    <name>${_esc(name)}</name>');
  final segments = reverse ? detail.segments.reversed : detail.segments;
  for (final seg in segments) {
    if (seg.isEmpty) continue;
    final points = reverse ? seg.reversed : seg;
    buf.writeln('    <trkseg>');
    for (final p in points) {
      final w = gcj02ToWgs84(p.lat, p.lng);
      buf.write(
        '      <trkpt lat="${w.latitude.toStringAsFixed(6)}" lon="${w.longitude.toStringAsFixed(6)}">',
      );
      if (p.ele != null) buf.write('<ele>${p.ele!.toStringAsFixed(1)}</ele>');
      if (p.timeMs != null) {
        final t = DateTime.fromMillisecondsSinceEpoch(p.timeMs!, isUtc: true)
            .toIso8601String();
        buf.write('<time>$t</time>');
      }
      buf.writeln('</trkpt>');
    }
    buf.writeln('    </trkseg>');
  }
  buf
    ..writeln('  </trk>')
    ..writeln('</gpx>');
  return buf.toString();
}

String _esc(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&apos;');
