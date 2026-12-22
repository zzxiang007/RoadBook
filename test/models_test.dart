import 'package:flutter_test/flutter_test.dart';
import 'package:roadbook/models/track_models.dart';

void main() {
  test('TrackSummary.fromRaw 解析标题、里程、作者与地区', () {
    final s = TrackSummary.fromRaw({
      'href': '/track/t-abc.htm',
      'title': '【步行】 官方 鲲鹏径（第十段）-深圳远足径专区发布',
      'cardText': '【步行】 官方 鲲鹏径（第十段）-深圳远足径专区发布\n11.13 km\n0\nby 木木\n深圳 - 罗湖\n赞(831)\n下载(1266)\n收藏(155)',
      'thumb': 'https://img.2bulu.com/a.jpg',
    });
    expect(s.typeLabel, '步行');
    expect(s.official, isTrue);
    expect(s.cleanTitle, '鲲鹏径（第十段）-深圳远足径专区发布');
    expect(s.distanceKm, 11.13);
    expect(s.author, '木木');
    expect(s.region, '深圳 - 罗湖');
    expect(s.likes, 831);
    expect(s.downloads, 1266);
    expect(s.collects, 155);
  });

  test('TrackSummary.fromRaw 兼容移动端卡片格式', () {
    final s = TrackSummary.fromRaw({
      'href': '/track/t-abc.htm',
      'title': '2023首届武汉东湖马鞍山森林越野赛',
      'cardText': '2023首届武汉东湖马鞍山森...\n\n10.64 km | 2 标注点 | by AdamLee\n\n 武汉 洪山 点赞 801 下载 1385',
    });
    expect(s.distanceKm, 10.64);
    expect(s.author, 'AdamLee');
    expect(s.region, '武汉 洪山');
    expect(s.likes, 801);
    expect(s.downloads, 1385);
  });

  test('TrackSummary.fromRaw 从标题提取发布日期', () {
    final s = TrackSummary.fromRaw({
      'href': '/track/t-abc.htm',
      'title': '【步行】 武汉九峰山森林公园徒步2026-11-25',
      'cardText': '武汉九峰山森林公园徒步2026-11-25\n12.6 km\n赞(10)\n下载(20)',
    });
    expect(s.publishDate, '2026-11-25');
  });

  test('TrackSummary.fromRaw 从信息行提取发布日期与下载量', () {
    final s = TrackSummary.fromRaw({
      'href': '/track/t-abc.htm',
      'title': '【步行】 武汉之巅清凉寨(土豆徒步)',
      'cardText': '【步行】 武汉之巅清凉寨(土豆徒步)\n\n8.86 km 38 by 土豆徒步027   2026-11-08\n武汉 - 黄陂\n赞(51) 下载(103) 收藏(25)',
    });
    expect(s.publishDate, '2026-11-08');
    expect(s.downloads, 103);
  });

  test('TrackSummary toJson/fromJson 往返保留关键字段（弱网缓存）', () {
    final s = TrackSummary.fromRaw({
      'href': '/track/t-xyz.htm',
      'title': '【步行】 昆明西山徒步2026-10-01',
      'cardText': '昆明西山徒步2026-10-01\n15.5 km\nby 张三\n昆明 - 西山\n赞(88)\n下载(999)',
      'thumb': 'https://img.2bulu.com/x.jpg',
    });
    final restored = TrackSummary.fromJson(s.toJson());
    expect(restored.href, s.href);
    expect(restored.cleanTitle, s.cleanTitle);
    expect(restored.distanceKm, s.distanceKm);
    expect(restored.author, s.author);
    expect(restored.region, s.region);
    expect(restored.downloads, s.downloads);
    expect(restored.publishDate, s.publishDate);
    expect(restored.thumb, s.thumb);
  });

  test('TrackSummary.displayRegion 地区为空时统一兜底', () {
    final s = TrackSummary.fromRaw({
      'href': '/track/t-abc.htm',
      'title': '【步行】 武汉九峰山森林公园徒步2026-11-25',
      'cardText': '武汉九峰山森林公园徒步2026-11-25\n12.6 km\n赞(10)\n下载(20)',
    });
    expect(s.typeLabel, '步行');
    expect(s.region, isNull);
    expect(s.displayRegion, '地区未知');
  });

  test('TrackDetail.displayDistanceKm 优先原生里程，缺失回退轨迹点累计', () {
    final points = [
      TrackPoint(lat: 30.5000, lng: 114.4000, ele: 100),
      TrackPoint(lat: 30.5000, lng: 114.4010, ele: 110),
    ];
    final fallback = TrackDetail(
      trackId: 'demo',
      title: 't',
      segments: [points],
      markers: const [],
    );
    expect(fallback.distanceKm, closeTo(0.096, 0.003));
    expect(fallback.displayDistanceKm, closeTo(fallback.distanceKm, 1e-9));

    final native = TrackDetail(
      trackId: 'demo',
      title: 't',
      segments: [points],
      markers: const [],
      meta: const NativeTrackMeta(distanceMeters: 7620),
    );
    expect(native.distanceKm, closeTo(0.096, 0.003));
    expect(native.displayDistanceKm, closeTo(7.62, 1e-9));
  });

  test('TrackDetail 统计距离、爬升与用时', () {
    final base = DateTime(2026, 12, 6, 8).millisecondsSinceEpoch;
    final detail = TrackDetail(
      trackId: 'demo',
      title: 't',
      segments: [
        [
          TrackPoint(lat: 30.5000, lng: 114.4000, ele: 100, timeMs: base),
          TrackPoint(lat: 30.5000, lng: 114.4010, ele: 110, timeMs: base + 60000),
          TrackPoint(lat: 30.5000, lng: 114.4020, ele: 105, timeMs: base + 120000),
        ],
      ],
      markers: const [TrackMarker(lat: 30.5, lng: 114.4, name: '起点')],
    );
    expect(detail.pointCount, 3);
    expect(detail.distanceMeters, closeTo(192.0, 3.0));
    expect(detail.ascentMeters, 10);
    expect(detail.descentMeters, 5);
    expect(detail.maxEle, 110);
    expect(detail.minEle, 100);
    expect(detail.duration, const Duration(minutes: 2));
    expect(detail.distanceKm, closeTo(0.192, 0.004));
  });
}
