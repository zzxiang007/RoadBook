import 'package:flutter_test/flutter_test.dart';

import 'package:roadbook/models/track_models.dart';
import 'package:roadbook/services/weather_service.dart';
import 'package:roadbook/utils/route_weather.dart';

List<TrackPoint> _ridgeTrack() {
  const eles = [100.0, 200.0, 500.0, 900.0, 1200.0, 800.0, 700.0, 650.0, 600.0];
  return [
    for (var i = 0; i < eles.length; i++)
      TrackPoint(lat: 30.0 + i * 0.01, lng: 114.0, ele: eles[i]),
  ];
}

HourWeather _hour(
  DateTime t, {
  int code = 0,
  double temp = 15,
  int pop = 0,
  double wind = 2,
}) => HourWeather(
  time: t,
  code: code,
  temp: temp,
  precipProb: pop,
  wind: wind,
);

RouteWeatherEntry _entry(
  String label,
  DateTime arrival,
  HourWeather? hour,
) => RouteWeatherEntry(
  sample: RouteWeatherSample(
    distanceMeters: 1000,
    lat: 30,
    lng: 114,
    ele: 100,
    label: label,
    isSummit: false,
    elapsedMinutes: 20,
  ),
  arrival: arrival,
  hour: hour,
);

void main() {
  group('routeWeatherSamples', () {
    test('包含起点、最高点、终点并按里程排序，最多 5 个点', () {
      final samples = routeWeatherSamples(_ridgeTrack());
      expect(samples.length, 5);
      expect(samples.first.label, '起点');
      expect(samples.last.label, '终点');
      final summit = samples.singleWhere((s) => s.isSummit);
      expect(summit.label, '最高点');
      expect(summit.ele, 1200);
      for (var i = 1; i < samples.length; i++) {
        expect(
          samples[i].distanceMeters,
          greaterThan(samples[i - 1].distanceMeters),
        );
      }
      final intermediates = samples.where(
        (s) => s.label.endsWith(' km'),
      );
      expect(intermediates.length, 2);
      expect(samples.last.elapsedMinutes, greaterThan(0));
    });

    test('maxSamples 限制生效且仍保留首尾', () {
      final samples = routeWeatherSamples(_ridgeTrack(), maxSamples: 4);
      expect(samples.length, lessThanOrEqualTo(4));
      expect(samples.first.label, '起点');
      expect(samples.last.label, '终点');
    });

    test('短于 500 m 的轨迹不采样', () {
      final short = [
        const TrackPoint(lat: 30.0, lng: 114.0, ele: 10),
        const TrackPoint(lat: 30.001, lng: 114.0, ele: 20),
      ];
      expect(routeWeatherSamples(short), isEmpty);
    });

    test('没有海拔数据时不产生最高点，速度越快耗时越短', () {
      final flat = [
        for (var i = 0; i < 9; i++)
          TrackPoint(lat: 30.0 + i * 0.01, lng: 114.0),
      ];
      final slow = routeWeatherSamples(flat, speedKmh: 3);
      final fast = routeWeatherSamples(flat, speedKmh: 5);
      expect(slow.any((s) => s.isSummit), isFalse);
      expect(slow.length, 5);
      expect(fast.last.elapsedMinutes, lessThan(slow.last.elapsedMinutes));
    });
  });

  group('hourWeatherAt', () {
    final base = DateTime(2026, 12, 30, 9);
    final hours = [
      _hour(DateTime(2026, 12, 30, 8), temp: 8),
      _hour(DateTime(2026, 12, 30, 9), temp: 10),
    ];

    test('按整点匹配同日同时刻', () {
      final hit = hourWeatherAt(hours, DateTime(2026, 12, 30, 9, 45));
      expect(hit?.temp, 10);
    });

    test('缺失小时或跨天不匹配时返回 null', () {
      expect(hourWeatherAt(hours, DateTime(2026, 12, 30, 10)), isNull);
      expect(hourWeatherAt(hours, base.add(const Duration(days: 1))), isNull);
      expect(hourWeatherAt(const [], base), isNull);
    });
  });

  group('resolveRouteWeather', () {
    test('按保守耗时推算到达时刻，缺快照的点 hour 为 null', () {
      final samples = [
        const RouteWeatherSample(
          distanceMeters: 0,
          lat: 30,
          lng: 114,
          ele: 10,
          label: '起点',
          isSummit: false,
          elapsedMinutes: 0,
        ),
        const RouteWeatherSample(
          distanceMeters: 3000,
          lat: 30.03,
          lng: 114,
          ele: 10,
          label: '终点',
          isSummit: false,
          elapsedMinutes: 65,
        ),
      ];
      final dep = DateTime(2026, 12, 30, 8);
      final snap = WeatherSnapshot(
        days: const [],
        hours: [
          _hour(DateTime(2026, 12, 30, 8), temp: 9),
          _hour(DateTime(2026, 12, 30, 9), temp: 12),
        ],
        at: dep,
      );
      final out = resolveRouteWeather(
        samples: samples,
        snapshots: [snap, null],
        departure: dep,
      );
      expect(out[0].arrival, dep);
      expect(out[0].hour?.temp, 9);
      expect(out[1].arrival, DateTime(2026, 12, 30, 9, 5));
      expect(out[1].hour, isNull);
    });
  });

  group('routeWeatherAdvice', () {
    final t = DateTime(2026, 12, 30, 10);

    test('高降雨概率优先提示带雨具', () {
      final advice = routeWeatherAdvice([
        _entry('起点', t, _hour(t, pop: 20)),
        _entry('最高点', t, _hour(t, pop: 70)),
      ]);
      expect(advice?.kind, RouteWeatherAdviceKind.rain);
      expect(advice?.text, contains('最高点 10:00'));
      expect(advice?.text, contains('70%'));
    });

    test('低概率但降雨天气代码提示零星降雨', () {
      final advice = routeWeatherAdvice([
        _entry('终点', t, _hour(t, code: 61, pop: 10)),
      ]);
      expect(advice?.kind, RouteWeatherAdviceKind.rain);
      expect(advice?.text, contains('零星降雨'));
    });

    test('无雨时大风优先于温度范围', () {
      final advice = routeWeatherAdvice([
        _entry('起点', t, _hour(t, temp: 10, wind: 2)),
        _entry('终点', t, _hour(t, temp: 12, wind: 10)),
      ]);
      expect(advice?.kind, RouteWeatherAdviceKind.wind);
      expect(advice?.text, contains('终点'));
      expect(advice?.text, contains('10 m/s'));
    });

    test('平稳天气给出温度范围，全部缺数据返回 null', () {
      final ok = routeWeatherAdvice([
        _entry('起点', t, _hour(t, temp: 8, wind: 1)),
        _entry('终点', t, _hour(t, temp: 17, wind: 3)),
      ]);
      expect(ok?.kind, RouteWeatherAdviceKind.stable);
      expect(ok?.text, '沿线晴，8~17°');
      expect(routeWeatherAdvice([_entry('起点', t, null)]), isNull);
    });
  });
}