import 'package:flutter_test/flutter_test.dart';
import 'package:roadbook/services/weather_service.dart';

void main() {
  test('WMO 天气码映射到中文描述', () {
    expect(DayWeather.describeWeather(0), '晴');
    expect(DayWeather.describeWeather(3), '阴');
    expect(DayWeather.describeWeather(61), '雨');
    expect(DayWeather.describeWeather(85), '阵雪');
    expect(DayWeather.describeWeather(95), '雷阵雨');
  });

  test('天气图标与描述一致', () {
    expect(DayWeather.weatherIcon(0), '☀️');
    expect(DayWeather.weatherIcon(95), '⛈️');
  });

  test('DayWeather 星期显示今天/明天', () {
    final now = DateTime.now();
    final today = '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    final d = DayWeather(
      date: today,
      code: 0,
      maxTemp: 20,
      minTemp: 10,
      precipProb: 0,
      windMax: 5,
    );
    expect(d.weekday, '今天');
  });
}
