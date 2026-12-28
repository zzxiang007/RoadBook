import 'package:flutter_test/flutter_test.dart';
import 'package:roadbook/models/track_models.dart';
import 'package:roadbook/utils/hike_plan.dart';

List<TrackPoint> _track(int steps, double Function(int i) eleAt) => [
  for (var i = 0; i <= steps; i++)
    TrackPoint(lat: 30.0 + i * 0.0009, lng: 114.0, ele: eleAt(i)),
];

void main() {
  group('hikeMilestones', () {
    test('3 km 平路：每公里一个里程碑，终点为最后一项', () {
      final ms = hikeMilestones(_track(30, (_) => 50));
      expect(ms.length, 3);
      expect(ms[0].distanceMeters, closeTo(1000, 2));
      expect(ms[0].elapsedMinutes, closeTo(20, 1));
      expect(ms[1].elapsedMinutes, closeTo(40, 1));
      expect(ms.last.distanceMeters, closeTo(3000, 3));
      expect(ms.last.elapsedMinutes, closeTo(60, 2));
    });

    test('带爬升的轨道路程耗时增加', () {
      // 2.2 km，每 100 m 升 10 m（10%），累计爬升约 220 m
      final ms = hikeMilestones(_track(22, (i) => 100 + i * 10.0));
      expect(ms.length, 2);
      // 1 km：20 分平路 + 100 m 爬升（每 300 m 爬升 1 小时 → 20 分）≈ 40 分
      expect(ms[0].elapsedMinutes, closeTo(40, 2));
      // 终点：2.2 km → 44 分 + 220 m 爬升 → 44 分 ≈ 88 分
      expect(ms.last.elapsedMinutes, closeTo(88, 3));
      // 时间单调不减
      for (var i = 1; i < ms.length; i++) {
        expect(ms[i].elapsedMinutes, greaterThanOrEqualTo(ms[i - 1].elapsedMinutes));
      }
    });

    test('不足 1 km 时只有一个终点里程碑', () {
      final ms = hikeMilestones(_track(5, (_) => 50));
      expect(ms.length, 1);
      expect(ms.single.distanceMeters, closeTo(500, 6));
      expect(ms.single.elapsedMinutes, closeTo(10, 1));
    });

    test('无有效轨迹返回空列表', () {
      expect(hikeMilestones(const []), isEmpty);
      expect(hikeMilestones([const TrackPoint(lat: 30, lng: 114)]), isEmpty);
    });
  });
}