import 'package:flutter_test/flutter_test.dart';
import 'package:roadbook/models/track_models.dart';
import 'package:roadbook/utils/track_compare.dart';

TrackDetail _track(
  List<TrackPoint> points, {
  double? distanceMeters,
  double? climbMeters,
  double? maxEle,
}) {
  return TrackDetail(
    trackId: 't',
    title: 't',
    segments: [points],
    markers: const [],
    meta: NativeTrackMeta(
      distanceMeters: distanceMeters,
      climbMeters: climbMeters,
      maxEle: maxEle,
    ),
  );
}

void main() {
  group('路线对比结论', () {
    test('按里程与爬升给出更省力的一方和关键差异', () {
      final a = _track(
        const [TrackPoint(lat: 30.0, lng: 114.0), TrackPoint(lat: 30.07, lng: 114.0)],
        distanceMeters: 8000,
        climbMeters: 500,
        maxEle: 1200,
      );
      final b = _track(
        const [TrackPoint(lat: 30.0, lng: 114.0), TrackPoint(lat: 30.1, lng: 114.0)],
        distanceMeters: 12000,
        climbMeters: 900,
        maxEle: 1500,
      );
      final v = buildTrackCompareVerdict(a, b, nameA: '短线', nameB: '长线');
      expect(v.sameRouteReversed, isFalse);
      expect(v.headline, '短线 更省力，约少 2 小时 40 分');
      expect(v.points, contains('短线 短 4.0 km'));
      expect(v.points, contains('短线 少爬 400 m'));
      expect(v.points, contains('长线 最高海拔高 300 m'));
    });

    test('体力消耗接近时不硬分高下', () {
      final a = _track(
        const [TrackPoint(lat: 30.0, lng: 114.0), TrackPoint(lat: 30.05, lng: 114.0)],
        distanceMeters: 5000,
        climbMeters: 300,
      );
      final b = _track(
        const [TrackPoint(lat: 31.0, lng: 114.0), TrackPoint(lat: 31.05, lng: 114.0)],
        distanceMeters: 5100,
        climbMeters: 310,
      );
      final v = buildTrackCompareVerdict(a, b, nameA: 'A', nameB: 'B');
      expect(v.headline, '两条路线体力消耗接近');
      expect(v.points, isEmpty);
    });

    test('体力接近但有可感里程差时仍列出要点', () {
      final a = _track(
        const [TrackPoint(lat: 30.0, lng: 114.0), TrackPoint(lat: 30.05, lng: 114.0)],
        distanceMeters: 8860,
        climbMeters: 650,
      );
      final b = _track(
        const [TrackPoint(lat: 31.0, lng: 114.0), TrackPoint(lat: 31.05, lng: 114.0)],
        distanceMeters: 9280,
        climbMeters: 645,
      );
      final v = buildTrackCompareVerdict(
        a,
        b,
        nameA: '武汉之巅清凉寨(土豆徒步)',
        nameB: '武汉之巅徒步',
      );
      expect(v.headline, '两条路线体力消耗接近');
      expect(v.points, ['A 短 0.4 km']);
    });

    test('同一条路线反向走会明确提示', () {
      final a = _track(
        const [TrackPoint(lat: 30.0, lng: 114.0), TrackPoint(lat: 30.02, lng: 114.0)],
        distanceMeters: 4000,
        climbMeters: 200,
      );
      final b = _track(
        const [TrackPoint(lat: 30.02, lng: 114.0), TrackPoint(lat: 30.0, lng: 114.0)],
        distanceMeters: 4000,
        climbMeters: 200,
      );
      final v = buildTrackCompareVerdict(a, b, nameA: 'A', nameB: 'B');
      expect(v.sameRouteReversed, isTrue);
      expect(v.headline, '两条是同一路线，方向相反');
    });

    test('起终点重合的环线不误判为反向路线', () {
      final loop = _track(
        const [
          TrackPoint(lat: 30.0, lng: 114.0),
          TrackPoint(lat: 30.01, lng: 114.01),
          TrackPoint(lat: 30.0, lng: 114.0),
        ],
        distanceMeters: 3000,
      );
      final v = buildTrackCompareVerdict(loop, loop, nameA: 'A', nameB: 'B');
      expect(v.sameRouteReversed, isFalse);
    });
  });

  test('相距很远的两条路线改用分开预览', () {
    final wuhan = _track(const [
      TrackPoint(lat: 30.5, lng: 114.3),
      TrackPoint(lat: 30.6, lng: 114.4),
    ]);
    final beijing = _track(const [
      TrackPoint(lat: 39.9, lng: 116.3),
      TrackPoint(lat: 40.0, lng: 116.4),
    ]);
    final nearby = _track(const [
      TrackPoint(lat: 30.55, lng: 114.35),
      TrackPoint(lat: 30.65, lng: 114.45),
    ]);
    expect(compareNeedsSplitMap(wuhan, beijing), isTrue);
    expect(compareNeedsSplitMap(wuhan, nearby), isFalse);
  });
}