import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme.dart';

/// 轻量环形加载指示：只画一段旋转弧线，不绘制插画背景。
class AlpineLoader extends StatefulWidget {
  const AlpineLoader({super.key, this.size = 56, this.onDark = false});

  final double size;

  /// 深色底上使用白色弧线。
  final bool onDark;

  @override
  State<AlpineLoader> createState() => _AlpineLoaderState();
}

class _AlpineLoaderState extends State<AlpineLoader>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
      animationBehavior: AnimationBehavior.preserve,
    )..repeat();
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
          painter: _LoaderPainter(_ctrl, onDark: widget.onDark),
        ),
      ),
    );
  }
}

class _LoaderPainter extends CustomPainter {
  _LoaderPainter(this.t, {required this.onDark}) : super(repaint: t);

  final Animation<double> t;
  final bool onDark;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final stroke = math.max(1.5, (w < 18 ? w * 0.16 : w * 0.11));
    final radius = math.max(1.0, math.min(w, h) / 2 - stroke / 2);
    final center = Offset(w / 2, h / 2);
    final color = onDark ? AppColors.snow : AppColors.forest;

    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..color = color.withValues(alpha: onDark ? 0.24 : 0.14),
    );
    final rect = Rect.fromCircle(center: center, radius: radius);
    final start = -math.pi / 2 + t.value * math.pi * 2;
    canvas.drawArc(
      rect,
      start,
      math.pi * 1.15,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.round
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(covariant _LoaderPainter oldDelegate) =>
      oldDelegate.onDark != onDark;
}

/// 列表加载提示：环形指示 + 一句短文案。
class AlpineLoadingHint extends StatelessWidget {
  const AlpineLoadingHint({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const AlpineLoader(size: 20),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppText.bodySmall.copyWith(color: AppColors.inkSub),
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

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
      value: 0.5,
      animationBehavior: AnimationBehavior.preserve,
    )..repeat(reverse: true);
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
          final t = Curves.easeInOut.transform(_ctrl.value);
          return Opacity(
            opacity: 0.62 + 0.38 * t,
            child: Column(
              children: [
                for (var i = 0; i < widget.count; i++) ...[
                  if (i > 0) const SizedBox(height: 8),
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
      ),
      padding: const EdgeInsets.all(10),
      child: Row(
        children: [
          Container(
            width: 92,
            height: 80,
            decoration: BoxDecoration(
              color: AppColors.surfaceAlt,
              borderRadius: BorderRadius.circular(AppRadius.control),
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
                const Row(
                  children: [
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
