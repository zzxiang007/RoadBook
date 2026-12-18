import 'package:flutter/services.dart';

/// 原生罗盘：静止时也能给出设备朝向（0~360°，正北为 0，顺时针）。
/// 只由徒步详情页订阅，离开页面即取消，原生监听随之注销。
class CompassService {
  CompassService._();

  static const EventChannel _channel = EventChannel('roadbook/compass');

  static Stream<double> watch() => _channel
      .receiveBroadcastStream()
      .where((e) => e is num)
      .map((e) => (e as num).toDouble());
}
