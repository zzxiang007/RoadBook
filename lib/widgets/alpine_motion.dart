import 'dart:async';

import 'package:flutter/material.dart';

import '../theme.dart';

/// 动效使用 `AnimationBehavior.preserve`：系统关闭动画时仍保留低幅度生命力，
/// 所有动效只改 opacity / transform，避免触发布局与重绘。

class _MotionReveal extends StatefulWidget {
  const _MotionReveal({
    required this.child,
    this.delay = Duration.zero,
    this.duration = AppMotion.normal,
    this.offset = 0,
    this.beginScale = 1.0,
  });

  final Widget child;
  final Duration delay;
  final Duration duration;
  final double offset;
  final double beginScale;

  @override
  State<_MotionReveal> createState() => _MotionRevealState();
}

class _MotionRevealState extends State<_MotionReveal>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final CurvedAnimation _curve;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: widget.duration,
      animationBehavior: AnimationBehavior.preserve,
    );
    _curve = CurvedAnimation(parent: _controller, curve: AppMotion.easeOut);
    if (widget.delay == Duration.zero) {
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
        final t = _curve.value.clamp(0.0, 1.0);
        // 始终保留相同包装结构，避免动画结束后子树 State 被重建。
        Widget content = child!;
        if (widget.beginScale != 1.0) {
          content = Transform.scale(
            scale: widget.beginScale + (1 - widget.beginScale) * t,
            child: content,
          );
        }
        if (widget.offset != 0) {
          content = Transform.translate(
            offset: Offset(0, widget.offset * (1 - t)),
            child: content,
          );
        }
        return Opacity(opacity: t, child: content);
      },
    );
  }
}

/// 入场动效：淡入 + 轻微上移，仅在首次挂载时执行一次。
class FadeSlideIn extends StatelessWidget {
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
  Widget build(BuildContext context) {
    return _MotionReveal(
      delay: delay,
      duration: duration,
      offset: offset,
      child: child,
    );
  }
}

/// 图片等异步内容出现时轻柔淡入放大。
class FadeInScale extends StatelessWidget {
  const FadeInScale({
    super.key,
    required this.child,
    this.duration = AppMotion.normal,
    this.beginScale = 0.96,
    this.offset = 0,
  });

  final Widget child;
  final Duration duration;
  final double beginScale;
  final double offset;

  @override
  Widget build(BuildContext context) {
    return _MotionReveal(
      duration: duration,
      beginScale: beginScale,
      offset: offset,
      child: child,
    );
  }
}

/// 数字滚动：首次出现或数值变化时平滑过渡。
class CountUpText extends StatefulWidget {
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
  State<CountUpText> createState() => _CountUpTextState();
}

class _CountUpTextState extends State<CountUpText>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  double _from = 0;
  double _to = 0;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: widget.duration,
      animationBehavior: AnimationBehavior.preserve,
    );
    _to = widget.value;
    if (_to.isFinite && _to != 0) {
      _controller.forward();
    } else {
      _controller.value = 1;
    }
  }

  @override
  void didUpdateWidget(covariant CountUpText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.value == oldWidget.value) return;
    _from = oldWidget.value.isFinite ? oldWidget.value : 0;
    _to = widget.value;
    if (!_to.isFinite) {
      _controller.value = 1;
      return;
    }
    _controller
      ..duration = widget.duration
      ..forward(from: 0);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final finalText = widget.format(widget.value);
    if (!widget.value.isFinite) {
      return Text(
        finalText,
        style: widget.style,
        maxLines: widget.maxLines,
        overflow: widget.overflow,
        textAlign: widget.textAlign,
      );
    }
    return Semantics(
      label: finalText,
      excludeSemantics: true,
      child: AnimatedBuilder(
        animation: _controller,
        builder: (_, __) {
          final t = Curves.easeOutCubic.transform(_controller.value);
          final value = _from + (_to - _from) * t;
          return Text(
            widget.format(value),
            style: widget.style,
            maxLines: widget.maxLines,
            overflow: widget.overflow,
            textAlign: widget.textAlign,
          );
        },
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
  // 光晕只在前 5s 呼吸后收住：持续 60fps 会让蓝点所在整张地图反复重绘
  static const Duration _pulseWindow = Duration(seconds: 5);
  late final AnimationController _controller;
  Timer? _settleTimer;
  bool _tickerModeEnabled = true;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: widget.period,
      animationBehavior: AnimationBehavior.preserve,
    );
    _startPulse();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final enabled = TickerMode.valuesOf(context).enabled;
    if (enabled == _tickerModeEnabled) return;
    _tickerModeEnabled = enabled;
    if (enabled) {
      _startPulse();
    } else {
      _settleTimer?.cancel();
      _controller.stop();
      _controller.value = 0;
    }
  }

  void _startPulse() {
    _settleTimer?.cancel();
    _controller.value = 0;
    _controller.repeat(reverse: true);
    _settleTimer = Timer(_pulseWindow, _settle);
  }

  void _settle() {
    _controller.stop();
    _controller.animateBack(
      0,
      duration: const Duration(milliseconds: 450),
      curve: Curves.easeOut,
    );
  }

  @override
  void dispose() {
    _settleTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      child: widget.child,
      builder: (_, child) {
        final p = Curves.easeInOut.transform(_controller.value);
        final scale = widget.minScale + (widget.maxScale - widget.minScale) * p;
        final opacity =
            widget.minOpacity + (widget.maxOpacity - widget.minOpacity) * p;
        return Opacity(
          opacity: opacity,
          child: Transform.scale(scale: scale, child: child),
        );
      },
    );
  }
}