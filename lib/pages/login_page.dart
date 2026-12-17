import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/auth_store.dart';
import '../services/bulu_data_source.dart';
import '../services/engine_scope.dart';
import '../theme.dart';
import '../widgets/alpine_decor.dart';
import '../widgets/outdoor_icons.dart';
import '../widgets/ui_kit.dart';

/// 以 iOS 模态卡片样式呈现登录页，返回是否登录成功。
Future<bool?> presentLogin(BuildContext context) async {
  AppHaptics.light();
  final ok = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    isDismissible: false,
    enableDrag: false,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: const Color(0x8C000000),
    builder: (_) => const LoginPage(),
  );
  // 统一在这里给出登录成功反馈，各入口都能看到明确结果
  if (ok == true && context.mounted) {
    showIosToast(context, '登录成功');
  }
  return ok;
}

/// 统一的登录流程：Android 端弹出应用内登录页；Web 预览在外部浏览器打开登录页并轮询登录结果。
/// 返回最新登录状态；用户取消或无法确认时返回 null。
Future<AuthStatus?> runLoginFlow(BuildContext context) async {
  final engine = EngineScope.of(context);
  final launch = await engine.openLogin();
  if (!context.mounted) return null;

  if (launch.kind == LoginKind.inAppWebView) {
    final changed = await presentLogin(context);
    if (changed == false) return null;
    final status = await engine.checkLogin();
    if (status.error == null) unawaited(AuthStore.save(status));
    return status;
  }

  // Web 预览：登录页已在外部浏览器打开，这里轮询登录态。
  Timer? poller;
  var ticks = 0;
  BuildContext? dialogCtx;
  void stop() {
    poller?.cancel();
    poller = null;
  }

  poller = Timer.periodic(const Duration(seconds: 2), (_) async {
    if (ticks++ >= 90) {
      stop();
      if (dialogCtx != null && dialogCtx!.mounted) Navigator.of(dialogCtx!).pop(false);
      return;
    }
    final status = await engine.checkLoginFast();
    if (status.loggedIn) {
      stop();
      if (dialogCtx != null && dialogCtx!.mounted) Navigator.of(dialogCtx!).pop(true);
    }
  });

  if (!context.mounted) {
    stop();
    return null;
  }
  await showCupertinoDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) {
      dialogCtx = ctx;
      return CupertinoAlertDialog(
        title: const Text('登录两步路'),
        content: Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            '${launch.message ?? ''}\n\n登录成功后自动刷新。',
            style: const TextStyle(fontSize: 13),
          ),
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () {
              stop();
              Navigator.pop(ctx, false);
            },
            child: const Text('停止检测'),
          ),
          CupertinoDialogAction(
            isDefaultAction: true,
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('刷新状态'),
          ),
        ],
      );
    },
  );
  stop();
  final status = await engine.checkLogin();
  if (status.error == null) unawaited(AuthStore.save(status));
  if (status.loggedIn && context.mounted) showIosToast(context, '登录成功');
  return status;
}

enum _LoginMode { password, sms }

/// 原生两步路登录页：支持账号密码登录与短信验证码登录两种方式。
/// 两种方式都在应用内由数据引擎在隐藏 WebView 中完成，不跳转官方网页。
class LoginPage extends StatefulWidget {
  const LoginPage({super.key});

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  static const String _prefsKey = 'rb_login_username';
  static const String _phoneKey = 'rb_login_phone';

  final TextEditingController _accountCtrl = TextEditingController();
  final TextEditingController _passwordCtrl = TextEditingController();
  final TextEditingController _phoneCtrl = TextEditingController();
  final TextEditingController _codeCtrl = TextEditingController();
  final FocusNode _accountFocus = FocusNode();
  final FocusNode _passwordFocus = FocusNode();
  final FocusNode _phoneFocus = FocusNode();
  final FocusNode _codeFocus = FocusNode();

  _LoginMode _mode = _LoginMode.password;
  bool _obscure = true;
  bool _submitting = false;
  bool _sendingCode = false;
  int _countdown = 0;
  Timer? _countdownTimer;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadSavedAccount();
  }

  Future<void> _loadSavedAccount() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(_prefsKey) ?? '';
      final phone = prefs.getString(_phoneKey) ?? '';
      if (!mounted) return;
      if (saved.isNotEmpty && _accountCtrl.text.isEmpty) {
        _accountCtrl.text = saved;
      }
      if (phone.isNotEmpty && _phoneCtrl.text.isEmpty) {
        _phoneCtrl.text = phone;
      }
    } catch (_) {
      // 读取失败不影响登录
    }
  }

  @override
  void dispose() {
    _countdownTimer?.cancel();
    _accountCtrl.dispose();
    _passwordCtrl.dispose();
    _phoneCtrl.dispose();
    _codeCtrl.dispose();
    _accountFocus.dispose();
    _passwordFocus.dispose();
    _phoneFocus.dispose();
    _codeFocus.dispose();
    super.dispose();
  }

  void _showError(String msg) {
    AppHaptics.warning();
    setState(() => _error = msg);
  }

  Future<void> _submit() async {
    if (_submitting) return;
    if (_mode == _LoginMode.sms) {
      await _submitSms();
      return;
    }
    final account = _accountCtrl.text.trim();
    final password = _passwordCtrl.text;
    if (account.isEmpty) {
      _showError('请输入账号');
      _accountFocus.requestFocus();
      return;
    }
    if (password.isEmpty) {
      _showError('请输入密码');
      _passwordFocus.requestFocus();
      return;
    }
    FocusScope.of(context).unfocus();
    AppHaptics.medium();
    setState(() {
      _submitting = true;
      _error = null;
    });

    final engine = EngineScope.of(context);
    final result = await engine.login(account, password);
    // 无论成功与否都记住账号，方便下次登录
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefsKey, account);
    } catch (_) {}
    if (!mounted) return;

    if (result.ok) {
      AppHaptics.success();
      Navigator.of(context).pop(true);
      return;
    }

    AppHaptics.error();
    setState(() {
      _submitting = false;
      _error = result.error ?? '登录失败，请重试';
    });
  }

  /// 获取短信验证码：走原生流程，由引擎在隐藏 WebView 完成官方发送验证码。
  Future<void> _sendCode() async {
    if (_sendingCode || _countdown > 0 || _submitting) return;
    final phone = _phoneCtrl.text.trim();
    if (!RegExp(r'^1\d{10}$').hasMatch(phone)) {
      _showError('请输入正确的 11 位手机号');
      _phoneFocus.requestFocus();
      return;
    }
    FocusScope.of(context).unfocus();
    AppHaptics.light();
    setState(() {
      _sendingCode = true;
      _error = null;
    });
    final engine = EngineScope.of(context);
    final result = await engine.sendSmsCode(phone);
    if (!mounted) return;
    if (result.ok) {
      AppHaptics.success();
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_phoneKey, phone);
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _sendingCode = false;
        _countdown = 60;
      });
      _startCountdown();
      _codeFocus.requestFocus();
      showIosToast(context, '验证码已发送');
      return;
    }
    AppHaptics.error();
    setState(() {
      _sendingCode = false;
      _error = result.error ?? '验证码发送失败，请重试';
    });
  }

  void _startCountdown() {
    _countdownTimer?.cancel();
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      if (_countdown <= 1) {
        t.cancel();
        setState(() => _countdown = 0);
      } else {
        setState(() => _countdown--);
      }
    });
  }

  /// 原生短信验证码登录：校验手机号与验证码后提交给引擎完成登录。
  Future<void> _submitSms() async {
    final phone = _phoneCtrl.text.trim();
    if (!RegExp(r'^1\d{10}$').hasMatch(phone)) {
      _showError('请输入正确的 11 位手机号');
      _phoneFocus.requestFocus();
      return;
    }
    final code = _codeCtrl.text.trim();
    if (code.isEmpty) {
      _showError('请输入验证码');
      _codeFocus.requestFocus();
      return;
    }
    if (!RegExp(r'^\d{4,6}$').hasMatch(code)) {
      _showError('请输入正确的验证码');
      _codeFocus.requestFocus();
      return;
    }
    FocusScope.of(context).unfocus();
    AppHaptics.medium();
    setState(() {
      _submitting = true;
      _error = null;
    });

    final engine = EngineScope.of(context);
    final result = await engine.loginWithSms(phone, code);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_phoneKey, phone);
      await prefs.setString(_prefsKey, phone);
    } catch (_) {}
    if (!mounted) return;

    if (result.ok) {
      AppHaptics.success();
      Navigator.of(context).pop(true);
      return;
    }
    AppHaptics.error();
    setState(() {
      _submitting = false;
      _error = result.error ?? '登录失败，请重试';
    });
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final bottomInset = media.viewInsets.bottom;
    return PopScope(
      canPop: !_submitting,
      child: Padding(
        padding: EdgeInsets.only(bottom: bottomInset),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: media.size.height * 0.92),
          child: Container(
            decoration: const BoxDecoration(
              color: AppColors.background,
              borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.sheet)),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // 抓手
                Padding(
                  padding: const EdgeInsets.only(top: 8, bottom: 2),
                  child: Container(
                    width: 36,
                    height: 5,
                    decoration: BoxDecoration(
                      color: AppColors.textTertiary.withValues(alpha: 0.6),
                      borderRadius: BorderRadius.circular(2.5),
                    ),
                  ),
                ),
                // 导航栏：取消 / 标题 / 占位，保证标题居中
                SizedBox(
                  height: 44,
                  child: Row(
                    children: [
                      SizedBox(
                        width: 72,
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton(
                            onPressed: _submitting ? null : () => Navigator.of(context).pop(false),
                            style: TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(horizontal: 16),
                            ),
                            child: const Text('取消', style: TextStyle(fontSize: 17)),
                          ),
                        ),
                      ),
                      const Expanded(
                        child: Text(
                          '登录两步路',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textMain,
                          ),
                        ),
                      ),
                      const SizedBox(width: 72),
                    ],
                  ),
                ),
                Flexible(
                  child: SingleChildScrollView(
                    physics: const BouncingScrollPhysics(),
                    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: EdgeInsets.fromLTRB(20, 12, 20, 20 + media.viewPadding.bottom),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // 山野横幅：把 logo 放进属于它的山林里
                        Container(
                          height: 156,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(24),
                            boxShadow: AppShadows.floating,
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              const CustomPaint(
                                painter: AlpineScenePainter(
                                  showTrail: true,
                                  showContours: true,
                                  showSun: true,
                                  ridges: 2,
                                  sunCenter: Offset(0.84, 0.30),
                                ),
                              ),
                              Center(
                                child: Container(
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(20),
                                    border: Border.all(
                                      color: AppColors.snow.withValues(alpha: 0.5),
                                      width: 2,
                                    ),
                                    boxShadow: const [
                                      BoxShadow(
                                        color: Color(0x55052A20),
                                        blurRadius: 18,
                                        offset: Offset(0, 8),
                                      ),
                                    ],
                                  ),
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(18),
                                    child: Image.asset(
                                      'assets/logo.png',
                                      width: 64,
                                      height: 64,
                                      fit: BoxFit.cover,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 18),
                        const Text(
                          '欢迎使用找轨迹',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 26,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.4,
                            color: AppColors.textMain,
                          ),
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          '使用两步路账号登录',
                          textAlign: TextAlign.center,
                          style: AppText.footnote,
                        ),
                        const SizedBox(height: 18),
                        Container(
                          height: 42,
                          padding: const EdgeInsets.all(3),
                          decoration: BoxDecoration(
                            color: AppColors.surfaceAlt,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: AppColors.lineSoft, width: 1),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: _ModeTab(
                                  label: '密码登录',
                                  selected: _mode == _LoginMode.password,
                                  onTap: _submitting
                                      ? null
                                      : () {
                                          AppHaptics.selection();
                                          setState(() {
                                            _mode = _LoginMode.password;
                                            _error = null;
                                          });
                                        },
                                ),
                              ),
                              Expanded(
                                child: _ModeTab(
                                  label: '短信验证码',
                                  selected: _mode == _LoginMode.sms,
                                  onTap: _submitting
                                      ? null
                                      : () {
                                          AppHaptics.selection();
                                          setState(() {
                                            _mode = _LoginMode.sms;
                                            _error = null;
                                          });
                                        },
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),
                        Container(
                          decoration: BoxDecoration(
                            color: AppColors.surface,
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(color: AppColors.lineSoft, width: 1),
                            boxShadow: AppShadows.card,
                          ),
                          child: Column(
                            children: _mode == _LoginMode.password
                                ? [
                                    _buildAccountField(),
                                    const Padding(
                                      padding: EdgeInsets.only(left: 48),
                                      child: Divider(
                                        height: 0.5,
                                        thickness: 0.5,
                                        color: AppColors.line,
                                      ),
                                    ),
                                    _buildPasswordField(),
                                  ]
                                : [
                                    _buildPhoneField(),
                                    const Padding(
                                      padding: EdgeInsets.only(left: 48),
                                      child: Divider(
                                        height: 0.5,
                                        thickness: 0.5,
                                        color: AppColors.line,
                                      ),
                                    ),
                                    _buildCodeField(),
                                  ],
                          ),
                        ),
                        if (_error != null) ...[
                          const SizedBox(height: 10),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Padding(
                                padding: EdgeInsets.only(top: 1),
                                child: Icon(
                                  AppIcons.error,
                                  size: 15,
                                  color: AppColors.danger,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  _error!,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    color: AppColors.danger,
                                    height: 1.35,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                        const SizedBox(height: 22),
                        AlpinePrimaryButton(
                          label: '登录',
                          busyLabel: '登录中…',
                          busy: _submitting,
                          onPressed: _submitting ? null : _submit,
                        ),
                        const SizedBox(height: 14),
                        const Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(AppIcons.lock, size: 13, color: AppColors.textTertiary),
                            SizedBox(width: 5),
                            Text('仅提交至两步路官方接口', style: AppText.caption),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  InputDecoration _fieldDecoration({required String hint, required IconData icon}) {
    return InputDecoration(
      hintText: hint,
      hintStyle: const TextStyle(fontSize: 17, color: AppColors.textTertiary),
      prefixIcon: Padding(
        padding: const EdgeInsets.only(left: 4, right: 0),
        child: Icon(icon, size: 20, color: AppColors.textSub),
      ),
      prefixIconConstraints: const BoxConstraints(minWidth: 44, minHeight: 54),
      suffixIconConstraints: const BoxConstraints(minWidth: 44, minHeight: 44),
      border: InputBorder.none,
      isCollapsed: false,
      contentPadding: const EdgeInsets.symmetric(vertical: 16),
    );
  }

  Widget _buildAccountField() {
    return SizedBox(
      height: 54,
      child: Center(
        child: TextField(
          controller: _accountCtrl,
          focusNode: _accountFocus,
          enabled: !_submitting,
          keyboardType: TextInputType.phone,
          textInputAction: TextInputAction.next,
          autocorrect: false,
          enableSuggestions: false,
          autofillHints: const [AutofillHints.username],
          inputFormatters: [
            FilteringTextInputFormatter.deny(RegExp(r'\s')),
          ],
          style: const TextStyle(fontSize: 17, color: AppColors.textMain),
          decoration: _fieldDecoration(
            hint: '手机号 / 用户名',
            icon: AppIcons.person,
          ),
          onChanged: (_) {
            if (_error != null) setState(() => _error = null);
          },
          onSubmitted: (_) => _passwordFocus.requestFocus(),
        ),
      ),
    );
  }

  Widget _buildPhoneField() {
    return SizedBox(
      height: 54,
      child: Center(
        child: TextField(
          controller: _phoneCtrl,
          focusNode: _phoneFocus,
          enabled: !_submitting,
          keyboardType: TextInputType.phone,
          textInputAction: TextInputAction.next,
          autocorrect: false,
          enableSuggestions: false,
          autofillHints: const [AutofillHints.telephoneNumber],
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(11),
          ],
          style: const TextStyle(fontSize: 17, color: AppColors.textMain),
          decoration: _fieldDecoration(
            hint: '手机号',
            icon: AppIcons.phone,
          ),
          onChanged: (_) {
            if (_error != null) setState(() => _error = null);
          },
          onSubmitted: (_) => _codeFocus.requestFocus(),
        ),
      ),
    );
  }

  Widget _buildCodeField() {
    return SizedBox(
      height: 54,
      child: Center(
        child: TextField(
          controller: _codeCtrl,
          focusNode: _codeFocus,
          enabled: !_submitting,
          keyboardType: TextInputType.number,
          textInputAction: TextInputAction.done,
          autocorrect: false,
          enableSuggestions: false,
          autofillHints: const [AutofillHints.oneTimeCode],
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(6),
          ],
          style: const TextStyle(fontSize: 17, color: AppColors.textMain),
          decoration: _fieldDecoration(
            hint: '验证码',
            icon: AppIcons.shield,
          ).copyWith(
            suffixIcon: Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Center(
                widthFactor: 1,
                child: _buildSendCodeButton(),
              ),
            ),
            suffixIconConstraints: const BoxConstraints(minWidth: 0, minHeight: 44),
          ),
          onChanged: (_) {
            if (_error != null) setState(() => _error = null);
          },
          onSubmitted: (_) => _submit(),
        ),
      ),
    );
  }

  Widget _buildSendCodeButton() {
    final disabled = _submitting || _sendingCode || _countdown > 0;
    final label = _sendingCode
        ? '发送中…'
        : (_countdown > 0 ? '${_countdown}s 后重发' : '获取验证码');
    return AppPressable(
      onTap: disabled ? null : _sendCode,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: disabled ? AppColors.fill : AppColors.forest.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          label,
          maxLines: 1,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: disabled ? AppColors.textTertiary : AppColors.tint,
          ),
        ),
      ),
    );
  }

  Widget _buildPasswordField() {
    return SizedBox(
      height: 54,
      child: Center(
        child: TextField(
          controller: _passwordCtrl,
          focusNode: _passwordFocus,
          enabled: !_submitting,
          obscureText: _obscure,
          textInputAction: TextInputAction.done,
          autocorrect: false,
          enableSuggestions: false,
          autofillHints: const [AutofillHints.password],
          style: const TextStyle(fontSize: 17, color: AppColors.textMain),
          decoration: _fieldDecoration(
            hint: '密码',
            icon: AppIcons.lock,
          ).copyWith(
            suffixIcon: Semantics(
              button: true,
              label: _obscure ? '显示密码' : '隐藏密码',
              child: AppPressable(
                onTap: _submitting ? null : () {
                  AppHaptics.selection();
                  setState(() => _obscure = !_obscure);
                },
                borderRadius: BorderRadius.circular(22),
                child: SizedBox(
                  width: 44,
                  height: 44,
                  child: Center(
                    child: Icon(
                      _obscure ? AppIcons.eyeOff : AppIcons.eye,
                      size: 19,
                      color: AppColors.textSub,
                    ),
                  ),
                ),
              ),
            ),
          ),
          onChanged: (_) {
            if (_error != null) setState(() => _error = null);
          },
          onSubmitted: (_) => _submit(),
        ),
      ),
    );
  }
}

/// 登录方式切换标签。
class _ModeTab extends StatelessWidget {
  const _ModeTab({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? AppColors.surface : Colors.transparent,
          borderRadius: BorderRadius.circular(9),
          boxShadow: selected
              ? const [
                  BoxShadow(
                    color: Color(0x14000000),
                    blurRadius: 6,
                    offset: Offset(0, 1),
                  ),
                ]
              : null,
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 14,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: selected ? AppColors.textMain : AppColors.textSub,
          ),
        ),
      ),
    );
  }
}
