import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:path_provider/path_provider.dart';

import '../models/track_models.dart';
import '../utils/geo.dart';

/// 一条等高线（坐标已转为 GCJ-02，可直接叠加在高德底图上）。
class ContourLine {
  const ContourLine({
    required this.points,
    required this.elevation,
    required this.isIndex,
  });

  final List<LatLng> points;

  /// 海拔（米）。
  final int elevation;

  /// 计曲线（每 5 条加粗一条）。
  final bool isIndex;
}

class ContourResult {
  const ContourResult({required this.lines, required this.failed});

  final List<ContourLine> lines;

  /// 瓦片下载/解析失败（离线且未缓存时）。
  final bool failed;

  static const ContourResult empty = ContourResult(lines: [], failed: false);
  static const ContourResult failure = ContourResult(lines: [], failed: true);
}

/// 本地等高线生成：拉取开源 Terrarium 高程瓦片（WGS-84），
/// 用 Marching Squares 提取等高线，再转成 GCJ-02 叠加到高德底图上。
///
/// 高程瓦片落盘缓存，去过的山区之后离线也能继续显示等高线。
class ContourService {
  ContourService._();

  static const String _tileBase =
      'https://s3.amazonaws.com/elevation-tiles-prod/terrarium';
  static const int _tileSize = 256;
  static const int _maxMemTiles = 36;
  static const int _maxResultCache = 8;

  static final LinkedHashMap<String, Float32List> _memTiles =
      LinkedHashMap<String, Float32List>();
  static final Map<String, Future<Float32List?>> _inflight = {};
  static final Map<String, ContourResult> _resultCache = {};
  static final Map<String, Future<ContourResult>> _resultInflight = {};

  static String? _root;

  static Future<String?> _ensureRoot() async {
    if (_root != null) return _root;
    try {
      final base = await getApplicationSupportDirectory();
      _root = '${base.path}${Platform.pathSeparator}contour_tiles';
      return _root;
    } catch (_) {
      return null;
    }
  }

  /// 按当前视口范围生成等高线。
  /// 视口坐标使用 GCJ-02（与地图一致），内部自动换算 WGS-84 取高程。
  static Future<ContourResult> load({
    required double south,
    required double north,
    required double west,
    required double east,
    required double zoom,
    bool allowNetwork = true,
  }) async {
    // 缩放太远时等高线会糊成一片，直接不显示
    if (zoom < 10) return ContourResult.empty;

    // 四角 GCJ → WGS，取包围盒
    final c1 = gcj02ToWgs84(south, west);
    final c2 = gcj02ToWgs84(north, east);
    final c3 = gcj02ToWgs84(south, east);
    final c4 = gcj02ToWgs84(north, west);
    var minLat = math.min(math.min(c1.latitude, c2.latitude), math.min(c3.latitude, c4.latitude));
    var maxLat = math.max(math.max(c1.latitude, c2.latitude), math.max(c3.latitude, c4.latitude));
    var minLng = math.min(math.min(c1.longitude, c2.longitude), math.min(c3.longitude, c4.longitude));
    var maxLng = math.max(math.max(c1.longitude, c2.longitude), math.max(c3.longitude, c4.longitude));
    // 外扩一点，拖动时不必立刻重算
    final latPad = (maxLat - minLat) * 0.10 + 0.0004;
    final lngPad = (maxLng - minLng) * 0.10 + 0.0004;
    minLat -= latPad;
    maxLat += latPad;
    minLng -= lngPad;
    maxLng += lngPad;

    final zt = (zoom.round() - 1).clamp(10, 14);
    final interval = zoom >= 14.5 ? 20 : (zoom >= 12.5 ? 50 : 100);
    final n = 1 << zt;

    var x1 = _lngToTileX(minLng, n).clamp(0, n - 1);
    var x2 = _lngToTileX(maxLng, n).clamp(0, n - 1);
    var y1 = _latToTileY(maxLat, n).clamp(0, n - 1);
    var y2 = _latToTileY(minLat, n).clamp(0, n - 1);
    // 最多 3×3 块，避免低缩放时瓦片爆炸
    if (x2 - x1 > 2) {
      final mid = (x1 + x2) >> 1;
      x1 = (mid - 1).clamp(0, n - 1);
      x2 = (mid + 1).clamp(0, n - 1);
    }
    if (y2 - y1 > 2) {
      final mid = (y1 + y2) >> 1;
      y1 = (mid - 1).clamp(0, n - 1);
      y2 = (mid + 1).clamp(0, n - 1);
    }

    final key = '${zt}_${x1}_${y1}_${x2}_${y2}_$interval';
    final cached = _resultCache[key];
    if (cached != null) return cached;
    final pending = _resultInflight[key];
    if (pending != null) return pending;

    final task = _build(key, zt, x1, y1, x2, y2, interval, n, allowNetwork);
    _resultInflight[key] = task;
    try {
      final r = await task;
      if (!r.failed) {
        _resultCache[key] = r;
        if (_resultCache.length > _maxResultCache) {
          _resultCache.remove(_resultCache.keys.first);
        }
      }
      return r;
    } finally {
      _resultInflight.remove(key);
    }
  }

  static Future<ContourResult> _build(
    String key,
    int zt,
    int x1,
    int y1,
    int x2,
    int y2,
    int interval,
    int n,
    bool allowNetwork,
  ) async {
    final cols = x2 - x1 + 1;
    final rows = y2 - y1 + 1;
    final tiles = <({int tx, int ty})>[
      for (var ty = y1; ty <= y2; ty++)
        for (var tx = x1; tx <= x2; tx++) (tx: tx, ty: ty),
    ];
    // 限制并发为 3：弱网/模拟器下同时开 9 条连接容易超时，分批更稳
    final grids = List<Float32List?>.filled(tiles.length, null);
    var next = 0;
    Future<void> worker() async {
      while (true) {
        final i = next++;
        if (i >= tiles.length) return;
        final t = tiles[i];
        grids[i] = await _loadTile(zt, t.tx, t.ty, allowNetwork: allowNetwork);
      }
    }

    await Future.wait([for (var i = 0; i < 3; i++) worker()]);
    if (grids.any((g) => g == null)) return ContourResult.failure;

    final width = cols * _tileSize;
    final height = rows * _tileSize;
    final merged = Float32List(width * height);
    for (var i = 0; i < tiles.length; i++) {
      final tile = grids[i]!;
      final tx = tiles[i].tx - x1;
      final ty = tiles[i].ty - y1;
      for (var row = 0; row < _tileSize; row++) {
        final dst = (ty * _tileSize + row) * width + tx * _tileSize;
        final src = row * _tileSize;
        merged.setRange(dst, dst + _tileSize, tile, src);
      }
    }

    final originX = x1 * _tileSize;
    final originY = y1 * _tileSize;
    final worldPx = n * _tileSize;
    try {
      final lines = await Isolate.run(
        () => _computeContours(merged, width, height, originX, originY, worldPx, interval),
      );
      return ContourResult(lines: lines, failed: false);
    } catch (_) {
      return ContourResult.failure;
    }
  }

  // ---------------------------------------------------------------- 高程瓦片

  static Future<Float32List?> _loadTile(
    int z,
    int x,
    int y, {
    bool allowNetwork = true,
  }) {
    final key = '$z/$x/$y';
    final mem = _memTiles.remove(key);
    if (mem != null) {
      _memTiles[key] = mem; // LRU 最近使用
      return Future.value(mem);
    }
    final running = _inflight[key];
    if (running != null) return running;
    final task = _fetchTile(z, x, y, key, allowNetwork: allowNetwork);
    _inflight[key] = task;
    task.whenComplete(() => _inflight.remove(key));
    return task;
  }

  static Future<Float32List?> _fetchTile(
    int z,
    int x,
    int y,
    String key, {
    bool allowNetwork = true,
  }) async {
    Uint8List? bytes = await _readDisk(key);
    if (bytes == null && allowNetwork) {
      // 弱网/跨境链路偶发单次超时：自动重试一次再放弃
      for (var attempt = 0; attempt < 2 && bytes == null; attempt++) {
        try {
          final resp = await http
              .get(
                Uri.parse('$_tileBase/$z/$x/$y.png'),
                headers: const {'User-Agent': 'RoadBook/1.0'},
              )
              .timeout(const Duration(seconds: 8));
          if (resp.statusCode == 200 && resp.bodyBytes.isNotEmpty) {
            bytes = resp.bodyBytes;
            unawaited(_writeDisk(key, bytes));
          }
        } catch (_) {}
        if (bytes == null) await Future<void>.delayed(const Duration(milliseconds: 250));
      }
    }
    if (bytes == null) return null;
    try {
      final grid = await _decodeTerrarium(bytes);
      if (grid == null) return null;
      _memTiles[key] = grid;
      if (_memTiles.length > _maxMemTiles) {
        _memTiles.remove(_memTiles.keys.first);
      }
      return grid;
    } catch (_) {
      return null;
    }
  }

  static Future<Uint8List?> _readDisk(String key) async {
    try {
      final root = await _ensureRoot();
      if (root == null) return null;
      final f = File('$root${Platform.pathSeparator}$key.png');
      if (!await f.exists()) return null;
      return await f.readAsBytes();
    } catch (_) {
      return null;
    }
  }

  static Future<void> _writeDisk(String key, Uint8List bytes) async {
    try {
      final root = await _ensureRoot();
      if (root == null) return;
      final f = File('$root${Platform.pathSeparator}$key.png');
      await f.parent.create(recursive: true);
      await f.writeAsBytes(bytes, flush: false);
    } catch (_) {}
  }

  /// Terrarium 编码：elevation = R*256 + G + B/256 - 32768。
  static Future<Float32List?> _decodeTerrarium(Uint8List bytes) async {
    final codec = await ui.instantiateImageCodec(bytes);
    try {
      final frame = await codec.getNextFrame();
      final image = frame.image;
      final w = image.width;
      final h = image.height;
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      image.dispose();
      if (data == null || w != _tileSize || h != _tileSize) return null;
      final rgba = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      final out = Float32List(w * h);
      for (var i = 0; i < out.length; i++) {
        final p = i * 4;
        out[i] = rgba[p] * 256.0 + rgba[p + 1] + rgba[p + 2] / 256.0 - 32768.0;
      }
      return out;
    } finally {
      codec.dispose();
    }
  }

  static int _lngToTileX(double lng, int n) =>
      ((lng + 180.0) / 360.0 * n).floor();

  static int _latToTileY(double lat, int n) {
    final rad = lat * math.pi / 180.0;
    final y = (1.0 - math.log(math.tan(rad) + 1.0 / math.cos(rad)) / math.pi) /
        2.0 *
        n;
    return y.floor();
  }

  // ---------------------------------------------------------------- 点位海拔 / 离线预取

  /// 取某个坐标（GCJ-02）的海拔（米）；优先读已缓存高程瓦片，离线无缓存返回 null。
  /// [allowNetwork] 为 false 时只读本地缓存，不发起网络请求（无网时秒返回）。
  static Future<double?> elevationAt(
    double lat,
    double lng, {
    bool allowNetwork = true,
  }) async {
    try {
      final w = gcj02ToWgs84(lat, lng);
      const z = 13;
      final n = 1 << z;
      final x = _lngToTileX(w.longitude, n).clamp(0, n - 1);
      final y = _latToTileY(w.latitude, n).clamp(0, n - 1);
      Float32List? grid;
      if (allowNetwork) {
        grid = await _loadTile(z, x, y);
      } else {
        final bytes = await _readDisk('$z/$x/$y');
        if (bytes != null) grid = await _decodeTerrarium(bytes);
      }
      if (grid == null) return null;
      final fx = (w.longitude + 180.0) / 360.0 * n * _tileSize;
      final fy = (1.0 -
              math.log(math.tan(w.latitude * math.pi / 180.0) +
                      1.0 / math.cos(w.latitude * math.pi / 180.0)) /
                  math.pi) /
          2.0 *
          n *
          _tileSize;
      final px = (fx - x * _tileSize).floor().clamp(0, _tileSize - 1);
      final py = (fy - y * _tileSize).floor().clamp(0, _tileSize - 1);
      final ele = grid[py * _tileSize + px];
      if (!ele.isFinite || ele < -12000) return null;
      return ele;
    } catch (_) {
      return null;
    }
  }

  /// 离线包预取：按轨迹范围抓取 10~14 级高程瓦片（等高线离线可用）。
  static Future<({int ok, int total})> prefetchForPoints(
    List<TrackPoint> points, {
    void Function(int done, int total)? onProgress,
  }) async {
    final tiles = _tilesForPoints(points);
    if (tiles.isEmpty) return (ok: 0, total: 0);
    var next = 0;
    var done = 0;
    var ok = 0;

    Future<void> worker() async {
      while (true) {
        final i = next++;
        if (i >= tiles.length) return;
        final t = tiles[i];
        final key = '${t.$3}/${t.$1}/${t.$2}';
        if (await _readDisk(key) != null) {
          ok++;
        } else {
          for (var attempt = 0; attempt < 2; attempt++) {
            try {
              final resp = await http
                  .get(
                    Uri.parse('$_tileBase/${t.$3}/${t.$1}/${t.$2}.png'),
                    headers: const {'User-Agent': 'RoadBook/1.0'},
                  )
                  .timeout(const Duration(seconds: 8));
              if (resp.statusCode == 200 && resp.bodyBytes.isNotEmpty) {
                await _writeDisk(key, resp.bodyBytes);
                ok++;
                break;
              }
            } catch (_) {}
            await Future<void>.delayed(const Duration(milliseconds: 250));
          }
        }
        done++;
        onProgress?.call(done, tiles.length);
      }
    }

    await Future.wait([for (var i = 0; i < 3; i++) worker()]);
    return (ok: ok, total: tiles.length);
  }

  static List<(int x, int y, int z)> _tilesForPoints(List<TrackPoint> points) {
    if (points.isEmpty) return const [];
    var minLat = 90.0, maxLat = -90.0, minLng = 180.0, maxLng = -180.0;
    final wgs = <LatLng>[];
    for (final p in points) {
      if (p.lat.isNaN || p.lng.isNaN) continue;
      final w = gcj02ToWgs84(p.lat, p.lng);
      wgs.add(w);
      if (w.latitude < minLat) minLat = w.latitude;
      if (w.latitude > maxLat) maxLat = w.latitude;
      if (w.longitude < minLng) minLng = w.longitude;
      if (w.longitude > maxLng) maxLng = w.longitude;
    }
    if (wgs.isEmpty) return const [];
    final latPad = (maxLat - minLat) * 0.10 + 0.002;
    final lngPad = (maxLng - minLng) * 0.10 + 0.002;
    minLat = (minLat - latPad).clamp(-85.0, 85.0);
    maxLat = (maxLat + latPad).clamp(-85.0, 85.0);
    minLng = (minLng - lngPad).clamp(-180.0, 180.0);
    maxLng = (maxLng + lngPad).clamp(-180.0, 180.0);

    const maxTiles = 260;
    final out = <(int x, int y, int z)>[];
    final seen = <String>{};
    void add(int x, int y, int z) {
      if (out.length >= maxTiles) return;
      if (seen.add('$z/$x/$y')) out.add((x, y, z));
    }

    // 低层级直接覆盖轨迹包围盒
    for (final z in const [10, 11, 12]) {
      final n = 1 << z;
      final x1 = _lngToTileX(minLng, n).clamp(0, n - 1);
      final x2 = _lngToTileX(maxLng, n).clamp(0, n - 1);
      final y1 = _latToTileY(maxLat, n).clamp(0, n - 1);
      final y2 = _latToTileY(minLat, n).clamp(0, n - 1);
      if ((x2 - x1 + 1) * (y2 - y1 + 1) > 64) continue;
      for (var x = x1; x <= x2; x++) {
        for (var y = y1; y <= y2; y++) {
          add(x, y, z);
        }
      }
    }

    // 13/14 级：沿轨迹走廊 + 3×3 邻格，离线放大也有等高线
    for (final z in const [13, 14]) {
      final n = 1 << z;
      final base = <(int, int)>[];
      final baseSeen = <String>{};
      for (final w in wgs) {
        final x = _lngToTileX(w.longitude, n).clamp(0, n - 1);
        final y = _latToTileY(w.latitude, n).clamp(0, n - 1);
        if (baseSeen.add('$x/$y')) base.add((x, y));
      }
      if (base.isEmpty) continue;
      final levelCap = math.min(110, maxTiles - out.length);
      if (levelCap <= 0) break;
      var picked = base;
      if (base.length > levelCap) {
        picked = [
          for (var i = 0; i < levelCap; i++)
            base[(i * (base.length - 1) / (levelCap - 1)).round()],
        ];
      }
      final startLen = out.length;
      for (final b in picked) {
        add(b.$1, b.$2, z);
      }
      for (final off in const [(-1, -1), (1, -1), (-1, 1), (1, 1), (-1, 0), (1, 0), (0, -1), (0, 1)]) {
        for (final b in picked) {
          if (out.length - startLen >= levelCap) break;
          final nx = b.$1 + off.$1;
          final ny = b.$2 + off.$2;
          if (nx < 0 || ny < 0 || nx >= n || ny >= n) continue;
          add(nx, ny, z);
        }
      }
    }
    return out;
  }

  /// 解码后的高程瓦片网格（256×256，米），山体阴影复用同一份内存 / 磁盘缓存。
  static Future<Float32List?> elevationTile(
    int z,
    int x,
    int y, {
    bool allowNetwork = true,
  }) => _loadTile(z, x, y, allowNetwork: allowNetwork);

  /// 瓦片缓存根目录：山体阴影瓦片存放在其 `hillshade/` 子目录，随等高线缓存一起统计与清理。
  static Future<String?> tileCacheRoot() => _ensureRoot();

  /// 等高线瓦片缓存统计（设置页展示）。
  static Future<({int files, int bytes})> stats() async {
    try {
      final root = await _ensureRoot();
      if (root == null) return (files: 0, bytes: 0);
      final dir = Directory(root);
      if (!await dir.exists()) return (files: 0, bytes: 0);
      var files = 0;
      var bytes = 0;
      for (final e in dir.listSync(recursive: true)) {
        if (e is! File) continue;
        try {
          bytes += e.statSync().size;
          files++;
        } catch (_) {}
      }
      return (files: files, bytes: bytes);
    } catch (_) {
      return (files: 0, bytes: 0);
    }
  }

  /// 统计扫描用目录路径（设置页在后台 Isolate 中统一扫描）。
  static Future<String?> statsDirPath() => _ensureRoot();

  /// 清空等高线瓦片缓存。
  static Future<void> clear() async {
    try {
      final root = await _ensureRoot();
      if (root != null) {
        final dir = Directory(root);
        if (await dir.exists()) await dir.delete(recursive: true);
      }
    } catch (_) {}
    _memTiles.clear();
    _resultCache.clear();
  }
}

// ---------------------------------------------------------------- 等高线计算

/// 在后台 Isolate 中执行：Marching Squares + 折线拼接 + 抽稀 + 转 GCJ-02。
List<ContourLine> _computeContours(
  Float32List grid,
  int w,
  int h,
  int originPxX,
  int originPxY,
  int worldPx,
  int interval,
) {
  var minEle = double.infinity;
  var maxEle = -double.infinity;
  for (var i = 0; i < grid.length; i++) {
    final v = grid[i];
    if (!v.isFinite || v < -12000) continue;
    if (v < minEle) minEle = v;
    if (v > maxEle) maxEle = v;
  }
  if (!minEle.isFinite || !maxEle.isFinite || maxEle - minEle < 1) {
    return const [];
  }

  final firstLevel = (minEle / interval).ceil() * interval;
  final lastLevel = (maxEle / interval).floor() * interval;
  final levelCount = ((lastLevel - firstLevel) ~/ interval) + 1;
  if (levelCount <= 0) return const [];
  // 极端高程范围保护：最多 80 条层级
  final step = levelCount > 80 ? ((levelCount / 80).ceil() * interval) : interval;

  final out = <ContourLine>[];
  for (var level = firstLevel; level <= lastLevel; level += step) {
    final segs = _marchingSquares(grid, w, h, level.toDouble());
    if (segs.isEmpty) continue;
    final chains = _joinSegments(segs);
    final isIndex = level % (step * 5) == 0;
    for (final chain in chains) {
      if (chain.length < 4) continue; // 至少 2 个点
      final simplified = _simplify(chain, 0.5);
      if (simplified.length < 4) continue;
      final pts = <LatLng>[];
      for (var i = 0; i < simplified.length; i += 2) {
        final gx = originPxX + simplified[i];
        final gy = originPxY + simplified[i + 1];
        final lngW = gx / worldPx * 360.0 - 180.0;
        final latW = (2.0 * math.atan(math.exp(math.pi * (1.0 - 2.0 * gy / worldPx))) -
                math.pi / 2.0) *
            180.0 /
            math.pi;
        final gcj = wgs84ToGcj02(latW, lngW);
        pts.add(LatLng(gcj.latitude, gcj.longitude));
      }
      if (pts.length >= 2) {
        out.add(ContourLine(points: pts, elevation: level, isIndex: isIndex));
      }
    }
  }
  return out;
}

/// 返回扁平的线段列表：[x0,y0,x1,y1, x0,y0,x1,y1, ...]（网格像素坐标）。
List<double> _marchingSquares(Float32List grid, int w, int h, double level) {
  final segs = <double>[];
  final lastX = w - 1;
  final lastY = h - 1;
  final edgePts = <int, (double, double)>{};
  for (var y = 0; y < lastY; y++) {
    final row = y * w;
    final nextRow = row + w;
    for (var x = 0; x < lastX; x++) {
      final tl = grid[row + x];
      final tr = grid[row + x + 1];
      final br = grid[nextRow + x + 1];
      final bl = grid[nextRow + x];
      final tlHigh = tl >= level;
      final trHigh = tr >= level;
      final brHigh = br >= level;
      final blHigh = bl >= level;
      final count = (tlHigh ? 1 : 0) + (trHigh ? 1 : 0) + (brHigh ? 1 : 0) + (blHigh ? 1 : 0);
      if (count == 0 || count == 4) continue;

      // 四条边上的交点：0 上、1 右、2 下、3 左
      edgePts.clear();
      if (tlHigh != trHigh) {
        final t = (level - tl) / (tr - tl);
        edgePts[0] = (x + t, y.toDouble());
      }
      if (trHigh != brHigh) {
        final t = (level - tr) / (br - tr);
        edgePts[1] = (x + 1.0, y + t);
      }
      if (blHigh != brHigh) {
        final t = (level - bl) / (br - bl);
        edgePts[2] = (x + t, y + 1.0);
      }
      if (tlHigh != blHigh) {
        final t = (level - tl) / (bl - tl);
        edgePts[3] = (x.toDouble(), y + t);
      }

      void addSeg(int a, int b) {
        final p = edgePts[a];
        final q = edgePts[b];
        if (p == null || q == null) return;
        segs
          ..add(p.$1)
          ..add(p.$2)
          ..add(q.$1)
          ..add(q.$2);
      }

      if (edgePts.length == 2) {
        final keys = edgePts.keys.toList();
        addSeg(keys[0], keys[1]);
      } else if (edgePts.length == 4) {
        // 鞍点：用中心均值决定连接方式
        final centerHigh = (tl + tr + br + bl) / 4.0 >= level;
        final tlBrSame = tlHigh == brHigh;
        if (tlBrSame) {
          if (centerHigh) {
            addSeg(0, 1); // 围住 tr
            addSeg(2, 3); // 围住 bl
          } else {
            addSeg(0, 3); // 围住 tl
            addSeg(1, 2); // 围住 br
          }
        } else {
          if (centerHigh) {
            addSeg(0, 3);
            addSeg(1, 2);
          } else {
            addSeg(0, 1);
            addSeg(2, 3);
          }
        }
      }
    }
  }
  return segs;
}

/// 把散线段按端点拼成连续折线，减少 Polyline 数量。
List<List<double>> _joinSegments(List<double> segs) {
  final n = segs.length ~/ 4;
  if (n == 0) return const [];
  int keyOf(double x, double y) {
    final xq = (x * 64).round();
    final yq = (y * 64).round();
    return (xq << 22) | yq;
  }

  // 每个端点 key → 该端点所属线段编号
  final ends = <int, List<int>>{};
  for (var i = 0; i < n; i++) {
    final p = i * 4;
    ends.putIfAbsent(keyOf(segs[p], segs[p + 1]), () => []).add(i);
    ends.putIfAbsent(keyOf(segs[p + 2], segs[p + 3]), () => []).add(i);
  }
  final used = List<bool>.filled(n, false);

  int? nextSeg(int key, int exclude) {
    final list = ends[key];
    if (list == null) return null;
    for (final i in list) {
      if (i != exclude && !used[i]) return i;
    }
    return null;
  }

  final chains = <List<double>>[];
  for (var i = 0; i < n; i++) {
    if (used[i]) continue;
    used[i] = true;
    final p = i * 4;
    final chain = <double>[segs[p], segs[p + 1], segs[p + 2], segs[p + 3]];

    // 向前延伸
    var guard = 0;
    while (guard++ < n) {
      final last = chain.length;
      final ex = chain[last - 2];
      final ey = chain[last - 1];
      final next = nextSeg(keyOf(ex, ey), -1);
      if (next == null) break;
      used[next] = true;
      final q = next * 4;
      // 取线段的另一端
      final sameStart = keyOf(segs[q], segs[q + 1]) == keyOf(ex, ey);
      if (sameStart) {
        chain
          ..add(segs[q + 2])
          ..add(segs[q + 3]);
      } else {
        chain
          ..add(segs[q])
          ..add(segs[q + 1]);
      }
    }
    // 向后延伸
    guard = 0;
    while (guard++ < n) {
      final sx = chain[0];
      final sy = chain[1];
      final prev = nextSeg(keyOf(sx, sy), -1);
      if (prev == null) break;
      used[prev] = true;
      final q = prev * 4;
      final sameStart = keyOf(segs[q], segs[q + 1]) == keyOf(sx, sy);
      if (sameStart) {
        chain.insert(0, segs[q + 2]);
        chain.insert(1, segs[q + 3]);
      } else {
        chain.insert(0, segs[q]);
        chain.insert(1, segs[q + 1]);
      }
    }
    chains.add(chain);
  }
  return chains;
}

/// Ramer-Douglas-Peucker 抽稀（扁平坐标数组）。
List<double> _simplify(List<double> pts, double tolerance) {
  final n = pts.length ~/ 2;
  if (n <= 2) return pts;
  final keep = List<bool>.filled(n, false);
  keep[0] = true;
  keep[n - 1] = true;
  final tol2 = tolerance * tolerance;

  void recurse(int start, int end) {
    if (end - start <= 1) return;
    final ax = pts[start * 2];
    final ay = pts[start * 2 + 1];
    final bx = pts[end * 2];
    final by = pts[end * 2 + 1];
    final dx = bx - ax;
    final dy = by - ay;
    final len2 = dx * dx + dy * dy;
    var maxDist2 = -1.0;
    var maxIndex = -1;
    for (var i = start + 1; i < end; i++) {
      final px = pts[i * 2];
      final py = pts[i * 2 + 1];
      double dist2;
      if (len2 == 0) {
        final ex = px - ax;
        final ey = py - ay;
        dist2 = ex * ex + ey * ey;
      } else {
        final t = (((px - ax) * dx + (py - ay) * dy) / len2).clamp(0.0, 1.0);
        final ex = px - (ax + t * dx);
        final ey = py - (ay + t * dy);
        dist2 = ex * ex + ey * ey;
      }
      if (dist2 > maxDist2) {
        maxDist2 = dist2;
        maxIndex = i;
      }
    }
    if (maxDist2 > tol2 && maxIndex > start) {
      keep[maxIndex] = true;
      recurse(start, maxIndex);
      recurse(maxIndex, end);
    }
  }

  recurse(0, n - 1);
  final out = <double>[];
  for (var i = 0; i < n; i++) {
    if (!keep[i]) continue;
    out
      ..add(pts[i * 2])
      ..add(pts[i * 2 + 1]);
  }
  return out;
}
