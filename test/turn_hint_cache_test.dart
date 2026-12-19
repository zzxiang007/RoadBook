import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:roadbook/models/track_models.dart';
import 'package:roadbook/utils/map_nav.dart';

/// 先向北 300 m 再向东 300 m 的直角折线，每 10 m 一个点。
List<TrackPoint> _rightAngleTrack() {
  const lat0 = 30.5;
  const lng0 = 114.4;
  const mPerLat = 111194.9;
  final mPerLng = mPerLat * math.cos(lat0 * math.pi / 180);
  final pts = <TrackPoint>[];
  for (var m = 0; m <= 300; m += 10) {
    pts.add(TrackPoint(lat: lat0 + m / mPerLat, lng: lng0));
  }
  for (var m = 10; m <= 300; m += 10) {
    pts.add(TrackPoint(lat: lat0 + 300 / mPerLat, lng: lng0 + m / mPerLng));
  }
  return pts;
}

void main() {
  test('TurnHintCache：5 米桶内复用预告，距离按前进量修正，不重复采样', () {
    final points = _rightAngleTrack();
    final cache = TurnHintCache();
    final raw = nextTurnHint(points, 10.0);
    expect(raw, isNotNull);
    expect(raw!.left, isFalse);

    final h = cache.hintAt(points, 10.0);
    expect(h, isNotNull);
    expect(h!.left, raw.left);
    expect(h.distanceMeters, closeTo(raw.distanceMeters, 1e-9));
    expect(cache.hintComputations, 1);

    // 同一桶（10–14.99 m）内多次定位：不重算，剩余距离按位移修正
    final h2 = cache.hintAt(points, 12.5);
    expect(cache.hintComputations, 1);
    expect(h2!.left, raw.left);
    expect(h2.distanceMeters, closeTo(raw.distanceMeters - 2.5, 1e-9));

    // 跨到下一个 5 米桶：重新计算，并与直接计算结果一致
    final h3 = cache.hintAt(points, 15.0);
    expect(cache.hintComputations, 2);
    final raw15 = nextTurnHint(points, 15.0)!;
    expect(h3!.left, raw15.left);
    expect(h3.distanceMeters, closeTo(raw15.distanceMeters, 1e-9));
  });

  test('TurnHintCache：轨迹对象变化或越过终点时行为正确', () {
    final points = _rightAngleTrack();
    final cache = TurnHintCache();
    cache.hintAt(points, 10.0);
    expect(cache.hintComputations, 1);

    // 传入不同列表实例：不能复用旧轨迹的缓存
    cache.hintAt(List<TrackPoint>.of(points), 10.0);
    expect(cache.hintComputations, 2);

    // 越过终点：返回 null，且再次查询不抛异常
    expect(cache.hintAt(points, 1e6), isNull);
    expect(cache.hintAt(points, 1e6), isNull);
  });

  test('TurnHintCache：拐弯提醒按 2 米桶复用同一拐点标识', () {
    final points = _rightAngleTrack();
    final cache = TurnHintCache();
    final expected = turnAlertKey(points, 270.0);
    final key = cache.alertKeyAt(points, 270.0);
    expect(key, expected);
    expect(cache.alertComputations, 1);

    expect(cache.alertKeyAt(points, 271.0), key);
    expect(cache.alertComputations, 1);
    expect(cache.alertKeyAt(points, 272.5), turnAlertKey(points, 272.0));
    expect(cache.alertComputations, 2);
  });
}