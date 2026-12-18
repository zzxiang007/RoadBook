import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// 一帧降水雷达（实况或短临预报）。
class RadarFrame {
  const RadarFrame({
    required this.time,
    required this.path,
    required this.forecast,
  });

  final DateTime time;
  final String path;
  final bool forecast;

  Map<String, dynamic> toJson() => {
        't': time.millisecondsSinceEpoch,
        'p': path,
        'f': forecast,
      };

  static RadarFrame? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    try {
      final path = raw['p']?.toString() ?? '';
      final t = (raw['t'] as num?)?.toInt();
      if (path.isEmpty || t == null) return null;
      return RadarFrame(
        time: DateTime.fromMillisecondsSinceEpoch(t),
        path: path,
        forecast: raw['f'] == true,
      );
    } catch (_) {
      return null;
    }
  }
}

/// 雷达时间轴：过去 2 小时实况 + 可用的未来 1 小时短临预报帧。
/// “现在及以后”的展示区间 = frames.sublist(nowIndex)。
class RadarTimeline {
  const RadarTimeline({
    required this.host,
    required this.frames,
    required this.updatedAt,
    required this.generatedAt,
  });

  final String host;
  final List<RadarFrame> frames;
  final DateTime updatedAt;
  final DateTime generatedAt;

  bool get hasForecast => frames.any((f) => f.forecast);

  /// 瓦片原生支持的最大缩放级别（RainViewer 只有 7 级，LibreWXR 可到 12 级）。
  int get nativeZoom => host.contains('librewxr') ? 12 : 7;

  /// 最新一帧实况（没有实况帧时取最接近现在的帧）。
  int get nowIndex {
    if (frames.isEmpty) return 0;
    for (var i = frames.length - 1; i >= 0; i--) {
      if (!frames[i].forecast) return i;
    }
    return nearestIndex(DateTime.now());
  }

  /// 最接近给定时刻的帧下标（距离相同取较早的一帧）。
  int nearestIndex(DateTime t) {
    if (frames.isEmpty) return 0;
    var best = 0;
    var bestDiff = frames[0].time.difference(t).inMilliseconds.abs();
    for (var i = 1; i < frames.length; i++) {
      final d = frames[i].time.difference(t).inMilliseconds.abs();
      if (d < bestDiff) {
        best = i;
        bestDiff = d;
      }
    }
    return best;
  }

  String tileTemplate(RadarFrame f) =>
      '$host${f.path}/256/{z}/{x}/{y}/2/1_1.png';

  Map<String, dynamic> toJson() => {
        'host': host,
        'at': updatedAt.millisecondsSinceEpoch,
        'gen': generatedAt.millisecondsSinceEpoch,
        'frames': [for (final f in frames) f.toJson()],
      };

  static RadarTimeline? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    try {
      final host = raw['host']?.toString() ?? '';
      if (host.isEmpty) return null;
      final frames = <RadarFrame>[];
      for (final f in (raw['frames'] as List?) ?? const []) {
        final parsed = RadarFrame.fromJson(f);
        if (parsed != null) frames.add(parsed);
      }
      if (frames.isEmpty) return null;
      frames.sort((a, b) => a.time.compareTo(b.time));
      return RadarTimeline(
        host: host,
        frames: frames,
        updatedAt: DateTime.fromMillisecondsSinceEpoch(
          (raw['at'] as num?)?.toInt() ?? 0,
        ),
        generatedAt: DateTime.fromMillisecondsSinceEpoch(
          (raw['gen'] as num?)?.toInt() ?? 0,
        ),
      );
    } catch (_) {
      return null;
    }
  }
}

/// 降水雷达数据源：优先 LibreWXR（过去 2 小时实况 + 未来 1 小时预报帧），
/// 失败时退回 RainViewer（仅过去 2 小时实况，无未来帧）。
/// 5 分钟内存/本地缓存；弱网快速失败，旧缓存兜底。
class RadarService {
  static final RadarService instance = RadarService._();
  RadarService._();

  static const List<String> _apis = [
    'https://api.librewxr.net/public/weather-maps.json',
    'https://api.rainviewer.com/public/weather-maps.json',
  ];
  static const String _cacheKey = 'rb.radar.timeline.v2';
  static const Duration _maxAge = Duration(minutes: 5);

  RadarTimeline? _mem;

  /// 读取缓存的时间轴（不联网）。
  Future<RadarTimeline?> peek() async {
    if (_mem != null) return _mem;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_cacheKey);
      if (raw == null) return null;
      final t = RadarTimeline.fromJson(jsonDecode(raw));
      if (t != null) _mem = t;
      return t;
    } catch (_) {
      return null;
    }
  }

  /// 拉取/刷新雷达时间轴；失败时返回旧缓存。
  Future<RadarTimeline?> load({bool force = false}) async {
    final cached = await peek();
    if (!force &&
        cached != null &&
        DateTime.now().difference(cached.updatedAt) < _maxAge) {
      return cached;
    }
    for (final api in _apis) {
      final timeline = await _fetch(api);
      if (timeline == null) continue;
      _mem = timeline;
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_cacheKey, jsonEncode(timeline.toJson()));
      } catch (_) {}
      return timeline;
    }
    // 弱网/离线：旧缓存兜底
    return cached;
  }

  Future<RadarTimeline?> _fetch(String api) async {
    try {
      final resp = await http.get(Uri.parse(api)).timeout(const Duration(seconds: 6));
      if (resp.statusCode != 200) return null;
      final body = jsonDecode(resp.body) as Map<String, dynamic>;
      final host = (body['host'] ?? '').toString();
      if (host.isEmpty) return null;
      final radar = body['radar'];
      final frames = <RadarFrame>[];
      if (radar is Map) {
        void addFrames(dynamic list, bool forecast) {
          if (list is! List) return;
          for (final item in list) {
            if (item is! Map) continue;
            final t = (item['time'] as num?)?.toInt();
            final path = item['path']?.toString() ?? '';
            if (t == null || path.isEmpty) continue;
            frames.add(RadarFrame(
              time: DateTime.fromMillisecondsSinceEpoch(t * 1000),
              path: path,
              forecast: forecast,
            ));
          }
        }

        addFrames(radar['past'], false);
        addFrames(radar['nowcast'], true);
      }
      if (frames.isEmpty) return null;
      frames.sort((a, b) => a.time.compareTo(b.time));
      final genSec = (body['generated'] as num?)?.toInt() ?? 0;
      return RadarTimeline(
        host: host,
        frames: frames,
        updatedAt: DateTime.now(),
        generatedAt: genSec > 0
            ? DateTime.fromMillisecondsSinceEpoch(genSec * 1000)
            : DateTime.now(),
      );
    } catch (_) {
      return null;
    }
  }
}
