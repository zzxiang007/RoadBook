import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:roadbook/models/track_models.dart';
import 'package:roadbook/utils/track_filter.dart';

TrackSummary _summary({
  String href = '/track/t-1.htm',
  String title = '东湖徒步环线',
  String type = '步行',
  String? clean,
  double? km = 10,
}) => TrackSummary(
  href: href,
  title: title,
  typeLabel: type,
  cleanTitle: clean ?? title,
  distanceKm: km,
);

NearbyTrack _nearby({
  String title = '东湖徒步环线',
  double? km = 10,
  List<List<TrackPoint>> paths = const [],
}) => NearbyTrack(id: 't1', title: title, distanceKm: km, paths: paths);

void main() {
  test('类型过滤：只保留徒步/爬山，剔除驾车、骑行、水上、飞行、其他', () {
    final items = [
      _summary(href: '/a', type: '步行', title: '【步行】 东湖绿道'),
      _summary(href: '/b', type: '登山', title: '【登山】 磨山环线'),
      _summary(href: '/c', type: '徒步', title: '【徒步】 清凉寨穿越'),
      _summary(href: '/d', type: '爬山', title: '【爬山】 八分山'),
      _summary(href: '/e', type: '驾车', title: '【驾车】 环城自驾'),
      _summary(href: '/f', type: '骑行', title: '【骑行】 绿道骑行'),
      _summary(href: '/g', type: '水上', title: '【水上】 湖面划艇'),
      _summary(href: '/h', type: '飞行', title: '【飞行】 航拍'),
      _summary(href: '/i', type: '其他', title: '其他 2025-11-30 城市记录'),
      _summary(href: '/j', type: '轨迹', title: '2025-11-09 环湖自驾一圈'),
      _summary(href: '/k', type: '轨迹', title: '2025-11-09 徒步记录'),
    ];
    final out = TrackFilter.filterSearch(items);
    expect(out.map((e) => e.href).toList(), ['/a', '/b', '/c', '/d', '/k']);
  });

  test('异常里程过滤：几千公里/0 里程丢弃，正常里程与缺失里程保留', () {
    expect(TrackFilter.isSaneDistance(12.6), isTrue);
    expect(TrackFilter.isSaneDistance(300), isTrue);
    expect(TrackFilter.isSaneDistance(null), isTrue);
    expect(TrackFilter.isSaneDistance(301), isFalse);
    expect(TrackFilter.isSaneDistance(2500), isFalse);
    expect(TrackFilter.isSaneDistance(0), isFalse);
    expect(TrackFilter.isSaneDistance(double.nan), isFalse);

    final out = TrackFilter.filterSearch([
      _summary(href: '/ok', km: 18.2),
      _summary(href: '/bad', km: 3200),
      _summary(href: '/zero', km: 0),
      _summary(href: '/null', km: null),
    ]);
    expect(out.map((e) => e.href).toList(), ['/ok', '/null']);
  });

  test('附近轨迹：剔除 GPS 漂移（范围内折线远超里程）与超长里程', () {
    // 正常环线：约 1km 半径绕圈，声明 6km
    List<TrackPoint> loop() {
      final pts = <TrackPoint>[];
      for (var i = 0; i <= 60; i++) {
        final t = i / 60 * 2 * 3.14159265;
        pts.add(
          TrackPoint(
            lat: 30.55 + 0.009 * math.cos(t),
            lng: 114.42 + 0.011 * math.sin(t),
          ),
        );
      }
      return pts;
    }

    final normal = _nearby(km: 6.2, paths: [loop()]);
    // 异常：声明 11.9km，但轨迹点横跨整个城市（数十公里）
    final glitch = _nearby(
      km: 11.9,
      paths: [
        const [
          TrackPoint(lat: 30.2, lng: 113.8),
          TrackPoint(lat: 30.8, lng: 114.8),
          TrackPoint(lat: 30.3, lng: 114.6),
          TrackPoint(lat: 30.6, lng: 113.9),
        ],
      ],
    );
    final huge = _nearby(km: 3500, paths: [loop()]);
    final driving = _nearby(title: '骑行 环湖一圈', km: 6.2, paths: [loop()]);
    final other = _nearby(
      title: '其他 2025-11-30 11:24:09 to 2025-11-30',
      km: 6.2,
      paths: [loop()],
    );

    final out = TrackFilter.filterNearby([
      normal,
      glitch,
      huge,
      driving,
      other,
    ]);
    expect(out.length, 1);
    expect(out.single, same(normal));
  });

  group('列表筛选与排序', () {
    TrackSummary rich({
      required String href,
      double? km,
      double? climb,
      int? secs,
      String? recordDate,
      int? downloads,
    }) => TrackSummary(
      href: href,
      title: href,
      typeLabel: '徒步',
      cleanTitle: href,
      distanceKm: km,
      ascentMeters: climb,
      downloads: downloads,
      meta: NativeTrackMeta(
        distanceMeters: km == null ? null : km * 1000,
        climbMeters: climb,
        durationSeconds: secs,
        recordDate: recordDate,
      ),
    );

    final samples = [
      rich(
        href: 'a',
        km: 5,
        climb: 100,
        secs: 2 * 3600,
        recordDate: '2024-05-01',
        downloads: 10,
      ),
      rich(
        href: 'b',
        km: 10,
        climb: 400,
        secs: 4 * 3600,
        recordDate: '2024-05-03',
        downloads: 50,
      ),
      rich(
        href: 'c',
        km: 20,
        climb: 900,
        secs: 7 * 3600,
        recordDate: '2024-05-02',
        downloads: 20,
      ),
      rich(href: 'd', km: 30, climb: 400, secs: 8 * 3600, downloads: 30),
      rich(href: 'e'),
    ];
    List<String> apply(TrackListFilter f, {bool keepSiteOrder = true}) => f
        .apply(samples, keepSiteOrder: keepSiteOrder)
        .map((e) => e.href)
        .toList();

    test('距离 / 用时 / 强度筛选，缺失数据的条目在启用筛选时排除', () {
      expect(
        apply(const TrackListFilter(distance: TrackDistanceFilter.under10)),
        ['a'],
      );
      expect(
        apply(const TrackListFilter(distance: TrackDistanceFilter.from10to20)),
        ['b'],
      );
      expect(
        apply(const TrackListFilter(distance: TrackDistanceFilter.over20)),
        ['c', 'd'],
      );
      expect(
        apply(const TrackListFilter(duration: TrackDurationFilter.under3h)),
        ['a'],
      );
      expect(
        apply(const TrackListFilter(duration: TrackDurationFilter.from3to6h)),
        ['b'],
      );
      expect(
        apply(const TrackListFilter(duration: TrackDurationFilter.over6h)),
        ['c', 'd'],
      );
      expect(
        apply(const TrackListFilter(intensity: TrackIntensityFilter.easy)),
        ['a'],
      );
      expect(
        apply(const TrackListFilter(intensity: TrackIntensityFilter.moderate)),
        ['b'],
      );
      expect(
        apply(const TrackListFilter(intensity: TrackIntensityFilter.advanced)),
        ['c'],
      );
      expect(
        apply(const TrackListFilter(intensity: TrackIntensityFilter.challenge)),
        ['d'],
      );
      expect(
        apply(
          const TrackListFilter(
            distance: TrackDistanceFilter.over20,
            intensity: TrackIntensityFilter.challenge,
          ),
        ),
        ['d'],
      );
    });

    test('排序：默认保留站点顺序或按热门；最热/最近/距离/爬升', () {
      expect(apply(const TrackListFilter(), keepSiteOrder: true), [
        'a',
        'b',
        'c',
        'd',
        'e',
      ]);
      expect(apply(const TrackListFilter()), [
        'a',
        'b',
        'c',
        'd',
        'e',
      ]);
      expect(
        apply(const TrackListFilter(), keepSiteOrder: false),
        ['b', 'd', 'c', 'a', 'e'],
      );
      expect(apply(const TrackListFilter(sort: TrackSortOption.recent)), [
        'b',
        'c',
        'a',
        'd',
        'e',
      ]);
      expect(apply(const TrackListFilter(sort: TrackSortOption.distanceAsc)), [
        'a',
        'b',
        'c',
        'd',
        'e',
      ]);
      expect(apply(const TrackListFilter(sort: TrackSortOption.ascentDesc)), [
        'c',
        'b',
        'd',
        'a',
        'e',
      ]);
    });

    test('默认状态与组合筛选', () {
      const f = TrackListFilter();
      expect(f.isDefault, isTrue);
      expect(f.hasFilter, isFalse);
      expect(f.hasSort, isFalse);
      expect(
        f.copyWith(distance: TrackDistanceFilter.under10).isDefault,
        isFalse,
      );
      expect(
        const TrackListFilter(
          distance: TrackDistanceFilter.all,
          duration: TrackDurationFilter.all,
          intensity: TrackIntensityFilter.all,
          sort: TrackSortOption.popular,
        ).hasFilter,
        isFalse,
      );
    });
  });
}
