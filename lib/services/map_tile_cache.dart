import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:path_provider/path_provider.dart';

import '../models/track_models.dart';
import 'map_layer_prefs.dart';

const String kAmapTileUrl =
    'https://webrd0{s}.is.autonavi.com/appmaptile?lang=zh_cn&size=1&scale=1&style=8&x={x}&y={y}&z={z}';

/// 高德卫星影像（纯影像层，不透明）。
const String kAmapSatelliteTileUrl =
    'https://webst0{s}.is.autonavi.com/appmaptile?style=6&x={x}&y={y}&z={z}';

/// 高德卫星影像配套的路网与地名注记（透明叠加层）。
const String kAmapSatelliteLabelUrl =
    'https://webst0{s}.is.autonavi.com/appmaptile?style=8&ltype=11&x={x}&y={y}&z={z}';
const List<String> kAmapSubdomains = ['1', '2', '3', '4'];
const String kTileUserAgent = 'com.roadbook.roadbook';

/// 新建一份高德底图图层（轨迹详情页 / 路网页 / 徒步详情页共用同一配置，
/// 保证离线预下载的瓦片 URL 与地图加载的 URL 完全一致）。
TileLayer buildAmapTileLayer({void Function()? onError}) => TileLayer(
      urlTemplate: kAmapTileUrl,
      subdomains: kAmapSubdomains,
      userAgentPackageName: kTileUserAgent,
      // 离线预下载到 17 级：更高缩放用 17 级瓦片放大，保证离线放大也不会空白
      maxNativeZoom: 17,
      errorTileCallback: onError == null ? null : (_, __, ___) => onError(),
    );

/// 新建卫星影像底图图层组：影像在下、路网注记在上，与标准底图同为高德 GCJ-02 瓦片。
List<TileLayer> buildAmapSatelliteLayers({void Function()? onError}) {
  TileLayer layer(String url) => TileLayer(
        urlTemplate: url,
        subdomains: kAmapSubdomains,
        userAgentPackageName: kTileUserAgent,
        maxNativeZoom: 18,
        errorTileCallback: onError == null ? null : (_, __, ___) => onError(),
      );
  return [
    layer(kAmapSatelliteTileUrl),
    layer(kAmapSatelliteLabelUrl),
  ];
}

/// 按当前底图偏好返回底图图层组（标准为单层，卫星为影像 + 注记两层）。
List<TileLayer> buildBaseMapLayers(BaseMapLayer layer, {void Function()? onError}) =>
    switch (layer) {
      BaseMapLayer.standard => [buildAmapTileLayer(onError: onError)],
      BaseMapLayer.satellite => buildAmapSatelliteLayers(onError: onError),
    };

/// 地图瓦片磁盘缓存与离线预下载。
///
/// 使用 flutter_map 内置磁盘缓存（私有目录 fm_cache），
/// 写入后长期有效，离线可直接读取；预下载按轨迹范围抓取 12~15 级总览瓦片，
/// 以及 16~17 级沿轨迹走廊的高精度瓦片，离线放大也能看清岔路。
class MapTileCache {
  MapTileCache._();

  /// 容量按 300 条轨迹离线包（每条约 2MB 底图）预留。
  static const int maxBytes = 720 * 1024 * 1024;
  static const Duration _freshAge = Duration(days: 3650);
  static const int _maxPrefetchTiles = 780;
  static const int _lowBudget = 260;
  static const int _corridorBudget = 260;
  static const int _prefetchConcurrency = 6;

  static String? _root;
  static final Future<void> _neverCancel = Completer<void>().future;

  static String _sep() => Platform.pathSeparator;

  static Future<String?> _ensureRoot() async {
    if (_root != null) return _root;
    try {
      final base = await getApplicationSupportDirectory();
      _root = '${base.path}${_sep()}map_tiles';
      return _root;
    } catch (_) {
      return null;
    }
  }

  static Future<void> init() async {
    try {
      final root = await _ensureRoot();
      if (root == null) return;
      BuiltInMapCachingProvider.getOrCreateInstance(
        cacheDirectory: root,
        maxCacheSize: maxBytes,
        overrideFreshAge: _freshAge,
      );
    } catch (_) {}
  }

  static Future<Directory?> _fmCacheDir() async {
    final root = await _ensureRoot();
    if (root == null) return null;
    return Directory('$root${_sep()}fm_cache');
  }

  static Future<({int files, int bytes})> stats() async {
    try {
      final dir = await _fmCacheDir();
      if (dir == null || !await dir.exists()) return (files: 0, bytes: 0);
      var files = 0;
      var bytes = 0;
      for (final e in dir.listSync()) {
        if (e is! File) continue;
        if (e.path.endsWith('.bin')) continue; // 跳过 sizeMonitor.bin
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

  /// 统计扫描用目录路径。
  static Future<String?> statsDirPath() async {
    try {
      return (await _fmCacheDir())?.path;
    } catch (_) {
      return null;
    }
  }

  static Future<void> clear() async {
    try {
      final root = await _ensureRoot();
      if (root != null) {
        final provider = BuiltInMapCachingProvider.getOrCreateInstance(
          cacheDirectory: root,
          maxCacheSize: maxBytes,
          overrideFreshAge: _freshAge,
        );
        await provider.destroy(deleteCache: true);
      }
    } catch (_) {}
    // 销毁后重建单例，后续地图仍可正常读写缓存
    await init();
  }

  /// 预下载轨迹范围附近的底图瓦片，返回成功/总数。
  static Future<({int ok, int total})> prefetchAlongTrack(
    List<TrackPoint> points, {
    void Function(int done, int total)? onProgress,
  }) async {
    final tiles = tilesForTrack(points);
    if (tiles.isEmpty) return (ok: 0, total: 0);
    await init();

    final provider = NetworkTileProvider();
    final layer = buildAmapTileLayer();
    var next = 0;
    var done = 0;
    var ok = 0;

    Future<void> worker() async {
      while (true) {
        final i = next++;
        if (i >= tiles.length) return;
        final t = tiles[i];
        final success = await _fetchOne(provider, layer, t);
        if (success) ok++;
        done++;
        onProgress?.call(done, tiles.length);
      }
    }

    try {
      await Future.wait([
        for (var i = 0; i < _prefetchConcurrency; i++) worker(),
      ]);
      // 给内置缓存 worker 一点落盘时间
      await Future<void>.delayed(const Duration(milliseconds: 400));
    } finally {
      try {
        await provider.dispose();
      } catch (_) {}
    }
    return (ok: ok, total: tiles.length);
  }

  static Future<bool> _fetchOne(
    NetworkTileProvider provider,
    TileLayer layer,
    (int x, int y, int z) t,
  ) async {
    ImageProvider? img;
    try {
      img = provider.getImageWithCancelLoadingSupport(
        TileCoordinates(t.$1, t.$2, t.$3),
        layer,
        _neverCancel,
      );
      final completer = Completer<bool>();
      final stream = img.resolve(ImageConfiguration.empty);
      late final ImageStreamListener listener;
      listener = ImageStreamListener(
        (info, _) {
          if (!completer.isCompleted) completer.complete(true);
          stream.removeListener(listener);
        },
        onError: (e, st) {
          if (!completer.isCompleted) completer.complete(false);
          stream.removeListener(listener);
        },
      );
      stream.addListener(listener);
      return await completer.future.timeout(
        const Duration(seconds: 12),
        onTimeout: () {
          stream.removeListener(listener);
          return false;
        },
      );
    } catch (_) {
      return false;
    } finally {
      final p = img;
      if (p != null) PaintingBinding.instance.imageCache.evict(p);
    }
  }

  /// 计算离线预下载瓦片：
  /// - 12~15 级：轨迹包围盒总览（单层过多时跳过，避免瓦片爆炸）；
  /// - 16~17 级：沿轨迹走廊的高精度瓦片（先保证轨迹经过的每格全覆盖，
  ///   再补周围 8 个邻格形成 3×3 走廊，离线放大到岔路级也不空白），总量受上限控制。
  static List<(int x, int y, int z)> tilesForTrack(List<TrackPoint> points) {
    if (points.isEmpty) return const [];
    var minLat = 90.0, maxLat = -90.0, minLng = 180.0, maxLng = -180.0;
    for (final p in points) {
      if (p.lat.isNaN || p.lng.isNaN) continue;
      if (p.lat < minLat) minLat = p.lat;
      if (p.lat > maxLat) maxLat = p.lat;
      if (p.lng < minLng) minLng = p.lng;
      if (p.lng > maxLng) maxLng = p.lng;
    }
    if (minLat > maxLat || minLng > maxLng) return const [];

    // 外扩一点，覆盖地图适配轨迹时的边缘区域
    final latPad = (maxLat - minLat) * 0.08 + 0.002;
    final lngPad = (maxLng - minLng) * 0.08 + 0.002;
    minLat = (minLat - latPad).clamp(-85.0, 85.0);
    maxLat = (maxLat + latPad).clamp(-85.0, 85.0);
    minLng = (minLng - lngPad).clamp(-180.0, 180.0);
    maxLng = (maxLng + lngPad).clamp(-180.0, 180.0);

    final result = <(int x, int y, int z)>[];
    final seen = <String>{};
    void add(int x, int y, int z) {
      final key = '$z/$x/$y';
      if (seen.add(key)) result.add((x, y, z));
    }

    // 1) 低层级总览
    for (final z in const [12, 13, 14, 15]) {
      if (result.length >= _lowBudget) break;
      final n = 1 << z;
      final x1 = _lngToX(minLng, n).clamp(0, n - 1);
      final x2 = _lngToX(maxLng, n).clamp(0, n - 1);
      final y1 = _latToY(maxLat, n).clamp(0, n - 1);
      final y2 = _latToY(minLat, n).clamp(0, n - 1);
      final count = (x2 - x1 + 1) * (y2 - y1 + 1);
      if (count > 200) continue; // 过长轨迹跳过过细层级，避免瓦片爆炸
      for (var x = x1; x <= x2; x++) {
        for (var y = y1; y <= y2; y++) {
          if (result.length >= _lowBudget) break;
          add(x, y, z);
        }
        if (result.length >= _lowBudget) break;
      }
    }

    // 2) 高层级沿轨迹走廊：16 级看清村落/主路，17 级看清岔路
    for (final z in const [16, 17]) {
      final n = 1 << z;
      final base = <(int, int)>[];
      final baseSeen = <String>{};
      for (final p in points) {
        if (p.lat.isNaN || p.lng.isNaN) continue;
        final x = _lngToX(p.lng, n).clamp(0, n - 1);
        final y = _latToY(p.lat, n).clamp(0, n - 1);
        if (baseSeen.add('$x/$y')) base.add((x, y));
      }
      if (base.isEmpty) continue;

      final startLen = result.length;
      final levelCap = math.min(_corridorBudget, _maxPrefetchTiles - startLen);
      if (levelCap <= 0) break;

      // 基础瓦片沿轨迹均匀覆盖（若超过预算则均匀抽稀，避免只剩前半段）
      var pickedBase = base;
      if (base.length > levelCap) {
        pickedBase = [
          for (var i = 0; i < levelCap; i++)
            base[(i * (base.length - 1) / (levelCap - 1)).round()],
        ];
      }
      for (final b in pickedBase) {
        add(b.$1, b.$2, z);
      }

      // 补周围 8 个邻格（3×3 完整块）：先补四个对角，保证任意位置放大到 17 级
      // 时视口四角都有瓦片，不会出现对角空白；再补上下左右。
      const offsets = [
        (-1, -1),
        (1, -1),
        (-1, 1),
        (1, 1),
        (-1, 0),
        (1, 0),
        (0, -1),
        (0, 1),
      ];
      for (final off in offsets) {
        if (result.length - startLen >= levelCap) break;
        for (final b in pickedBase) {
          if (result.length - startLen >= levelCap) break;
          final nx = b.$1 + off.$1;
          final ny = b.$2 + off.$2;
          if (nx < 0 || ny < 0 || nx >= n || ny >= n) continue;
          add(nx, ny, z);
        }
      }
    }
    return result;
  }

  static int _lngToX(double lng, int n) =>
      ((lng + 180.0) / 360.0 * n).floor();

  static int _latToY(double lat, int n) {
    final rad = lat * math.pi / 180.0;
    final y = (1.0 - math.log(math.tan(rad) + 1.0 / math.cos(rad)) / math.pi) /
        2.0 *
        n;
    return y.floor();
  }
}
