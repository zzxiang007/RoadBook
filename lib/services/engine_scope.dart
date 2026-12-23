import 'package:flutter/widgets.dart';

import 'bulu_data_source.dart';

/// 向子树提供全局唯一的数据引擎。
class EngineScope extends InheritedWidget {
  const EngineScope({super.key, required this.engine, required super.child});

  final BuluDataSource engine;

  static BuluDataSource of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<EngineScope>();
    assert(scope != null, 'EngineScope not found in widget tree');
    return scope!.engine;
  }

  static BuluDataSource? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<EngineScope>()?.engine;

  @override
  bool updateShouldNotify(EngineScope oldWidget) => oldWidget.engine != engine;
}
