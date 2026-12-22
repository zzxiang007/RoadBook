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
        if (!p.lat.isFinite ||
            !p.lng.isFinite ||
            p.lat.abs() > 90 ||
            p.lng.abs() > 180) {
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
    final a =
        math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(rad(lat1)) *
            math.cos(rad(lat2)) *
            math.sin(dLng / 2) *
            math.sin(dLng / 2);
    return 2 * r * math.atan2(math.sqrt(a), math.sqrt(1 - a));
  }
}

enum TrackDistanceFilter { all, under10, from10to20, over20 }

extension TrackDistanceFilterLabel on TrackDistanceFilter {
  String get label => switch (this) {
    TrackDistanceFilter.all => '不限',
    TrackDistanceFilter.under10 => '10 km 内',
    TrackDistanceFilter.from10to20 => '10–20 km',
    TrackDistanceFilter.over20 => '20 km 以上',
  };
}

enum TrackDurationFilter { all, under3h, from3to6h, over6h }

extension TrackDurationFilterLabel on TrackDurationFilter {
  String get label => switch (this) {
    TrackDurationFilter.all => '不限',
    TrackDurationFilter.under3h => '3 小时内',
    TrackDurationFilter.from3to6h => '3–6 小时',
    TrackDurationFilter.over6h => '6 小时以上',
  };
}

enum TrackIntensityFilter { all, easy, moderate, advanced, challenge }

extension TrackIntensityFilterLabel on TrackIntensityFilter {
  String get label => switch (this) {
    TrackIntensityFilter.all => '不限',
    TrackIntensityFilter.easy => '入门',
    TrackIntensityFilter.moderate => '适中',
    TrackIntensityFilter.advanced => '进阶',
    TrackIntensityFilter.challenge => '挑战',
  };
}

enum TrackSortOption { defaultOrder, popular, recent, distanceAsc, ascentDesc }

extension TrackSortOptionLabel on TrackSortOption {
  String get label => switch (this) {
    TrackSortOption.defaultOrder => '默认排序',
    TrackSortOption.popular => '最热',
    TrackSortOption.recent => '最近记录',
    TrackSortOption.distanceAsc => '距离由近到远',
    TrackSortOption.ascentDesc => '爬升由高到低',
  };

  String get hint => switch (this) {
    TrackSortOption.defaultOrder => '热门按下载量，搜索按站点顺序',
    TrackSortOption.popular => '下载人数最多',
    TrackSortOption.recent => '按记录时间由新到旧',
    TrackSortOption.distanceAsc => '按路线里程由短到长',
    TrackSortOption.ascentDesc => '按累计爬升由高到低',
  };

  String get chipLabel => switch (this) {
    TrackSortOption.defaultOrder => '排序',
    TrackSortOption.popular => '最热',
    TrackSortOption.recent => '最近',
    TrackSortOption.distanceAsc => '距离',
    TrackSortOption.ascentDesc => '爬升',
  };
}

/// 首页列表的本地筛选与排序：不改动底层分页数据，仅作用于当前已加载条目。
class TrackListFilter {
  const TrackListFilter({
    this.distance = TrackDistanceFilter.all,
    this.duration = TrackDurationFilter.all,
    this.intensity = TrackIntensityFilter.all,
    this.sort = TrackSortOption.defaultOrder,
  });

  final TrackDistanceFilter distance;
  final TrackDurationFilter duration;
  final TrackIntensityFilter intensity;
  final TrackSortOption sort;

  bool get hasFilter =>
      distance != TrackDistanceFilter.all ||
      duration != TrackDurationFilter.all ||
      intensity != TrackIntensityFilter.all;

  /// 仅排序变化、或完全默认。
  bool get hasSort => sort != TrackSortOption.defaultOrder;

  bool get isDefault => !hasFilter && !hasSort;

  TrackListFilter copyWith({
    TrackDistanceFilter? distance,
    TrackDurationFilter? duration,
    TrackIntensityFilter? intensity,
    TrackSortOption? sort,
  }) => TrackListFilter(
    distance: distance ?? this.distance,
    duration: duration ?? this.duration,
    intensity: intensity ?? this.intensity,
    sort: sort ?? this.sort,
  );

  bool matches(TrackSummary item) {
    if (!hasFilter) return true;
    final meta = item.meta;
    final km =
        item.distanceKm ??
        (meta?.distanceMeters != null ? meta!.distanceMeters! / 1000 : null);
    final climb = item.ascentMeters ?? meta?.climbMeters;
    switch (distance) {
      case TrackDistanceFilter.all:
        break;
      case TrackDistanceFilter.under10:
        if (km == null || km >= 10) return false;
        break;
      case TrackDistanceFilter.from10to20:
        if (km == null || km < 10 || km >= 20) return false;
        break;
      case TrackDistanceFilter.over20:
        if (km == null || km < 20) return false;
        break;
    }
    final secs = meta?.durationSeconds;
    switch (duration) {
      case TrackDurationFilter.all:
        break;
      case TrackDurationFilter.under3h:
        if (secs == null || secs >= 3 * 3600) return false;
        break;
      case TrackDurationFilter.from3to6h:
        if (secs == null || secs < 3 * 3600 || secs >= 6 * 3600) return false;
        break;
      case TrackDurationFilter.over6h:
        if (secs == null || secs < 6 * 3600) return false;
        break;
    }
    if (intensity != TrackIntensityFilter.all) {
      final label = intensityLabelOf(distanceKm: km, ascentMeters: climb);
      final want = switch (intensity) {
        TrackIntensityFilter.easy => '入门',
        TrackIntensityFilter.moderate => '适中',
        TrackIntensityFilter.advanced => '进阶',
        TrackIntensityFilter.challenge => '挑战',
        TrackIntensityFilter.all => '',
      };
      if (label == null || label != want) return false;
    }
    return true;
  }

  List<TrackSummary> apply(
    List<TrackSummary> items, {
    bool keepSiteOrder = false,
  }) {
    final filtered = hasFilter
        ? items.where(matches).toList()
        : List<TrackSummary>.from(items);
    if (filtered.length < 2) return filtered;
    if (sort == TrackSortOption.defaultOrder) {
      if (keepSiteOrder) return filtered;
      return _stableSorted(
        filtered,
        (a, b) => (b.downloads ?? 0).compareTo(a.downloads ?? 0),
      );
    }
    switch (sort) {
      case TrackSortOption.popular:
        return _stableSorted(
          filtered,
          (a, b) => (b.downloads ?? 0).compareTo(a.downloads ?? 0),
        );
      case TrackSortOption.recent:
        return _stableSorted(filtered, (a, b) {
          final da = (a.meta?.recordDate ?? a.publishDate ?? '').trim();
          final db = (b.meta?.recordDate ?? b.publishDate ?? '').trim();
          if (da.isEmpty && db.isEmpty) return 0;
          if (da.isEmpty) return 1;
          if (db.isEmpty) return -1;
          return db.compareTo(da);
        });
      case TrackSortOption.distanceAsc:
        return _stableSorted(filtered, (a, b) {
          final da = a.distanceKm ?? _metaKm(a.meta);
          final db = b.distanceKm ?? _metaKm(b.meta);
          if (da == null && db == null) return 0;
          if (da == null) return 1;
          if (db == null) return -1;
          return da.compareTo(db);
        });
      case TrackSortOption.ascentDesc:
        return _stableSorted(filtered, (a, b) {
          final da = a.ascentMeters ?? a.meta?.climbMeters;
          final db = b.ascentMeters ?? b.meta?.climbMeters;
          if (da == null && db == null) return 0;
          if (da == null) return 1;
          if (db == null) return -1;
          return db.compareTo(da);
        });
      case TrackSortOption.defaultOrder:
        return filtered;
    }
  }

  static double? _metaKm(NativeTrackMeta? m) =>
      m?.distanceMeters != null ? m!.distanceMeters! / 1000 : null;

  static List<TrackSummary> _stableSorted(
    List<TrackSummary> items,
    int Function(TrackSummary a, TrackSummary b) cmp,
  ) {
    final indexed = items.asMap().entries.toList()
      ..sort((a, b) {
        final c = cmp(a.value, b.value);
        return c != 0 ? c : a.key.compareTo(b.key);
      });
    return [for (final e in indexed) e.value];
  }

  @override
  bool operator ==(Object other) =>
      other is TrackListFilter &&
      other.distance == distance &&
      other.duration == duration &&
      other.intensity == intensity &&
      other.sort == sort;

  @override
  int get hashCode => Object.hash(distance, duration, intensity, sort);
}
