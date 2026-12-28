import 'dart:async';

import 'package:flutter/foundation.dart'
    show
        TargetPlatform,
        defaultTargetPlatform,
        kIsWeb,
        visibleForTesting;
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 定位结果。
class MyLocation {
  const MyLocation({
    required this.lat,
    required this.lng,
    this.accuracy,
    this.heading,
    this.speed,
    this.timestamp,
  });

  /// WGS-84 纬度（GPS 原始值）。
  final double lat;
  /// WGS-84 经度。
  final double lng;
  final double? accuracy;

  /// 行进方向（正北为 0，顺时针 0~360 度）；静止或不可用时为 null。
  final double? heading;

  /// 速度（米/秒）。
  final double? speed;

  /// 这次定位的采集时间（用于判断定位是否过期）。
  final DateTime? timestamp;
}

/// 定位失败原因。
class LocationFailure {
  const LocationFailure(this.message);
  final String message;
}

/// 定位数据源。Android 走原生混合定位通道，其余平台走 geolocator。
abstract class LocationTransport {
  Stream<MyLocation> watch({
    int distanceFilter = 0,
    Duration interval = const Duration(seconds: 1),
  });

  Future<MyLocation?> lastKnown();

  Future<MyLocation?> current({Duration timeLimit = const Duration(seconds: 6)});
}

/// Android 原生混合定位通道：共享一条平台定位流（多页面同时监听不会互相覆盖），
/// 首帧先回显进程/系统缓存位置，再同时接收 GPS、网络、被动定位。
class NativeLocationTransport implements LocationTransport {
  NativeLocationTransport({
    EventChannel events = const EventChannel('roadbook/location_stream'),
    MethodChannel methods = const MethodChannel('roadbook/location'),
  })  : _events = events,
        _methods = methods;

  static final NativeLocationTransport shared = NativeLocationTransport();

  final EventChannel _events;
  final MethodChannel _methods;
  StreamController<MyLocation>? _controller;
  StreamSubscription<dynamic>? _platformSub;
  int _distanceFilter = 0;
  Duration _interval = const Duration(seconds: 1);

  @override
  Stream<MyLocation> watch({
    int distanceFilter = 0,
    Duration interval = const Duration(seconds: 1),
  }) {
    _distanceFilter = distanceFilter;
    _interval = interval;
    final existing = _controller;
    if (existing != null && !existing.isClosed) return existing.stream;
    final controller = StreamController<MyLocation>.broadcast(
      onListen: _subscribe,
      onCancel: _unsubscribe,
    );
    _controller = controller;
    return controller.stream;
  }

  void _subscribe() {
    if (_platformSub != null) return;
    final args = <String, Object>{
      'distanceFilter': _distanceFilter,
      'intervalMs': _interval.inMilliseconds,
    };
    _platformSub = _events
        .receiveBroadcastStream(args)
        .listen(
          (event) {
            final loc = parseLocation(event);
            if (loc != null) _controller?.add(loc);
          },
          onError: (Object error, StackTrace stack) {
            _controller?.addError(error, stack);
          },
          cancelOnError: false,
        );
  }

  Future<void> _unsubscribe() async {
    final sub = _platformSub;
    _platformSub = null;
    await sub?.cancel();
  }

  @override
  Future<MyLocation?> lastKnown() async {
    final raw = await _methods.invokeMethod<Object?>('getLastKnownLocation');
    return parseLocation(raw);
  }

  @override
  Future<MyLocation?> current({
    Duration timeLimit = const Duration(seconds: 6),
  }) async {
    final raw = await _methods.invokeMethod<Object?>('getCurrentLocation', {
      'timeLimitMs': timeLimit.inMilliseconds,
    });
    return parseLocation(raw);
  }

  /// 解析原生/测试传入的位置 map；缺少有效经纬度时返回 null。
  static MyLocation? parseLocation(Object? raw) {
    if (raw is! Map) return null;
    final lat = (raw['latitude'] as num?)?.toDouble();
    final lng = (raw['longitude'] as num?)?.toDouble();
    if (lat == null || lng == null || !lat.isFinite || !lng.isFinite) {
      return null;
    }
    if (lat < -90 || lat > 90 || lng < -180 || lng > 180) return null;
    final accuracy = (raw['accuracy'] as num?)?.toDouble();
    final speed = (raw['speed'] as num?)?.toDouble();
    final rawHeading = (raw['heading'] as num?)?.toDouble();
    final heading = rawHeading != null &&
            rawHeading.isFinite &&
            rawHeading >= 0 &&
            rawHeading < 360 &&
            (speed == null || speed >= 0.5)
        ? rawHeading
        : null;
    final ts = (raw['timestamp'] as num?)?.toInt();
    return MyLocation(
      lat: lat,
      lng: lng,
      accuracy: accuracy,
      heading: heading,
      speed: speed,
      timestamp: ts == null ? null : DateTime.fromMillisecondsSinceEpoch(ts),
    );
  }
}

/// 封装定位：一次性取当前位置 + 持续跟踪。
///
/// 不保存、不记录定位历史，也不写入本地；仅在进程内存中保留最近一次定位，
/// 用于重新进入页面时立即显示并继续后台刷新，进程结束即清除。
/// Web 预览环境通常没有 GPS 或用户未授权，会明确返回失败，绝不返回假数据。
class LocationService {
  LocationService({
    GeolocatorPlatform? platform,
    Duration lookupTimeout = const Duration(seconds: 2),
    LocationTransport? transport,
  })  : _platform = platform ?? GeolocatorPlatform.instance,
        _lookupTimeout = lookupTimeout,
        _transport = transport ??
            (platform == null &&
                    !kIsWeb &&
                    defaultTargetPlatform == TargetPlatform.android
                ? NativeLocationTransport.shared
                : null);

  final GeolocatorPlatform _platform;
  final Duration _lookupTimeout;
  final LocationTransport? _transport;

  /// 当前是否使用 Android 原生混合定位流（同时接 GPS/网络/缓存）。
  bool get usesNativeStream => _transport != null;

  static MyLocation? _recent;
  static DateTime? _recentAt;

  @visibleForTesting
  static void resetRecentForTest() {
    _recent = null;
    _recentAt = null;
  }

  void _remember(MyLocation loc) {
    _recent = loc;
    _recentAt = loc.timestamp ?? DateTime.now();
  }

  MyLocation? _recentWithin(Duration maxAge) {
    final loc = _recent;
    final at = _recentAt;
    if (loc == null || at == null) return null;
    if (DateTime.now().difference(at) > maxAge) return null;
    return loc;
  }

  Future<T> _withLookupTimeout<T>(Future<T> future) =>
      future.timeout(_lookupTimeout);

  MyLocation _fromPosition(Position pos) => MyLocation(
        lat: pos.latitude,
        lng: pos.longitude,
        accuracy: pos.accuracy,
        heading: _validHeading(pos),
        speed: pos.speed,
        timestamp: pos.timestamp,
      );

  // 旧版本曾把位置写入本地，保留键名用于清理历史残留
  static const _kLat = 'last_location_lat';
  static const _kLng = 'last_location_lng';
  static const _kTime = 'last_location_time';

  /// 清除旧版本可能残留的定位缓存。
  static Future<void> clearSaved() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_kLat);
      await prefs.remove(_kLng);
      await prefs.remove(_kTime);
    } catch (_) {}
  }

  /// 一次性获取当前位置。
  Future<({MyLocation? location, LocationFailure? failure})> current({
    Duration timeLimit = const Duration(seconds: 12),
    bool askPermission = true,
  }) async {
    final transport = _transport;
    if (transport != null) {
      try {
        if (askPermission) {
          final perm = await ensurePermission(ask: true);
          if (!perm.ok) return (location: null, failure: perm.failure);
        }
        final loc = await transport
            .current(timeLimit: timeLimit)
            .timeout(timeLimit + const Duration(seconds: 1));
        if (loc == null) {
          return (
            location: null,
            failure: const LocationFailure('定位服务响应超时，请重试。'),
          );
        }
        _remember(loc);
        return (location: loc, failure: null);
      } on TimeoutException {
        return (
          location: null,
          failure: const LocationFailure('定位服务响应超时，请重试。'),
        );
      } on PlatformException catch (e) {
        return (
          location: null,
          failure: LocationFailure(e.message ?? '定位失败，请重试。'),
        );
      } catch (e) {
        return (location: null, failure: LocationFailure('定位失败：$e'));
      }
    }
    try {
      final serviceEnabled =
          await _withLookupTimeout(_platform.isLocationServiceEnabled());
      if (!serviceEnabled) {
        return (location: null, failure: const LocationFailure('设备定位服务未开启，请在系统设置中打开 GPS。'));
      }
      var permission = await _withLookupTimeout(_platform.checkPermission());
      if (permission == LocationPermission.denied && askPermission) {
        permission = await _platform.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        return (location: null, failure: const LocationFailure('没有定位权限，请在系统设置中允许本应用获取位置。'));
      }
      final pos = await _platform.getCurrentPosition(
        locationSettings: LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: timeLimit,
        ),
      );
      final loc = _fromPosition(pos);
      _remember(loc);
      return (location: loc, failure: null);
    } on TimeoutException {
      return (location: null, failure: const LocationFailure('定位服务响应超时，请重试。'));
    } catch (e) {
      return (location: null, failure: LocationFailure('定位失败：$e'));
    }
  }

  /// 读取最近一次定位：优先进程内缓存，其次系统缓存；超过 [maxAge] 视为无效。
  Future<MyLocation?> lastKnown({
    Duration maxAge = const Duration(minutes: 30),
  }) async {
    final recent = _recentWithin(maxAge);
    if (recent != null) return recent;
    final transport = _transport;
    if (transport != null) {
      try {
        final pos = await _withLookupTimeout(transport.lastKnown());
        if (pos == null) return null;
        if (pos.timestamp != null &&
            DateTime.now().difference(pos.timestamp!) > maxAge) {
          return null;
        }
        _remember(pos);
        return pos;
      } catch (_) {
        return null;
      }
    }
    try {
      if (!await _withLookupTimeout(_platform.isLocationServiceEnabled())) {
        return null;
      }
      final permission = await _withLookupTimeout(_platform.checkPermission());
      if (permission != LocationPermission.always &&
          permission != LocationPermission.whileInUse) {
        return null;
      }
      final pos = await _withLookupTimeout(_platform.getLastKnownPosition());
      if (pos == null) return null;
      if (DateTime.now().difference(pos.timestamp) > maxAge) return null;
      final loc = _fromPosition(pos);
      _remember(loc);
      return loc;
    } catch (_) {
      return null;
    }
  }

  /// 只做服务开关与权限检查（必要时申请），不做耗时的单点定位。
  /// 需要尽快开始持续定位时先调它，避免上千毫秒等一次 getCurrentPosition。
  Future<({bool ok, LocationFailure? failure})> ensurePermission({bool ask = true}) async {
    try {
      if (!await _withLookupTimeout(_platform.isLocationServiceEnabled())) {
        return (ok: false, failure: const LocationFailure('设备定位服务未开启，请在系统设置中打开 GPS。'));
      }
      var permission = await _withLookupTimeout(_platform.checkPermission());
      if (permission == LocationPermission.denied && ask) {
        permission = await _platform.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        return (ok: false, failure: const LocationFailure('没有定位权限，请在系统设置中允许本应用获取位置。'));
      }
      return (ok: true, failure: null);
    } on TimeoutException {
      return (ok: false, failure: const LocationFailure('定位服务响应超时，请重试。'));
    } catch (e) {
      return (ok: false, failure: LocationFailure('定位失败：$e'));
    }
  }

  /// 仅在已授予定位权限时取一次当前位置，不弹权限请求；未授权返回 null。
  Future<MyLocation?> currentIfGranted() async {
    try {
      if (!await _withLookupTimeout(_platform.isLocationServiceEnabled())) {
        return null;
      }
      final permission = await _withLookupTimeout(_platform.checkPermission());
      if (permission != LocationPermission.always &&
          permission != LocationPermission.whileInUse) {
        return null;
      }
      const maxAge = Duration(minutes: 10);
      final recent = _recentWithin(maxAge);
      if (recent != null) return recent;
      final transport = _transport;
      if (transport != null) {
        MyLocation? pos;
        try {
          pos = await _withLookupTimeout(transport.lastKnown());
        } catch (_) {
          pos = null;
        }
        // 缓存位置超过 10 分钟视为过期，避免拿旧位置反查出错误城市
        if (pos != null &&
            pos.timestamp != null &&
            DateTime.now().difference(pos.timestamp!) <= maxAge) {
          _remember(pos);
          return pos;
        }
        try {
          final loc = await transport
              .current(timeLimit: const Duration(seconds: 5))
              .timeout(const Duration(seconds: 6));
          if (loc != null) {
            _remember(loc);
            return loc;
          }
        } catch (_) {}
        return null;
      }
      Position? pos;
      try {
        pos = await _withLookupTimeout(_platform.getLastKnownPosition());
      } catch (_) {
        pos = null;
      }
      // 缓存位置超过 10 分钟视为过期，避免拿旧位置反查出错误城市
      if (pos != null &&
          DateTime.now().difference(pos.timestamp) > const Duration(minutes: 10)) {
        pos = null;
      }
      pos ??= await _platform.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.medium,
          timeLimit: Duration(seconds: 5),
        ),
      );
      final loc = _fromPosition(pos);
      _remember(loc);
      return loc;
    } catch (_) {
      return null;
    }
  }

  /// 持续跟踪位置变化。调用方负责取消订阅。
  /// [distanceFilter] 为最小上报位移（米），[interval] 为主动上报间隔；
  /// 徒步场景默认 0 m / 1 秒：进入页面和原地停留都持续回报，首点不因位移阈值被拖延。
  Stream<MyLocation> watch({
    int distanceFilter = 0,
    Duration interval = const Duration(seconds: 1),
  }) {
    final transport = _transport;
    if (transport != null) {
      return transport
          .watch(distanceFilter: distanceFilter, interval: interval)
          .map((loc) {
        _remember(loc);
        return loc;
      });
    }
    final LocationSettings settings;
    if (defaultTargetPlatform == TargetPlatform.android) {
      settings = AndroidSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: distanceFilter,
        intervalDuration: interval,
      );
    } else if (defaultTargetPlatform == TargetPlatform.iOS) {
      settings = AppleSettings(
        accuracy: LocationAccuracy.high,
        activityType: ActivityType.fitness,
        distanceFilter: distanceFilter,
        pauseLocationUpdatesAutomatically: false,
        allowBackgroundLocationUpdates: false,
      );
    } else {
      settings = LocationSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: distanceFilter,
      );
    }
    return _platform.getPositionStream(locationSettings: settings).map((p) {
      final loc = _fromPosition(p);
      _remember(loc);
      return loc;
    });
  }

  /// 只有移动中系统给出的方位才可靠；静止时返回 null，由上层用连续定位推算。
  static double? _validHeading(Position p) {
    final h = p.heading;
    if (h.isNaN || h < 0 || h >= 360) return null;
    final sp = p.speed;
    if (sp >= 0 && sp < 0.5) return null;
    return h;
  }
}