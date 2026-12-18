import 'package:flutter_test/flutter_test.dart';
import 'package:roadbook/services/radar_service.dart';

RadarFrame _f(int minute, {bool forecast = false}) => RadarFrame(
      time: DateTime(2026, 12, 18, 12, minute),
      path: '/v2/radar/$minute',
      forecast: forecast,
    );

void main() {
  group('RadarTimeline', () {
    test('nowIndex 指到最后一帧实况，之后的帧都是预报', () {
      final t = RadarTimeline(
        host: 'https://api.librewxr.net',
        frames: [
          _f(10),
          _f(20),
          _f(30),
          _f(40, forecast: true),
          _f(50, forecast: true),
        ],
        updatedAt: DateTime(2026, 12, 18, 12, 32),
        generatedAt: DateTime(2026, 12, 18, 12, 30),
      );
      expect(t.hasForecast, isTrue);
      expect(t.nowIndex, 2);
      final view = t.frames.sublist(t.nowIndex);
      expect(view.length, 3);
      expect(view.first.time, DateTime(2026, 12, 18, 12, 30));
      expect(view.skip(1).every((f) => f.forecast), isTrue);
    });

    test('没有预报帧时 nowIndex 仍是最后一帧实况', () {
      final t = RadarTimeline(
        host: 'https://tilecache.rainviewer.com',
        frames: [_f(10), _f(20), _f(30)],
        updatedAt: DateTime(2026, 12, 18, 12, 50),
        generatedAt: DateTime(2026, 12, 18, 12, 30),
      );
      expect(t.hasForecast, isFalse);
      expect(t.nowIndex, 2);
      expect(t.nativeZoom, 7);
    });

    test('nearestIndex 找最近时刻的帧', () {
      final t = RadarTimeline(
        host: 'https://api.librewxr.net',
        frames: [_f(10), _f(20), _f(30), _f(40, forecast: true)],
        updatedAt: DateTime(2026, 12, 18, 12, 35),
        generatedAt: DateTime(2026, 12, 18, 12, 30),
      );
      expect(t.nearestIndex(DateTime(2026, 12, 18, 12, 27)), 2);
      expect(t.nearestIndex(DateTime(2026, 12, 18, 12, 39)), 3);
      expect(t.nativeZoom, 12);
    });

    test('tileTemplate 与 JSON 往返一致', () {
      final t = RadarTimeline(
        host: 'https://api.librewxr.net',
        frames: [_f(10), _f(20, forecast: true)],
        updatedAt: DateTime(2026, 12, 18, 12, 32),
        generatedAt: DateTime(2026, 12, 18, 12, 30),
      );
      expect(
        t.tileTemplate(t.frames[1]),
        'https://api.librewxr.net/v2/radar/20/256/{z}/{x}/{y}/2/1_1.png',
      );
      final back = RadarTimeline.fromJson(t.toJson())!;
      expect(back.frames.length, 2);
      expect(back.frames[1].forecast, isTrue);
      expect(back.hasForecast, isTrue);
    });
  });
}