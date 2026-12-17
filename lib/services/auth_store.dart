import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'bulu_data_source.dart';

/// 持久化上次已知的两步路登录态。
///
/// 启动时先用上次保存的状态渲染（避免每次进入都从“登录”闪成“已登录”），
/// 后台再静默校验；只有明确结果才覆盖，网络异常不会把已登录误写成未登录。
class AuthStore {
  static const String _loggedInKey = 'rb.auth.loggedIn';
  static const String _usernameKey = 'rb.auth.username';
  static const String _nicknameKey = 'rb.auth.nickname';
  static const String _avatarKey = 'rb.auth.avatar';

  static AuthStatus? _cached;

  /// 登录态变化通知（登录成功、校验为未登录等），供界面实时同步。
  static final ValueNotifier<AuthStatus?> changes = ValueNotifier<AuthStatus?>(null);

  /// 内存中的最近一次已知登录态（启动前由 [load] 填充）。
  static AuthStatus? get cached => _cached;

  /// 冷启动时读取上次保存的登录态。
  static Future<AuthStatus?> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!prefs.containsKey(_loggedInKey)) return _cached;
      final loggedIn = prefs.getBool(_loggedInKey) == true;
      final name = prefs.getString(_usernameKey);
      final nick = prefs.getString(_nicknameKey);
      final avatar = prefs.getString(_avatarKey);
      return _cached = AuthStatus(
        loggedIn: loggedIn,
        username: (name == null || name.isEmpty) ? null : name,
        nickname: (nick == null || nick.isEmpty) ? null : nick,
        avatarUrl: (avatar == null || avatar.isEmpty) ? null : avatar,
      );
    } catch (_) {
      return _cached;
    }
  }

  /// 写入明确结果（带 error 的未知状态直接忽略）。
  static Future<void> save(AuthStatus status) async {
    if (status.error != null) return;
    _cached = status;
    changes.value = status;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_loggedInKey, status.loggedIn);
      final name = status.username;
      if (name == null || name.isEmpty) {
        await prefs.remove(_usernameKey);
      } else {
        await prefs.setString(_usernameKey, name);
      }
      final nick = status.nickname;
      if (nick == null || nick.isEmpty) {
        await prefs.remove(_nicknameKey);
      } else {
        await prefs.setString(_nicknameKey, nick);
      }
      final avatar = status.avatarUrl;
      if (avatar == null || avatar.isEmpty) {
        await prefs.remove(_avatarKey);
      } else {
        await prefs.setString(_avatarKey, avatar);
      }
    } catch (_) {}
  }

  /// 清空本地保存的登录态（用于主动退出或重置）。
  static Future<void> clearPersisted() async {
    _cached = null;
    changes.value = null;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_loggedInKey);
      await prefs.remove(_usernameKey);
      await prefs.remove(_nicknameKey);
      await prefs.remove(_avatarKey);
    } catch (_) {}
  }

  @visibleForTesting
  static void resetForTest() {
    _cached = null;
    changes.value = null;
  }
}
