// 性能基准：dart run tool/perf_bench.dart
// 复现本次架构优化涉及的三条热路径耗时（旧策略 vs 新策略）。
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:latlong2/latlong.dart';
import 'package:roadbook/models/track_models.dart';
import 'package:roadbook/utils/map_nav.dart';

/// 生成约 60 km、每 300–990 m 出现一次 45°–90° 拐弯的折线（每 10 m 一个点）。
List<TrackPoint> _routeTrack() {
  final rnd = math.Random(42);
  const mPerLat = 111194.9;
  final mPerLng = mPerLat * math.cos(30.5 * math.pi / 180);
  var x = 0.0, y = 0.0;
  var heading = rnd.nextDouble() * math.pi * 2;
  final pts = <TrackPoint>[];
  const step = 10.0;
  while (pts.length < 6000) {
    final leg = 30 + rnd.nextInt(70);
    for (var i = 0; i < leg && pts.length < 6000; i++) {
      pts.add(TrackPoint(lat: 30.5 + y / mPerLat, lng: 114.4 + x / mPerLng, ele: 100));
      x += math.sin(heading) * step;
      y += math.cos(heading) * step;
    }
    final turn = (45 + rnd.nextDouble() * 45) * math.pi / 180;
    heading += rnd.nextBool() ? turn : -turn;
  }
  return pts;
}

String _row(String name, double beforeMs, double afterMs, [String extra = '']) {
  final x = afterMs <= 0 ? double.infinity : beforeMs / afterMs;
  return '${name.padRight(26)} before=${beforeMs.toStringAsFixed(1).padLeft(8)} ms  '
      'after=${afterMs.toStringAsFixed(1).padLeft(8)} ms  x${x.toStringAsFixed(1).padLeft(5)}  $extra';
}

void benchTurnHint() {
  final pts = _routeTrack();
  const fixes = 600; // 模拟 600 次定位（1 秒 1 次、每次前进 1.5 m）
  const speed = 1.5;

  var sw = Stopwatch()..start();
  var hits = 0;
  for (var i = 0; i < fixes; i++) {
    if (nextTurnHint(pts, i * speed) != null) hits++;
  }
  sw.stop();
  final oldHintMs = sw.elapsedMicroseconds / 1000;

  final cache = TurnHintCache();
  sw = Stopwatch()..start();
  var hitsNew = 0;
  for (var i = 0; i < fixes; i++) {
    if (cache.hintAt(pts, i * speed) != null) hitsNew++;
  }
  sw.stop();
  print(_row('TurnHint (600 fixes)', oldHintMs, sw.elapsedMicroseconds / 1000,
      'hits=$hits/$hitsNew computes=${cache.hintComputations}'));

  sw = Stopwatch()..start();
  for (var i = 0; i < fixes; i++) {
    turnAlertKey(pts, i * speed);
  }
  sw.stop();
  final oldAlertMs = sw.elapsedMicroseconds / 1000;

  final alertCache = TurnHintCache();
  sw = Stopwatch()..start();
  for (var i = 0; i < fixes; i++) {
    alertCache.alertKeyAt(pts, i * speed);
  }
  sw.stop();
  print(_row('TurnAlert (600 fixes)', oldAlertMs, sw.elapsedMicroseconds / 1000,
      'computes=${alertCache.alertComputations}'));
}

void benchLatPaths() {
  const trackCount = 40;
  const pointsPerTrack = 3000;
  final tracks = [
    for (var t = 0; t < trackCount; t++)
      [
        for (var i = 0; i < pointsPerTrack; i++)
          TrackPoint(lat: 30.5 + t * 0.01 + i * 1e-5, lng: 114.4 + i * 1e-5),
      ],
  ];
  List<List<LatLng>> convert(List<List<TrackPoint>> paths) => [
        for (final seg in paths) [for (final p in seg) LatLng(p.lat, p.lng)],
      ];

  // 旧：折线分 20 批到达，每批都把所有已到轨迹重新转换
  final sw = Stopwatch()..start();
  var convertedBefore = 0;
  for (var batch = 1; batch <= 20; batch++) {
    final arrived = (batch * trackCount / 20).round();
    for (var t = 0; t < arrived; t++) {
      convert([tracks[t]]);
      convertedBefore++;
    }
  }
  sw.stop();
  final beforeMs = sw.elapsedMicroseconds / 1000;

  // 新：按 paths 列表实例缓存（与 NearbyMapPage 一致：各批次复用同一 paths 列表实例）
  final pathLists = [for (final t in tracks) [t]];
  final memo = Expando<List<List<LatLng>>>('bench');
  var convertedAfter = 0;
  final sw2 = Stopwatch()..start();
  for (var batch = 1; batch <= 20; batch++) {
    final arrived = (batch * trackCount / 20).round();
    for (var t = 0; t < arrived; t++) {
      final paths = pathLists[t];
      var lat = memo[paths];
      if (lat == null) {
        lat = convert(paths);
        memo[paths] = lat;
        convertedAfter++;
      }
    }
  }
  sw2.stop();
  print(_row('RouteLatPaths (20 batches)', beforeMs, sw2.elapsedMicroseconds / 1000,
      'converted=$convertedBefore/$convertedAfter tracks'));
}

Future<void> benchDetailIndex(Directory dir) async {
  const n = 300;
  // 旧：每次保存 读 index.json → jsonDecode → 改列表 → jsonEncode → 写回
  final oldFile = File('${dir.path}${Platform.pathSeparator}index_old.json');
  await oldFile.writeAsString('[]', flush: true);
  var sw = Stopwatch()..start();
  for (var i = 0; i < n; i++) {
    var list = <String>[];
    if (await oldFile.exists()) {
      final decoded = jsonDecode(await oldFile.readAsString());
      if (decoded is List) list = decoded.map((e) => e.toString()).toList();
    }
    final href = '/track/t-$i.htm';
    list.remove(href);
    list.add(href);
    await oldFile.writeAsString(jsonEncode(list), flush: true);
  }
  sw.stop();
  final beforeMs = sw.elapsedMicroseconds / 1000;

  // 新：内存有序集 + 合并落盘（与 DetailCache._scheduleIndexFlush 相同策略）
  final known = <String>{};
  var chain = Future<void>.value();
  var queued = false;
  var flushes = 0;
  final newFile = File('${dir.path}${Platform.pathSeparator}index_new.json');
  Future<void> flush() async {
    flushes++;
    final tmp = File('${newFile.path}.tmp');
    await tmp.writeAsString(jsonEncode(known.toList()), flush: true);
    await tmp.rename(newFile.path);
  }

  sw = Stopwatch()..start();
  for (var i = 0; i < n; i++) {
    final href = '/track/t-$i.htm';
    known.remove(href);
    known.add(href);
    if (!queued) {
      queued = true;
      chain = chain.then((_) {
        queued = false;
        return flush();
      });
    }
    await Future<void>.delayed(Duration.zero);
  }
  await chain;
  sw.stop();
  print(_row('DetailIndex (300 saves)', beforeMs, sw.elapsedMicroseconds / 1000,
      'disk flushes: 300 -> $flushes'));
}

Future<void> main() async {
  benchTurnHint();
  benchLatPaths();
  final dir = Directory.systemTemp.createTempSync('rb_bench_');
  try {
    await benchDetailIndex(dir);
  } finally {
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  }
}