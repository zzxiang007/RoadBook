import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../models/track_models.dart';
import '../services/detail_cache.dart';
import '../services/engine_scope.dart';
import '../services/map_tile_cache.dart';
import '../services/pace_settings.dart';
import '../theme.dart';
import '../utils/formatters.dart';
import '../utils/geo.dart';
import '../utils/track_compare.dart';
import '../utils/track_preview.dart';
import '../widgets/outdoor_icons.dart';
import '../widgets/track_route_preview.dart';
import '../widgets/ui_kit.dart';

/// 收藏里两条轨迹的并列对比：地图叠线 + 海拔剖面同框 + 关键数据对照。
class TrackComparePage extends StatefulWidget {
  const TrackComparePage({super.key, required this.items})
      : assert(items.length == 2);

  final List<TrackSummary> items;

  @override
  State<TrackComparePage> createState() => _TrackComparePageState();
}

class _TrackComparePageState extends State<TrackComparePage> {
  final TileLayer _tileLayer = buildAmapTileLayer();

  bool _started = false;
  bool _loading = true;
  String? _error;
  TrackDetail? _a;
  TrackDetail? _b;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _load();
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    final engine = EngineScope.of(context);
    Future<TrackDetail?> one(TrackSummary s) async {
      final cached = await DetailCache.read(s.href);
      if (cached != null) return cached;
      final r = await engine.fetchTrack(s);
      return r.detail;
    }

    try {
      final res = await Future.wait([
        one(widget.items[0]),
        one(widget.items[1]),
      ]);
      if (!mounted) return;
      setState(() {
        _loading = false;
        _a = res[0];
        _b = res[1];
        if (res[0] == null || res[1] == null) {
          _error = '有一条轨迹还没缓存，联网后重试';
        }
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '轨迹加载失败，请稍后重试';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(
        leading: const IosBackButton(),
        title: const Text('路线对比'),
      ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return const IosStateView(loading: true, title: '正在准备对比…');
    }
    final a = _a;
    final b = _b;
    if (_error != null || a == null || b == null) {
      return IosStateView(
        icon: AppIcons.error,
        title: _error ?? '轨迹加载失败',
        actions: [
          AppStateButton(label: '重试', primary: true, onPressed: _load),
        ],
      );
    }
    final nameA = _shortName(widget.items[0].displayTitle, fallback: a.title);
    final nameB = _shortName(widget.items[1].displayTitle, fallback: b.title);
    final profA = _buildProfile(a);
    final profB = _buildProfile(b);
    final statsA = _CompareStats.of(a);
    final statsB = _CompareStats.of(b);
    final verdict = buildTrackCompareVerdict(
      a,
      b,
      nameA: nameA,
      nameB: nameB,
      speedKmh: PaceSettings.speedKmh,
    );

    return ListView(
      padding: const EdgeInsets.fromLTRB(
        16,
        8,
        16,
        28,
      ) + EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      children: [
        _mapCard(a, b, nameA, nameB),
        const SizedBox(height: 12),
        _verdictCard(verdict),
        const SizedBox(height: 12),
        _statsCard(statsA, statsB, nameA, nameB),
        const SizedBox(height: 12),
        _profileCard(profA, profB),
      ],
    );
  }

  static String _shortName(String raw, {required String fallback}) {
    final t = raw.trim().isEmpty ? fallback : raw.trim();
    if (t.length <= 12) return t;
    return '${t.substring(0, 11)}…';
  }

  Widget _verdictCard(TrackCompareVerdict verdict) {
    return SectionCard(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(verdict.headline, style: AppText.headline),
          if (verdict.points.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              verdict.points.join(' · '),
              style: AppText.bodySmall.copyWith(color: AppColors.inkSub),
            ),
          ],
        ],
      ),
    );
  }

  // ---------------------------------------------------------------- 地图叠加

  Widget _mapCard(
    TrackDetail a,
    TrackDetail b,
    String nameA,
    String nameB,
  ) {
    if (compareNeedsSplitMap(a, b)) {
      return _splitMapCard(a, b, nameA, nameB);
    }
    final ptsA = _decimate(a.flatPoints);
    final ptsB = _decimate(b.flatPoints);
    final latLngsA = [for (final p in ptsA) LatLng(p.lat, p.lng)];
    final latLngsB = [for (final p in ptsB) LatLng(p.lat, p.lng)];
    final all = [...latLngsA, ...latLngsB];
    final bounds = all.isEmpty
        ? LatLngBounds.fromPoints(const [LatLng(30.5928, 114.3055)])
        : LatLngBounds.fromPoints(all);

    return SectionCard(
      padding: const EdgeInsets.all(6),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: SizedBox(
          height: 250,
          child: Stack(
            children: [
              FlutterMap(
                options: MapOptions(
                  initialCameraFit: CameraFit.bounds(
                    bounds: bounds,
                    padding: const EdgeInsets.all(28),
                  ),
                  minZoom: 3,
                  maxZoom: 18,
                  backgroundColor: AppColors.paper,
                  interactionOptions: const InteractionOptions(
                    flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
                  ),
                ),
                children: [
                  _tileLayer,
                  PolylineLayer(
                    polylines: [
                      if (latLngsA.length >= 2)
                        Polyline(
                          points: latLngsA,
                          strokeWidth: 3.4,
                          color: AppColors.forest,
                          strokeCap: StrokeCap.round,
                          strokeJoin: StrokeJoin.round,
                        ),
                      if (latLngsB.length >= 2)
                        Polyline(
                          points: latLngsB,
                          strokeWidth: 3.4,
                          color: AppColors.gradeAdvanced,
                          strokeCap: StrokeCap.round,
                          strokeJoin: StrokeJoin.round,
                        ),
                    ],
                  ),
                ],
              ),
              Positioned(
                left: 10,
                top: 10,
                right: 10,
                child: Align(
                  alignment: Alignment.topLeft,
                  child: GlassSurface(
                    borderRadius: BorderRadius.circular(AppRadius.control),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    blur: 8,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _legendItem(AppColors.forest, 'A $nameA'),
                        const SizedBox(width: 10),
                        _legendItem(AppColors.gradeAdvanced, 'B $nameB'),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 跨地区两条路线不共用一张地图（否则会缩成全国小图），改为并排预览。
  Widget _splitMapCard(
    TrackDetail a,
    TrackDetail b,
    String nameA,
    String nameB,
  ) {
    return SectionCard(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text('路线预览', style: AppText.headline),
              const Spacer(),
              Text(
                '相距较远，分开显示',
                style: AppText.bodySmall.copyWith(
                  color: AppColors.inkTertiary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _splitRouteColumn(
                  'A',
                  nameA,
                  AppColors.forest,
                  a.segments,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _splitRouteColumn(
                  'B',
                  nameB,
                  AppColors.gradeAdvanced,
                  b.segments,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _splitRouteColumn(
    String tag,
    String name,
    Color color,
    List<List<TrackPoint>> segments,
  ) {
    final preview = buildTrackPreview(segments, aspectRatio: 1.35);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          height: 132,
          decoration: BoxDecoration(
            color: AppColors.surfaceAlt,
            borderRadius: BorderRadius.circular(AppRadius.control),
          ),
          clipBehavior: Clip.antiAlias,
          child: preview == null
              ? Center(
                  child: Text(
                    '暂无轨迹预览',
                    style: AppText.bodySmall.copyWith(
                      color: AppColors.inkTertiary,
                    ),
                  ),
                )
              : LayoutBuilder(
                  builder: (_, c) => TrackRoutePreview(
                    preview: preview,
                    width: c.maxWidth,
                    height: 132,
                  ),
                ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
            const SizedBox(width: 5),
            Expanded(
              child: Text(
                '$tag  $name',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppText.label.copyWith(color: AppColors.ink),
              ),
            ),
          ],
        ),
      ],
    );
  }

  static List<TrackPoint> _decimate(List<TrackPoint> pts) {
    if (pts.length <= 1600) return pts;
    final step = (pts.length / 1600).ceil();
    final out = <TrackPoint>[];
    for (var i = 0; i < pts.length; i += step) {
      out.add(pts[i]);
    }
    if (!identical(out.last, pts.last)) out.add(pts.last);
    return out;
  }

  Widget _legendItem(Color color, String text) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 14,
          height: 4,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(width: 5),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 116),
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppText.bodySmall.copyWith(
              color: AppColors.ink,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------- 数据对照

  Widget _statsCard(
    _CompareStats a,
    _CompareStats b,
    String nameA,
    String nameB,
  ) {
    final rows = <(String, String, String)>[
      ('里程', a.distance, b.distance),
      ('累计爬升', a.ascent, b.ascent),
      ('最高海拔', a.maxEle, b.maxEle),
      ('最低海拔', a.minEle, b.minEle),
      ('用时', a.duration, b.duration),
      ('难度', a.difficulty, b.difficulty),
    ];
    return SectionCard(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const SizedBox(width: 62),
              Expanded(
                child: _colTitle(AppColors.forest, 'A  $nameA'),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _colTitle(AppColors.gradeAdvanced, 'B  $nameB'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          const Divider(height: 0.5, thickness: 0.5, color: AppColors.line),
          for (final r in rows) ...[
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                children: [
                  SizedBox(
                    width: 62,
                    child: Text(
                      r.$1,
                      style: AppText.bodySmall.copyWith(
                        color: AppColors.inkSub,
                      ),
                    ),
                  ),
                  Expanded(child: _colValue(r.$2)),
                  const SizedBox(width: 8),
                  Expanded(child: _colValue(r.$3)),
                ],
              ),
            ),
            if (r != rows.last)
              const Divider(
                height: 0.5,
                thickness: 0.5,
                color: AppColors.lineSoft,
              ),
          ],
        ],
      ),
    );
  }

  Widget _colTitle(Color color, String name) {
    return Row(
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 5),
        Expanded(
          child: Text(
            name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppText.label.copyWith(color: AppColors.ink),
          ),
        ),
      ],
    );
  }

  Widget _colValue(String text) {
    return Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: AppText.metricSmall,
    );
  }

  // ---------------------------------------------------------------- 剖面同框

  List<_ProfileSample> _buildProfile(TrackDetail d) {
    final pts = d.flatPoints;
    final total = trackDistanceMeters(pts);
    if (pts.length < 2 || total <= 0) return const [];
    const n = 240;
    final out = <_ProfileSample>[];
    for (var i = 0; i < n; i++) {
      final dist = total * i / (n - 1);
      final p = pointAtDistance(points: pts, distance: dist);
      final e = p.ele;
      if (e != null) out.add(_ProfileSample(dist, e));
    }
    return out;
  }

  Widget _profileCard(
    List<_ProfileSample> a,
    List<_ProfileSample> b,
  ) {
    final hasData = a.length >= 2 && b.length >= 2;
    return SectionCard(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text('海拔剖面对比', style: AppText.headline),
              const Spacer(),
              Text(
                '横轴为各自全程，纵轴共用海拔',
                style: AppText.bodySmall.copyWith(color: AppColors.inkTertiary),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (!hasData)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Text(
                '至少有一条轨迹缺少海拔数据，无法对比剖面',
                textAlign: TextAlign.center,
                style: AppText.bodySmall.copyWith(color: AppColors.inkSub),
              ),
            )
          else
            SizedBox(
              height: 210,
              width: double.infinity,
              child: CustomPaint(
                painter: _CompareProfilePainter(a: a, b: b),
              ),
            ),
          if (hasData) ...[
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _legendItem(AppColors.forest, 'A'),
                const SizedBox(width: 16),
                _legendItem(AppColors.gradeAdvanced, 'B'),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _ProfileSample {
  const _ProfileSample(this.dist, this.ele);
  final double dist;
  final double ele;
}

/// 对比表里的关键数据（统一数据口径：优先原生统计，回退本地计算）。
class _CompareStats {
  const _CompareStats({
    required this.distance,
    required this.ascent,
    required this.maxEle,
    required this.minEle,
    required this.duration,
    required this.difficulty,
  });

  final String distance;
  final String ascent;
  final String maxEle;
  final String minEle;
  final String duration;
  final String difficulty;

  static _CompareStats of(TrackDetail d) {
    final m = d.meta;
    final dist = formatKm(d.displayDistanceKm);
    final ascentM = m?.climbMeters ?? d.ascentMeters;
    final ascent = ascentM > 0 ? '${ascentM.round()} m' : '--';
    final maxE = m?.maxEle ?? d.maxEle;
    final minE = m?.minEle ?? d.minEle;
    final maxEle = maxE != null ? '${maxE.round()} m' : '--';
    final minEle = minE != null ? '${minE.round()} m' : '--';
    final duration = formatTrackDuration(d);
    // 与详情页强度标签同口径：优先站点难度，缺失时按距离与爬升推导
    final nativeDiff = m?.difficultyName?.trim() ?? '';
    final distM = m?.distanceMeters ?? d.distanceMeters;
    final diff = nativeDiff.isNotEmpty
        ? nativeDiff
        : (distM <= 0 && ascentM <= 0
            ? null
            : intensityLabelOf(
                distanceKm: distM / 1000,
                ascentMeters: ascentM,
              ));
    return _CompareStats(
      distance: dist,
      ascent: ascent,
      maxEle: maxEle,
      minEle: minEle,
      duration: duration,
      difficulty: diff ?? '--',
    );
  }
}

/// 两条海拔剖面共用一个坐标系的对比图。
class _CompareProfilePainter extends CustomPainter {
  _CompareProfilePainter({required this.a, required this.b});

  final List<_ProfileSample> a;
  final List<_ProfileSample> b;

  static const double _top = 10;
  static const double _bottom = 22;
  static const double _left = 38;
  static const double _right = 8;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width - _left - _right;
    final h = size.height - _top - _bottom;
    if (w <= 0 || h <= 0 || a.length < 2 || b.length < 2) return;

    final maxDist = math.max(a.last.dist, b.last.dist);
    var minEle = double.infinity;
    var maxEle = -double.infinity;
    for (final s in a) {
      if (s.ele < minEle) minEle = s.ele;
      if (s.ele > maxEle) maxEle = s.ele;
    }
    for (final s in b) {
      if (s.ele < minEle) minEle = s.ele;
      if (s.ele > maxEle) maxEle = s.ele;
    }
    if (maxDist <= 0) return;
    final range = math.max(maxEle - minEle, 1.0);

    double xOf(double d) => _left + (d / maxDist).clamp(0.0, 1.0) * w;
    double yOf(double e) =>
        _top + h - (e - minEle) / range * h * 0.92 - 2;

    final gridPaint = Paint()
      ..color = AppColors.line.withValues(alpha: 0.62)
      ..strokeWidth = 0.8
      ..style = PaintingStyle.stroke;

    // 横向参考线 + 左侧海拔读数（最高 / 中间 / 最低）
    for (var i = 0; i <= 2; i++) {
      final y = _top + h / 2 * i;
      if (i > 0) {
        _dashed(canvas, Offset(_left, y), Offset(size.width - _right, y), gridPaint);
      }
      final ele = maxEle - range * i / 2;
      final tp = _tp('${ele.round()} m', AppText.metricLabel);
      tp.paint(canvas, Offset(0, y - 6));
    }

    // 底部里程刻度：0 / 中点 / 最长里程
    final ticks = <String>[
      '0',
      formatKm(maxDist / 2000),
      formatKm(maxDist / 1000),
    ];
    final xs = <double>[_left, _left + w / 2, _left + w];
    const align = [0.0, 0.5, 1.0];
    for (var i = 0; i < 3; i++) {
      final tp = _tp(ticks[i], AppText.metricLabel);
      tp.paint(canvas, Offset(xs[i] - tp.width * align[i], size.height - 15));
    }

    // A、B 两条剖面线
    _drawLine(canvas, a, xOf, yOf, AppColors.forest);
    _drawLine(canvas, b, xOf, yOf, AppColors.gradeAdvanced);

    // 起终点小圆点
    for (final series in [a, b]) {
      final c = series == a ? AppColors.forest : AppColors.gradeAdvanced;
      for (final s in [series.first, series.last]) {
        final p = Offset(xOf(s.dist), yOf(s.ele));
        canvas.drawCircle(p, 3.6, Paint()..color = AppColors.snow);
        canvas.drawCircle(p, 2.4, Paint()..color = c);
      }
    }
  }

  void _drawLine(
    Canvas canvas,
    List<_ProfileSample> series,
    double Function(double) xOf,
    double Function(double) yOf,
    Color color,
  ) {
    final path = ui.Path();
    for (var i = 0; i < series.length; i++) {
      final s = series[i];
      final x = xOf(s.dist);
      final y = yOf(s.ele);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  static void _dashed(Canvas canvas, Offset a, Offset b, Paint paint) {
    final total = (b - a).distance;
    if (total <= 0) return;
    final dir = (b - a) / total;
    var pos = 0.0;
    while (pos < total) {
      final end = math.min(pos + 3.0, total);
      canvas.drawLine(a + dir * pos, a + dir * end, paint);
      pos = end + 4.0;
    }
  }

  static TextPainter _tp(String text, TextStyle style) {
    return TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
    )..layout();
  }

  @override
  bool shouldRepaint(covariant _CompareProfilePainter oldDelegate) {
    return !identical(oldDelegate.a, a) || !identical(oldDelegate.b, b);
  }
}