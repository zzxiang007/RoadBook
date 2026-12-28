import 'package:flutter_test/flutter_test.dart';
import 'package:roadbook/models/track_models.dart';
import 'package:roadbook/utils/hike_cues.dart';
import 'package:roadbook/utils/map_nav.dart';

/// 正北方向折线，相邻点约 100 m。
List<TrackPoint> _track(int steps) => [
  for (var i = 0; i <= steps; i++)
    TrackPoint(lat: 30.0 + i * 0.0009, lng: 114.0, ele: 50),
];

void main() {
  group('routeMarkersAlongTrack', () {
    test('只保留贴身轨迹的标注点并按里程升序', () {
      final pts = _track(30); // 约 3 km
      final markers = <TrackMarker>[
        // 离线约 500 m 的支线标注不参与打卡
        const TrackMarker(lat: 30.0 + 10 * 0.0009, lng: 114.0052, name: '远点'),
        const TrackMarker(lat: 30.0 + 20 * 0.0009, lng: 114.0, name: 'B'),
        const TrackMarker(lat: 30.0 + 10 * 0.0009, lng: 114.0, name: 'A'),
      ];
      final route = routeMarkersAlongTrack(pts, markers);
      expect(route.map((r) => r.index).toList(), [2, 1]);
      expect(route[0].along, closeTo(1000, 5));
      expect(route[1].along, closeTo(2000, 5));
    });

    test('无轨迹或无标注点返回空', () {
      expect(routeMarkersAlongTrack(const [], const []), isEmpty);
      expect(
        routeMarkersAlongTrack(
          [const TrackPoint(lat: 30, lng: 114)],
          [const TrackMarker(lat: 30, lng: 114, name: 'A')],
        ),
        isEmpty,
      );
      expect(routeMarkersAlongTrack(_track(10), const []), isEmpty);
    });
  });

  group('newlyPassedMarkers', () {
    const route = [(index: 0, along: 1000.0), (index: 1, along: 2000.0)];

    test('进入命中半径即到达', () {
      expect(newlyPassedMarkers(route, {}, 1030), [0]);
      expect(newlyPassedMarkers(route, {}, 965), [0]);
    });

    test('半径外且未跨过不算到达', () {
      expect(newlyPassedMarkers(route, {}, 1045), isEmpty);
      expect(newlyPassedMarkers(route, {0}, 1000), isEmpty);
    });

    test('一步跨过也计数，且按沿途顺序返回', () {
      expect(newlyPassedMarkers(route, {}, 1990, prevAlong: 1970), [1]);
      expect(newlyPassedMarkers(route, {}, 1995, prevAlong: 980), [0, 1]);
    });

    test('已打卡的不再返回', () {
      expect(newlyPassedMarkers(route, {0, 1}, 1000, prevAlong: 0), isEmpty);
    });
  });

  group('nextKmMilestone', () {
    test('首次上轨只记基线不播报', () {
      expect(nextKmMilestone(null, 5200), isNull);
      expect(nextKmMilestone(0, 900), isNull);
    });

    test('跨过新的整公里才返回公里数', () {
      expect(nextKmMilestone(0, 999), isNull);
      expect(nextKmMilestone(0, 1000), 1);
      expect(nextKmMilestone(2, 2900), isNull);
      expect(nextKmMilestone(2, 3150), 3);
    });

    test('异常里程返回 null', () {
      expect(nextKmMilestone(1, -10), isNull);
      expect(nextKmMilestone(1, double.nan), isNull);
      expect(nextKmMilestone(1, double.infinity), isNull);
    });
  });

  group('语音文案', () {
    test('拐弯距离按 5 米取整，太近只说方向', () {
      expect(
        turnHintSpeech(const TurnHint(distanceMeters: 32, left: true)),
        '前方 30 米，左转',
      );
      expect(
        turnHintSpeech(const TurnHint(distanceMeters: 8, left: true)),
        '前方 10 米，左转',
      );
      expect(
        turnHintSpeech(const TurnHint(distanceMeters: 4, left: false)),
        '准备右转',
      );
    });

    test('标注点名称去空白，空名用兜底文案', () {
      expect(markerArrivalSpeech(' 鹰嘴岩 '), '已到达标注点，鹰嘴岩');
      expect(markerArrivalSpeech('   '), '已到达标注点');
    });
  });
}
