import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:roadbook/services/location_service.dart';

Position _pos({
  double lat = 30.5,
  double lng = 114.4,
  DateTime? at,
  double accuracy = 5,
}) {
  return Position(
    latitude: lat,
    longitude: lng,
    timestamp: at ?? DateTime.now(),
    accuracy: accuracy,
    altitude: 0,
    altitudeAccuracy: 0,
    heading: 0,
    headingAccuracy: 0,
    speed: 0,
    speedAccuracy: 0,
  );
}

class _FakeGeolocator extends GeolocatorPlatform {
  bool serviceEnabled = true;
  LocationPermission permission = LocationPermission.whileInUse;
  Future<bool> Function()? onServiceEnabled;
  Future<LocationPermission> Function()? onCheckPermission;
  Future<Position?> Function()? onLastKnown;
  Future<Position> Function()? onCurrent;
  Stream<Position>? stream;
  int lastKnownCalls = 0;

  @override
  Future<bool> isLocationServiceEnabled() {
    final handler = onServiceEnabled;
    if (handler != null) return handler();
    return Future.value(serviceEnabled);
  }

  @override
  Future<LocationPermission> checkPermission() {
    final handler = onCheckPermission;
    if (handler != null) return handler();
    return Future.value(permission);
  }

  @override
  Future<LocationPermission> requestPermission() async => permission;

  @override
  Future<Position?> getLastKnownPosition({bool forceLocationManager = false}) {
    lastKnownCalls++;
    final handler = onLastKnown;
    if (handler != null) return handler();
    return Future<Position?>.value(null);
  }

  @override
  Future<Position> getCurrentPosition({LocationSettings? locationSettings}) {
    final handler = onCurrent;
    if (handler != null) return handler();
    return Future<Position>.error(StateError('getCurrentPosition not stubbed'));
  }

  @override
  Stream<Position> getPositionStream({LocationSettings? locationSettings}) =>
      stream ?? const Stream<Position>.empty();
}

void main() {
  late _FakeGeolocator fake;
  late GeolocatorPlatform original;

  setUp(() {
    original = GeolocatorPlatform.instance;
    fake = _FakeGeolocator();
    GeolocatorPlatform.instance = fake;
    LocationService.resetRecentForTest();
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() {
    GeolocatorPlatform.instance = original;
    LocationService.resetRecentForTest();
  });

  LocationService service({Duration timeout = const Duration(seconds: 2)}) =>
      LocationService(platform: fake, lookupTimeout: timeout);

  test('lastKnown 命中内存最近定位，不再等待系统 getLastKnownPosition', () async {
    final s = service();
    final now = DateTime.now();
    fake.onCurrent = () async => _pos(lat: 30.51, lng: 114.41, at: now);
    final current = await s.current();
    expect(current.location, isNotNull);
    expect(current.failure, isNull);

    fake.onLastKnown = () => Completer<Position?>().future;
    final sw = Stopwatch()..start();
    final last = await s.lastKnown();
    sw.stop();

    expect(last, isNotNull);
    expect(last!.lat, closeTo(30.51, 1e-9));
    expect(last.lng, closeTo(114.41, 1e-9));
    expect(fake.lastKnownCalls, 0);
    expect(sw.elapsedMilliseconds, lessThan(1000));
  });

  test('内存定位超过 maxAge 失效，回退系统缓存并记住新结果', () async {
    final s = service();
    final old = DateTime.now().subtract(const Duration(minutes: 31));
    fake.onCurrent = () async => _pos(lat: 30.5, at: old);
    await s.current();

    fake.onLastKnown = () async => _pos(lat: 31.25, lng: 121.5);
    final last = await s.lastKnown(maxAge: const Duration(minutes: 30));
    expect(last, isNotNull);
    expect(last!.lat, closeTo(31.25, 1e-9));
    expect(fake.lastKnownCalls, 1);

    // 第二次直接命中刚记住的平台位置，不再重复查系统缓存
    final again = await s.lastKnown(maxAge: const Duration(minutes: 30));
    expect(again!.lat, closeTo(31.25, 1e-9));
    expect(fake.lastKnownCalls, 1);
  });

  test('平台缓存位置本身超过 maxAge 时丢弃且不记住', () async {
    final s = service();
    final old = DateTime.now().subtract(const Duration(hours: 2));
    fake.onLastKnown = () async => _pos(at: old);
    expect(await s.lastKnown(), isNull);
    expect(fake.lastKnownCalls, 1);
    expect(await s.lastKnown(), isNull);
    expect(fake.lastKnownCalls, 2);
  });

  test('平台 getLastKnownPosition 挂起时按超时返回 null', () async {
    final s = service(timeout: const Duration(milliseconds: 40));
    fake.onLastKnown = () => Completer<Position?>().future;
    final sw = Stopwatch()..start();
    final last = await s.lastKnown();
    sw.stop();

    expect(last, isNull);
    expect(fake.lastKnownCalls, 1);
    expect(sw.elapsedMilliseconds, greaterThanOrEqualTo(30));
    expect(sw.elapsedMilliseconds, lessThan(1000));
  });

  test('平台 getLastKnownPosition 异常时安静返回 null', () async {
    final s = service();
    fake.onLastKnown = () async => throw StateError('platform failure');
    expect(await s.lastKnown(), isNull);
    expect(fake.lastKnownCalls, 1);
  });

  test('定位服务关闭或未授权时直接返回 null，不查询平台缓存', () async {
    final s = service();
    fake.permission = LocationPermission.denied;
    expect(await s.lastKnown(), isNull);
    expect(fake.lastKnownCalls, 0);

    fake.permission = LocationPermission.whileInUse;
    fake.serviceEnabled = false;
    expect(await s.lastKnown(), isNull);
    expect(fake.lastKnownCalls, 0);
  });

  test('current 失败不覆盖已有的内存最近定位', () async {
    final s = service();
    fake.onCurrent = () async => _pos(lat: 30.55, lng: 114.45);
    final ok = await s.current();
    expect(ok.location, isNotNull);

    fake.onCurrent = () async => throw StateError('gps failed');
    final failed = await s.current();
    expect(failed.location, isNull);
    expect(failed.failure, isNotNull);
    expect(failed.failure!.message, contains('gps failed'));

    fake.onLastKnown = () => Completer<Position?>().future;
    final last = await s.lastKnown();
    expect(last, isNotNull);
    expect(last!.lat, closeTo(30.55, 1e-9));
    expect(fake.lastKnownCalls, 0);
  });

  test('watch 新定位会更新内存最近定位', () async {
    final s = service();
    final controller = StreamController<Position>();
    fake.stream = controller.stream;
    final got = <double>[];
    final sub = s.watch().listen((loc) => got.add(loc.lat));

    controller.add(_pos(lat: 29.95, lng: 115.2));
    await pumpEventQueue();
    await sub.cancel();
    await controller.close();
    expect(got, [29.95]);

    fake.onLastKnown = () => Completer<Position?>().future;
    final last = await s.lastKnown();
    expect(last, isNotNull);
    expect(last!.lat, closeTo(29.95, 1e-9));
    expect(fake.lastKnownCalls, 0);
  });

  test('currentIfGranted 命中内存最近定位，不等待平台', () async {
    final s = service();
    fake.onCurrent = () async => _pos(lat: 30.61, lng: 114.51);
    await s.current();

    fake.onLastKnown = () => Completer<Position?>().future;
    final sw = Stopwatch()..start();
    final got = await s.currentIfGranted();
    sw.stop();

    expect(got, isNotNull);
    expect(got!.lat, closeTo(30.61, 1e-9));
    expect(fake.lastKnownCalls, 0);
    expect(sw.elapsedMilliseconds, lessThan(1000));
  });

  test('currentIfGranted 平台缓存超时后仍可回退当前定位', () async {
    final s = service(timeout: const Duration(milliseconds: 30));
    fake.onLastKnown = () => Completer<Position?>().future;
    fake.onCurrent = () async => _pos(lat: 31.3, lng: 121.6);

    final sw = Stopwatch()..start();
    final got = await s.currentIfGranted();
    sw.stop();

    expect(got, isNotNull);
    expect(got!.lat, closeTo(31.3, 1e-9));
    expect(fake.lastKnownCalls, 1);
    expect(sw.elapsedMilliseconds, lessThan(1000));
  });

  test('ensurePermission 服务开关检查挂起时按超时收口', () async {
    final s = service(timeout: const Duration(milliseconds: 40));
    fake.onServiceEnabled = () => Completer<bool>().future;
    final r = await s.ensurePermission(ask: false);
    expect(r.ok, isFalse);
    expect(r.failure, isNotNull);
    expect(r.failure!.message, contains('超时'));
  });

  test('ensurePermission 权限检查挂起时按超时收口', () async {
    final s = service(timeout: const Duration(milliseconds: 40));
    fake.onCheckPermission = () => Completer<LocationPermission>().future;
    final r = await s.ensurePermission(ask: false);
    expect(r.ok, isFalse);
    expect(r.failure, isNotNull);
    expect(r.failure!.message, contains('超时'));
  });

  test('current 服务开关检查挂起时返回超时失败', () async {
    final s = service(timeout: const Duration(milliseconds: 40));
    fake.onServiceEnabled = () => Completer<bool>().future;
    final r = await s.current(askPermission: false);
    expect(r.location, isNull);
    expect(r.failure, isNotNull);
    expect(r.failure!.message, contains('超时'));
  });

  test('定位只在进程内存保留最近一点，不写入 SharedPreferences', () async {
    final s = service();
    fake.onCurrent = () async => _pos(lat: 30.7, lng: 114.7);
    await s.current();

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getKeys(), isEmpty);
    expect(prefs.getString('last_location_lat'), isNull);
    expect(prefs.getString('last_location_lng'), isNull);
    expect(prefs.getString('last_location_time'), isNull);
  });

  test('resetRecentForTest 可清除进程内最近定位', () async {
    final s = service();
    fake.onCurrent = () async => _pos(lat: 30.8, lng: 114.8);
    await s.current();
    LocationService.resetRecentForTest();
    fake.onLastKnown = () async => null;
    expect(await s.lastKnown(), isNull);
    expect(fake.lastKnownCalls, 1);
  });
}
