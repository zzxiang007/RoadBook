import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:roadbook/utils/error_sanitizer.dart';
import 'package:roadbook/widgets/api_error_view.dart';
import 'package:roadbook/widgets/ui_kit.dart';

Widget _wrap(Widget child) => MaterialApp(home: Scaffold(body: child));

AppStateButton _retryButton(WidgetTester tester) =>
    tester.widget<AppStateButton>(find.widgetWithText(AppStateButton, '重试'));

void main() {
  testWidgets('要求登录的异常收敛为可重试的加载失败，不出现登录引导', (tester) async {
    var retried = 0;
    await tester.pumpWidget(_wrap(ApiErrorView(
      error: const ApiErrorInfo(ApiErrorKind.needLogin, '未登录两步路，请先登录'),
      onRetry: () => retried++,
    )));
    expect(find.text('暂时无法加载'), findsOneWidget);
    expect(find.text('当前内容暂时无法加载，请稍后重试'), findsOneWidget);
    expect(find.textContaining('登录'), findsNothing);
    expect(find.text('重试'), findsOneWidget);
    expect(_retryButton(tester).onPressed, isNotNull);
    await tester.tap(find.text('重试'));
    expect(retried, 1);
  });

  testWidgets('网络异常：统一错误态，只提示重试，不出现登录', (tester) async {
    await tester.pumpWidget(_wrap(ApiErrorView(
      error: const ApiErrorInfo(ApiErrorKind.network, '网络连接失败，请检查网络后重试'),
      onRetry: () {},
    )));
    expect(find.text('网络异常'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
    expect(_retryButton(tester), isA<AppStateButton>());
    expect(find.textContaining('登录'), findsNothing);
  });

  testWidgets('限流状态：倒计时提示等待秒数，期间不能重试，结束后可重试', (tester) async {
    var retried = 0;
    await tester.pumpWidget(_wrap(ApiErrorView(
      error: const ApiErrorInfo(
        ApiErrorKind.rateLimited,
        '请求过于频繁，请 $kRateLimitWaitSeconds 秒后重试',
        waitSeconds: kRateLimitWaitSeconds,
      ),
      onRetry: () => retried++,
    )));
    expect(find.text('请求过于频繁'), findsOneWidget);
    expect(find.textContaining('$kRateLimitWaitSeconds 秒后重试'), findsOneWidget);
    expect(_retryButton(tester).onPressed, isNull);

    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('${kRateLimitWaitSeconds - 1} 秒后重试'), findsOneWidget);

    await tester.pump(const Duration(seconds: kRateLimitWaitSeconds));
    expect(_retryButton(tester).onPressed, isNotNull);
    expect(find.text('重试'), findsOneWidget);
    await tester.tap(find.text('重试'));
    expect(retried, 1);
  });

  testWidgets('内嵌错误条与全屏错误共用状态名称和重试能力', (tester) async {
    var retried = 0;
    await tester.pumpWidget(_wrap(ApiErrorNotice(
      error: const ApiErrorInfo(ApiErrorKind.network, '网络连接失败，请检查网络后重试'),
      onRetry: () => retried++,
    )));
    expect(find.text('网络异常'), findsOneWidget);
    expect(find.text('网络连接失败，请检查网络后重试'), findsOneWidget);
    expect(find.textContaining('登录'), findsNothing);
    await tester.tap(find.text('重试'));
    expect(retried, 1);
  });

  testWidgets('其他类错误即使文案含登录也不展示登录引导', (tester) async {
    await tester.pumpWidget(_wrap(ApiErrorNotice(
      error: const ApiErrorInfo(ApiErrorKind.other, '需要登录后查看完整内容'),
      onRetry: () {},
    )));
    expect(find.text('暂时无法加载'), findsOneWidget);
    expect(find.text('当前内容暂时无法加载，请稍后重试'), findsOneWidget);
    expect(find.textContaining('登录'), findsNothing);
    expect(find.text('重试'), findsOneWidget);
  });

  test('登录类异常清洗为中性可重试文案', () {
    final info = classifyApiError('登录状态已失效，请重新登录');
    expect(info.kind, ApiErrorKind.needLogin);
    expect(info.message, '当前内容暂时无法加载，请稍后重试');
    expect(info.message.contains('登录'), isFalse);
    expect(info.canRetry, isTrue);
  });
}