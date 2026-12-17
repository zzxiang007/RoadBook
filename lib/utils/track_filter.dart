import 'dart:math' as math;

import '../models/track_models.dart';

/// 徒步 / 爬山核心内容过滤：
/// 1. 只保留徒步、步行、登山、爬山类轨迹，剔除驾车、骑行、水上、飞行等；
/// 2. 剔除明显异常的数据：超长里程（几千公里）、GPS 漂移导致的轨迹范围与里程严重不符。
class TrackFilter {
  /// 单条徒步轨迹的合理里程上限（公里）。
  static const double maxHikingKm = 300;

  /// 里程下限：明显无效的 0 里程数据直接丢弃。
  static const double _minKm = 0.05;

  /// 相邻轨迹点的最大合理间距（公里），超过说明存在 GPS 跳点。
  static const double maxJumpKm = 25;

  /// 坐标算出的路径总长上限（公里）。
  static const double _maxPathKm = 500;

  static final RegExp _allowedType = RegExp(r'^(步行|徒步|登山|爬山|穿越)');
  static final RegExp _blockedType = RegExp(
    r'^(驾车|自驾|骑行|摩托|汽车|单车|跑步|水上|飞行|航拍|其他|滑雪|游泳|火车|高铁|地铁|公交|船|漂流)',
  );
  static final RegExp _blockedKeyword = RegExp(
    r'自驾|骑行|摩旅|驾车|开车|摩托|单车|公路车|山地车|越野车|汽车|飞行|航拍|无人机|划船|皮划艇|桨板|游泳|潜水|帆船|漂流|滑雪|马拉松|火车|高铁|航班',
    caseSensitive: false,
  );

  /// 是否为徒步 / 爬山类轨迹（按类型标签、标题类型前缀与关键词判断）。
  static bool isHikingType({required String typeLabel, required String title}) {
    final type = typeLabel.trim();
    if (type.isNotEmpty && type != '轨迹') {
      if (_allowedType.hasMatch(type)) return true;
      if (_blockedType.hasMatch(type)) return false;
    }
    final t = title.trim();
    if (t.isEmpty) return true;
    // 去掉标题里的【类型】前缀后再看类型前缀（附近列表形如“其他 2025-11-30 ...”）
    final stripped = t.replaceFirst(RegExp(r'^【[^】]*】\s*'), '').trim();
    if (_allowedType.hasMatch(stripped)) return true;
    if (_blockedType.hasMatch(stripped)) return false;
    return !_blockedKeyword.hasMatch(t);
  }

  /// 里程是否在合理范围内（缺失里程不拦截，交给其他条件判断）。
  static bool isSaneDistance(double? km) {
    if (km == null) return true;
    if (!km.isFinite) return false;
    return km > _minKm && km <= maxHikingKm;
  }

  /// 过滤搜索结果（保留顺序）。
  static List<TrackSummary> filterSearch(List<TrackSummary> items) {
    final out = <TrackSummary>[];
    for (final e in items) {
      final title = e.title.trim().isEmpty ? e.cleanTitle : e.title;
      if (!isHikingType(typeLabel: e.typeLabel, title: title)) continue;
      if (!isSaneDistance(e.distanceKm)) continue;
      out.add(e);
    }
    return out;
  }

  /// 过滤附近轨迹：类型 + 里程 + 轨迹几何合理性。
  static List<NearbyTrack> filterNearby(List<NearbyTrack> items) {
    final out = <NearbyTrack>[];
    for (final e in items) {
      if (!isHikingType(typeLabel: '', title: e.title)) continue;
      if (!_isSaneNearbyGeometry(e)) continue;
      out.add(e);
    }
    return out;
  }

  /// 附近轨迹的几何是否合理：
  /// - 站点给出里程正常；
  /// - 轨迹点没有离谱跳变；
  /// - 轨迹覆盖范围（包围盒对角线）与声明里程匹配，剔除 GPS 漂移造成的“城市级折线”。
  static bool _isSaneNearbyGeometry(NearbyTrack item) {
    final claimed = item.distanceKm;
    if (!isSaneDistance(claimed)) return false;
    final hasPath = item.paths.any((p) => p.length >= 2);
    if (!hasPath) return true;

    var totalKm = 0.0;
    var maxJump = 0.0;
    double? minLat, maxLat, minLng, maxLng;
    for (final path in item.paths) {
      for (var i = 0; i < path.length; i++) {
        final p = path[i];
        if (!p.lat.isFinite || !p.lng.isFinite || p.lat.abs() > 90 || p.lng.abs() > 180) {
          return false;
        }
        minLat = minLat == null ? p.lat : math.min(minLat, p.lat);
        maxLat = maxLat == null ? p.lat : math.max(maxLat, p.lat);
        minLng = minLng == null ? p.lng : math.min(minLng, p.lng);
        maxLng = maxLng == null ? p.lng : math.max(maxLng, p.lng);
        if (i > 0) {
          final d = _distKm(path[i - 1].lat, path[i - 1].lng, p.lat, p.lng);
          totalKm += d;
          if (d > maxJump) maxJump = d;
        }
      }
    }
    if (totalKm > _maxPathKm || maxJump > maxJumpKm) return false;

    final diag = _distKm(minLat!, minLng!, maxLat!, maxLng!);
    if (claimed != null && claimed > 0) {
      // 正常轨迹的直线跨度不会超过自身里程的两倍；折线总长也不会远超声明里程
      if (diag > claimed * 2 + 3) return false;
      if (totalKm > claimed * 3 + 5) return false;
    } else {
      if (diag > maxHikingKm / 2 || totalKm > maxHikingKm) return false;
    }
    return true;
  }

  static double _distKm(double lat1, double lng1, double lat2, double lng2) {
    const r = 6371.0;
    double rad(double d) => d * math.pi / 180.0;
    final dLat = rad(lat2 - lat1);
    final dLng = rad(lng2 - lng1);
    final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(rad(lat1)) * math.cos(rad(lat2)) * math.sin(dLng / 2) * math.sin(dLng / 2);
    return 2 * r * math.atan2(math.sqrt(a), math.sqrt(1 - a));
  }
}
