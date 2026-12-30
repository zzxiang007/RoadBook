import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_map/flutter_map.dart';

import '../utils/geo.dart';
import 'contour_service.dart';

/// 山体阴影最大不透明度（0~255），只压暗背光坡面，向光面与平地保持透明。
const double hillshadeMaxAlpha = 112;

/// 山体阴影瓦片的缩放范围（与离线包预取的高程瓦片层级一致）。
const int hillshadeMinZoom = 10;
const int hillshadeMaxZoom = 14;

/// 本地山体阴影：复用 Terrarium 高程瓦片现算，不依赖任何额外瓦片服务。
///
/// 高德底图是 GCJ-02，而高程瓦片是 WGS-84：按瓦片中心算出 GCJ→WGS 的像素偏移，
/// 逐像素在 WGS 高程网格上双线性采样，明暗才能和底图上的山脊对齐。
class HillshadeService {
  HillshadeService._();

  static const int _tileSize = 256;
  static const int _maxMem = 24;
  static const String _dirName = 'hillshade';

  static final LinkedHashMap<String, Uint8List> _mem =
      LinkedHashMap<String, Uint8List>();
  static final Map<String, Future<Uint8List?>> _inflight = {};

  /// 清空内存缓存（磁盘瓦片随等高线缓存目录一并删除）。
  static void clearMemory() => _mem.clear();

  /// 取一张山体阴影 PNG 瓦片（z/x/y 为高德底图的 GCJ-02 瓦片坐标）。
  static Future<Uint8List?> tilePng(
    int z,
    int x,
    int y, {
    bool allowNetwork = true,
  }) {
    if (z < hillshadeMinZoom || z > hillshadeMaxZoom) return Future.value(null);
    final key = '$z/$x/$y';
    final mem = _mem.remove(key);
    if (mem != null) {
      _mem[key] = mem; // LRU 最近使用
      return Future.value(mem);
    }
    final running = _inflight[key];
    if (running != null) return running;
    final task = _loadOrBuild(z, x, y, key, allowNetwork);
    _inflight[key] = task;
    task.whenComplete(() => _inflight.remove(key));
    return task;
  }

  static Future<Uint8List?> _loadOrBuild(
    int z,
    int x,
    int y,
    String key,
    bool allowNetwork,
  ) async {
    try {
      final disk = await _readDisk(key);
      if (disk != null) {
        _remember(key, disk);
        return disk;
      }
      final bytes = await _build(z, x, y, allowNetwork: allowNetwork);
      if (bytes == null) return null;
      _remember(key, bytes);
      unawaited(_writeDisk(key, bytes));
      return bytes;
    } catch (_) {
      return null;
    }
  }

  static void _remember(String key, Uint8List bytes) {
    _mem[key] = bytes;
    while (_mem.length > _maxMem) {
      _mem.remove(_mem.keys.first);
    }
  }

  static Future<Uint8List?> _build(
    int z,
    int x,
    int y, {
    required bool allowNetwork,
  }) async {
    const size = _tileSize;
    final n = 1 << z;
    if (x < 0 || y < 0 || x >= n || y >= n) return null;
    final worldPx = (n * size).toDouble();

    // 瓦片中心 GCJ-02 → WGS-84 的像素偏移：瓦片内偏移变化远小于 1 像素，整块共用同一偏移
    final gcx = x * size + size / 2;
    final gcy = y * size + size / 2;
    final gcjLng = gcx / worldPx * 360.0 - 180.0;
    final gcjLat = _mercatorLat(gcy / worldPx);
    final wgs = gcj02ToWgs84(gcjLat, gcjLng);
    final wcx = (wgs.longitude + 180.0) / 360.0 * worldPx;
    final wcy = _mercatorY(wgs.latitude, worldPx);
    final dx = wcx - gcx;
    final dy = wcy - gcy;

    // 采样覆盖的 WGS 瓦片范围（外扩 2 像素供中心差分）
    final minWx = x * size + dx - 2;
    final maxWx = (x + 1) * size - 1 + dx + 2;
    final minWy = y * size + dy - 2;
    final maxWy = (y + 1) * size - 1 + dy + 2;
    final tx0 = (minWx / size).floor();
    final tx1 = (maxWx / size).floor();
    final ty0 = (minWy / size).floor();
    final ty1 = (maxWy / size).floor();
    if (tx0 < 0 || ty0 < 0 || tx1 >= n || ty1 >= n) return null;
    final cols = tx1 - tx0 + 1;
    final rows = ty1 - ty0 + 1;
    if (cols > 2 || rows > 2) return null;

    final grids = await Future.wait([
      for (var ty = ty0; ty <= ty1; ty++)
        for (var tx = tx0; tx <= tx1; tx++)
          ContourService.elevationTile(z, tx, ty, allowNetwork: allowNetwork),
    ]);
    if (grids.any((g) => g == null)) return null;

    final gw = cols * size;
    final gh = rows * size;
    final merged = Float32List(gw * gh);
    var k = 0;
    for (var ty = ty0; ty <= ty1; ty++) {
      for (var tx = tx0; tx <= tx1; tx++) {
        final grid = grids[k++]!;
        final offX = (tx - tx0) * size;
        final offY = (ty - ty0) * size;
        for (var row = 0; row < size; row++) {
          final dst = (offY + row) * gw + offX;
          merged.setRange(dst, dst + size, grid, row * size);
        }
      }
    }

    // GCJ 瓦片左上角像素在合并网格中的位置
    final originX = x * size + dx - tx0 * size;
    final originY = y * size + dy - ty0 * size;
    final cellMeters = 156543.03392 * math.cos(gcjLat * math.pi / 180.0) / n;
    final rgba = await Isolate.run(
      () => hillshadeRgbaFromGrid(
        merged,
        gw,
        gh,
        originX,
        originY,
        size,
        cellMeters,
      ),
    );
    if (rgba == null) return null;
    return _encodePng(rgba, size);
  }

  static Future<Uint8List?> _encodePng(Uint8List rgba, int size) async {
    // decodeImageFromPixels 按预乘 alpha 解释像素：先预乘颜色，PNG 里的颜色才不会偏白
    final premul = Uint8List.fromList(rgba);
    for (var i = 0; i < premul.length; i += 4) {
      final a = premul[i + 3];
      if (a == 0 || a == 255) continue;
      premul[i] = (premul[i] * a + 127) ~/ 255;
      premul[i + 1] = (premul[i + 1] * a + 127) ~/ 255;
      premul[i + 2] = (premul[i + 2] * a + 127) ~/ 255;
    }
    final completer = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      premul,
      size,
      size,
      ui.PixelFormat.rgba8888,
      completer.complete,
    );
    final image = await completer.future;
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) return null;
      return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    } finally {
      image.dispose();
    }
  }

  static Future<String?> _dir() async {
    final root = await ContourService.tileCacheRoot();
    if (root == null) return null;
    return '$root${Platform.pathSeparator}$_dirName';
  }

  static Future<Uint8List?> _readDisk(String key) async {
    try {
      final dir = await _dir();
      if (dir == null) return null;
      final f = File('$dir${Platform.pathSeparator}$key.png');
      if (!await f.exists()) return null;
      return await f.readAsBytes();
    } catch (_) {
      return null;
    }
  }

  static Future<void> _writeDisk(String key, Uint8List bytes) async {
    try {
      final dir = await _dir();
      if (dir == null) return;
      final f = File('$dir${Platform.pathSeparator}$key.png');
      await f.parent.create(recursive: true);
      await f.writeAsBytes(bytes, flush: false);
    } catch (_) {}
  }

  static double _mercatorLat(double yFraction) {
    final rad = math.atan(_sinh(math.pi * (1.0 - 2.0 * yFraction)));
    return rad * 180.0 / math.pi;
  }

  static double _sinh(double v) => (math.exp(v) - math.exp(-v)) / 2.0;

  static double _mercatorY(double lat, double worldPx) {
    final rad = lat * math.pi / 180.0;
    return (1.0 - math.log(math.tan(rad) + 1.0 / math.cos(rad)) / math.pi) /
        2.0 *
        worldPx;
  }
}

/// 从合并高程网格按 GCJ 像素位置双线性采样，再算山体阴影 RGBA。
/// 后台 Isolate 中执行；采样后的高程网格比合并网格多 1 像素外扩，供中心差分。
Uint8List? hillshadeRgbaFromGrid(
  Float32List merged,
  int gw,
  int gh,
  double originX,
  double originY,
  int size,
  double cellMeters,
) {
  if (cellMeters <= 0 || gw < 2 || gh < 2) return null;
  final side = size + 2;
  final hs = Float32List(side * side);
  final maxI = gw - 2;
  final maxJ = gh - 2;
  for (var j = -1; j <= size; j++) {
    final gy = originY + j;
    final j0 = gy.floor().clamp(0, maxJ);
    final fy = (gy - j0).clamp(0.0, 1.0);
    final row0 = j0 * gw;
    final row1 = row0 + gw;
    final outRow = (j + 1) * side;
    for (var i = -1; i <= size; i++) {
      final gx = originX + i;
      final i0 = gx.floor().clamp(0, maxI);
      final fx = (gx - i0).clamp(0.0, 1.0);
      final a = merged[row0 + i0];
      final b = merged[row0 + i0 + 1];
      final c = merged[row1 + i0];
      final d = merged[row1 + i0 + 1];
      final top = a + (b - a) * fx;
      final bot = c + (d - c) * fx;
      var v = top + (bot - top) * fy;
      if (!v.isFinite || v < -12000) v = 0;
      hs[outRow + i + 1] = v;
    }
  }
  return computeHillshadeRgba(hs, size, cellMeters);
}

/// 计算山体阴影 RGBA 瓦片：西北来光、45° 高度角，只压暗背光坡面，向光面与平地透明。
/// [elev] 为 (size+2)² 的高程网格（含 1 像素外扩），行主序；[cellMeters] 为单像素地面距离。
Uint8List computeHillshadeRgba(
  Float32List elev,
  int size,
  double cellMeters, {
  double maxAlpha = hillshadeMaxAlpha,
}) {
  final out = Uint8List(size * size * 4);
  if (cellMeters <= 0 || elev.length < (size + 2) * (size + 2)) return out;
  const lx = -0.7071067811865476; // 西北来光：西
  const ly = 0.7071067811865476; // 北
  const lz = 0.7071067811865476; // 45° 高度角
  final w = size + 2;
  final inv2Cell = 1.0 / (2.0 * cellMeters);
  for (var y = 0; y < size; y++) {
    final rowC = (y + 1) * w;
    final rowN = y * w;
    final rowS = (y + 2) * w;
    for (var x = 0; x < size; x++) {
      final eE = elev[rowC + x + 2];
      final eW = elev[rowC + x];
      final eN = elev[rowN + x + 1];
      final eS = elev[rowS + x + 1];
      if (!eE.isFinite || !eW.isFinite || !eN.isFinite || !eS.isFinite) {
        continue;
      }
      final gx = (eE - eW) * inv2Cell; // 向东坡度
      final gy = (eN - eS) * inv2Cell; // 向北坡度
      // 法线 (-gx, -gy, 1) 与来光方向点积
      final shade =
          (-gx * lx - gy * ly + lz) / math.sqrt(gx * gx + gy * gy + 1.0);
      final darkness = (lz - shade) / lz;
      if (darkness <= 0.05) continue;
      // 轻微压低缓坡阴影，避免浅色底图上出现整片灰蒙
      final scaled =
          math.pow(math.min(1.0, darkness), 1.15).toDouble() * maxAlpha;
      final a = (scaled + 0.5).floor();
      if (a <= 0) continue;
      final p = (y * size + x) * 4;
      out[p] = 0x3A;
      out[p + 1] = 0x2E;
      out[p + 2] = 0x22;
      out[p + 3] = a;
    }
  }
  return out;
}

/// 山体阴影瓦片图层：使用本地计算的高程阴影，随底图缩放请求 10~14 级瓦片。
TileLayer buildHillshadeTileLayer({
  required bool allowNetwork,
  void Function()? onError,
}) => TileLayer(
  tileProvider: HillshadeTileProvider(allowNetwork: allowNetwork),
  minNativeZoom: hillshadeMinZoom,
  maxNativeZoom: hillshadeMaxZoom,
  errorTileCallback: onError == null ? null : (_, __, ___) => onError(),
);

/// 提供本地山体阴影瓦片的 TileProvider。
class HillshadeTileProvider extends TileProvider {
  HillshadeTileProvider({this.allowNetwork = true});

  final bool allowNetwork;

  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) =>
      HillshadeTileImage(
        z: coordinates.z,
        x: coordinates.x,
        y: coordinates.y,
        allowNetwork: allowNetwork,
      );
}

@immutable
class HillshadeTileImage extends ImageProvider<HillshadeTileImage> {
  const HillshadeTileImage({
    required this.z,
    required this.x,
    required this.y,
    this.allowNetwork = true,
  });

  final int z;
  final int x;
  final int y;
  final bool allowNetwork;

  @override
  Future<HillshadeTileImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<HillshadeTileImage>(this);

  @override
  ImageStreamCompleter loadImage(
    HillshadeTileImage key,
    ImageDecoderCallback decode,
  ) => MultiFrameImageStreamCompleter(
    codec: _loadCodec(key, decode),
    scale: 1,
    debugLabel: 'hillshade ${key.z}/${key.x}/${key.y}',
  );

  Future<ui.Codec> _loadCodec(
    HillshadeTileImage key,
    ImageDecoderCallback decode,
  ) async {
    final bytes = await HillshadeService.tilePng(
      key.z,
      key.x,
      key.y,
      allowNetwork: key.allowNetwork,
    );
    if (bytes == null) {
      throw StateError('山体阴影暂不可用');
    }
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    return decode(buffer);
  }

  @override
  bool operator ==(Object other) =>
      other is HillshadeTileImage &&
      other.z == z &&
      other.x == x &&
      other.y == y &&
      other.allowNetwork == allowNetwork;

  @override
  int get hashCode => Object.hash(z, x, y, allowNetwork);
}