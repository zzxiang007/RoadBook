import 'dart:async';

import 'package:flutter/material.dart';

import '../theme.dart';
import '../utils/error_sanitizer.dart';
import 'outdoor_icons.dart';
import 'ui_kit.dart';

/// 统一的接口错误状态视图：
/// - 未登录：只引导去登录，不混入重试；
/// - 网络异常 / 其他失败：只提供重试；
/// - 被站点限流：显示等待倒计时，倒计时结束前禁止重试。
class ApiErrorView extends StatefulWidget {
  const ApiErrorView({
    super.key,
    required this.error,
    required this.onRetry,
    required this.onLogin,
    this.scrollable = true,
  });

  final ApiErrorInfo error;
  final VoidCallback onRetry;
  final VoidCallback onLogin;
  final bool scrollable;

  @override
  State<ApiErrorView> createState() => _ApiErrorViewState();
}

class _ApiErrorViewState extends State<ApiErrorView> {
  Timer? _timer;
  int _remaining = 0;

  @override
  void initState() {
    super.initState();
    _startCountdown();
  }

  @override
  void didUpdateWidget(covariant ApiErrorView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final a = oldWidget.error;
    final b = widget.error;
    if (a.kind != b.kind || a.message != b.message || a.waitSeconds != b.waitSeconds) {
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

  Widget _retryButton({required bool enabled, required String label}) {
    return FilledButton(
      onPressed: enabled ? widget.onRetry : null,
      style: FilledButton.styleFrom(minimumSize: const Size(120, 44)),
      child: Text(label),
    );
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.error;
    switch (e.kind) {
      case ApiErrorKind.needLogin:
        return IosStateView(
          icon: AppIcons.lock,
          iconColor: AppColors.forest,
          title: '未登录',
          message: '请先登录两步路账号',
          scrollable: widget.scrollable,
          actions: [
            FilledButton(
              onPressed: widget.onLogin,
              style: FilledButton.styleFrom(minimumSize: const Size(140, 46)),
              child: const Text('去登录'),
            ),
          ],
        );
      case ApiErrorKind.rateLimited:
        final waiting = _remaining > 0;
        return IosStateView(
          icon: AppIcons.clock,
          title: '请求过于频繁',
          message: waiting ? '站点限制了访问频率，请 $_remaining 秒后重试' : '等待结束，可以重试了',
          scrollable: widget.scrollable,
          actions: [
            _retryButton(enabled: !waiting, label: '重试'),
          ],
        );
      case ApiErrorKind.network:
        return IosStateView(
          icon: AppIcons.wifiOff,
          title: '网络异常',
          message: e.message,
          scrollable: widget.scrollable,
          actions: [
            _retryButton(enabled: true, label: '重试'),
          ],
        );
      case ApiErrorKind.other:
        return IosStateView(
          icon: AppIcons.warning,
          title: '加载失败',
          message: e.message,
          scrollable: widget.scrollable,
          actions: [
            _retryButton(enabled: true, label: '重试'),
          ],
        );
    }
  }
}
