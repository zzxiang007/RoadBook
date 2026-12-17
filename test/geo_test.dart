import 'package:flutter_test/flutter_test.dart';
import 'package:roadbook/models/track_models.dart';
import 'package:roadbook/utils/geo.dart';

void main() {
  test('WGS84 转 GCJ02 在中国范围产生合理偏移', () {
    final g = wgs84ToGcj02(30.5928, 114.3055);
    // 武汉实测：GCJ-02 相对 WGS-84 约纬度 -0.0024 / 经度 +0.0054
    expect(g.latitude, lessThan(30.5928));
    expect(g.latitude, greaterThan(30.588));
    expect(g.longitude, greaterThan(114.3055));
    expect(g.longitude, lessThan(114.314));
  });

  test('GCJ02 反算回 WGS84 误差在米级以内', () {
    final g = wgs84ToGcj02(30.5928, 114.3055);
    final w = gcj02ToWgs84(g.latitude, g.longitude);
    expect(w.latitude, closeTo(30.5928, 0.00002));
    expect(w.longitude, closeTo(114.3055, 0.00002));
  });

  test('境外坐标原样返回', () {
    final g = wgs84ToGcj02(37.7749, -122.4194);
    expect(g.latitude, 37.7749);
    expect(g.longitude, -122.4194);
  });

  test('投影到轨迹起点/终点与中点', () {
    final pts = <TrackPoint>[
      const TrackPoint(lat: 30.5000, lng: 114.4000),
      const TrackPoint(lat: 30.5000, lng: 114.4010),
      const TrackPoint(lat: 30.5000, lng: 114.4020),
    ];
    final start = projectToTrack(points: pts, myLat: 30.5000, myLng: 114.4000)!;
    expect(start.distanceFromStart, closeTo(0, 5));
    expect(start.progress, closeTo(0, 0.02));

    final end = projectToTrack(points: pts, myLat: 30.5000, myLng: 114.4020)!;
    expect(end.distanceToEnd, closeTo(0, 5));
    expect(end.progress, closeTo(1, 0.02));

    final mid = projectToTrack(points: pts, myLat: 30.5000, myLng: 114.4010)!;
    expect(mid.distanceFromStart, closeTo(mid.distanceToEnd, 6));
    expect(mid.offsetMeters, lessThan(5));
  });

  test('按距离取轨迹点：起点/终点/中点插值正确', () {
    final pts = <TrackPoint>[
      const TrackPoint(lat: 30.5000, lng: 114.4000, ele: 10),
      const TrackPoint(lat: 30.5000, lng: 114.4020, ele: 20),
    ];
    // 该段东西向约 191m
    final start = pointAtDistance(points: pts, distance: 0);
    expect(start.lng, closeTo(114.4000, 0.00001));
    expect(start.ele, closeTo(10, 0.5));

    final end = pointAtDistance(points: pts, distance: 1e9);
    expect(end.lng, closeTo(114.4020, 0.00001));
    expect(end.ele, closeTo(20, 0.5));

    final mid = pointAtDistance(points: pts, distance: 95.5);
    expect(mid.lng, greaterThan(114.4000));
    expect(mid.lng, lessThan(114.4020));
    expect(mid.ele, closeTo(15, 1));
  });
}
