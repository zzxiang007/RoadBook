import 'dart:async';

import 'package:flutter/material.dart';

import '../theme.dart';

/// 是否允许动效：遵循系统“移除动画”设置，减少晕动不适。
bool motionAllowed(BuildContext context) =>
    !(MediaQuery.maybeOf(context)?.disableAnimations ?? false);

/// 入场动效：淡入 + 轻微上移，仅在首次挂载时执行一次。
/// 仅使用 opacity / transform，避免触发布局与重绘。
class FadeSlideIn extends StatefulWidget {
  const FadeSlideIn({
    super.key,
    required this.child,
    this.delay = Duration.zero,
    this.duration = AppMotion.normal,
    this.offset = 10,
  });

  final Widget child;
  final Duration delay;
  final Duration duration;
  final double offset;

  @override
  State<FadeSlideIn> createState() => _FadeSlideInState();
}

class _FadeSlideInState extends State<FadeSlideIn>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final CurvedAnimation _curve;
  Timer? _timer;
  bool _started = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: widget.duration);
    _curve = CurvedAnimation(parent: _controller, curve: AppMotion.easeOut);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (!motionAllowed(context)) {
      _controller.value = 1;
    } else if (widget.delay == Duration.zero) {
      _controller.forward();
    } else {
      _timer = Timer(widget.delay, () {
        if (mounted) _controller.forward();
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _curve.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _curve,
      child: widget.child,
      builder: (_, child) {
        final t = _curve.value;
        // 始终保留相同的包装结构：动画结束时不能直接返回 child，
        // 否则子树层级变化会导致后代 State（如海拔剖面、地图）被销毁重建。
        return Opacity(
          opacity: t.clamp(0.0, 1.0),
          child: Transform.translate(
            offset: Offset(0, widget.offset * (1 - t)),
            child: child,
          ),
        );
      },
    );
  }
}

/// 数字滚动：首次出现或数值变化时平滑过渡，用 format 决定展示格式。
class CountUpText extends StatelessWidget {
  const CountUpText({
    super.key,
    required this.value,
    required this.format,
    this.style,
    this.duration = const Duration(milliseconds: 720),
    this.maxLines = 1,
    this.overflow = TextOverflow.ellipsis,
    this.textAlign,
  });

  final double value;
  final String Function(double v) format;
  final TextStyle? style;
  final Duration duration;
  final int maxLines;
  final TextOverflow overflow;
  final TextAlign? textAlign;

  @override
  Widget build(BuildContext context) {
    final finalText = format(value);
    if (!motionAllowed(context) || !value.isFinite) {
      return Text(finalText, style: style, maxLines: maxLines, overflow: overflow, textAlign: textAlign);
    }
    return Semantics(
      label: finalText,
      excludeSemantics: true,
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: value),
        duration: duration,
        curve: Curves.easeOutCubic,
        builder: (_, v, __) => Text(
          format(v),
          style: style,
          maxLines: maxLines,
          overflow: overflow,
          textAlign: textAlign,
        ),
      ),
    );
  }
}

/// 呼吸光晕：轻柔缩放 + 透明度起伏，用于定位蓝点等需要“活着”的元素。
class BreathingHalo extends StatefulWidget {
  const BreathingHalo({
    super.key,
    required this.child,
    this.period = const Duration(milliseconds: 2400),
    this.minScale = 0.86,
    this.maxScale = 1.22,
    this.minOpacity = 0.35,
    this.maxOpacity = 1.0,
  });

  final Widget child;
  final Duration period;
  final double minScale;
  final double maxScale;
  final double minOpacity;
  final double maxOpacity;

  @override
  State<BreathingHalo> createState() => _BreathingHaloState();
}

class _BreathingHaloState extends State<BreathingHalo>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  bool _running = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: widget.period);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final allow = motionAllowed(context);
    if (allow && !_running) {
      _running = true;
      _controller.repeat(reverse: true);
    } else if (!allow && _running) {
      _running = false;
      _controller.stop();
      _controller.value = 0;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_running) return widget.child;
    return AnimatedBuilder(
      animation: _controller,
      child: widget.child,
      builder: (_, child) {
        // 平滑的 0..1..0 起伏
        final p = Curves.easeInOut.transform(_controller.value);
        final scale = widget.minScale + (widget.maxScale - widget.minScale) * p;
        final opacity = widget.minOpacity + (widget.maxOpacity - widget.minOpacity) * p;
        return Opacity(
          opacity: opacity,
          child: Transform.scale(scale: scale, child: child),
        );
      },
    );
  }
}
