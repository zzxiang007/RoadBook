import 'package:flutter/widgets.dart';

import '../theme.dart';
import '../utils/track_preview.dart';

/// 列表轨迹路线预览：浅色纸面 + 等高线底纹 + 高程着色的轨迹线与起终点。
class TrackRoutePreview extends StatelessWidget {
  const TrackRoutePreview({
    super.key,
    required this.preview,
    this.width = 92,
    this.height = 80,
  });

  final TrackPreview preview;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      height: height,
      child: CustomPaint(painter: _TrackRoutePreviewPainter(preview)),
    );
  }
}

class _TrackRoutePreviewPainter extends CustomPainter {
  const _TrackRoutePreviewPainter(this.preview);

  static const int _elevationBuckets = 8;
  static final List<Color> _bucketColors = [
    for (var i = 0; i < _elevationBuckets; i++)
      _routeColor(i / (_elevationBuckets - 1)),
  ];

  final TrackPreview preview;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [AppColors.paper, AppColors.surfaceAlt],
        ).createShader(rect),
    );
    _paintContours(canvas, size);
    _paintRoute(canvas, size);
    _paintMarker(canvas, _point(preview.start, size), AppColors.forestDeep);
    _paintMarker(canvas, _point(preview.end, size), AppColors.sunrise);
  }

  Offset _point(Offset normalized, Size size) =>
      Offset(normalized.dx * size.width, normalized.dy * size.height);

  static Color _routeColor(double t) {
    final low = HSVColor.fromColor(AppColors.forestMid);
    final high = HSVColor.fromColor(AppColors.sunrise);
    return HSVColor.lerp(low, high, t.clamp(0.0, 1.0))!.toColor();
  }

  void _paintRoute(Canvas canvas, Size size) {
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.1
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    if (!preview.hasElevation) {
      paint.color = AppColors.forestMid;
      for (final seg in preview.segments) {
        if (seg.length < 2) continue;
        final first = _point(seg.first.offset, size);
        final path = Path()
          ..moveTo(first.dx, first.dy);
        for (var i = 1; i < seg.length; i++) {
          final p = _point(seg[i].offset, size);
          path.lineTo(p.dx, p.dy);
        }
        canvas.drawPath(path, paint);
      }
      return;
    }

    final paths = List<Path?>.filled(_elevationBuckets, null);
    for (final seg in preview.segments) {
      for (var i = 1; i < seg.length; i++) {
        final a = seg[i - 1];
        final b = seg[i];
        final ea = a.elevation;
        final eb = b.elevation;
        final t = ea != null && eb != null
            ? (ea + eb) / 2
            : (ea ?? eb ?? 0.0);
        final bucket = (t.clamp(0.0, 1.0) * (_elevationBuckets - 1)).round();
        final pa = _point(a.offset, size);
        final pb = _point(b.offset, size);
        final path = paths[bucket] ??= Path();
        path
          ..moveTo(pa.dx, pa.dy)
          ..lineTo(pb.dx, pb.dy);
      }
    }
    for (var i = 0; i < _elevationBuckets; i++) {
      final path = paths[i];
      if (path == null) continue;
      paint.color = _bucketColors[i];
      canvas.drawPath(path, paint);
    }
  }

  void _paintMarker(Canvas canvas, Offset center, Color color) {
    canvas.drawCircle(center, 3.3, Paint()..color = AppColors.snow);
    canvas.drawCircle(center, 2.1, Paint()..color = color);
  }

  void _paintContours(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.7
      ..color = AppColors.contourLine.withValues(alpha: 0.22);
    final upper = Path()
      ..moveTo(-w * 0.05, h * 0.30)
      ..cubicTo(w * 0.18, h * 0.12, w * 0.36, h * 0.42, w * 0.58, h * 0.25)
      ..cubicTo(w * 0.76, h * 0.11, w * 0.92, h * 0.27, w * 1.05, h * 0.20);
    canvas.drawPath(upper, paint);
    final lower = Path()
      ..moveTo(-w * 0.05, h * 0.78)
      ..cubicTo(w * 0.22, h * 0.56, w * 0.45, h * 0.88, w * 0.70, h * 0.64)
      ..cubicTo(w * 0.85, h * 0.50, w * 0.98, h * 0.56, w * 1.05, h * 0.52);
    canvas.drawPath(lower, paint);
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(w * 0.80, h * 0.82),
        width: w * 0.34,
        height: h * 0.20,
      ),
      paint..color = AppColors.contourLine.withValues(alpha: 0.16),
    );
  }

  @override
  bool shouldRepaint(covariant _TrackRoutePreviewPainter oldDelegate) =>
      !identical(oldDelegate.preview, preview);
}