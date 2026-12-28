import 'package:flutter_test/flutter_test.dart';
import 'package:roadbook/utils/sun_times.dart';

void main() {
  group('sunTimesUtc', () {
    test('北京夏至日落约 11:46 UTC（19:46 北京时间）', () {
      final r = sunTimesUtc(
        year: 2024,
        month: 6,
        day: 21,
        lat: 39.9042,
        lng: 116.4074,
      );
      expect(r, isNotNull);
      // 2024-06-21 北京日出 04:46、日落 19:46（UTC+8）
      final riseBjt = r!.sunrise.add(const Duration(hours: 8));
      final setBjt = r.sunset.add(const Duration(hours: 8));
      expect(riseBjt.day, 21);
      expect(riseBjt.hour, closeTo(4, 1));
      expect(riseBjt.minute, closeTo(46, 10));
      expect(setBjt.day, 21);
      expect(setBjt.hour, closeTo(19, 1));
      expect(setBjt.minute, closeTo(46, 10));
    });

    test('武汉冬至日落约 17:26 北京时间', () {
      final r = sunTimesUtc(
        year: 2024,
        month: 12,
        day: 21,
        lat: 30.5928,
        lng: 114.3055,
      );
      expect(r, isNotNull);
      final setBjt = r!.sunset.add(const Duration(hours: 8));
      expect(setBjt.day, 21);
      expect(setBjt.hour, closeTo(17, 1));
      expect(setBjt.minute, closeTo(26, 10));
    });

    test('极昼返回 null', () {
      final r = sunTimesUtc(
        year: 2024,
        month: 6,
        day: 21,
        lat: 78.0,
        lng: 15.0,
      );
      expect(r, isNull);
    });

    test('非法坐标返回 null', () {
      expect(
        sunTimesUtc(year: 2024, month: 6, day: 21, lat: 200, lng: 0),
        isNull,
      );
    });
  });
}