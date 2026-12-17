import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:roadbook/utils/error_sanitizer.dart';
import 'package:roadbook/widgets/api_error_view.dart';

Widget _wrap(Widget child) => MaterialApp(home: Scaffold(body: child));

void main() {
  testWidgets('未登录状态：只引导去登录，不出现重试', (tester) async {
    await tester.pumpWidget(_wrap(ApiErrorView(
      error: const ApiErrorInfo(ApiErrorKind.needLogin, '未登录两步路，请先登录'),
      onRetry: () {},
      onLogin: () {},
    )));
    expect(find.text('未登录'), findsOneWidget);
    expect(find.text('去登录'), findsOneWidget);
    expect(find.text('重试'), findsNothing);
  });

  testWidgets('网络异常：只提示重试，不出现登录', (tester) async {
    await tester.pumpWidget(_wrap(ApiErrorView(
      error: const ApiErrorInfo(ApiErrorKind.network, '网络连接失败，请检查网络后重试'),
      onRetry: () {},
      onLogin: () {},
    )));
    expect(find.text('网络异常'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
    expect(find.text('去登录'), findsNothing);
  });

  testWidgets('限流状态：倒计时提示等待秒数，期间不能重试，结束后可重试', (tester) async {
    await tester.pumpWidget(_wrap(ApiErrorView(
      error: const ApiErrorInfo(
        ApiErrorKind.rateLimited,
        '请求过于频繁，请 $kRateLimitWaitSeconds 秒后重试',
        waitSeconds: kRateLimitWaitSeconds,
      ),
      onRetry: () {},
      onLogin: () {},
    )));
    expect(find.text('请求过于频繁'), findsOneWidget);
    expect(find.textContaining('$kRateLimitWaitSeconds 秒后重试'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNull);

    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('${kRateLimitWaitSeconds - 1} 秒后重试'), findsOneWidget);

    await tester.pump(const Duration(seconds: kRateLimitWaitSeconds));
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNotNull);
    expect(find.text('重试'), findsOneWidget);
  });
}
