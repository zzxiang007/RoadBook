import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../models/track_models.dart';
import '../theme.dart';
import '../utils/slope_stats.dart';
import 'ui_kit.dart';

/// 海拔剖面图：横轴为累计距离，纵轴为海拔。
/// 支持点击 / 拖动选择任意距离点，回调给上层联动地图。
class ElevationChart extends StatefulWidget {
  const ElevationChart({
    super.key,
    required this.points,
    this.userDist,
    this.selectedDist,
    this.totalKmOverride,
    this.onSelect,
    this.onZoomChanged,
    this.slopeMode = false,
    this.onSlopeModeChanged,
  });

  final List<TrackPoint> points;

  /// 横轴终点里程展示值（与列表/详情卡同源），缺省用轨迹点累计里程。
  final double? totalKmOverride;

  /// 用户当前在轨迹上的累计距离（米），在剖面上标出“我的位置”。
  final double? userDist;

  /// 当前选中的距离（米），由上层控制（地图游标 / 剖面图点击共用）。
  /// 使用可监听值：拖动游标时只触发画布重绘，不重建页面与地图。
  final ValueListenable<double?>? selectedDist;

  /// 选中距离变化回调（米）。
  final ValueChanged<double>? onSelect;

  /// 剖面进入/退出放大状态时回调，上层据此压缩地图模块，让地图与剖面同屏联动。
  final ValueChanged<bool>? onZoomChanged;

  /// 是否按坡度着色（false = 按海拔）。需要上层同步轨迹线着色时传 [onSlopeModeChanged]。
  final bool slopeMode;

  /// 切换海拔 / 坡度着色的回调；为空时不显示切换按钮。
  final ValueChanged<bool>? onSlopeModeChanged;

  @override
  State<ElevationChart> createState() => _ElevationChartState();
}

class _ElevationChartState extends State<ElevationChart>
    with SingleTickerProviderStateMixin {
  final _key = GlobalKey();

  /// 招牌动效「描线落墨」：首次展示时剖面线从左向右描出。
  late final AnimationController _reveal;
  bool _revealStarted = false;

  /// 抽样后的剖面点与统计量：只在轨迹点变化时重算一次，
  /// 拖动游标时不再重复采样/测距（原实现每次指针移动都全量重算）。
  List<_Sample> _samples = const [];
  SlopeStats _slopeStats = const SlopeStats();
  double _totalDistMeters = 0;
  double _minEle = 0;
  double _maxEle = 0;
  List<TrackPoint>? _preparedFor;

  // 缩放与横向视野：放大后可查看一小段路的细节
  static const double _maxZoom = 8.0;
  double _zoom = 1.0;
  double _viewStart = 0.0; // 可见窗口起点占总距离的比例
  double _startZoom = 1.0;
  double _startViewStart = 0.0;
  double _startFocalFrac = 0.0;
  double _baseScale = 1.0;
  double _lastDragX = 0.0;
  Offset _doubleTapPos = Offset.zero;
  bool _reportedZoomed = false;

  /// 放大状态变化时通知上层（放到帧后回调，避免在 build/didUpdateWidget 中触发父级 setState）。
  void _notifyZoomChanged() {
    final zoomed = _zoom > 1.01;
    if (zoomed == _reportedZoomed) return;
    _reportedZoomed = zoomed;
    final cb = widget.onZoomChanged;
    if (cb == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) cb(zoomed);
    });
  }

  @override
  void initState() {
    super.initState();
    _reveal = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
      animationBehavior: AnimationBehavior.preserve,
    );
    _prepare();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_revealStarted) return;
    _revealStarted = true;
    _startReveal();
  }

  /// 换轨迹（points 变化）时重播描线动效。
  void _startReveal({bool restart = false}) {
    if (restart) {
      _reveal.forward(from: 0);
    } else {
      _reveal.forward();
    }
  }

  @override
  void dispose() {
    _reveal.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant ElevationChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.points, widget.points)) {
      _prepare();
      _zoom = 1.0;
      _viewStart = 0.0;
      _notifyZoomChanged();
      if (_revealStarted) _startReveal(restart: true);
    }
  }

  void _prepare() {
    final pts = widget.points;
    _preparedFor = pts;
    final samples = buildSamples(pts);
    _samples = samples;
    _slopeStats = computeSlopeStats(pts);
    if (samples.isEmpty) {
      _totalDistMeters = 0;
      return;
    }
    var minEle = double.infinity;
    var maxEle = -double.infinity;
    for (final s in samples) {
      if (s.ele < minEle) minEle = s.ele;
      if (s.ele > maxEle) maxEle = s.ele;
    }
    _minEle = minEle;
    _maxEle = maxEle;
    _totalDistMeters = samples.last.dist;
  }

  double get _width {
    final box = _key.currentContext?.findRenderObject() as RenderBox?;
    return box?.size.width ?? 0;
  }

  /// 屏幕横坐标 → 图表内横向比例（0~1）。
  double _fracAtX(double x, double width) {
    final w = width - _ElevationPainter.leftPad;
    if (w <= 0) return 0;
    return ((x - _ElevationPainter.leftPad) / w).clamp(0.0, 1.0);
  }

  /// 屏幕横坐标 → 轨迹累计距离（米），已考虑当前缩放与视野起点。
  double _distAtX(double x, double width) {
    final frac = _fracAtX(x, width);
    return ((_viewStart + frac / _zoom) * _totalDistMeters)
        .clamp(0.0, _totalDistMeters);
  }

  void _selectAtX(double x) {
    if (widget.onSelect == null) return;
    final w = _width;
    if (w <= 0 || _totalDistMeters <= 0) return;
    widget.onSelect!(_distAtX(x, w));
  }

  void _onTapUp(TapUpDetails d) {
    AppHaptics.selection();
    _selectAtX(d.localPosition.dx);
  }

  void _onDoubleTapDown(TapDownDetails d) {
    _doubleTapPos = d.localPosition;
  }

  void _onDoubleTap() {
    final w = _width;
    if (w <= 0) return;
    AppHaptics.selection();
    setState(() {
      if (_zoom > 1.01) {
        _zoom = 1.0;
        _viewStart = 0.0;
      } else {
        const target = 3.0;
        final frac = _fracAtX(_doubleTapPos.dx, w);
        final anchor = _viewStart + frac / _zoom;
        _zoom = target;
        _viewStart = (anchor - frac / target).clamp(0.0, 1.0 - 1.0 / target);
      }
    });
    _notifyZoomChanged();
  }

  void _resetZoom() {
    AppHaptics.selection();
    setState(() {
      _zoom = 1.0;
      _viewStart = 0.0;
    });
    _notifyZoomChanged();
  }

  Widget _zoomChip({
    required String label,
    required VoidCallback onTap,
  }) {
    return AppPressable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      semanticLabel: label,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: AppColors.forest.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          label,
          style: AppText.captionStrong.copyWith(color: AppColors.forest),
        ),
      ),
    );
  }

  Widget _colorTab(
    String label, {
    required bool active,
    required VoidCallback onTap,
  }) {
    return AppPressable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      semanticLabel: '按$label着色',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: active ? AppColors.forest : AppColors.surfaceAlt,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          label,
          style: AppText.captionStrong.copyWith(
            color: active ? AppColors.snow : AppColors.inkSub,
          ),
        ),
      ),
    );
  }

  String _slopeStatsText() {
    final s = _slopeStats;
    final parts = <String>[];
    final steep = s.steepestKm;
    if (steep != null) {
      final pct = steep.gradePercent;
      final sign = pct > 0 ? '+' : '';
      final whole = _totalDistMeters < 1000;
      parts.add('${whole ? '全程平均坡度' : '最陡 1 km'} $sign${pct.round()}%');
    }
    final climb = s.longestClimb;
    if (climb != null) {
      parts.add(
        '最长连续爬升 ${(climb.lengthMeters / 1000).toStringAsFixed(1)} km（+${climb.gainMeters.round()} m）',
      );
    }
    return parts.join(' · ');
  }

  /// 单指横向拖动：未放大时选点，放大后平移视野。纵向滑动不在此处理，交给页面滚动。
  void _onHorizontalDragStart(DragStartDetails d) {
    _lastDragX = d.localPosition.dx;
    if (_zoom > 1.01) return;
    AppHaptics.selection();
    _selectAtX(d.localPosition.dx);
  }

  void _onHorizontalDragUpdate(DragUpdateDetails d) {
    final w = _width;
    if (w <= 0) return;
    if (_zoom > 1.01) {
      final plotW = w - _ElevationPainter.leftPad;
      final dx = d.localPosition.dx - _lastDragX;
      _lastDragX = d.localPosition.dx;
      if (plotW <= 0) return;
      final span = 1.0 / _zoom;
      final maxStart = math.max(0.0, 1.0 - span);
      final newStart = (_viewStart - dx / plotW * span).clamp(0.0, maxStart);
      if ((newStart - _viewStart).abs() > 0.0001) {
        setState(() => _viewStart = newStart);
      }
      return;
    }
    _selectAtX(d.localPosition.dx);
  }

  void _onScaleStart(ScaleStartDetails d) {
    final w = _width;
    _startZoom = _zoom;
    _startViewStart = _viewStart;
    _baseScale = 1.0;
    _startFocalFrac = w > 0 ? _fracAtX(d.localFocalPoint.dx, w) : 0;
  }

  void _onScaleUpdate(ScaleUpdateDetails d) {
    final w = _width;
    if (w <= 0 || d.pointerCount < 2) return;
    final ratio = _baseScale > 0 ? d.scale / _baseScale : 1.0;
    final newZoom = (_startZoom * ratio).clamp(1.0, _maxZoom);
    final focalFrac = _fracAtX(d.localFocalPoint.dx, w);
    // 保持按下时焦点下的距离不漂移，同时支持双指平移
    final anchor = _startViewStart + _startFocalFrac / _startZoom;
    var newStart = anchor - focalFrac / newZoom;
    final maxStart = math.max(0.0, 1.0 - 1.0 / newZoom);
    newStart = newStart.clamp(0.0, maxStart);
    if ((newZoom - _zoom).abs() < 0.0001 &&
        (newStart - _viewStart).abs() < 0.0001) {
      return;
    }
    setState(() {
      _zoom = newZoom;
      _viewStart = newStart;
    });
    _notifyZoomChanged();
  }

  static List<_Sample> buildSamples(List<TrackPoint> pts) {
    const earthRadius = 6371000.0;
    double rad(double d) => d * math.pi / 180.0;

    final withEle = pts.where((p) => p.ele != null).toList();
    if (withEle.length < 2) return const [];

    // 先在全部轨迹点上累计距离与爬升，保证总里程准确；再按上限抽样用于绘制
    final n = withEle.length;
    final dists = List<double>.filled(n, 0);
    final asc = List<double>.filled(n, 0);
    var dist = 0.0;
    var cumAsc = 0.0;
    for (var i = 1; i < n; i++) {
      final a = withEle[i - 1];
      final b = withEle[i];
      final dLat = rad(b.lat - a.lat);
      final dLng = rad(b.lng - a.lng);
      final h = math.sin(dLat / 2) * math.sin(dLat / 2) +
          math.cos(rad(a.lat)) * math.cos(rad(b.lat)) * math.sin(dLng / 2) * math.sin(dLng / 2);
      dist += 2 * earthRadius * math.atan2(math.sqrt(h), math.sqrt(1 - h));
      final diff = b.ele! - a.ele!;
      if (diff >= 0.5) cumAsc += diff;
      dists[i] = dist;
      asc[i] = cumAsc;
    }

    // 放大查看细节时保留更多采样点（最多 1600 个）
    const maxSamples = 1600;
    final stride = n > maxSamples ? (n / maxSamples).ceil() : 1;
    final samples = <_Sample>[];
    for (var i = 0; i < n; i += stride) {
      samples.add(_Sample(dists[i], withEle[i].ele!, asc[i], 0));
    }
    if (samples.last.dist < dists.last) {
      samples.add(_Sample(dists.last, withEle.last.ele!, asc.last, 0));
    }
    final totalAsc = cumAsc;
    // 每段坡度（%）：相邻采样点高差 / 水平距离，供坡度着色使用
    final out = <_Sample>[];
    var prevDist = 0.0;
    var prevEle = samples.first.ele;
    for (var i = 0; i < samples.length; i++) {
      final s = samples[i];
      final seg = s.dist - prevDist;
      final grade = i == 0 || seg <= 0.5 ? 0.0 : (s.ele - prevEle) / seg * 100;
      out.add(_Sample(
        s.dist,
        s.ele,
        s.cumAsc,
        math.max(0.0, totalAsc - s.cumAsc),
        grade,
      ));
      prevDist = s.dist;
      prevEle = s.ele;
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    // 轨迹点变化但 State 尚未 didUpdateWidget 时兜底一次
    if (!identical(_preparedFor, widget.points)) _prepare();
    final samples = _samples;
    if (samples.length < 2) return const SizedBox.shrink();

    final minEle = _minEle;
    final maxEle = _maxEle;
    final overrideKm = widget.totalKmOverride;
    final totalKm = overrideKm != null && overrideKm > 0
        ? overrideKm
        : _totalDistMeters / 1000;

    // 放大后纵轴自动贴合当前可见路段的真实海拔范围，细节变化才看得出来
    var chartMin = minEle;
    var chartMax = maxEle;
    if (_zoom > 1.01 && _totalDistMeters > 0) {
      final startD = _viewStart * _totalDistMeters;
      final endD = math.min(
        _totalDistMeters,
        (_viewStart + 1.0 / _zoom) * _totalDistMeters,
      );
      var lo = double.infinity;
      var hi = -double.infinity;
      for (final s in samples) {
        if (s.dist < startD || s.dist > endD) continue;
        if (s.ele < lo) lo = s.ele;
        if (s.ele > hi) hi = s.ele;
      }
      if (lo.isFinite && hi.isFinite) {
        final span = math.max(hi - lo, 4.0);
        final pad = span * 0.15;
        chartMin = lo - pad;
        chartMax = hi + pad;
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            const Text(
              '海拔剖面',
              style: AppText.headline,
            ),
            const Spacer(),
            Text.rich(
              TextSpan(
                style: AppText.bodySmall.copyWith(color: AppColors.inkSub),
                children: [
                  const TextSpan(text: '最低 '),
                  TextSpan(
                    text: '${minEle.round()} m',
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      color: AppColors.forest,
                    ),
                  ),
                  const TextSpan(text: '  ·  最高 '),
                  TextSpan(
                    text: '${maxEle.round()} m',
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      color: AppColors.sunriseInk,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        if (widget.onSlopeModeChanged != null) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              _colorTab(
                '海拔',
                active: !widget.slopeMode,
                onTap: () => widget.onSlopeModeChanged!(false),
              ),
              const SizedBox(width: 6),
              _colorTab(
                '坡度',
                active: widget.slopeMode,
                onTap: () => widget.onSlopeModeChanged!(true),
              ),
            ],
          ),
        ],
        const SizedBox(height: 12),
        RepaintBoundary(
          child: RawGestureDetector(
            behavior: HitTestBehavior.opaque,
            gestures: <Type, GestureRecognizerFactory>{
              TapGestureRecognizer:
                  GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
                () => TapGestureRecognizer(),
                (instance) {
                  if (widget.onSelect != null) instance.onTapUp = _onTapUp;
                },
              ),
              DoubleTapGestureRecognizer:
                  GestureRecognizerFactoryWithHandlers<DoubleTapGestureRecognizer>(
                () => DoubleTapGestureRecognizer(),
                (instance) => instance
                  ..onDoubleTapDown = _onDoubleTapDown
                  ..onDoubleTap = _onDoubleTap,
              ),
              HorizontalDragGestureRecognizer: GestureRecognizerFactoryWithHandlers<
                  HorizontalDragGestureRecognizer>(
                () => HorizontalDragGestureRecognizer(),
                (instance) => instance
                  ..onStart = _onHorizontalDragStart
                  ..onUpdate = _onHorizontalDragUpdate,
              ),
              _TwoFingerScaleGestureRecognizer: GestureRecognizerFactoryWithHandlers<
                  _TwoFingerScaleGestureRecognizer>(
                () => _TwoFingerScaleGestureRecognizer(debugOwner: this),
                (instance) => instance
                  ..onStart = _onScaleStart
                  ..onUpdate = _onScaleUpdate,
              ),
            },
            child: SizedBox(
              key: _key,
              height: 200,
              width: double.infinity,
              child: CustomPaint(
                painter: _ElevationPainter(
                  samples: samples,
                  minEle: chartMin,
                  maxEle: chartMax,
                  totalKm: totalKm,
                  userDist: widget.userDist,
                  selectedDist: widget.selectedDist,
                  zoom: _zoom,
                  viewStart: _viewStart,
                  reveal: _reveal,
                  slopeMode: widget.slopeMode,
                ),
              ),
            ),
          ),
        ),
        if (widget.slopeMode) ...[
          const SizedBox(height: 8),
          const Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _SlopeLegendDot(colorIndex: 0, label: '缓坡 <8%'),
                    SizedBox(height: 4),
                    _SlopeLegendDot(colorIndex: 2, label: '陡坡 15–25%'),
                  ],
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _SlopeLegendDot(colorIndex: 1, label: '中坡 8–15%'),
                    SizedBox(height: 4),
                    _SlopeLegendDot(colorIndex: 3, label: '极陡 ≥25%'),
                  ],
                ),
              ),
            ],
          ),
          if (_slopeStatsText().isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              _slopeStatsText(),
              style: AppText.bodySmall.copyWith(
                color: AppColors.inkSub,
                height: 1.35,
              ),
            ),
          ],
        ],
        if (widget.onSelect != null && _zoom > 1.01) ...[
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: _zoomChip(label: '重置', onTap: _resetZoom),
          ),
        ],
      ],
    );
  }
}

/// 只有双指按下才参与缩放识别；单指移动不喂给它，避免抢走页面纵向滚动与横向选点。
class _TwoFingerScaleGestureRecognizer extends ScaleGestureRecognizer {
  _TwoFingerScaleGestureRecognizer({super.debugOwner});

  final Set<int> _active = <int>{};

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerDownEvent) {
      _active.add(event.pointer);
    } else if (event is PointerUpEvent || event is PointerCancelEvent) {
      _active.remove(event.pointer);
    }
    if (event is PointerMoveEvent && _active.length < 2) return;
    super.handleEvent(event);
  }
}

class _Sample {
  const _Sample(this.dist, this.ele, this.cumAsc, this.remainAsc, [this.grade = 0]);
  final double dist;
  final double ele;

  /// 到该点为止的累计爬升（米）。
  final double cumAsc;

  /// 从该点到终点的剩余爬升（米）。
  final double remainAsc;

  /// 与本采样点前一段的坡度（%），正为爬升、负为下降。
  final double grade;
}

/// 坡度图例圆点 + 文字。
class _SlopeLegendDot extends StatelessWidget {
  const _SlopeLegendDot({required this.colorIndex, required this.label});

  final int colorIndex;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(
            color: AppColors.slopeRamp[colorIndex],
            shape: BoxShape.circle,
          ),
        ),
        const SizedBox(width: 4),
        Text(label, style: AppText.bodySmall.copyWith(color: AppColors.inkSub)),
      ],
    );
  }
}

class _ElevationPainter extends CustomPainter {
  _ElevationPainter({
    required this.samples,
    required this.minEle,
    required this.maxEle,
    required this.totalKm,
    this.userDist,
    this.selectedDist,
    this.zoom = 1.0,
    this.viewStart = 0.0,
    this.reveal,
    this.slopeMode = false,
  }) : super(repaint: Listenable.merge([selectedDist, reveal]));

  final List<_Sample> samples;
  final double minEle;
  final double maxEle;
  final double totalKm;
  final double? userDist;
  final ValueListenable<double?>? selectedDist;

  /// 「描线落墨」进度（0→1），仅驱动重绘，不重建组件。
  final Animation<double>? reveal;

  /// 横向缩放倍数（1 为全览）与可见窗口起点占比。
  final double zoom;
  final double viewStart;

  /// 按坡度着色（false = 按海拔渐变着色）。
  final bool slopeMode;

  static const topPad = 12.0;
  static const bottomPad = 26.0;
  static const leftPad = 34.0;

  // 静态内容缓存：拖动游标时只重画游标气泡，不再重复构建路径与排版文字
  Size? _cacheSize;
  List<_Sample>? _cacheSamples;
  double _cacheZoom = 1;
  double _cacheViewStart = 0;
  Path? _linePath;
  Path? _areaPath;
  final List<TextPainter> _staticLabels = [];
  final List<Offset> _staticLabelPositions = [];
  double _cacheChartH = 0;
  double _cacheChartW = 0;
  double _cacheRange = 1;
  double _cacheTotalDist = 0;
  double _cacheVisibleEnd = 0;
  int _cacheMaxIdx = 0;
  int _cacheMinIdx = 0;
  final List<double> _tickXs = [];

  double _xOf(double d) {
    final visible = 1.0 / _cacheZoom;
    final frac = (d / _cacheTotalDist - _cacheViewStart) / visible;
    return leftPad + frac * _cacheChartW;
  }

  double _yOf(double ele) =>
      topPad + _cacheChartH - (ele - minEle) / _cacheRange * _cacheChartH * 0.9 - 2;

  /// 找到累计距离所在的采样段下标（samples 距离单调不减，二分 O(log n)）。
  int _segmentIndex(double d) {
    var lo = 1;
    var hi = samples.length - 1;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (samples[mid].dist >= d) {
        hi = mid;
      } else {
        lo = mid + 1;
      }
    }
    return lo;
  }

  double _eleAt(double d) {
    final clamped = d.clamp(0.0, _cacheTotalDist);
    final i = _segmentIndex(clamped);
    final seg = samples[i].dist - samples[i - 1].dist;
    final t = seg > 0 ? (clamped - samples[i - 1].dist) / seg : 0.0;
    return samples[i - 1].ele + (samples[i].ele - samples[i - 1].ele) * t;
  }

  // 在 d 处按线性插值取剩余爬升，与剖面曲线保持一致
  double _remainAscAt(double d) {
    final clamped = d.clamp(0.0, _cacheTotalDist);
    final i = _segmentIndex(clamped);
    final seg = samples[i].dist - samples[i - 1].dist;
    final t = seg > 0 ? (clamped - samples[i - 1].dist) / seg : 0.0;
    return samples[i - 1].remainAsc +
        (samples[i].remainAsc - samples[i - 1].remainAsc) * t;
  }

  void _buildStaticCache(Size size) {
    final chartH = size.height - topPad - bottomPad;
    final chartW = size.width - leftPad;
    final totalDist = samples.last.dist;
    final range = math.max(maxEle - minEle, 1.0);
    _cacheSize = size;
    _cacheSamples = samples;
    _cacheZoom = zoom;
    _cacheViewStart = viewStart;
    _cacheChartH = chartH;
    _cacheChartW = chartW;
    _cacheRange = range;
    _cacheTotalDist = totalDist;
    final visibleSpan = 1.0 / zoom;
    _cacheVisibleEnd = math.min(
      totalDist,
      (viewStart + visibleSpan) * totalDist,
    );
    var maxIdx = 0;
    var minIdx = 0;
    for (var i = 1; i < samples.length; i++) {
      if (samples[i].ele > samples[maxIdx].ele) maxIdx = i;
      if (samples[i].ele < samples[minIdx].ele) minIdx = i;
    }
    _cacheMaxIdx = maxIdx;
    _cacheMinIdx = minIdx;
    _staticLabels.clear();
    _staticLabelPositions.clear();
    _tickXs.clear();

    const labelStyle = AppText.metricLabel;
    const endStyle = AppText.metricCaption;
    TextPainter label(String text, {TextStyle style = labelStyle}) {
      return TextPainter(
        text: TextSpan(text: text, style: style),
        textDirection: TextDirection.ltr,
      )..layout();
    }

    // Y 轴海拔刻度（等分 3 段）
    for (var i = 0; i <= 3; i++) {
      final y = topPad + chartH / 3 * i;
      final ele = maxEle - (range * i / 3);
      _staticLabels.add(label('${ele.round()} m'));
      _staticLabelPositions.add(Offset(0, y - 6));
    }

    // X 轴距离刻度：按当前可见范围计算，放大后自动切换为更细的间隔
    final visStart = viewStart * totalDist;
    final visEnd = _cacheVisibleEnd;
    final visKm = math.max((visEnd - visStart) / 1000, 0.001);
    final tickKm = _niceTick(visKm);
    final firstKm = (visStart / 1000 / tickKm).ceil() * tickKm;
    final lastKm = visEnd / 1000;
    var km = firstKm;
    var guard = 0;
    while (km <= lastKm + 1e-9 && guard++ < 20) {
      final x = _xOf(km * 1000);
      if (x >= leftPad - 0.5 && x < size.width - 42) {
        _tickXs.add(x);
        final tp = label(_tickLabel(km, tickKm));
        _staticLabels.add(tp);
        _staticLabelPositions.add(Offset(x - tp.width / 2, size.height - 15));
      }
      km += tickKm;
    }
    final endKm = totalDist > 0 ? visEnd / totalDist * totalKm : totalKm;
    final endLabel = '${endKm.toStringAsFixed(endKm >= 10 ? 1 : 2)} km';
    final endTp = label(endLabel, style: endStyle);
    _staticLabels.add(endTp);
    _staticLabelPositions.add(Offset(size.width - endTp.width, size.height - 15));

    // 剖面路径只构建一次（含可见窗口外的点，绘制时裁剪）
    final line = Path();
    final area = Path();
    for (var i = 0; i < samples.length; i++) {
      final x = _xOf(samples[i].dist);
      final y = _yOf(samples[i].ele);
      if (i == 0) {
        line.moveTo(x, y);
        area.moveTo(x, topPad + chartH);
        area.lineTo(x, y);
      } else {
        line.lineTo(x, y);
        area.lineTo(x, y);
      }
    }
    area.lineTo(_xOf(samples.last.dist), topPad + chartH);
    area.close();
    _linePath = line;
    _areaPath = area;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final chartH = size.height - topPad - bottomPad;
    final totalDist = samples.last.dist;
    if (totalDist <= 0 || chartH <= 0) return;
    if (_cacheSize != size ||
        !identical(_cacheSamples, samples) ||
        _cacheZoom != zoom ||
        _cacheViewStart != viewStart ||
        _linePath == null) {
      _buildStaticCache(size);
    }
    final line = _linePath!;
    final area = _areaPath!;

    // 水平参考线（细虚线）+ 底部基线，降低网格存在感、突出剖面本身
    final gridPaint = Paint()
      ..color = AppColors.line.withValues(alpha: 0.62)
      ..strokeWidth = 0.8
      ..style = PaintingStyle.stroke;
    final basePaint = Paint()
      ..color = AppColors.line.withValues(alpha: 0.95)
      ..strokeWidth = 0.9;
    for (var i = 0; i <= 3; i++) {
      final y = topPad + _cacheChartH / 3 * i;
      if (i == 3) {
        canvas.drawLine(Offset(leftPad, y), Offset(size.width, y), basePaint);
      } else {
        _drawDashedLine(canvas, Offset(leftPad, y), Offset(size.width, y), gridPaint);
      }
    }
    // 垂直参考线：对应距离刻度
    final vGridPaint = Paint()
      ..color = AppColors.line.withValues(alpha: 0.34)
      ..strokeWidth = 0.7
      ..style = PaintingStyle.stroke;
    for (final x in _tickXs) {
      if (x > leftPad + 2 && x < size.width - 2) {
        _drawDashedLine(
          canvas,
          Offset(x, topPad),
          Offset(x, topPad + _cacheChartH),
          vGridPaint,
          dash: 2.5,
          gap: 3.5,
        );
      }
    }
    for (var i = 0; i < _staticLabels.length; i++) {
      _staticLabels[i].paint(canvas, _staticLabelPositions[i]);
    }

    // 等高线配色：低处松林绿、高处日出暖橙，竖向渐变与纵轴海拔一一对应
    final plot = Rect.fromLTWH(leftPad, topPad, _cacheChartW, _cacheChartH);
    final fillPaint = AppElevationPaint.fill(plot);
    final linePaint = AppElevationPaint.line(plot);
    final lineShadow = AppElevationPaint.shadow();

    // 放大时把曲线裁剪在绘图区内，避免窗口外的线段画到坐标轴上；
    // 入场时再叠加一层随进度推进的裁剪，形成从左到右的「描线落墨」。
    final sweepT = reveal == null ? 1.0 : reveal!.value.clamp(0.0, 1.0);
    final sweeping = sweepT < 1.0;
    canvas.save();
    canvas.clipRect(
      Rect.fromLTWH(leftPad, 0, _cacheChartW, topPad + _cacheChartH + 6),
    );
    if (sweeping) {
      canvas.clipRect(
        Rect.fromLTWH(leftPad, 0, _cacheChartW * sweepT, topPad + _cacheChartH + 6),
      );
    }
    if (slopeMode) {
      // 坡度模式：浅底面积 + 按坡度分色的折线段
      canvas.drawPath(
        area,
        Paint()..color = AppColors.forestLight.withValues(alpha: 0.10),
      );
      final segPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4
        ..strokeCap = StrokeCap.round;
      for (var i = 1; i < samples.length; i++) {
        final a = samples[i - 1];
        final b = samples[i];
        segPaint.color = AppColors.slopeRamp[slopeBandOf(b.grade).index];
        canvas.drawLine(
          Offset(_xOf(a.dist), _yOf(a.ele)),
          Offset(_xOf(b.dist), _yOf(b.ele)),
          segPaint,
        );
      }
    } else {
      canvas.drawPath(area, fillPaint);
      canvas.drawPath(line, lineShadow);
      canvas.drawPath(line, linePaint);
    }
    canvas.restore();
    if (sweeping && sweepT > 0.02) {
      // 笔尖落墨：描线行进处的一滴日出橙，与地图游标同色
      final frac = (_cacheViewStart + sweepT / _cacheZoom).clamp(0.0, 1.0);
      final tip = Offset(
        leftPad + _cacheChartW * sweepT,
        _yOf(_eleAt(frac * _cacheTotalDist)),
      );
      canvas.drawCircle(tip, 7.5, Paint()..color = AppColors.sunrise.withValues(alpha: 0.22));
      canvas.drawCircle(tip, 3.4, Paint()..color = AppColors.sunrise);
    }

    // 最高点 / 最低点：在曲线上标出极值位置与读数；拖动游标时让位给气泡
    final hasSelection = selectedDist?.value != null;
    _drawExtremeMarker(
      canvas,
      size,
      _cacheMaxIdx,
      isMax: true,
      showLabel: !hasSelection,
    );
    _drawExtremeMarker(
      canvas,
      size,
      _cacheMinIdx,
      isMax: false,
      showLabel: !hasSelection,
    );

    // 我的位置：蓝色竖线 + 圆点（与地图上的定位蓝点一致）
    if (userDist != null && userDist! >= 0 && userDist! <= totalDist) {
      final ux = _xOf(userDist!);
      if (ux >= leftPad - 8 && ux <= size.width + 8) {
        final uy = _yOf(_eleAt(userDist!));
        canvas.drawLine(
          Offset(ux, topPad),
          Offset(ux, topPad + _cacheChartH),
          Paint()
            ..color = AppColors.blue.withValues(alpha: 0.55)
            ..strokeWidth = 1.4,
        );
        canvas.drawCircle(
          Offset(ux, uy),
          8,
          Paint()..color = AppColors.blue.withValues(alpha: 0.16),
        );
        canvas.drawCircle(Offset(ux, uy), 4.5, Paint()..color = AppColors.blue);
        canvas.drawCircle(
          Offset(ux, uy),
          4.5,
          Paint()
            ..color = Colors.white
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.6,
        );
      }
    }

    // 选中游标：带信息气泡（距离 + 海拔）
    final selDist = selectedDist?.value;
    if (selDist != null) {
      final sx = _xOf(selDist.clamp(0.0, totalDist));
      if (sx >= leftPad - 10 && sx <= size.width + 10) {
        final sEle = _eleAt(selDist);
        final sy = _yOf(sEle);

        // 竖直游标线（虚线感：细线 + 半透明）
        canvas.drawLine(
          Offset(sx, topPad - 4),
          Offset(sx, topPad + _cacheChartH),
          Paint()
            ..color = AppColors.forestDeep.withValues(alpha: 0.55)
            ..strokeWidth = 1.2,
        );
        // 日出橙光晕 + 圆点，和头图里的太阳呼应
        canvas.drawCircle(
          Offset(sx, sy),
          10,
          Paint()..color = AppColors.sunrise.withValues(alpha: 0.22),
        );
        canvas.drawCircle(Offset(sx, sy), 5.5, Paint()..color = AppColors.sunrise);
        canvas.drawCircle(
          Offset(sx, sy),
          5.5,
          Paint()
            ..color = AppColors.snow
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.2,
        );

        // 信息气泡：第一行距离 + 海拔，第二行剩余爬升，拖动即读，无需切换
        _drawInfoBubble(
          canvas,
          sx,
          sy,
          '${(selDist / 1000).toStringAsFixed(2)} km · 海拔 ${sEle.round()} m',
          '剩余爬升 ${_remainAscAt(selDist).round()} m',
          size.width,
        );
      }
    }
  }

  void _drawExtremeMarker(
    Canvas canvas,
    Size size,
    int index, {
    required bool isMax,
    bool showLabel = true,
  }) {
    if (index < 0 || index >= samples.length) return;
    final s = samples[index];
    final x = _xOf(s.dist);
    if (x < leftPad || x > size.width) return;
    final y = _yOf(s.ele);
    final color = isMax ? AppColors.sunriseInk : AppColors.forest;

    canvas.drawCircle(Offset(x, y), 6, Paint()..color = AppColors.surface);
    canvas.drawCircle(Offset(x, y), 3.6, Paint()..color = color);
    if (!showLabel) return;

    final tp = TextPainter(
      text: TextSpan(
        text: '${isMax ? '最高' : '最低'} ${s.ele.round()} m',
        style: AppText.caption.copyWith(
          color: color,
          fontWeight: FontWeight.w700,
          height: 1.0,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    const padH = 5.0;
    const padV = 3.0;
    final w = tp.width + padH * 2;
    final h = tp.height + padV * 2;
    var left = x + 7;
    if (left + w > size.width - 2) left = x - 7 - w;
    left = left.clamp(leftPad, math.max(leftPad, size.width - w));
    final bottom = topPad + _cacheChartH;
    var top = isMax ? y - h - 6 : y + 6;
    if (isMax && top < topPad) top = y + 8;
    if (!isMax && top + h > bottom) top = y - h - 8;
    top = top.clamp(topPad, math.max(topPad, bottom - h));

    final rect = RRect.fromRectAndRadius(
      Rect.fromLTWH(left, top, w, h),
      const Radius.circular(5),
    );
    canvas.drawRRect(
      rect,
      Paint()..color = AppColors.surface.withValues(alpha: 0.94),
    );
    canvas.drawRRect(
      rect,
      Paint()
        ..color = color.withValues(alpha: 0.35)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.8,
    );
    tp.paint(canvas, Offset(left + padH, top + padV));
  }

  static void _drawDashedLine(
    Canvas canvas,
    Offset a,
    Offset b,
    Paint paint, {
    double dash = 3.0,
    double gap = 4.0,
  }) {
    final total = (b - a).distance;
    if (total <= 0) return;
    final dir = (b - a) / total;
    var pos = 0.0;
    while (pos < total) {
      final end = math.min(pos + dash, total);
      canvas.drawLine(a + dir * pos, a + dir * end, paint);
      pos = end + gap;
    }
  }

  void _drawInfoBubble(
    Canvas canvas,
    double x,
    double y,
    String line1,
    String line2,
    double maxWidth,
  ) {
    final tp1 = TextPainter(
      text: TextSpan(
        text: line1,
        style: AppText.captionStrong.copyWith(color: Colors.white),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final tp2 = TextPainter(
      text: TextSpan(
        text: line2,
        style: AppText.caption.copyWith(color: AppColors.mossSoft),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final bubbleW = math.max(tp1.width, tp2.width) + 16;
    const padV = 6.0;
    const lineGap = 2.0;
    final bubbleH = padV + tp1.height + lineGap + tp2.height + padV;
    var left = x - bubbleW / 2;
    if (left < leftPad) left = leftPad;
    if (left + bubbleW > maxWidth) left = maxWidth - bubbleW;
    final top = y - bubbleH - 12 < 0 ? y + 12 : y - bubbleH - 12;

    final rrect = RRect.fromRectAndRadius(
      Rect.fromLTWH(left, top, bubbleW, bubbleH),
      const Radius.circular(9),
    );
    canvas.drawRRect(
      rrect,
      Paint()..color = AppColors.forestDeep.withValues(alpha: 0.94),
    );
    // 底部小三角
    final tri = Path()
      ..moveTo(x - 4, top + bubbleH)
      ..lineTo(x, top + bubbleH + 5)
      ..lineTo(x + 4, top + bubbleH)
      ..close();
    canvas.drawPath(tri, Paint()..color = AppColors.forestDeep.withValues(alpha: 0.94));
    tp1.paint(canvas, Offset(left + 8, top + padV));
    tp2.paint(canvas, Offset(left + 8, top + padV + tp1.height + lineGap));
  }

  /// 选一个“好看”的刻度间隔（1/2/5 × 10^n），使刻度数落在 4~6。
  static double _niceTick(double km) {
    if (km <= 0) return 1;
    final raw = km / 5;
    final exp = (math.log(raw) / math.ln10).floor();
    final base = math.pow(10, exp).toDouble();
    for (final m in [1.0, 2.0, 5.0, 10.0]) {
      final t = base * m;
      if (km / t <= 6) return t;
    }
    return base * 10;
  }

  static String _tickLabel(double km, double tickKm) {
    if (tickKm >= 1 && (km - km.roundToDouble()).abs() < 1e-6) {
      return km.toStringAsFixed(0);
    }
    return km.toStringAsFixed(1);
  }

  @override
  bool shouldRepaint(covariant _ElevationPainter oldDelegate) {
    return !identical(oldDelegate.samples, samples) ||
        oldDelegate.minEle != minEle ||
        oldDelegate.maxEle != maxEle ||
        oldDelegate.totalKm != totalKm ||
        oldDelegate.userDist != userDist ||
        oldDelegate.selectedDist != selectedDist ||
        oldDelegate.zoom != zoom ||
        oldDelegate.viewStart != viewStart ||
        oldDelegate.reveal != reveal ||
        oldDelegate.slopeMode != slopeMode;
  }
}
