import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../theme.dart';

/// 山野装饰组件：把 logo 里的高山、日出、白线小径与等高线
/// 变成可复用的轻量装饰，不依赖任何图片资源。

/// 柔和山脊路径：把折线拐点用二次贝塞尔圆滑过渡，让山峰不再尖锐。
/// [points] 为归一化坐标（0~1），[roundness] 越大峰顶越圆润。
Path buildSoftRidgePath(
  List<Offset> points,
  Size size, {
  double roundness = 0.42,
}) {
  final path = Path();
  final n = points.length;
  if (n == 0) return path;
  Offset at(int i) {
    final p = points[i];
    return Offset(p.dx * size.width, p.dy.clamp(0.0, 1.0) * size.height);
  }

  final first = at(0);
  path.moveTo(first.dx, first.dy);
  for (var i = 1; i < n - 1; i++) {
    final prev = at(i - 1);
    final cur = at(i);
    final next = at(i + 1);
    final inLen = (cur - prev).distance;
    final outLen = (next - cur).distance;
    final radius = math.min(inLen, outLen) * roundness;
    final entry = inLen > 0 ? Offset.lerp(cur, prev, radius / inLen)! : cur;
    final exit = outLen > 0 ? Offset.lerp(cur, next, radius / outLen)! : cur;
    path.lineTo(entry.dx, entry.dy);
    path.quadraticBezierTo(cur.dx, cur.dy, exit.dx, exit.dy);
  }
  final last = at(n - 1);
  path.lineTo(last.dx, last.dy);
  return path;
}

/// 首页山野头图：深林渐变 + 日出光晕 + 等高线 + 层叠山脊 + 蜿蜒小径。
/// 叠加呼吸晨光、薄雾、归鸟、微尘与沿小径上行的光点；只重绘画布，不重建组件。
class AlpineHeaderArt extends StatefulWidget {
  const AlpineHeaderArt({super.key});

  @override
  State<AlpineHeaderArt> createState() => _AlpineHeaderArtState();
}

class _AlpineHeaderArtState extends State<AlpineHeaderArt>
    with SingleTickerProviderStateMixin {
  static const Duration _cycle = Duration(seconds: 26);
  static const Duration _frameStep = Duration(milliseconds: 50); // 20fps
  // 进场时播放约 5s 氛围动效即可，长时间静置不持续重绘整块头图，避免耗电与掉帧
  static const Duration _ambientWindow = Duration(seconds: 5);
  final ValueNotifier<double> _life = ValueNotifier<double>(0);
  late final Ticker _ticker;
  Timer? _stopTimer;
  Duration _lastPaint = Duration.zero;
  bool _tickerModeEnabled = true;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick);
    _startAmbient();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final enabled = TickerMode.valuesOf(context).enabled;
    if (enabled == _tickerModeEnabled) return;
    _tickerModeEnabled = enabled;
    if (enabled) {
      _startAmbient();
    } else {
      _stopTimer?.cancel();
      _ticker.stop();
    }
  }

  void _startAmbient() {
    _stopTimer?.cancel();
    _lastPaint = Duration.zero;
    _life.value = 0;
    if (!_ticker.isActive) _ticker.start();
    _stopTimer = Timer(_ambientWindow, _ticker.stop);
  }

  void _onTick(Duration elapsed) {
    if (elapsed - _lastPaint < _frameStep) return;
    _lastPaint = elapsed;
    _life.value =
        (elapsed.inMicroseconds % _cycle.inMicroseconds) /
        _cycle.inMicroseconds;
  }

  @override
  void dispose() {
    _stopTimer?.cancel();
    _ticker.dispose();
    _life.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
        fit: StackFit.expand,
        children: [
          // 静态山景与氛围层各自成层：氛围动画重绘时不再重画整幅山脊/渐变
          const RepaintBoundary(
            child: CustomPaint(
              painter: AlpineScenePainter(
                showTrail: true,
                showContours: true,
                showSun: true,
                ridges: 3,
              ),
              child: SizedBox.expand(),
            ),
          ),
          RepaintBoundary(
            child: CustomPaint(
              painter: _HeaderLifePainter(_life),
              child: const SizedBox.expand(),
            ),
          ),
        ],
      );
  }
}

/// 头图氛围层：呼吸晨光、飘动薄雾、掠过的归鸟、上浮微尘与沿小径移动的光点。
class _HeaderLifePainter extends CustomPainter {
  _HeaderLifePainter(this.t) : super(repaint: t);

  final ValueListenable<double> t;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final time = t.value; // 0..1 整轮循环（26s），所有相位取整周期保证首尾无缝

    // 1. 日出光晕缓慢呼吸（约 4.3s 一次）
    final pulse = 0.5 - 0.5 * math.cos(time * 2 * math.pi * 6.0);
    final sun = Offset(w * 0.80, h * 0.32);
    final glowR = math.min(w * 0.52, h * 1.05) * (0.92 + 0.12 * pulse);
    canvas.drawCircle(
      sun,
      glowR,
      Paint()
        ..shader = RadialGradient(
          colors: [
            AppArt.sunGlow.withValues(alpha: 0.08 + 0.10 * pulse),
            AppArt.sunGlow.withValues(alpha: 0.04 * pulse),
            AppArt.sunGlow.withValues(alpha: 0),
          ],
          stops: const [0.0, 0.42, 1.0],
        ).createShader(Rect.fromCircle(center: sun, radius: glowR)),
    );

    // 2. 山间薄雾：两缕柔光带缓慢横向飘过
    final mistPaint = Paint();
    void drawMist(double phase, double y, double widthFactor, double heightFactor, double alpha) {
      final x = -w * 0.35 + (w * 1.7) * phase;
      final rect = Rect.fromCenter(
        center: Offset(x, h * y),
        width: w * widthFactor,
        height: h * heightFactor,
      );
      mistPaint.shader = RadialGradient(
        colors: [Colors.white.withValues(alpha: alpha), Colors.white.withValues(alpha: 0)],
      ).createShader(rect);
      canvas.drawOval(rect, mistPaint);
    }

    drawMist((time + 0.12) % 1.0, 0.60, 0.62, 0.30, 0.075);
    drawMist((time + 0.58) % 1.0, 0.74, 0.75, 0.26, 0.05);

    // 3. 归鸟：两只极小的飞鸟偶尔掠过天际
    final birdPhase = (time + 0.28) % 1.0;
    if (birdPhase < 0.82) {
      final p = birdPhase / 0.82;
      final fade = math.sin(p * math.pi).clamp(0.0, 1.0);
      final baseX = w * (-0.08 + 1.2 * p);
      final baseY = h * (0.30 + 0.06 * math.sin(p * math.pi));
      final flap = math.sin(time * 2 * math.pi * 52); // 约 2 次/秒扇动
      final birdPaint = Paint()
        ..color = AppColors.snow.withValues(alpha: 0.36 * fade)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.3
        ..strokeCap = StrokeCap.round;
      void bird(double x, double y, double scale) {
        final span = 4.2 * scale;
        final lift = 2.4 * scale * flap;
        final path = Path()
          ..moveTo(x - span, y - lift)
          ..quadraticBezierTo(x - span * 0.45, y - 1.0 * scale, x, y)
          ..quadraticBezierTo(x + span * 0.45, y - 1.0 * scale, x + span, y - lift);
        canvas.drawPath(path, birdPaint);
      }

      bird(baseX, baseY, 1.0);
      bird(baseX - w * 0.045, baseY + h * 0.035, 0.75);
    }

    // 4. 暖色微尘：林间缓缓上浮的几粒光点
    final dustPaint = Paint();
    for (var i = 0; i < 5; i++) {
      final speed = 1 + (i % 2);
      final cyc = (time * speed + i * 0.21) % 1.0;
      final x = w * (0.12 + 0.19 * i) +
          math.sin((time * 3 + i * 0.27) * 2 * math.pi) * w * 0.018;
      final y = h * (0.92 - 0.62 * cyc);
      final alpha = math.sin(cyc * math.pi).clamp(0.0, 1.0) * 0.42;
      if (alpha <= 0.01) continue;
      dustPaint.color = AppArt.dust.withValues(alpha: alpha);
      canvas.drawCircle(Offset(x, y), 1.2 + (i % 3) * 0.45, dustPaint);
    }

    // 5. 沿白色小径缓慢上行的光点，指向日出
    final trailPhase = (time * 2) % 1.0;
    if (trailPhase < 0.56) {
      final p = trailPhase / 0.56;
      final fade = math.sin(p * math.pi).clamp(0.0, 1.0);
      final metric = AlpineScenePainter.headerTrailPath(size).computeMetrics().first;
      final tangent = metric.getTangentForOffset(metric.length * p);
      if (tangent != null) {
        final pos = tangent.position;
        canvas.drawCircle(
          pos,
          10,
          Paint()
            ..shader = RadialGradient(
              colors: [
                AppArt.sunHalo.withValues(alpha: 0.38 * fade),
                AppColors.sunrise.withValues(alpha: 0),
              ],
            ).createShader(Rect.fromCircle(center: pos, radius: 10)),
        );
        canvas.drawCircle(
          pos,
          2.0,
          Paint()..color = AppArt.sunCore.withValues(alpha: 0.95 * fade),
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _HeaderLifePainter oldDelegate) =>
      !identical(oldDelegate.t, t);
}

/// 通用山野场景画笔：头图 / 登录页横幅 / 详情核心卡共用同一套语言。
class AlpineScenePainter extends CustomPainter {
  const AlpineScenePainter({
    this.showTrail = false,
    this.showContours = true,
    this.showSun = true,
    this.ridges = 3,
    this.gradient = AppGradients.forest,
    this.sunCenter = const Offset(0.80, 0.32),
    this.denseRidges = false,
    this.trailOpacity = 0.82,
    this.trailWidth = 2.4,
  });

  final bool showTrail;
  final double trailOpacity;
  final double trailWidth;
  final bool showContours;
  final bool showSun;
  final int ridges;
  final Gradient gradient;
  final Offset sunCenter;

  /// true 时山脊抬高到卡片中下部，用于较矮的核心数据卡
  final bool denseRidges;

  // 山脊轮廓（归一化 x 0~1，y 0~1），直线折线还原 logo 的几何山形
  static const List<List<Offset>> _ridgeSets = [
    // 远山
    [
      Offset(0.00, 0.72),
      Offset(0.10, 0.58),
      Offset(0.20, 0.66),
      Offset(0.34, 0.44),
      Offset(0.46, 0.64),
      Offset(0.58, 0.52),
      Offset(0.72, 0.68),
      Offset(0.84, 0.54),
      Offset(0.94, 0.64),
      Offset(1.00, 0.58),
    ],
    // 中景
    [
      Offset(0.00, 0.80),
      Offset(0.12, 0.68),
      Offset(0.24, 0.76),
      Offset(0.38, 0.58),
      Offset(0.52, 0.78),
      Offset(0.64, 0.70),
      Offset(0.78, 0.82),
      Offset(0.90, 0.70),
      Offset(1.00, 0.78),
    ],
    // 近景
    [
      Offset(0.00, 0.90),
      Offset(0.16, 0.80),
      Offset(0.30, 0.88),
      Offset(0.44, 0.74),
      Offset(0.60, 0.90),
      Offset(0.74, 0.82),
      Offset(0.88, 0.92),
      Offset(1.00, 0.84),
    ],
  ];

  static const List<Color> _ridgeColors = [
    AppArt.ridgeShade,
    AppArt.ridgeMid,
    AppArt.ridgeDark,
  ];

  /// 首页头图小径路径，供静态层与沿路径移动的光点共用。
  static Path headerTrailPath(Size size) {
    final w = size.width;
    final h = size.height;
    return Path()
      ..moveTo(w * 0.62, h * 1.04)
      ..cubicTo(w * 0.48, h * 0.88, w * 0.78, h * 0.80, w * 0.67, h * 0.68)
      ..cubicTo(w * 0.59, h * 0.60, w * 0.79, h * 0.56, w * 0.80, h * 0.44);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final rect = Offset.zero & size;

    // 1. 森林渐变底
    canvas.drawRect(
      rect,
      Paint()..shader = gradient.createShader(rect),
    );

    // 2. 等高线暗纹（左上角，低对比）
    if (showContours) {
      final contourPaint = Paint()
        ..color = Colors.white.withValues(alpha: 0.075)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0;
      final cx = w * 0.10;
      final cy = h * 0.22;
      final base = math.min(w, h);
      for (var i = 0; i < 4; i++) {
        final rx = base * (0.16 + i * 0.09);
        final ry = base * (0.11 + i * 0.065);
        canvas.save();
        canvas.translate(cx, cy);
        canvas.rotate(-0.35);
        canvas.drawOval(
          Rect.fromCenter(center: Offset.zero, width: rx * 2, height: ry * 2),
          contourPaint,
        );
        canvas.restore();
      }
    }

    // 3. 日出光晕与太阳圆盘
    if (showSun) {
      final center = Offset(w * sunCenter.dx, h * sunCenter.dy);
      final glowR = math.min(w * 0.52, h * 1.05);
      final glowRect = Rect.fromCircle(center: center, radius: glowR);
      canvas.drawCircle(
        center,
        glowR,
        Paint()
          ..shader = RadialGradient(
            colors: [
              AppArt.sunHalo.withValues(alpha: 0.4),
              AppColors.sunrise.withValues(alpha: 0.12),
              AppColors.sunrise.withValues(alpha: 0),
            ],
            stops: const [0.0, 0.45, 1.0],
          ).createShader(glowRect),
      );
      final sunR = math.max(12.0, w * 0.042);
      final sunRect = Rect.fromCircle(center: center, radius: sunR);
      canvas.drawCircle(
        center,
        sunR,
        Paint()
          ..shader = const RadialGradient(
            colors: [AppArt.sunCore, AppArt.sunGlow, AppColors.sunrise],
            stops: [0.0, 0.58, 1.0],
          ).createShader(sunRect),
      );
      canvas.drawCircle(
        center,
        sunR + 4,
        Paint()
          ..color = AppArt.sunCore.withValues(alpha: 0.2)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2,
      );
    }

    // 4. 层叠山脊
    final count = ridges.clamp(1, _ridgeSets.length);
    final startIndex = _ridgeSets.length - count;
    for (var i = startIndex; i < _ridgeSets.length; i++) {
      final pts = _ridgeSets[i];
      final lift = denseRidges ? 0.14 : 0.0;
      final lifted = [
        for (final p in pts) Offset(p.dx, (p.dy - lift).clamp(0.0, 1.0)),
      ];
      final path = buildSoftRidgePath(lifted, size)
        ..lineTo(w, h)
        ..lineTo(0, h)
        ..close();
      canvas.drawPath(path, Paint()..color = _ridgeColors[i]);
    }

    // 5. 白色小径（源自 logo 的蜿蜒山路），从近山穿过山脊指向太阳
    if (showTrail) {
      final trail = headerTrailPath(size);
      final trailPaint = Paint()
        ..color = AppColors.snow.withValues(alpha: trailOpacity)
        ..style = PaintingStyle.stroke
        ..strokeWidth = trailWidth
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
      canvas.drawPath(trail, trailPaint);
      // 起点小圆点，呼应 logo 左下角的白色起点
      canvas.drawCircle(
        Offset(w * 0.605, h * 0.955),
        trailWidth + 0.2,
        Paint()..color = AppColors.snow.withValues(alpha: trailOpacity),
      );
    }
  }

  @override
  bool shouldRepaint(covariant AlpineScenePainter oldDelegate) {
    return oldDelegate.showTrail != showTrail ||
        oldDelegate.trailOpacity != trailOpacity ||
        oldDelegate.trailWidth != trailWidth ||
        oldDelegate.showContours != showContours ||
        oldDelegate.showSun != showSun ||
        oldDelegate.ridges != ridges ||
        oldDelegate.gradient != gradient ||
        oldDelegate.sunCenter != sunCenter ||
        oldDelegate.denseRidges != denseRidges;
  }
}

/// 空态 / 错误态的山野徽章：小幅山野插画 + 居中图标。
class AlpineEmblem extends StatelessWidget {
  const AlpineEmblem({
    super.key,
    this.icon,
    this.iconColor = AppColors.forest,
    this.width = 128,
    this.height = 100,
  });

  final IconData? icon;
  final Color iconColor;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadius.card),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          const CustomPaint(
            painter: AlpineScenePainter(
              showContours: false,
              showTrail: false,
              showSun: true,
              ridges: 2,
              sunCenter: Offset(0.80, 0.26),
              denseRidges: true,
            ),
          ),
          if (icon != null)
            Center(
              child: Container(
                width: 48,
                height: 48,
                decoration: const BoxDecoration(
                  color: AppColors.surface,
                  shape: BoxShape.circle,
                  boxShadow: AppShadows.soft,
                ),
                child: Icon(icon, size: 24, color: iconColor),
              ),
            ),
        ],
      ),
    );
  }
}

/// 山脊小标记：用于分组标题前的品牌化点缀。
class AlpineRidgeGlyph extends StatelessWidget {
  const AlpineRidgeGlyph({
    super.key,
    this.color = AppColors.forest,
    this.size = 16,
  });

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size * 0.72,
      child: CustomPaint(painter: _RidgeGlyphPainter(color)),
    );
  }
}

class _RidgeGlyphPainter extends CustomPainter {
  const _RidgeGlyphPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final h = size.height;
    // 与全局图标规范一致：线型山形轮廓，圆润峰顶，不填充
    final path = buildSoftRidgePath(
      const [
        Offset(0.0, 0.92),
        Offset(0.40, 0.10),
        Offset(0.60, 0.50),
        Offset(0.73, 0.30),
        Offset(1.0, 0.92),
      ],
      size,
      roundness: 0.46,
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(1.4, h * 0.11)
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(covariant _RidgeGlyphPainter oldDelegate) =>
      oldDelegate.color != color;
}

/// 轨迹缩略图兜底：小尺幅山野插画，代替单调的图标占位。
class AlpineThumbFallback extends StatelessWidget {
  const AlpineThumbFallback({super.key, this.width = 92, this.height = 80});

  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      height: height,
      child: CustomPaint(painter: _ThumbScenePainter()),
    );
  }
}

class _ThumbScenePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [AppArt.mist, AppArt.mistDeep],
        ).createShader(rect),
    );
    // 小太阳
    final sun = Offset(w * 0.76, h * 0.26);
    canvas.drawCircle(
      sun,
      9,
      Paint()..color = AppArt.sunGlow.withValues(alpha: 0.2),
    );
    canvas.drawCircle(
      sun,
      4.2,
      Paint()..color = AppColors.sunrise,
    );
    // 远山：柔和山脊
    final far = buildSoftRidgePath(
      const [
        Offset(0.0, 0.72),
        Offset(0.22, 0.44),
        Offset(0.40, 0.62),
        Offset(0.60, 0.36),
        Offset(0.82, 0.62),
        Offset(1.0, 0.50),
      ],
      size,
      roundness: 0.46,
    )
      ..lineTo(w, h)
      ..lineTo(0, h)
      ..close();
    canvas.drawPath(far, Paint()..color = AppArt.ridgeFar);
    // 近山：柔和山脊
    final near = buildSoftRidgePath(
      const [
        Offset(0.0, 0.90),
        Offset(0.28, 0.68),
        Offset(0.52, 0.86),
        Offset(0.74, 0.72),
        Offset(1.0, 0.88),
      ],
      size,
      roundness: 0.46,
    )
      ..lineTo(w, h)
      ..lineTo(0, h)
      ..close();
    canvas.drawPath(near, Paint()..color = AppArt.ridgeNear);
    // 白色小径
    final trail = Path()
      ..moveTo(w * 0.28, h * 1.02)
      ..cubicTo(w * 0.42, h * 0.86, w * 0.24, h * 0.74, w * 0.44, h * 0.64);
    canvas.drawPath(
      trail,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.85)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
