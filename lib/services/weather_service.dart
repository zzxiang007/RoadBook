import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// 一天天气（预报或历史实况）。
class DayWeather {
  const DayWeather({
    required this.date,
    required this.code,
    required this.maxTemp,
    required this.minTemp,
    required this.precipProb,
    required this.windMax,
    this.precipMm,
  });

  final String date;
  final int code;
  final double maxTemp;
  final double minTemp;
  final int precipProb;
  final double windMax;
  final double? precipMm;

  String get weekday {
    final d = DateTime.tryParse(date);
    if (d == null) return date;
    const names = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
    final today = DateTime.now();
    if (d.year == today.year && d.month == today.month && d.day == today.day)
      return '今天';
    final tomorrow = today.add(const Duration(days: 1));
    if (d.year == tomorrow.year &&
        d.month == tomorrow.month &&
        d.day == tomorrow.day) {
      return '明天';
    }
    return names[d.weekday - 1];
  }

  String get label => describeWeather(code);

  String get icon => weatherIcon(code);

  /// WMO weather code -> 中文描述。
  static String describeWeather(int code) {
    if (code == 0) return '晴';
    if (code == 1) return '多云转晴';
    if (code == 2) return '局部多云';
    if (code == 3) return '阴';
    if (code == 45 || code == 48) return '雾';
    if (code >= 51 && code <= 57) return '毛毛雨';
    if (code >= 61 && code <= 67) return '雨';
    if (code >= 71 && code <= 77) return '雪';
    if (code >= 80 && code <= 82) return '阵雨';
    if (code >= 85 && code <= 86) return '阵雪';
    if (code >= 95) return '雷阵雨';
    return '多云';
  }

  static String weatherIcon(int code) {
    if (code == 0 || code == 1) return '☀️';
    if (code == 2) return '🌤️';
    if (code == 3) return '☁️';
    if (code == 45 || code == 48) return '🌫️';
    if (code >= 51 && code <= 57) return '🌦️';
    if (code >= 61 && code <= 67) return '🌧️';
    if (code >= 71 && code <= 77) return '❄️';
    if (code >= 80 && code <= 82) return '🌦️';
    if (code >= 85 && code <= 86) return '🌨️';
    if (code >= 95) return '⛈️';
    return '🌤️';
  }

  static bool isRainCode(int code) =>
      (code >= 51 && code <= 67) || (code >= 80 && code <= 82) || code >= 95;
}

/// 逐小时天气（用于徒步详情页 / 目的地未来几小时）。
class HourWeather {
  const HourWeather({
    required this.time,
    required this.code,
    required this.temp,
    required this.precipProb,
    required this.wind,
  });

  final DateTime time;
  final int code;
  final double temp;
  final int precipProb;

  /// 风速（m/s）。
  final double wind;

  String get label => DayWeather.describeWeather(code);
  String get icon => DayWeather.weatherIcon(code);

  String get hourLabel => '${time.hour.toString().padLeft(2, '0')}时';

  Map<String, dynamic> toJson() => {
    't': time.millisecondsSinceEpoch,
    'c': code,
    'temp': temp,
    'p': precipProb,
    'w': wind,
  };

  static HourWeather? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    try {
      return HourWeather(
        time: DateTime.fromMillisecondsSinceEpoch((raw['t'] as num).toInt()),
        code: (raw['c'] as num).toInt(),
        temp: (raw['temp'] as num).toDouble(),
        precipProb: ((raw['p'] as num?) ?? 0).toInt(),
        wind: ((raw['w'] as num?) ?? 0).toDouble(),
      );
    } catch (_) {
      return null;
    }
  }
}

/// 一次天气快照：未来 7 天 + 逐小时，离线时也能用缓存展示。
class WeatherSnapshot {
  const WeatherSnapshot({
    required this.days,
    required this.hours,
    required this.at,
  });

  final List<DayWeather> days;
  final List<HourWeather> hours;
  final DateTime at;

  bool get isEmpty => days.isEmpty && hours.isEmpty;

  /// 未来 [count] 小时（从当前小时开始）。
  List<HourWeather> upcomingHours([int count = 6]) {
    if (hours.isEmpty) return const [];
    final now = DateTime.now();
    final start = DateTime(now.year, now.month, now.day, now.hour);
    final out = <HourWeather>[];
    for (final h in hours) {
      if (h.time.isBefore(start)) continue;
      out.add(h);
      if (out.length >= count) break;
    }
    return out;
  }

  HourWeather? get current {
    final up = upcomingHours(1);
    return up.isEmpty ? null : up.first;
  }

  /// 一句话结论：优先看未来几小时是否有雨/大风，其次给出天气与温度。
  String advice({int hours = 6}) {
    final up = upcomingHours(hours);
    if (up.isEmpty) {
      if (days.isEmpty) return '';
      final d = days.first;
      final rain = d.precipProb >= 50;
      return '今天${d.label}，${d.minTemp.round()}~${d.maxTemp.round()}°'
          '${rain ? '，降水概率 ${d.precipProb}%' : ''}';
    }
    var maxPop = 0;
    var maxWind = 0.0;
    var rainCode = false;
    var minT = double.infinity;
    var maxT = -double.infinity;
    for (final h in up) {
      if (h.precipProb > maxPop) maxPop = h.precipProb;
      if (h.wind > maxWind) maxWind = h.wind;
      if (DayWeather.isRainCode(h.code)) rainCode = true;
      if (h.temp < minT) minT = h.temp;
      if (h.temp > maxT) maxT = h.temp;
    }
    if (maxPop >= 60 || (rainCode && maxPop >= 40)) {
      return '未来$hours小时有雨（概率 $maxPop%），带好雨具';
    }
    if (maxPop >= 30 || rainCode) {
      return '未来$hours小时可能有零星降雨（$maxPop%）';
    }
    if (maxWind >= 8) {
      return '未来$hours小时风力较大（${maxWind.toStringAsFixed(0)} m/s），注意保暖';
    }
    final mid = up[up.length ~/ 2];
    final range = (maxT - minT).abs() < 2
        ? '${mid.temp.round()}°'
        : '${minT.round()}~${maxT.round()}°';
    return '未来$hours小时${mid.label}，$range';
  }
}

/// 地点地理编码结果（目的地天气用）。
class GeoPlace {
  const GeoPlace({
    required this.name,
    required this.lat,
    required this.lng,
    this.admin1,
  });

  final String name;
  final double lat;
  final double lng;
  final String? admin1;

  String get displayName {
    final a = (admin1 ?? '').trim();
    if (a.isEmpty || a == name) return name;
    return '$name · $a';
  }

  Map<String, dynamic> toJson() => {
    'name': name,
    'lat': lat,
    'lng': lng,
    if (admin1 != null) 'admin1': admin1,
  };

  static GeoPlace? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    try {
      return GeoPlace(
        name: raw['name'].toString(),
        lat: (raw['lat'] as num).toDouble(),
        lng: (raw['lng'] as num).toDouble(),
        admin1: raw['admin1']?.toString(),
      );
    } catch (_) {
      return null;
    }
  }
}

/// 天气与目的地查询服务。
/// 数据源：open-meteo（免费、无需 key）；缓存优先、弱网快速失败，过期缓存兜底。
class WeatherService {
  static final WeatherService instance = WeatherService._();
  WeatherService._();

  static const String _cachePrefix = 'rb.weather.v3.';
  static const String _geoPrefix = 'rb.geo.v1.';
  static const Duration _maxAge = Duration(hours: 6);
  static const Duration _geoMaxAge = Duration(days: 30);

  // 内存缓存：同一坐标重复打开时同步命中，免去读 SharedPreferences 与 JSON 解码
  static final Map<String, WeatherSnapshot> _mem = {};
  static final Map<String, ({GeoPlace place, DateTime at})> _memGeo = {};

  // 按日期查询的天气缓存：历史日期永久有效（数据不会再变）。
  static final Map<String, ({DayWeather day, DateTime at, bool permanent})>
  _memDay = {};

  static String _dateKey(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  static String _keyFor(double lat, double lng) =>
      '$_cachePrefix${lat.toStringAsFixed(2)}_${lng.toStringAsFixed(2)}';

  static Map<String, dynamic> _dayToJson(DayWeather d) => {
    'date': d.date,
    'code': d.code,
    'maxTemp': d.maxTemp,
    'minTemp': d.minTemp,
    'precipProb': d.precipProb,
    'windMax': d.windMax,
    if (d.precipMm != null) 'precipMm': d.precipMm,
  };

  static DayWeather? _dayFromJson(dynamic raw) {
    if (raw is! Map) return null;
    try {
      return DayWeather(
        date: raw['date'].toString(),
        code: (raw['code'] as num).toInt(),
        maxTemp: (raw['maxTemp'] as num).toDouble(),
        minTemp: (raw['minTemp'] as num).toDouble(),
        precipProb: ((raw['precipProb'] as num?) ?? 0).toInt(),
        windMax: ((raw['windMax'] as num?) ?? 0).toDouble(),
        precipMm: (raw['precipMm'] as num?)?.toDouble(),
      );
    } catch (_) {
      return null;
    }
  }

  static WeatherSnapshot? _snapshotFromJson(dynamic raw) {
    if (raw is! Map) return null;
    try {
      final days = <DayWeather>[];
      for (final d in (raw['days'] as List?) ?? const []) {
        final parsed = _dayFromJson(d);
        if (parsed != null) days.add(parsed);
      }
      final hours = <HourWeather>[];
      for (final h in (raw['hours'] as List?) ?? const []) {
        final parsed = HourWeather.fromJson(h);
        if (parsed != null) hours.add(parsed);
      }
      if (days.isEmpty && hours.isEmpty) return null;
      return WeatherSnapshot(
        days: days,
        hours: hours,
        at: DateTime.fromMillisecondsSinceEpoch(
          (raw['at'] as num?)?.toInt() ?? 0,
        ),
      );
    } catch (_) {
      return null;
    }
  }

  static Map<String, dynamic> _snapshotToJson(WeatherSnapshot s) => {
    'at': s.at.millisecondsSinceEpoch,
    'days': [for (final d in s.days) _dayToJson(d)],
    'hours': [for (final h in s.hours) h.toJson()],
  };

  Future<WeatherSnapshot?> _readCache(double lat, double lng) async {
    final key = _keyFor(lat, lng);
    final mem = _mem[key];
    if (mem != null) return mem;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(key);
      if (raw == null) return null;
      final snap = _snapshotFromJson(jsonDecode(raw));
      if (snap != null) _mem[key] = snap;
      return snap;
    } catch (_) {
      return null;
    }
  }

  /// 读取已缓存天气（不论新旧、不联网）：离线时先出内容。
  Future<WeatherSnapshot?> peek(double lat, double lng) => _readCache(lat, lng);

  /// 天气与地点缓存占用的字符数据量（设置页缓存盘点用）。
  static Future<int> cacheBytes() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      var bytes = 0;
      for (final k in prefs.getKeys()) {
        if (!k.startsWith(_cachePrefix) && !k.startsWith(_geoPrefix)) continue;
        final v = prefs.get(k);
        if (v is String) bytes += v.length;
      }
      return bytes;
    } catch (_) {
      return 0;
    }
  }

  /// 清空天气与地点缓存（内存与持久化）。
  static Future<void> clearCache() async {
    _mem.clear();
    _memGeo.clear();
    _memDay.clear();
    try {
      final prefs = await SharedPreferences.getInstance();
      for (final k in prefs.getKeys().toList()) {
        if (k.startsWith(_cachePrefix) || k.startsWith(_geoPrefix)) {
          await prefs.remove(k);
        }
      }
    } catch (_) {}
  }

  /// 拉取/刷新天气：6 小时内缓存直接返回；过期则联网刷新，失败用旧缓存兜底。
  Future<WeatherSnapshot?> refresh(
    double lat,
    double lng, {
    bool force = false,
  }) async {
    final key = _keyFor(lat, lng);
    final cached = await _readCache(lat, lng);
    if (!force &&
        cached != null &&
        DateTime.now().difference(cached.at) < _maxAge &&
        !cached.isEmpty) {
      return cached;
    }

    try {
      final uri = Uri.https('api.open-meteo.com', '/v1/forecast', {
        'latitude': lat.toStringAsFixed(4),
        'longitude': lng.toStringAsFixed(4),
        'daily':
            'weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max,wind_speed_10m_max',
        'hourly':
            'weather_code,temperature_2m,precipitation_probability,wind_speed_10m',
        'timezone': 'Asia/Shanghai',
        'wind_speed_unit': 'ms',
        'forecast_days': '7',
      });
      final resp = await http.get(uri).timeout(const Duration(seconds: 6));
      if (resp.statusCode == 200) {
        final body = jsonDecode(resp.body) as Map<String, dynamic>;
        final daily = (body['daily'] as Map?) ?? const {};
        final times = (daily['time'] as List?) ?? const [];
        final codes = (daily['weather_code'] as List?) ?? const [];
        final tmax = (daily['temperature_2m_max'] as List?) ?? const [];
        final tmin = (daily['temperature_2m_min'] as List?) ?? const [];
        final pops =
            (daily['precipitation_probability_max'] as List?) ?? const [];
        final winds = (daily['wind_speed_10m_max'] as List?) ?? const [];

        final days = <DayWeather>[];
        for (var i = 0; i < times.length; i++) {
          days.add(
            DayWeather(
              date: times[i].toString(),
              code: i < codes.length ? (codes[i] as num).toInt() : 0,
              maxTemp: i < tmax.length ? (tmax[i] as num).toDouble() : 0,
              minTemp: i < tmin.length ? (tmin[i] as num).toDouble() : 0,
              precipProb: i < pops.length
                  ? ((pops[i] as num?) ?? 0).toInt()
                  : 0,
              windMax: i < winds.length ? (winds[i] as num).toDouble() : 0,
            ),
          );
        }

        final hourly = (body['hourly'] as Map?) ?? const {};
        final hTimes = (hourly['time'] as List?) ?? const [];
        final hCodes = (hourly['weather_code'] as List?) ?? const [];
        final hTemps = (hourly['temperature_2m'] as List?) ?? const [];
        final hPops =
            (hourly['precipitation_probability'] as List?) ?? const [];
        final hWinds = (hourly['wind_speed_10m'] as List?) ?? const [];
        final now = DateTime.now();
        final keepFrom = now.subtract(const Duration(hours: 1));
        final keepTo = now.add(const Duration(hours: 54));
        final hours = <HourWeather>[];
        for (var i = 0; i < hTimes.length; i++) {
          final t = DateTime.tryParse(hTimes[i].toString());
          if (t == null || t.isBefore(keepFrom) || t.isAfter(keepTo)) continue;
          hours.add(
            HourWeather(
              time: t,
              code: i < hCodes.length ? ((hCodes[i] as num?) ?? 0).toInt() : 0,
              temp: i < hTemps.length
                  ? ((hTemps[i] as num?) ?? 0).toDouble()
                  : 0,
              precipProb: i < hPops.length
                  ? ((hPops[i] as num?) ?? 0).toInt()
                  : 0,
              wind: i < hWinds.length
                  ? ((hWinds[i] as num?) ?? 0).toDouble()
                  : 0,
            ),
          );
        }

        if (days.isNotEmpty || hours.isNotEmpty) {
          final snap = WeatherSnapshot(
            days: days,
            hours: hours,
            at: DateTime.now(),
          );
          _mem[key] = snap;
          try {
            final prefs = await SharedPreferences.getInstance();
            await prefs.setString(key, jsonEncode(_snapshotToJson(snap)));
          } catch (_) {}
          return snap;
        }
      }
    } catch (_) {
      // 弱网/离线：使用旧缓存兜底
    }
    return cached;
  }

  /// 关键词 → 目的地坐标（带 30 天缓存，失败返回 null，不打扰主流程）。
  Future<GeoPlace?> geocode(String name) async {
    final q = name.trim();
    if (q.isEmpty || q.length > 40) return null;
    final key = '$_geoPrefix$q';
    final mem = _memGeo[key];
    if (mem != null && DateTime.now().difference(mem.at) < _geoMaxAge) {
      return mem.place;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(key);
      if (raw != null) {
        final map = jsonDecode(raw);
        final place = GeoPlace.fromJson(map is Map ? map['place'] : null);
        final atMs = map is Map ? (map['at'] as num?)?.toInt() : null;
        if (place != null && atMs != null) {
          final at = DateTime.fromMillisecondsSinceEpoch(atMs);
          _memGeo[key] = (place: place, at: at);
          if (DateTime.now().difference(at) < _geoMaxAge) return place;
        }
      }
    } catch (_) {}

    try {
      final uri = Uri.https('geocoding-api.open-meteo.com', '/v1/search', {
        'name': q,
        'count': '1',
        'language': 'zh',
        'format': 'json',
      });
      final resp = await http.get(uri).timeout(const Duration(seconds: 5));
      if (resp.statusCode == 200) {
        final body =
            jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
        final results = (body['results'] as List?) ?? const [];
        if (results.isNotEmpty && results.first is Map) {
          final r = results.first as Map;
          final place = GeoPlace(
            name: (r['name'] ?? q).toString(),
            lat: (r['latitude'] as num).toDouble(),
            lng: (r['longitude'] as num).toDouble(),
            admin1: r['admin1']?.toString(),
          );
          final now = DateTime.now();
          _memGeo[key] = (place: place, at: now);
          try {
            final prefs = await SharedPreferences.getInstance();
            await prefs.setString(
              key,
              jsonEncode({
                'at': now.millisecondsSinceEpoch,
                'place': place.toJson(),
              }),
            );
          } catch (_) {}
          return place;
        }
      }
    } catch (_) {
      // 弱网/离线：不阻塞搜索结果，使用已缓存地点
    }
    final stale = _memGeo[key];
    return stale?.place;
  }

  /// 取指定日期（轨迹记录日）在起点位置的**实际天气**（历史归档实况）。
  /// 只展示那一天已经发生的真实天气，不做预报；结果永久缓存（历史数据不会再变）。
  /// 日期不是过去（今天/未来）或联网失败时返回 null，页面隐藏天气块，不显示假数据。
  Future<DayWeather?> dayWeather(
    double lat,
    double lng,
    DateTime target,
  ) async {
    final day = DateTime(target.year, target.month, target.day);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    if (!day.isBefore(today)) return null;
    final dateStr = _dateKey(day);
    final key =
        'rb.wxday.${lat.toStringAsFixed(2)}_${lng.toStringAsFixed(2)}_$dateStr';

    final mem = _memDay[key];
    if (mem != null) return mem.day;

    SharedPreferences? prefs;
    try {
      prefs = await SharedPreferences.getInstance();
    } catch (_) {}
    DayWeather? cached;
    if (prefs != null) {
      final raw = prefs.getString(key);
      if (raw != null) {
        try {
          cached = _dayFromJson(jsonDecode(raw));
        } catch (_) {
          cached = null;
        }
        if (cached != null) {
          _memDay[key] = (day: cached, at: now, permanent: true);
          return cached;
        }
      }
    }

    // 历史归档接口（open-meteo archive）返回当天实际观测/再分析天气。
    final uri = Uri.https('archive-api.open-meteo.com', '/v1/archive', {
      'latitude': lat.toStringAsFixed(4),
      'longitude': lng.toStringAsFixed(4),
      'daily':
          'weather_code,temperature_2m_max,temperature_2m_min,precipitation_sum,wind_speed_10m_max',
      'timezone': 'Asia/Shanghai',
      'start_date': dateStr,
      'end_date': dateStr,
    });
    try {
      final resp = await http.get(uri).timeout(const Duration(seconds: 6));
      if (resp.statusCode == 200) {
        final body = jsonDecode(resp.body) as Map<String, dynamic>;
        final daily = (body['daily'] as Map?) ?? const {};
        final times = (daily['time'] as List?) ?? const [];
        if (times.isNotEmpty) {
          final idx = times.indexWhere((t) => t.toString() == dateStr);
          final i = idx < 0 ? 0 : idx;
          num? at(String k, int pos) {
            final list = daily[k];
            if (list is! List || pos >= list.length) return null;
            return list[pos] as num?;
          }

          final maxT = at('temperature_2m_max', i);
          final minT = at('temperature_2m_min', i);
          final code = at('weather_code', i);
          // 归档数据有延迟，日期太近时字段可能为空：不展示半截假数据。
          if (maxT == null || minT == null || code == null) return null;
          final dayResult = DayWeather(
            date: (i < times.length ? times[i] : dateStr).toString(),
            code: code.toInt(),
            maxTemp: maxT.toDouble(),
            minTemp: minT.toDouble(),
            precipProb: 0,
            windMax: (at('wind_speed_10m_max', i) ?? 0).toDouble(),
            precipMm: at('precipitation_sum', i)?.toDouble(),
          );
          _memDay[key] = (day: dayResult, at: now, permanent: true);
          if (prefs != null) {
            await prefs.setString(key, jsonEncode(_dayToJson(dayResult)));
            await prefs.setInt('$key.time', now.millisecondsSinceEpoch);
          }
          return dayResult;
        }
      }
    } catch (_) {
      // 联网失败：有旧缓存则兜底，否则返回 null
    }
    return cached;
  }
}
