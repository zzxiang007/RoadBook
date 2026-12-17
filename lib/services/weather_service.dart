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
    if (d.year == today.year && d.month == today.month && d.day == today.day) return '今天';
    final tomorrow = today.add(const Duration(days: 1));
    if (d.year == tomorrow.year && d.month == tomorrow.month && d.day == tomorrow.day) {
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
}

/// 未来一周天气预报服务。
/// 数据源：open-meteo（免费、无需 key），按轨迹坐标查询；结果本地缓存 6 小时。
class WeatherService {
  static final WeatherService instance = WeatherService._();
  WeatherService._();

  static const String _cachePrefix = 'rb.weather.';
  static const Duration _maxAge = Duration(hours: 6);

  // 内存缓存：同一轨迹重复打开时同步命中，免去读 SharedPreferences 与 JSON 解码
  static final Map<String, ({List<DayWeather> days, DateTime at})> _mem = {};

  // 按日期查询的天气缓存：历史日期永久有效（数据不会再变）。
  static final Map<String, ({DayWeather day, DateTime at, bool permanent})> _memDay = {};

  static String _dateKey(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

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

  /// 取指定日期（轨迹记录日）在起点位置的**实际天气**（历史归档实况）。
  /// 只展示那一天已经发生的真实天气，不做预报；结果永久缓存（历史数据不会再变）。
  /// 日期不是过去（今天/未来）或联网失败时返回 null，页面隐藏天气块，不显示假数据。
  Future<DayWeather?> dayWeather(double lat, double lng, DateTime target) async {
    final day = DateTime(target.year, target.month, target.day);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    if (!day.isBefore(today)) return null;
    final dateStr = _dateKey(day);
    final key = 'rb.wxday.${lat.toStringAsFixed(2)}_${lng.toStringAsFixed(2)}_$dateStr';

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
      'daily': 'weather_code,temperature_2m_max,temperature_2m_min,precipitation_sum,wind_speed_10m_max',
      'timezone': 'Asia/Shanghai',
      'start_date': dateStr,
      'end_date': dateStr,
    });
    try {
      final resp = await http.get(uri).timeout(const Duration(seconds: 12));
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

  /// 取坐标对应的 7 天预报。优先读缓存，联网失败时使用过期缓存兜底。
  Future<List<DayWeather>> forecast(double lat, double lng) async {
    final key = '$_cachePrefix${lat.toStringAsFixed(2)}_${lng.toStringAsFixed(2)}';
    final mem = _mem[key];
    if (mem != null && DateTime.now().difference(mem.at) < _maxAge) {
      return mem.days;
    }
    final prefs = await SharedPreferences.getInstance();

    // 读取缓存（含时间戳）
    final cachedRaw = prefs.getString(key);
    final cachedAt = prefs.getInt('$key.time');
    List<DayWeather>? cached;
    if (cachedRaw != null) {
      try {
        final list = jsonDecode(cachedRaw) as List;
        cached = list.map((e) => DayWeather(
              date: e['date'].toString(),
              code: (e['code'] as num).toInt(),
              maxTemp: (e['maxTemp'] as num).toDouble(),
              minTemp: (e['minTemp'] as num).toDouble(),
              precipProb: (e['precipProb'] as num).toInt(),
              windMax: (e['windMax'] as num).toDouble(),
            )).toList();
      } catch (_) {
        cached = null;
      }
    }

    final fresh = cachedAt != null &&
        DateTime.now().millisecondsSinceEpoch - cachedAt < _maxAge.inMilliseconds;
    if (fresh && cached != null && cached.isNotEmpty) {
      _mem[key] = (days: cached, at: DateTime.fromMillisecondsSinceEpoch(cachedAt));
      return cached;
    }

    try {
      final uri = Uri.https('api.open-meteo.com', '/v1/forecast', {
        'latitude': lat.toStringAsFixed(4),
        'longitude': lng.toStringAsFixed(4),
        'daily':
            'weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max,wind_speed_10m_max',
        'timezone': 'Asia/Shanghai',
        'forecast_days': '7',
      });
      final resp = await http.get(uri).timeout(const Duration(seconds: 12));
      if (resp.statusCode == 200) {
        final body = jsonDecode(resp.body) as Map<String, dynamic>;
        final daily = (body['daily'] as Map?) ?? {};
        final times = (daily['time'] as List?) ?? const [];
        final codes = (daily['weather_code'] as List?) ?? const [];
        final tmax = (daily['temperature_2m_max'] as List?) ?? const [];
        final tmin = (daily['temperature_2m_min'] as List?) ?? const [];
        final pops = (daily['precipitation_probability_max'] as List?) ?? const [];
        final winds = (daily['wind_speed_10m_max'] as List?) ?? const [];

        final result = <DayWeather>[];
        for (var i = 0; i < times.length; i++) {
          result.add(DayWeather(
            date: times[i].toString(),
            code: i < codes.length ? (codes[i] as num).toInt() : 0,
            maxTemp: i < tmax.length ? (tmax[i] as num).toDouble() : 0,
            minTemp: i < tmin.length ? (tmin[i] as num).toDouble() : 0,
            precipProb: i < pops.length
                ? ((pops[i] as num?) ?? 0).toInt()
                : 0,
            windMax: i < winds.length ? (winds[i] as num).toDouble() : 0,
          ));
        }
        if (result.isNotEmpty) {
          final out = result
              .map((d) => {
                    'date': d.date,
                    'code': d.code,
                    'maxTemp': d.maxTemp,
                    'minTemp': d.minTemp,
                    'precipProb': d.precipProb,
                    'windMax': d.windMax,
                  })
              .toList();
          _mem[key] = (days: result, at: DateTime.now());
          await prefs.setString(key, jsonEncode(out));
          await prefs.setInt('$key.time', DateTime.now().millisecondsSinceEpoch);
          return result;
        }
      }
    } catch (_) {
      // 联网失败：使用过期缓存兜底
    }
    return cached ?? const [];
  }
}
