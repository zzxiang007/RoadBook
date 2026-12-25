import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:roadbook/widgets/outdoor_icons.dart';
import 'package:roadbook/widgets/outdoor_states.dart';
import 'package:roadbook/widgets/ui_kit.dart';

Widget _wrap(Widget child) => MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(width: 320, height: 480, child: child),
        ),
      ),
    );

void main() {
  testWidgets('紧凑空态统一展示图标、标题、说明和操作，窄屏不溢出', (tester) async {
    var tapped = 0;
    await tester.pumpWidget(_wrap(IosStateView(
      compact: true,
      scrollable: false,
      icon: AppIcons.search,
      title: '没有符合筛选条件的轨迹',
      message: '放宽距离、用时或强度条件再试试',
      actions: [
        AppStateButton(
          label: '清空筛选',
          primary: true,
          onPressed: () => tapped++,
        ),
      ],
    )));
    expect(tester.takeException(), isNull);
    expect(find.byIcon(AppIcons.search), findsOneWidget);
    expect(find.text('没有符合筛选条件的轨迹'), findsOneWidget);
    expect(find.text('放宽距离、用时或强度条件再试试'), findsOneWidget);
    await tester.tap(find.text('清空筛选'));
    expect(tapped, 1);
  });

  testWidgets('状态提示条支持说明文案、禁用操作与可点击操作', (tester) async {
    var tapped = 0;
    await tester.pumpWidget(_wrap(Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        AppStateNotice(
          icon: AppIcons.wifiOff,
          title: '山里没信号，先看离线轨迹',
          tone: AppStateTone.info,
          actionLabel: '重试',
          onAction: () => tapped++,
        ),
        AppStateNotice(
          icon: AppIcons.warning,
          title: '加载失败',
          message: '网络连接失败，请检查网络后重试',
          tone: AppStateTone.error,
          actionLabel: '重试',
        ),
      ],
    )));
    expect(tester.takeException(), isNull);
    expect(find.byIcon(AppIcons.wifiOff), findsOneWidget);
    expect(find.text('山里没信号，先看离线轨迹'), findsOneWidget);
    expect(find.text('加载失败'), findsOneWidget);
    await tester.tap(find.text('重试').first);
    expect(tapped, 1);
    // 第二项 onAction 为空：点击不应触发任何行为。
    await tester.tap(find.text('重试').last);
    expect(tapped, 1);
  });

  testWidgets('分页页脚统一加载中、失败重试、加载更多和没有更多', (tester) async {
    var loaded = 0;
    var retried = 0;
    await tester.pumpWidget(_wrap(AppLoadMoreFooter(
      hasMore: true,
      loading: false,
      errorMessage: '网络连接失败，请检查网络后重试',
      onLoadMore: () => loaded++,
      onRetry: () => retried++,
    )));
    expect(tester.takeException(), isNull);
    expect(find.text('网络连接失败，请检查网络后重试'), findsOneWidget);
    await tester.tap(find.text('重试'));
    expect(retried, 1);

    await tester.pumpWidget(_wrap(AppLoadMoreFooter(
      hasMore: true,
      loading: true,
      onLoadMore: () => loaded++,
      onRetry: () => retried++,
    )));
    expect(find.byType(AlpineLoader), findsOneWidget);
    expect(find.text('加载更多'), findsNothing);

    await tester.pumpWidget(_wrap(AppLoadMoreFooter(
      hasMore: true,
      loading: false,
      onLoadMore: () => loaded++,
      onRetry: () => retried++,
    )));
    await tester.tap(find.text('加载更多'));
    expect(loaded, 1);

    await tester.pumpWidget(_wrap(AppLoadMoreFooter(
      hasMore: false,
      loading: false,
      showDone: true,
      onLoadMore: () => loaded++,
      onRetry: () => retried++,
    )));
    expect(find.text('没有更多了'), findsOneWidget);

    await tester.pumpWidget(_wrap(AppLoadMoreFooter(
      hasMore: false,
      loading: false,
      showDone: false,
      onLoadMore: () => loaded++,
      onRetry: () => retried++,
    )));
    expect(find.text('没有更多了'), findsNothing);
  });
}