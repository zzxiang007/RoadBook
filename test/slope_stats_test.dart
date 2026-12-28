import 'package:flutter_test/flutter_test.dart';
import 'package:roadbook/models/track_models.dart';
import 'package:roadbook/utils/slope_stats.dart';

/// 构造沿经线 100 m 一个点的测试轨迹，海拔由 [eleAt] 决定。
List<TrackPoint> _track(int steps, double Function(int i) eleAt) {
  // 纬度 0.001° ≈ 111.19 m；用 0.0009° ≈ 100 m
  return [
    for (var i = 0; i <= steps; i++)
      TrackPoint(lat: 30.0 + i * 0.0009, lng: 114.0, ele: eleAt(i)),
  ];
}

void main() {
  group('slopeBandOf', () {
    test('按 |坡度| 分档', () {
      expect(slopeBandOf(0), SlopeBand.gentle);
      expect(slopeBandOf(7.9), SlopeBand.gentle);
      expect(slopeBandOf(8), SlopeBand.moderate);
      expect(slopeBandOf(-12), SlopeBand.moderate);
      expect(slopeBandOf(15), SlopeBand.steep);
      expect(slopeBandOf(-24.9), SlopeBand.steep);
      expect(slopeBandOf(25), SlopeBand.severe);
      expect(slopeBandOf(-40), SlopeBand.severe);
    });
  });

  group('computeSlopeStats', () {
    test('全程 10% 上坡：最陡 1 km 约 +10%，连续爬升 1 km', () {
      // 22 个点 ≈ 2.2 km；每 100 m 升 10 m → 10%
      final pts = _track(22, (i) => 100 + i * 10.0);
      final s = computeSlopeStats(pts);
      expect(s.steepestKm, isNotNull);
      expect(s.steepestKm!.gradePercent, closeTo(10, 0.6));
      expect(s.steepestKm!.startDistance, closeTo(0, 120));
      expect(s.longestClimb, isNotNull);
      expect(s.longestClimb!.lengthMeters, closeTo(2200, 60));
      expect(s.longestClimb!.gainMeters, closeTo(222, 15));
    });

    test('前 2.2 km 平、后 2.2 km 20% 上坡：最陡 1 km 落在上坡段', () {
      // 44 个点 ≈ 4.4 km；每 100 m 升 20 m = 20%
      final pts = _track(44, (i) {
        if (i <= 22) return 100.0;
        return 100.0 + (i - 22) * 20.0;
      });
      final s = computeSlopeStats(pts);
      expect(s.steepestKm!.gradePercent, closeTo(20, 1.0));
      expect(s.steepestKm!.startDistance, greaterThan(1500));
      // 平路 + 上坡：最长连续爬升从约 2.2 km 处开始
      expect(s.longestClimb, isNotNull);
      expect(s.longestClimb!.startDistance, closeTo(2200, 150));
      expect(s.longestClimb!.gainMeters, closeTo(440, 30));
    });

    test('纯平路：最陡 0%，无连续爬升', () {
      final pts = _track(20, (_) => 100.0);
      final s = computeSlopeStats(pts);
      expect(s.steepestKm, isNotNull);
      expect(s.steepestKm!.gradePercent, closeTo(0, 1e-6));
      // 平路无爬升：虽然长度为 0 的 run 会计入，但 gain 为 0 < 20 被过滤
      expect(s.longestClimb, isNull);
    });

    test('连续爬升被明显下降打断', () {
      // 前 1.1 km 爬升 10%，随后 1 km 下降 20%，再爬 10%
      final pts = _track(30, (i) {
        if (i <= 10) return 100 + i * 10.0; // 爬升 100 m
        if (i <= 20) return 200 - (i - 10) * 20.0; // 下降 200 m
        return 0.0; // 之后走平路
      });
      final s = computeSlopeStats(pts);
      expect(s.steepestKm, isNotNull);
      expect(s.steepestKm!.gradePercent, lessThan(0)); // 最陡是下降段
      expect(s.longestClimb, isNotNull);
      // 最长连续爬升是前段（约 1.1 km），不与后段合并
      expect(s.longestClimb!.startDistance, lessThan(100));
      expect(s.longestClimb!.lengthMeters, closeTo(1100, 150));
    });

    test('无高程点返回空统计', () {
      final pts = [
        for (var i = 0; i <= 10; i++)
          TrackPoint(lat: 30.0 + i * 0.0009, lng: 114.0),
      ];
      final s = computeSlopeStats(pts);
      expect(s.isEmpty, isTrue);
    });
  });
}