import 'dart:async';

import 'package:flutter/material.dart';

import '../utils/error_sanitizer.dart';
import 'outdoor_icons.dart';
import 'ui_kit.dart';

class _ApiErrorPresentation {
  const _ApiErrorPresentation({
    required this.icon,
    required this.title,
    required this.message,
    required this.canRetry,
  });

  final IconData icon;
  final String title;
  final String message;
  final bool canRetry;
}

const _neutralLoginError = _ApiErrorPresentation(
  icon: AppIcons.warning,
  title: '暂时无法加载',
  message: '当前内容暂时无法加载，请稍后重试',
  canRetry: true,
);

_ApiErrorPresentation _describeApiError(
  ApiErrorInfo error, {
  int remainingSeconds = 0,
}) {
  final lower = error.message.toLowerCase();
  // 匿名只读模式：任何登录类异常都不透出登录引导，统一收敛为可重试的加载失败。
  if (error.kind == ApiErrorKind.needLogin ||
      error.message.contains('登录') ||
      lower.contains('login')) {
    return _neutralLoginError;
  }
  switch (error.kind) {
    case ApiErrorKind.needLogin:
      return _neutralLoginError;
    case ApiErrorKind.rateLimited:
      final waiting = remainingSeconds > 0;
      return _ApiErrorPresentation(
        icon: AppIcons.clock,
        title: '请求过于频繁',
        message: waiting
            ? '站点限制了访问频率，请 $remainingSeconds 秒后重试'
            : '等待结束，可以重试了',
        canRetry: !waiting,
      );
    case ApiErrorKind.network:
      return _ApiErrorPresentation(
        icon: AppIcons.wifiOff,
        title: '网络异常',
        message: error.message,
        canRetry: true,
      );
    case ApiErrorKind.other:
      return _ApiErrorPresentation(
        icon: AppIcons.warning,
        title: '加载失败',
        message: error.message,
        canRetry: true,
      );
  }
}

class _ApiErrorCountdown extends StatefulWidget {
  const _ApiErrorCountdown({required this.error, required this.builder});

  final ApiErrorInfo error;
  final Widget Function(BuildContext context, int remainingSeconds) builder;

  @override
  State<_ApiErrorCountdown> createState() => _ApiErrorCountdownState();
}

class _ApiErrorCountdownState extends State<_ApiErrorCountdown> {
  Timer? _timer;
  int _remaining = 0;

  @override
  void initState() {
    super.initState();
    _startCountdown();
  }

  @override
  void didUpdateWidget(covariant _ApiErrorCountdown oldWidget) {
    super.didUpdateWidget(oldWidget);
    final a = oldWidget.error;
    final b = widget.error;
    if (a.kind != b.kind ||
        a.message != b.message ||
        a.waitSeconds != b.waitSeconds) {
      _startCountdown();
    }
  }

  void _startCountdown() {
    _timer?.cancel();
    _timer = null;
    _remaining = widget.error.waitSeconds ?? 0;
    if (_remaining <= 0) return;
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      setState(() {
        _remaining--;
        if (_remaining <= 0) {
          _remaining = 0;
          t.cancel();
        }
      });
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _remaining);
}

/// 统一的接口错误状态视图：
/// - 所有错误都只陈述原因并给出重试／等待路径，不出现登录引导；
/// - 被站点限流时显示等待倒计时，倒计时结束前禁止重试。
class ApiErrorView extends StatelessWidget {
  const ApiErrorView({
    super.key,
    required this.error,
    required this.onRetry,
    this.scrollable = true,
  });

  final ApiErrorInfo error;
  final VoidCallback onRetry;
  final bool scrollable;

  @override
  Widget build(BuildContext context) {
    return _ApiErrorCountdown(
      error: error,
      builder: (_, remaining) {
        final view = _describeApiError(
          error,
          remainingSeconds: remaining,
        );
        return IosStateView(
          icon: view.icon,
          title: view.title,
          message: view.message,
          scrollable: scrollable,
          actions: [
            AppStateButton(
              label: '重试',
              primary: true,
              onPressed: view.canRetry ? onRetry : null,
            ),
          ],
        );
      },
    );
  }
}

/// 页面内嵌 / 地图浮层使用的统一接口错误条，与全屏错误共用文案、图标和倒计时逻辑。
class ApiErrorNotice extends StatelessWidget {
  const ApiErrorNotice({
    super.key,
    required this.error,
    this.onRetry,
    this.floating = false,
  });

  final ApiErrorInfo error;
  final VoidCallback? onRetry;
  final bool floating;

  @override
  Widget build(BuildContext context) {
    return _ApiErrorCountdown(
      error: error,
      builder: (_, remaining) {
        final view = _describeApiError(
          error,
          remainingSeconds: remaining,
        );
        return AppStateNotice(
          icon: view.icon,
          title: view.title,
          message: view.message,
          tone: AppStateTone.error,
          actionLabel: '重试',
          onAction: view.canRetry ? onRetry : null,
          floating: floating,
        );
      },
    );
  }
}