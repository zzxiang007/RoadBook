import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:roadbook/services/location_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const eventChannelName = 'roadbook/location_stream_test';
  const methodChannelName = 'roadbook/location_test';
  const events = EventChannel(eventChannelName);
  const methods = MethodChannel(methodChannelName);

  Map<String, Object?> payload({
    double lat = 30.5,
    double lng = 114.4,
    double? accuracy = 12,
    double? speed = 0,
    double? heading = 0,
    int? timestamp,
  }) =>
      {
        'latitude': lat,
        'longitude': lng,
        'accuracy': accuracy,
        'speed': speed,
        'heading': heading,
        'timestamp': timestamp ?? DateTime.now().millisecondsSinceEpoch,
      };

  test('parseLocation 解析原生 map 并过滤静止方位与非法坐标', () {
    final now = DateTime.now();
    final ok = NativeLocationTransport.parseLocation(
      payload(
        lat: 30.51,
        lng: 114.41,
        accuracy: 8,
        speed: 1.2,
        heading: 45,
        timestamp: now.millisecondsSinceEpoch,
      ),
    );
    expect(ok, isNotNull);
    expect(ok!.lat, closeTo(30.51, 1e-9));
    expect(ok.lng, closeTo(114.41, 1e-9));
    expect(ok.accuracy, 8);
    expect(ok.speed, 1.2);
    expect(ok.heading, 45);
    expect(ok.timestamp!.millisecondsSinceEpoch, now.millisecondsSinceEpoch);

    final stationary =
        NativeLocationTransport.parseLocation(payload(speed: 0, heading: 0));
    expect(stationary!.heading, isNull);

    final missing = NativeLocationTransport.parseLocation({'latitude': 30});
    expect(missing, isNull);
    expect(NativeLocationTransport.parseLocation(null), isNull);
    expect(NativeLocationTransport.parseLocation('bad'), isNull);
    expect(
      NativeLocationTransport.parseLocation(payload(lat: 91, lng: 114)),
      isNull,
    );
    expect(
      NativeLocationTransport.parseLocation(payload(lat: 30, lng: 181)),
      isNull,
    );
    expect(
      NativeLocationTransport.parseLocation(payload(lat: double.nan)),
      isNull,
    );
  });

  test('共享定位流：多监听只向平台订阅一次，全部取消后才取消平台订阅', () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(
      const MethodChannel(eventChannelName),
      (call) async {
        calls.add(call);
        return null;
      },
    );
    addTearDown(
      () => messenger.setMockMethodCallHandler(
        const MethodChannel(eventChannelName),
        null,
      ),
    );

    final transport = NativeLocationTransport(
      events: events,
      methods: methods,
    );
    final a = <MyLocation>[];
    final b = <MyLocation>[];
    final subA = transport.watch().listen(a.add);
    final subB = transport.watch().listen(b.add);
    await pumpEventQueue();

    final listens = calls.where((c) => c.method == 'listen').toList();
    expect(listens.length, 1);
    expect(listens.single.arguments, {
      'distanceFilter': 0,
      'intervalMs': 1000,
    });

    final data = const StandardMethodCodec().encodeSuccessEnvelope(
      payload(lat: 30.66, lng: 114.33, accuracy: 6, timestamp: 1700000000000),
    );
    await messenger.handlePlatformMessage(eventChannelName, data, (_) {});
    await pumpEventQueue();
    expect(a.length, 1);
    expect(b.length, 1);
    expect(a.single.lat, closeTo(30.66, 1e-9));
    expect(b.single.lng, closeTo(114.33, 1e-9));
    expect(
      a.single.timestamp!.millisecondsSinceEpoch,
      1700000000000,
    );

    await subA.cancel();
    await pumpEventQueue();
    expect(calls.where((c) => c.method == 'cancel'), isEmpty);

    await subB.cancel();
    await pumpEventQueue();
    expect(calls.where((c) => c.method == 'cancel').length, 1);

    // 取消后再次进入页面仍可重新订阅
    final subC = transport.watch().listen((_) {});
    await pumpEventQueue();
    expect(calls.where((c) => c.method == 'listen').length, 2);
    await subC.cancel();
    await pumpEventQueue();
  });

  test('共享定位流：平台错误透传给当前所有监听者', () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('$eventChannelName.err'),
      (call) async => null,
    );
    addTearDown(
      () => messenger.setMockMethodCallHandler(
        const MethodChannel('$eventChannelName.err'),
        null,
      ),
    );
    const errEvents = EventChannel('$eventChannelName.err');
    final transport = NativeLocationTransport(
      events: errEvents,
      methods: methods,
    );
    final errors = <Object>[];
    final sub = transport.watch().listen(
      (_) {},
      onError: errors.add,
    );
    await pumpEventQueue();

    final data = const StandardMethodCodec().encodeErrorEnvelope(
      code: 'LOCATION_DISABLED',
      message: '设备定位服务未开启，请在系统设置中打开 GPS。',
    );
    await messenger.handlePlatformMessage(
      '$eventChannelName.err',
      data,
      (_) {},
    );
    await pumpEventQueue();
    expect(errors.length, 1);
    final error = errors.single as PlatformException;
    expect(error.code, 'LOCATION_DISABLED');
    expect(error.message, contains('定位服务未开启'));
    await sub.cancel();
    await pumpEventQueue();
  });

  test('原生方法通道：lastKnown / current 按约定传参并解析结果', () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(
      const MethodChannel(methodChannelName),
      (call) async {
        calls.add(call);
        if (call.method == 'getLastKnownLocation') {
          return payload(lat: 30.11, lng: 114.11, accuracy: 20);
        }
        if (call.method == 'getCurrentLocation') {
          return payload(lat: 30.22, lng: 114.22, accuracy: 5);
        }
        return null;
      },
    );
    addTearDown(
      () => messenger.setMockMethodCallHandler(
        const MethodChannel(methodChannelName),
        null,
      ),
    );

    final transport = NativeLocationTransport(
      events: events,
      methods: methods,
    );
    final last = await transport.lastKnown();
    expect(last, isNotNull);
    expect(last!.lat, closeTo(30.11, 1e-9));
    expect(calls.last.method, 'getLastKnownLocation');

    final current = await transport.current(
      timeLimit: const Duration(seconds: 4),
    );
    expect(current, isNotNull);
    expect(current!.lat, closeTo(30.22, 1e-9));
    expect(calls.last.method, 'getCurrentLocation');
    expect(calls.last.arguments, {'timeLimitMs': 4000});
  });
}