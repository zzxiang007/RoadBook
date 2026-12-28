import 'dart:math' as math;

/// 某地某天的日出 / 日落时刻（UTC），采用标准 Sunrise equation。
/// 极昼 / 极夜或参数无效时返回 null。
({DateTime sunrise, DateTime sunset})? sunTimesUtc({
  required int year,
  required int month,
  required int day,
  required double lat,
  required double lng,
}) {
  if (lat < -90 || lat > 90 || lng < -180 || lng > 180) return null;
  if (month < 1 || month > 12 || day < 1 || day > 31) return null;
  try {
    final jd = _julianDayAt0Utc(year, month, day);
    final n = (jd - 2451545.0 + 0.0008).ceilToDouble();
    final jStar = n - lng / 360.0;
    final m = _norm360(357.5291 + 0.98560028 * jStar);
    final c =
        1.9148 * _sinDeg(m) + 0.02 * _sinDeg(2 * m) + 0.0003 * _sinDeg(3 * m);
    final lambda = _norm360(m + c + 180 + 102.9372);
    final jTransit =
        2451545.0 + jStar + 0.0053 * _sinDeg(m) - 0.0069 * _sinDeg(2 * lambda);
    final sinDec = _sinDeg(lambda) * _sinDeg(23.44);
    final dec = math.asin(sinDec.clamp(-1.0, 1.0));
    final phi = lat * math.pi / 180.0;
    final cosOmega =
        (_sinDeg(-0.833) - math.sin(phi) * sinDec) / (math.cos(phi) * math.cos(dec));
    if (cosOmega < -1 || cosOmega > 1 || cosOmega.isNaN) return null;
    final omega = math.acos(cosOmega) * 180.0 / math.pi;
    final jSet = jTransit + omega / 360.0;
    final jRise = jTransit - omega / 360.0;
    return (sunrise: _fromJulian(jRise), sunset: _fromJulian(jSet));
  } catch (_) {
    return null;
  }
}

/// 某地某天的日出 / 日落时刻（设备本地时区）。
({DateTime sunrise, DateTime sunset})? sunTimes({
  required DateTime day,
  required double lat,
  required double lng,
}) {
  final utc = sunTimesUtc(
    year: day.year,
    month: day.month,
    day: day.day,
    lat: lat,
    lng: lng,
  );
  if (utc == null) return null;
  return (sunrise: utc.sunrise.toLocal(), sunset: utc.sunset.toLocal());
}

double _sinDeg(double deg) => math.sin(deg * math.pi / 180.0);

double _norm360(double deg) => ((deg % 360) + 360) % 360;

/// 公历日期 00:00 UT 的儒略日。
double _julianDayAt0Utc(int y0, int m0, int d) {
  var y = y0;
  var m = m0;
  if (m <= 2) {
    y -= 1;
    m += 12;
  }
  final a = (y / 100).floor();
  final b = 2 - a + (a / 4).floor();
  return (365.25 * (y + 4716)).floor() +
      (30.6001 * (m + 1)).floor() +
      d +
      b -
      1524.5;
}

DateTime _fromJulian(double j) {
  final ms = ((j - 2451545.0) * 86400000).round();
  return DateTime.utc(2000, 1, 1, 12).add(Duration(milliseconds: ms));
}