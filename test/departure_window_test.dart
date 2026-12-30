import 'package:flutter_test/flutter_test.dart';

import 'package:roadbook/models/track_models.dart';
import 'package:roadbook/utils/departure_window.dart';

/// 一条正北方向、平路的轨迹；[km] 为近似里程。
List<TrackPoint> _flatTrack(double km, {double lat = 30.0}) {
  final deg = km / 111.32;
  return [
    TrackPoint(lat: lat, lng: 114.0, ele: 100),
    TrackPoint(lat: lat + deg / 2, lng: 114.0, ele: 100),
    TrackPoint(lat: lat + deg, lng: 114.0, ele: 100),
  ];
}

void main() {
  // 春分前后：白天约 12 小时，轨迹 5 km 平路约 100 分钟，08:00 出发一定来得及。
  final today = DateTime(2026, 3, 20);
  final tomorrow = DateTime(2026, 3, 21);

  group('defaultPlanDeparture', () {
    test('08:00 前默认 08:00', () {
      final r = defaultPlanDeparture(
        points: _flatTrack(5),
        now: DateTime(2026, 3, 20, 7, 10),
      );
      expect(r.day, today);
      expect(r.minutes, 8 * 60);
    });

    test('08:00 后取当前 +15 分钟向上取 5', () {
      final r = defaultPlanDeparture(
        points: _flatTrack(5),
        now: DateTime(2026, 3, 20, 10, 7),
      );
      expect(r.day, today);
      expect(r.minutes, 10 * 60 + 25);
    });

    test('今天已来不及在日落前走完时改明天 08:00', () {
      final r = defaultPlanDeparture(
        points: _flatTrack(5),
        now: DateTime(2026, 3, 20, 23, 30),
      );
      expect(r.day, tomorrow);
      expect(r.minutes, 8 * 60);
    });
  });
}
