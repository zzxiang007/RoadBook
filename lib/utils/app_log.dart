import 'dart:collection';
import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';

/// 统一日志入口：写入 developer.log，并在内存保留最近若干条便于排查。
class AppLog {
  AppLog._();

  static const int _maxEntries = 200;
  static final ListQueue<String> _recent = ListQueue<String>();

  static void w(String tag, String message, [Object? error]) {
    _write(900, 'W', tag, message, error);
  }

  static void e(String tag, String message, [Object? error, StackTrace? stack]) {
    _write(1000, 'E', tag, message, error);
    if (stack != null) {
      developer.log(message, name: 'RB.$tag', level: 1000, error: error, stackTrace: stack);
    }
  }

  static void _write(int level, String label, String tag, String message, Object? error) {
    final line = '[$label][$tag] $message${error == null ? '' : ' | $error'}';
    if (_recent.length >= _maxEntries) _recent.removeFirst();
    _recent.add(line);
    developer.log(message, name: 'RB.$tag', level: level, error: error);
  }

  /// 最近日志快照（旧到新），用于问题现场排查。
  @visibleForTesting
  static List<String> get recent => List.unmodifiable(_recent);

  @visibleForTesting
  static void clearForTest() => _recent.clear();
}