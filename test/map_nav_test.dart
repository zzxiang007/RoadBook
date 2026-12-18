import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:roadbook/models/track_models.dart';
import 'package:roadbook/utils/geo.dart';
import 'package:roadbook/utils/map_nav.dart';

void main() {
  test('阈值随精度放宽且有上下限', () {
    expect(inTrackThresholdMeters(null), 50);
    expect(inTrackThresholdMeters(5), 50);
    expect(inTrackThresholdMeters(20), 60);
    expect(inTrackThresholdMeters(80), 100);
    expect(offTrackThresholdMeters(5), 30);
    expect(offTrackThresholdMeters(10), 30);
    expect(offTrackThresholdMeters(20), 60);
    expect(offTrackThresholdMeters(100), 120);
  });

  test('定位过期判定：超过 90 秒才过期', () {
    final now = DateTime(2026, 12, 18, 10, 0, 0);
    expect(isFixStale(null, now), isFalse);
    expect(isFixStale(now.subtract(const Duration(seconds: 89)), now), isFalse);
    expect(isFixStale(now.subtract(const Duration(seconds: 91)), now), isTrue);
    expect(isFixStale(now.subtract(const Duration(minutes: 11)), now), isTrue);
  });

  test('跟随状态：进入轨迹放大，离开轨迹回全景', () {
    expect(nextFollowAction(wasInTrack: false, nowOnTrack: true), FollowAction.zoomToMe);
    expect(nextFollowAction(wasInTrack: true, nowOnTrack: false), FollowAction.fitOverview);
    expect(nextFollowAction(wasInTrack: true, nowOnTrack: true), FollowAction.keep);
    expect(nextFollowAction(wasInTrack: false, nowOnTrack: false), FollowAction.keep);
  });

  test('已走/剩余路径在起点、中点、终点都正确', () {
    final latLngs = <LatLng>[
      const LatLng(30.5000, 114.4000),
      const LatLng(30.5000, 114.4010),
      const LatLng(30.5000, 114.4020),
    ];
    final cum = cumulativeDistances(<TrackPoint>[
      const TrackPoint(lat: 30.5000, lng: 114.4000),
      const TrackPoint(lat: 30.5000, lng: 114.4010),
      const TrackPoint(lat: 30.5000, lng: 114.4020),
    ]);
    final total = cum.last;

    expect(buildWalkedPath(latLngs, cum, 0), isNull);
    expect(buildRemainingPath(latLngs, cum, total), isNull);

    final walked = buildWalkedPath(latLngs, cum, total * 0.25)!;
    expect(walked.length, 2);
    expect(walked.first, latLngs.first);
    expect(walked.last.longitude, closeTo(114.4005, 0.0001));

    final remaining = buildRemainingPath(latLngs, cum, total * 0.25)!;
    expect(remaining.length, 3);
    expect(remaining.first.longitude, closeTo(114.4005, 0.0001));
    expect(remaining.last, latLngs.last);

    final fullWalked = buildWalkedPath(latLngs, cum, total)!;
    expect(fullWalked.length, 3);
    expect(fullWalked.last, latLngs.last);
    final fullRemaining = buildRemainingPath(latLngs, cum, 0)!;
    expect(fullRemaining.length, 3);
  });

  test('比例尺取不超过最大宽度的最大整距离', () {
    // 4 m/px，最大 84px → 上限 336m → 选 200m
    final s = niceScaleBar(4.0)!;
    expect(s.meters, 200);
    expect(s.label, '200 m');
    expect(s.widthPx, closeTo(50, 1e-9));

    final km = niceScaleBar(0.5)!;
    expect(km.meters, 20);
    expect(km.label, '20 m');

    final far = niceScaleBar(120)!;
    expect(far.meters, 10000);
    expect(far.label, '10 km');
    expect(far.widthPx, lessThanOrEqualTo(84));

    expect(niceScaleBar(0), isNull);
    expect(niceScaleBar(double.nan), isNull);
  });

  test('标记抽稀：间距过近只保留先出现的点', () {
    final markers = <TrackMarker>[
      const TrackMarker(lat: 30.5000, lng: 114.4000, name: 'a'),
      const TrackMarker(lat: 30.50010, lng: 114.40000, name: 'b'), // 约 11 m
      const TrackMarker(lat: 30.5010, lng: 114.4000, name: 'c'), // 约 111 m
    ];
    final out = thinMarkers(markers, 50);
    expect(out.map((m) => m.name).toList(), ['a', 'c']);
  });

  test('投影 hintAlong 局部窗口结果与全量一致', () {
    final pts = <TrackPoint>[
      for (var i = 0; i < 400; i++)
        TrackPoint(lat: 30.5 + i * 0.00005, lng: 114.4 + (i % 7) * 0.00002, ele: 100 + i * 0.5),
    ];
    final full = projectToTrack(points: pts, myLat: 30.5090, myLng: 114.4001)!;
    final hinted = projectToTrack(
      points: pts,
      myLat: 30.5090,
      myLng: 114.4001,
      hintAlong: full.distanceFromStart - 40,
    )!;
    expect(hinted.distanceFromStart, closeTo(full.distanceFromStart, 1e-6));
    expect(hinted.offsetMeters, closeTo(full.offsetMeters, 1e-6));
  });

  test('投影 hintAlong 偏离过远时退回全量扫描', () {
    final pts = <TrackPoint>[
      for (var i = 0; i < 400; i++)
        TrackPoint(lat: 30.5 + i * 0.00005, lng: 114.4),
    ];
    // 起点附近但上次锚点错误地给在终点附近，且人离轨迹约 500 m 以上
    final full = projectToTrack(points: pts, myLat: 30.5002, myLng: 114.406)!;
    final hinted = projectToTrack(
      points: pts,
      myLat: 30.5002,
      myLng: 114.406,
      hintAlong: 900,
    )!;
    expect(hinted.distanceFromStart, closeTo(full.distanceFromStart, 1e-6));
    expect(hinted.offsetMeters, closeTo(full.offsetMeters, 1e-6));
  });

  List<TrackPoint> turnTrack({required bool left}) {
    final pts = <TrackPoint>[];
    for (var i = 0; i <= 10; i++) {
      pts.add(TrackPoint(lat: 30.5 + i * 0.00009, lng: 114.4)); // 向北约 100 m
    }
    final lngStep = left ? -0.000104 : 0.000104;
    for (var i = 1; i <= 10; i++) {
      pts.add(TrackPoint(lat: 30.5009, lng: 114.4 + i * lngStep)); // 向东/西约 100 m
    }
    return pts;
  }

  test('拐点预告：直行不提示，前方直角转弯按左右给出距离', () {
    final straight = <TrackPoint>[
      for (var i = 0; i <= 20; i++) TrackPoint(lat: 30.5 + i * 0.00009, lng: 114.4),
    ];
    expect(nextTurnHint(straight, 0), isNull);

    final right = nextTurnHint(turnTrack(left: false), 0);
    expect(right, isNotNull);
    expect(right!.left, isFalse);
    expect(right.distanceMeters, closeTo(100, 4));

    final fromMid = nextTurnHint(turnTrack(left: false), 50);
    expect(fromMid, isNotNull);
    expect(fromMid!.distanceMeters, closeTo(50, 5));

    final left = nextTurnHint(turnTrack(left: true), 0);
    expect(left, isNotNull);
    expect(left!.left, isTrue);
    expect(left.distanceMeters, closeTo(100, 4));
  });

  test('拐点预告：转过拐点后、超出预告距离或已在终点都不再提示', () {
    final pts = turnTrack(left: false);
    expect(nextTurnHint(pts, 130), isNull);
    expect(nextTurnHint(pts, 0, lookAheadMeters: 60), isNull);
    expect(nextTurnHint(pts, trackDistanceMeters(pts)), isNull);
  });

  test('拐弯震动提醒：仅进入 40 m 内返回稳定标识，行进中同一拐点不变', () {
    final pts = turnTrack(left: false);
    expect(turnAlertKey(pts, 0), isNull);
    final k1 = turnAlertKey(pts, 70);
    final k2 = turnAlertKey(pts, 75);
    expect(k1, isNotNull);
    expect(k2, k1);
    expect(turnAlertKey(pts, 130), isNull);
  });

  test('偏航震动闸门：越阈值触发一次，回轨 60% 内重新布防', () {
    final gate = OffTrackAlertGate();
    expect(gate.update(10, 50), isFalse);
    expect(gate.update(60, 50), isTrue);
    expect(gate.update(80, 50), isFalse);
    expect(gate.update(40, 50), isFalse); // 滞回区不重新布防
    expect(gate.update(25, 50), isFalse);
    expect(gate.update(60, 50), isTrue);
  });
}