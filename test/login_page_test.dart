import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:roadbook/pages/login_page.dart';
import 'package:roadbook/services/bulu_engine_demo.dart';
import 'package:roadbook/services/engine_scope.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('登录页支持密码登录与短信验证码两种方式切换', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(
      EngineScope(
        engine: DemoBuluEngine(),
        child: const MaterialApp(
          home: Scaffold(body: LoginPage()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('密码登录'), findsOneWidget);
    expect(find.text('短信验证码'), findsOneWidget);
    expect(find.text('密码'), findsOneWidget);

    await tester.tap(find.text('短信验证码'));
    await tester.pumpAndSettle();

    // 原生短信登录：手机号 + 验证码 + 获取验证码按钮 + 登录按钮
    expect(find.text('手机号'), findsOneWidget);
    expect(find.text('验证码'), findsOneWidget);
    expect(find.text('获取验证码'), findsOneWidget);
    expect(find.text('登录'), findsOneWidget);

    // 输入非 11 位手机号给出明确提示，不发起登录
    await tester.enterText(find.byType(TextField).first, '123');
    await tester.tap(find.text('登录'));
    await tester.pumpAndSettle();
    expect(find.text('请输入正确的 11 位手机号'), findsOneWidget);

    // 获取验证码同样先校验手机号
    await tester.tap(find.text('获取验证码'));
    await tester.pumpAndSettle();
    expect(find.text('请输入正确的 11 位手机号'), findsOneWidget);
  });
}
