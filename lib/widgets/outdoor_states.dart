import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme.dart';
import 'alpine_decor.dart';
import 'alpine_motion.dart';
import 'outdoor_icons.dart';

/// 山野风加载指示：深林徽章里日出呼吸 + 山脊 + 沿小径向上移动的白点。
/// 只重绘画布，不重建组件；遵循系统“移除动画”设置。
class AlpineLoader extends StatefulWidget {
  const AlpineLoader({super.key, this.size = 56, this.onDark = false});

  final double size;

  /// 放在深色底（如主按钮）上时去掉徽章底色，只用浅色山脊。
  final bool onDark;

  @override
  State<AlpineLoader> createState() => _AlpineLoaderState();
}

class _AlpineLoaderState extends State<AlpineLoader>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  bool _running = false;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2000),
      value: 0.35,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final allow = motionAllowed(context);
    if (allow && !_running) {
      _running = true;
      _ctrl.repeat();
    } else if (!allow && _running) {
      _running = false;
      _ctrl.stop();
      _ctrl.value = 0.35;
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: SizedBox(
        width: widget.size,
        height: widget.size,
        child: CustomPaint(
          painter: _AlpineLoaderPainter(_ctrl, onDark: widget.onDark),
        ),
      ),
    );
  }
}

class _AlpineLoaderPainter extends CustomPainter {
  _AlpineLoaderPainter(this.t, {required this.onDark}) : super(repaint: t);

  final Animation<double> t;
  final bool onDark;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final time = t.value;
    final radius = w * 0.30;
    final rect = Offset.zero & size;

    if (!onDark) {
      canvas.save();
      canvas.clipRRect(RRect.fromRectAndRadius(rect, Radius.circular(radius)));
      canvas.drawRect(
        rect,
        Paint()..shader = AppGradients.forest.createShader(rect),
      );
    }

    // 日出：轻微呼吸
    final pulse = 0.5 + 0.5 * math.sin(time * 2 * math.pi);
    final sun = Offset(w * 0.74, h * 0.30);
    final sunR = w * 0.085 * (0.9 + 0.14 * pulse);
    canvas.drawCircle(
      sun,
      w * 0.24,
      Paint()
        ..shader = RadialGradient(
          colors: [
            const Color(0xFFFFB877).withValues(alpha: onDark ? 0.20 : 0.30),
            const Color(0x00FF9A55),
          ],
        ).createShader(Rect.fromCircle(center: sun, radius: w * 0.24)),
    );
    canvas.drawCircle(sun, sunR, Paint()..color = const Color(0xFFF59B52));
    if (onDark) {
      canvas.drawCircle(sun, sunR, Paint()..color = const Color(0xFFFFE3BC));
    }

    // 远山：柔和山脊
    final bob = math.sin(time * 2 * math.pi) * h * 0.018;
    final far = buildSoftRidgePath(
      [
        Offset(0.0, 0.78 + bob / h),
        Offset(0.20, 0.54 + bob / h),
        Offset(0.38, 0.68 + bob / h),
        Offset(0.58, 0.48 + bob / h),
        Offset(0.78, 0.68 + bob / h),
        Offset(1.0, 0.58 + bob / h),
      ],
      size,
      roundness: 0.44,
    )
      ..lineTo(w, h)
      ..lineTo(0, h)
      ..close();
    canvas.drawPath(
      far,
      Paint()
        ..color = onDark
            ? Colors.white.withValues(alpha: 0.32)
            : Colors.white.withValues(alpha: 0.24),
    );

    // 近山：柔和山脊
    final near = buildSoftRidgePath(
      [
        Offset(0.0, 0.94 - bob * 0.5 / h),
        Offset(0.24, 0.74 - bob * 0.5 / h),
        Offset(0.44, 0.88 - bob * 0.5 / h),
        Offset(0.68, 0.68 - bob * 0.5 / h),
        Offset(1.0, 0.90 - bob * 0.5 / h),
      ],
      size,
      roundness: 0.44,
    )
      ..lineTo(w, h)
      ..lineTo(0, h)
      ..close();
    canvas.drawPath(
      near,
      Paint()
        ..color = onDark
            ? Colors.white.withValues(alpha: 0.92)
            : AppColors.forestDeep.withValues(alpha: 0.86),
    );

    // 白色小径 + 向上攀爬的光点
    final trail = Path()
      ..moveTo(w * 0.34, h * 0.98)
      ..quadraticBezierTo(w * 0.56, h * 0.86, w * 0.48, h * 0.70)
      ..quadraticBezierTo(w * 0.42, h * 0.58, w * 0.60, h * 0.44);
    canvas.drawPath(
      trail,
      Paint()
        ..color = AppColors.snow.withValues(alpha: onDark ? 0.85 : 0.72)
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(1.2, w * 0.035)
        ..strokeCap = StrokeCap.round,
    );
    // 二次贝塞尔上取点：两段拼接，t 从 0 到 1 循环
    final p = time;
    double bx(double a, double c, double d, double u) =>
        (1 - u) * (1 - u) * a + 2 * (1 - u) * u * c + u * u * d;
    final double x;
    final double y;
    if (p < 0.5) {
      final u = p * 2;
      x = bx(w * 0.34, w * 0.56, w * 0.48, u);
      y = bx(h * 0.98, h * 0.86, h * 0.70, u);
    } else {
      final u = (p - 0.5) * 2;
      x = bx(w * 0.48, w * 0.42, w * 0.60, u);
      y = bx(h * 0.70, h * 0.58, h * 0.44, u);
    }
    final fade = math.sin(p * math.pi).clamp(0.0, 1.0);
    if (fade > 0.02) {
      canvas.drawCircle(
        Offset(x, y),
        math.max(1.4, w * 0.055),
        Paint()..color = AppColors.snow.withValues(alpha: 0.55 + 0.45 * fade),
      );
    }

    if (!onDark) canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _AlpineLoaderPainter oldDelegate) =>
      oldDelegate.onDark != onDark;
}

/// 首页/列表加载提示：小山野加载徽章 + 一句克制的山野文案。
class AlpineLoadingHint extends StatelessWidget {
  const AlpineLoadingHint({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const AlpineLoader(size: 22),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: AppColors.textSub,
              letterSpacing: 0.1,
            ),
          ),
        ),
      ],
    );
  }
}

/// 轨迹列表骨架占位：与真实 TrackCard 同尺寸，加载时不再空屏转圈。
class TrackListSkeleton extends StatefulWidget {
  const TrackListSkeleton({super.key, this.count = 4});

  final int count;

  @override
  State<TrackListSkeleton> createState() => _TrackListSkeletonState();
}

class _TrackListSkeletonState extends State<TrackListSkeleton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  bool _running = false;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
      value: 0.5,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final allow = motionAllowed(context);
    if (allow && !_running) {
      _running = true;
      _ctrl.repeat(reverse: true);
    } else if (!allow && _running) {
      _running = false;
      _ctrl.stop();
      _ctrl.value = 0.5;
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      child: AnimatedBuilder(
        animation: _ctrl,
        builder: (_, __) {
          final t = _running ? Curves.easeInOut.transform(_ctrl.value) : 0.5;
          return Opacity(
            opacity: 0.62 + 0.38 * t,
            child: Column(
              children: [
                for (var i = 0; i < widget.count; i++) ...[
                  if (i > 0) const SizedBox(height: 10),
                  const _SkeletonCard(),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}

class _SkeletonCard extends StatelessWidget {
  const _SkeletonCard();

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.card),
        border: Border.all(color: AppColors.lineSoft, width: 1),
        boxShadow: AppShadows.card,
      ),
      padding: const EdgeInsets.all(10),
      child: Row(
        children: [
          // 缩略图占位：暖纸底 + 山野插画
          Container(
            width: 92,
            height: 80,
            decoration: BoxDecoration(
              color: AppColors.surfaceAlt,
              borderRadius: BorderRadius.circular(AppRadius.thumb),
            ),
            child: Icon(
              AppIcons.landscape,
              size: 30,
              color: AppColors.mossSoft.withValues(alpha: 0.9),
            ),
          ),
          const SizedBox(width: 13),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const _Bone(width: 168, height: 13),
                const SizedBox(height: 8),
                const _Bone(width: 118, height: 13),
                const SizedBox(height: 12),
                const _Bone(width: 86, height: 14),
                const SizedBox(height: 10),
                Row(
                  children: const [
                    _Bone(width: 44, height: 10),
                    SizedBox(width: 12),
                    _Bone(width: 44, height: 10),
                    SizedBox(width: 12),
                    _Bone(width: 52, height: 10),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Bone extends StatelessWidget {
  const _Bone({required this.width, required this.height});

  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: AppColors.surfaceAlt,
        borderRadius: BorderRadius.circular(height / 2),
      ),
    );
  }
}
