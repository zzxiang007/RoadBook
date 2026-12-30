import 'dart:math' as math;
import 'dart:typed_data';

import '../models/track_models.dart';
import '../utils/geo.dart';
import '../utils/terrain_mesh.dart';
import 'contour_service.dart';

const int _tileSize = 256;
const int _maxTileCols = 4;
const int _maxTileRows = 4;
const int _maxTiles = 16;

/// 包围盒对应的 Terrarium 瓦片范围：选能覆盖包围盒的最高层级（最多 4×4 张瓦片）。
({int z, int x0, int y0, int x1, int y1})? terrainTileRange({
  required double minLat,
  required double maxLat,
  required double minLng,
  required double maxLng,
}) {
  for (var z = 14; z >= 8; z--) {
    final n = 1 << z;
    final x0 = _lngToTileX(minLng, n);
    final x1 = _lngToTileX(maxLng, n);
    final y0 = _latToTileY(maxLat, n);
    final y1 = _latToTileY(minLat, n);
    final cols = x1 - x0 + 1;
    final rows = y1 - y0 + 1;
    if (cols > 0 &&
        rows > 0 &&
        cols <= _maxTileCols &&
        rows <= _maxTileRows &&
        cols * rows <= _maxTiles) {
      return (z: z, x0: x0, y0: y0, x1: x1, y1: y1);
    }
  }
  return null;
}

int _lngToTileX(double lng, int n) =>
    ((lng + 180.0) / 360.0 * n).floor().clamp(0, n - 1);

int _latToTileY(double lat, int n) {
  final rad = lat.clamp(-85.05112878, 85.05112878) * math.pi / 180.0;
  final y = (1.0 - math.log(math.tan(rad) + 1.0 / math.cos(rad)) / math.pi) /
      2.0 *
      n;
  return y.floor().clamp(0, n - 1);
}

/// 加载轨迹周围的地形网格（复用等高线高程瓦片缓存，离线已缓存时也能用）。
/// 任一瓦片加载失败返回 null。
Future<TerrainPatch?> loadTerrainPatch(
  List<TrackPoint> points, {
  bool allowNetwork = true,
  int maxGridSide = kTerrainMaxGridSide,
}) async {
  if (points.length < 2) return null;
  var minLat = double.infinity;
  var maxLat = double.negativeInfinity;
  var minLng = double.infinity;
  var maxLng = double.negativeInfinity;
  for (final p in points) {
    final w = gcj02ToWgs84(p.lat, p.lng);
    if (w.latitude < minLat) minLat = w.latitude;
    if (w.latitude > maxLat) maxLat = w.latitude;
    if (w.longitude < minLng) minLng = w.longitude;
    if (w.longitude > maxLng) maxLng = w.longitude;
  }
  if (!minLat.isFinite || !minLng.isFinite) return null;

  final latSpan = math.max(maxLat - minLat, 0.002);
  final lngSpan = math.max(maxLng - minLng, 0.002);
  final padLat = math.min(math.max(latSpan * 0.24, 0.0015), 0.03);
  final padLng = math.min(math.max(lngSpan * 0.24, 0.0015), 0.03);
  final south = (minLat - padLat).clamp(-85.0, 85.0);
  final north = (maxLat + padLat).clamp(-85.0, 85.0);
  final west = (minLng - padLng).clamp(-180.0, 180.0);
  final east = (maxLng + padLng).clamp(-180.0, 180.0);

  final range = terrainTileRange(
    minLat: south,
    maxLat: north,
    minLng: west,
    maxLng: east,
  );
  if (range == null) return null;

  final cols = range.x1 - range.x0 + 1;
  final rows = range.y1 - range.y0 + 1;
  final tiles = await Future.wait([
    for (var ty = range.y0; ty <= range.y1; ty++)
      for (var tx = range.x0; tx <= range.x1; tx++)
        ContourService.elevationTile(
          range.z,
          tx,
          ty,
          allowNetwork: allowNetwork,
        ),
  ]);
  if (tiles.any((g) => g == null)) return null;

  final gw = cols * _tileSize;
  final gh = rows * _tileSize;
  final merged = Float32List(gw * gh);
  var k = 0;
  for (var ty = range.y0; ty <= range.y1; ty++) {
    for (var tx = range.x0; tx <= range.x1; tx++) {
      final grid = tiles[k++]!;
      final offX = (tx - range.x0) * _tileSize;
      final offY = (ty - range.y0) * _tileSize;
      if (grid.length < _tileSize * _tileSize) return null;
      for (var row = 0; row < _tileSize; row++) {
        final dst = (offY + row) * gw + offX;
        merged.setRange(dst, dst + _tileSize, grid, row * _tileSize);
      }
    }
  }

  final centerLat = (south + north) / 2;
  final widthMeters =
      (east - west) * 111320.0 * math.cos(centerLat * math.pi / 180.0);
  final depthMeters = (north - south) * 110540.0;
  final shape = terrainGridShape(
    widthMeters,
    depthMeters,
    maxSide: maxGridSide,
  );
  return buildTerrainPatchFromTiles(
    merged: merged,
    mergedW: gw,
    mergedH: gh,
    tileX0: range.x0,
    tileY0: range.y0,
    tileSize: _tileSize,
    zoom: range.z,
    minLat: south,
    maxLat: north,
    minLng: west,
    maxLng: east,
    cols: shape.cols,
    rows: shape.rows,
  );
}
