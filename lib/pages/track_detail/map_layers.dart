part of '../track_detail_page.dart';

/// 轨迹方向箭头层：每隔约 120 逻辑像素沿轨迹画一个箭头，北朝上按线段方向旋转。
/// 在轨迹附近时只从当前位置开始画未走段；全景时画整条轨迹；高倍近处箭头间距按米自动放大。
class _TrackDirectionLayer extends StatelessWidget {
  const _TrackDirectionLayer({
    required this.points,
    required this.fromDist,
    required this.topInset,
    required this.bottomInset,
    this.avoidPoints = const [],
  });

  final List<TrackPoint> points;
  final double? fromDist;
  final double topInset;
  final double bottomInset;

  /// 标注点与起终点徽标位置：方向箭头避开这些屏幕位置，避免压成一团。
  final List<LatLng> avoidPoints;

  @override
  Widget build(BuildContext context) {
    final camera = MapCamera.of(context);
    return Positioned.fill(
      child: IgnorePointer(
        child: RepaintBoundary(
          child: CustomPaint(
            painter: _TrackDirectionPainter(
              camera: camera,
              points: points,
              fromDist: fromDist,
              topInset: topInset,
              bottomInset: bottomInset,
              avoidPoints: avoidPoints,
            ),
          ),
        ),
      ),
    );
  }
}

class _TrackDirectionPainter extends CustomPainter {
  _TrackDirectionPainter({
    required this.camera,
    required this.points,
    required this.fromDist,
    required this.topInset,
    required this.bottomInset,
    required this.avoidPoints,
  });

  final MapCamera camera;
  final List<TrackPoint> points;
  final double? fromDist;
  final double topInset;
  final double bottomInset;
  final List<LatLng> avoidPoints;

  static const double _spacingPx = 108;
  static final Paint _arrowFillPaint = Paint()
    ..color = Colors.white
    ..style = PaintingStyle.fill;
  static final Paint _arrowOutlinePaint = Paint()
    ..color = AppColors.forestDeep.withValues(alpha: 0.88)
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.0
    ..strokeJoin = StrokeJoin.round
    ..strokeCap = StrokeCap.round;
  static final ui.Path _arrowPath = ui.Path()
    ..moveTo(4.6, 0)
    ..lineTo(-3.8, -3.9)
    ..lineTo(-1.8, 0)
    ..lineTo(-3.8, 3.9)
    ..close();

  @override
  void paint(Canvas canvas, Size size) {
    if (points.length < 2) return;
    final total = trackDistanceMeters(points);
    if (total <= 0) return;
    final mpp = metersPerPixel(camera.center.latitude, camera.zoom);
    if (!mpp.isFinite || mpp <= 0) return;
    final spacingM = _spacingPx * mpp;
    final start = fromDist == null ? spacingM * 0.5 : fromDist! + spacingM * 0.35;
    if (start >= total) return;
    final delta = math.min(18.0, spacingM * 0.25);
    final bounds = camera.visibleBounds;
    final padLat = (bounds.north - bounds.south) * 0.15;
    final padLng = (bounds.east - bounds.west) * 0.15;
    final south = bounds.south - padLat;
    final north = bounds.north + padLat;
    final west = bounds.west - padLng;
    final east = bounds.east + padLng;
    final avoid = <Offset>[
      for (final ll in avoidPoints) camera.latLngToScreenOffset(ll),
    ];
    var d = start;
    var guard = 0;
    while (d < total && guard < 400) {
      guard++;
      final cur = pointAtDistance(points: points, distance: d);
      final lat = cur.lat, lng = cur.lng;
      if (lat >= south && lat <= north && lng >= west && lng <= east) {
        final p0 = pointAtDistance(
          points: points,
          distance: math.max(0.0, d - delta),
        );
        final p1 = pointAtDistance(
          points: points,
          distance: math.min(total, d + delta),
        );
        final c = camera.latLngToScreenOffset(LatLng(lat, lng));
        final a = camera.latLngToScreenOffset(LatLng(p0.lat, p0.lng));
        final b = camera.latLngToScreenOffset(LatLng(p1.lat, p1.lng));
        final onScreen = c.dx >= 10 &&
            c.dx <= size.width - 10 &&
            c.dy >= topInset &&
            c.dy <= size.height - bottomInset;
        final dx = b.dx - a.dx;
        final dy = b.dy - a.dy;
        final hitMarker = avoid.any(
          (o) => (o.dx - c.dx) * (o.dx - c.dx) + (o.dy - c.dy) * (o.dy - c.dy) <
              20 * 20,
        );
        if (onScreen && !hitMarker && (dx.abs() + dy.abs()) > 0.01) {
          final ang = math.atan2(dy, dx);
          canvas.save();
          canvas.translate(c.dx, c.dy);
          canvas.rotate(ang);
          // 白色实心箭镞 + 细深绿描边，像嵌在轨迹上的路标，不再用空心折线压花
          canvas.drawPath(_arrowPath, _arrowFillPaint);
          canvas.drawPath(_arrowPath, _arrowOutlinePaint);
          canvas.restore();
        }
      }
      d += spacingM;
    }
  }

  @override
  bool shouldRepaint(_TrackDirectionPainter old) =>
      old.fromDist != fromDist ||
      old.topInset != topInset ||
      old.bottomInset != bottomInset ||
      old.avoidPoints.length != avoidPoints.length ||
      !identical(old.points, points) ||
      old.camera.center != camera.center ||
      old.camera.zoom != camera.zoom ||
      old.camera.nonRotatedSize != camera.nonRotatedSize;
}

/// 原路返回状态条：显示距起点直线距离 + 退出按钮。
class _BacktrackBanner extends StatelessWidget {
  const _BacktrackBanner({required this.distanceMeters, required this.onExit});

  final double? distanceMeters;
  final VoidCallback onExit;

  @override
  Widget build(BuildContext context) {
    final distText = distanceMeters == null
        ? '沿橙色脚印往回走'
        : '距起点 ${_MapInfoPanel._fmtDist(distanceMeters!)} · 沿橙色脚印往回走';
    return GlassSurface(
      borderRadius: BorderRadius.circular(18),
      padding: const EdgeInsets.fromLTRB(12, 7, 8, 7),
      blur: 10,
      child: Row(
        children: [
          const Icon(Icons.undo_rounded, size: 15, color: _kPickTextColor),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              '原路返回中 · $distText',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppText.label.copyWith(color: _kPickTextColor),
            ),
          ),
          const SizedBox(width: 6),
          AppPressable(
            onTap: onExit,
            borderRadius: BorderRadius.circular(8),
            semanticLabel: '退出原路返回',
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: AppColors.forest.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                '退出',
                style: AppText.label.copyWith(color: AppColors.forest),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 一条等高线海拔数字候选（屏幕位置在绘制层按当前地图相机投影）。
class _ContourLabel {
  const _ContourLabel({
    required this.point,
    required this.text,
    required this.angle,
    required this.isIndex,
  });

  final LatLng point;
  final String text;
  final double angle;
  final bool isIndex;
}

class _ContourLabelPlacement {
  const _ContourLabelPlacement({
    required this.center,
    required this.angle,
    required this.isIndex,
    required this.text,
    required this.painter,
  });

  final Offset center;
  final double angle;
  final bool isIndex;
  final String text;
  final TextPainter painter;
}

final Map<String, TextPainter> _contourLabelTextCache = {};

/// 缓存的数字 TextPainter（同一数字反复绘制，不重复排版；描边版用于普通等高线）。
TextPainter _contourLabelPainter(String text, {required bool isIndex, bool stroke = false}) {
  final key = '$text|${isIndex ? 'i' : 'n'}|${stroke ? 's' : 'f'}';
  final cached = _contourLabelTextCache[key];
  if (cached != null) return cached;
  final strokePaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 2.4
    ..strokeJoin = StrokeJoin.round
    ..color = AppColors.snow.withValues(alpha: 0.92);
  final style = stroke
      ? AppText.captionStrong.copyWith(height: 1.05, foreground: strokePaint)
      : (isIndex ? AppText.captionStrong : AppText.caption)
          .copyWith(height: 1.05, color: AppColors.contourInk);
  final tp = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: TextDirection.ltr,
  )..layout();
  _contourLabelTextCache[key] = tp;
  return tp;
}

/// 等高线数字层：按当前相机把候选投影到屏幕坐标，做屏幕边距、标签间隔、
/// 起终点/地标避让后，用单个 CustomPaint 统一绘制（替代几十个 Marker widget）。
class _ContourLabelLayer extends StatelessWidget {
  const _ContourLabelLayer({
    required this.labels,
    required this.avoid,
    required this.maxLabels,
    required this.topInset,
    required this.bottomInset,
  });

  final List<_ContourLabel> labels;
  final List<LatLng> avoid;
  final int maxLabels;
  final double topInset;
  final double bottomInset;

  static const double _edgeMargin = 14;
  static const double _avoidRadius = 24;
  static const double _gap = 6;

  @override
  Widget build(BuildContext context) {
    final camera = MapCamera.of(context);
    final size = camera.nonRotatedSize;
    final avoidOffsets = [for (final p in avoid) camera.latLngToScreenOffset(p)];
    final boxes = <Rect>[];
    final placements = <_ContourLabelPlacement>[];
    for (final l in labels) {
      if (placements.length >= maxLabels) break;
      final c = camera.latLngToScreenOffset(l.point);
      if (c.dx < _edgeMargin ||
          c.dx > size.width - _edgeMargin ||
          c.dy < topInset ||
          c.dy > size.height - bottomInset) {
        continue;
      }
      var blocked = false;
      for (final a in avoidOffsets) {
        if ((a - c).distanceSquared < _avoidRadius * _avoidRadius) {
          blocked = true;
          break;
        }
      }
      if (blocked) continue;
      final tp = _contourLabelPainter(l.text, isIndex: l.isIndex);
      final w = tp.width + (l.isIndex ? 8 : 2);
      final h = tp.height + 3;
      final ca = math.cos(l.angle).abs();
      final sa = math.sin(l.angle).abs();
      final box = Rect.fromCenter(
        center: c,
        width: w * ca + h * sa + _gap,
        height: w * sa + h * ca + _gap,
      );
      if (boxes.any((b) => b.overlaps(box))) continue;
      boxes.add(box);
      placements.add(_ContourLabelPlacement(
        center: c,
        angle: l.angle,
        isIndex: l.isIndex,
        text: l.text,
        painter: tp,
      ));
    }
    return Positioned.fill(
      child: IgnorePointer(
        child: RepaintBoundary(
          child: CustomPaint(painter: _ContourLabelPainter(placements)),
        ),
      ),
    );
  }
}

class _ContourLabelPainter extends CustomPainter {
  _ContourLabelPainter(this.placements);

  final List<_ContourLabelPlacement> placements;

  static final Paint _bgPaint = Paint()..color = Colors.white.withValues(alpha: 0.9);

  @override
  void paint(Canvas canvas, Size size) {
    for (final p in placements) {
      final tp = p.painter;
      canvas.save();
      canvas.translate(p.center.dx, p.center.dy);
      if (p.angle != 0) canvas.rotate(p.angle);
      if (p.isIndex) {
        // 计曲线（每 5 条）：白底小标签，方便一眼找到主等高线读数
        final rect = RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset.zero, width: tp.width + 8, height: tp.height + 3),
          const Radius.circular(4),
        );
        canvas.drawRRect(rect, _bgPaint);
        tp.paint(canvas, Offset(-tp.width / 2, -tp.height / 2));
      } else {
        // 普通等高线：白色描边 + 棕色文字，不铺白底块，减少对底图的遮挡
        final outline = _contourLabelPainter(p.text, isIndex: false, stroke: true);
        outline.paint(canvas, Offset(-outline.width / 2, -outline.height / 2));
        tp.paint(canvas, Offset(-tp.width / 2, -tp.height / 2));
      }
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_ContourLabelPainter oldDelegate) =>
      !identical(oldDelegate.placements, placements);
}

/// 徒步详情页上醒目的实时定位标记：大蓝点 + 白圈 + 光晕 + 行进方向箭头。
/// 定位过期（[stale]）时改为空心灰点、隐藏箭头，避免被当成实时位置。
class _LiveLocationBadge extends StatelessWidget {
  const _LiveLocationBadge({this.headingDeg, this.stale = false});

  final double? headingDeg;
  final bool stale;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 56,
      height: 56,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              color: AppColors.blue.withValues(alpha: stale ? 0.07 : 0.16),
              shape: BoxShape.circle,
            ),
          ),
          if (headingDeg != null && !stale)
            Transform.rotate(
              angle: headingDeg! * math.pi / 180,
              child: const CustomPaint(
                size: Size(56, 56),
                painter: _HeadingArrowPainter(),
              ),
            ),
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: stale ? Colors.white.withValues(alpha: 0.82) : Colors.white,
              shape: BoxShape.circle,
              boxShadow: AppShadows.pill,
            ),
          ),
          if (stale)
            Container(
              width: 21,
              height: 21,
              decoration: BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
                border: Border.all(color: AppColors.moss, width: 2.4),
              ),
            )
          else
            Container(
              width: 21,
              height: 21,
              decoration: const BoxDecoration(
                color: AppColors.blue,
                shape: BoxShape.circle,
              ),
            ),
        ],
      ),
    );
  }
}

/// 定位标记上方的方向小箭头（默认指北，随 heading 旋转）。
class _HeadingArrowPainter extends CustomPainter {
  const _HeadingArrowPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final path = ui.Path()
      ..moveTo(cx, 1.5)
      ..lineTo(cx - 6.5, 11)
      ..lineTo(cx + 6.5, 11)
      ..close();
    canvas.drawPath(
      path,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.6
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.drawPath(path, Paint()..color = AppColors.blue);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// 剖面图选中的轨迹点标记：橙色水滴针，尖端对准轨迹点，与剖面游标同色。
class _TrackPointer extends StatelessWidget {
  const _TrackPointer();

  @override
  Widget build(BuildContext context) {
    return const SizedBox(
      width: 30,
      height: 36,
      child: CustomPaint(painter: _TrackPointerPainter()),
    );
  }
}

class _TrackPointerPainter extends CustomPainter {
  const _TrackPointerPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final r = size.width * 0.36;
    final headY = r + 2.6;
    final tipY = size.height - 1.5;
    final path = ui.Path()
      ..moveTo(cx, tipY)
      ..cubicTo(cx - r * 0.50, tipY - 7.2, cx - r, headY + r * 0.78, cx - r, headY)
      ..arcTo(Rect.fromCircle(center: Offset(cx, headY), radius: r), math.pi, math.pi, false)
      ..cubicTo(cx + r, headY + r * 0.78, cx + r * 0.50, tipY - 7.2, cx, tipY)
      ..close();
    canvas.drawShadow(path, AppShadows.canvasCasing, 2.0, false);
    canvas.drawPath(path, Paint()..color = AppColors.sunrise);
    canvas.drawPath(
      path,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.drawCircle(Offset(cx, headY), r * 0.33, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
