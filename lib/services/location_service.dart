import 'dart:async';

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
}

/// 定位失败原因。
class LocationFailure {
  const LocationFailure(this.message);
  final String message;
}

/// 封装定位：一次性取当前位置 + 持续跟踪。
///
/// 不保存、不记录定位历史；只在页面打开期间实时使用，离开页面就丢弃。
/// Web 预览环境通常没有 GPS 或用户未授权，会明确返回失败，绝不返回假数据。
class LocationService {
  LocationService({GeolocatorPlatform? platform})
      : _platform = platform ?? GeolocatorPlatform.instance;

  final GeolocatorPlatform _platform;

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
  Future<({MyLocation? location, LocationFailure? failure})> current() async {
    try {
      final serviceEnabled = await _platform.isLocationServiceEnabled();
      if (!serviceEnabled) {
        return (location: null, failure: const LocationFailure('设备定位服务未开启，请在系统设置中打开 GPS。'));
      }
      var permission = await _platform.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await _platform.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        return (location: null, failure: const LocationFailure('没有定位权限，请在系统设置中允许本应用获取位置。'));
      }
      final pos = await _platform.getCurrentPosition(
        locationSettings: const LocationSettings(accuracy: LocationAccuracy.high),
      );
      final loc = MyLocation(
        lat: pos.latitude,
        lng: pos.longitude,
        accuracy: pos.accuracy,
        heading: _validHeading(pos),
        speed: pos.speed,
      );
      return (location: loc, failure: null);
    } catch (e) {
      return (location: null, failure: LocationFailure('定位失败：$e'));
    }
  }

  /// 仅在已授予定位权限时取一次当前位置，不弹权限请求；未授权返回 null。
  Future<MyLocation?> currentIfGranted() async {
    try {
      if (!await _platform.isLocationServiceEnabled()) return null;
      final permission = await _platform.checkPermission();
      if (permission != LocationPermission.always &&
          permission != LocationPermission.whileInUse) {
        return null;
      }
      Position? pos = await _platform.getLastKnownPosition();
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
      return MyLocation(
        lat: pos.latitude,
        lng: pos.longitude,
        accuracy: pos.accuracy,
        speed: pos.speed,
      );
    } catch (_) {
      return null;
    }
  }

  /// 持续跟踪位置变化。调用方负责取消订阅。
  Stream<MyLocation> watch() => _platform
      .getPositionStream(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          distanceFilter: 3,
        ),
      )
      .map((p) => MyLocation(
            lat: p.latitude,
            lng: p.longitude,
            accuracy: p.accuracy,
            heading: _validHeading(p),
            speed: p.speed,
          ));

  /// 只有移动中系统给出的方位才可靠；静止时返回 null，由上层用连续定位推算。
  static double? _validHeading(Position p) {
    final h = p.heading;
    if (h.isNaN || h < 0 || h >= 360) return null;
    final sp = p.speed;
    if (sp >= 0 && sp < 0.5) return null;
    return h;
  }
}
