import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:roadbook/models/track_models.dart';
import 'package:roadbook/services/terrain_sampler.dart';
import 'package:roadbook/utils/terrain_mesh.dart';

double _mercatorLat(double yFrac) =>
    math.atan((math.exp(math.pi * (1 - 2 * yFrac)) - math.exp(-math.pi * (1 - 2 * yFrac))) / 2) *
    180 /
    math.pi;

TerrainPatch _patch({int cols = 4, int rows = 4}) {
  final heights = Float32List(cols * rows);
  for (var r = 0; r < rows; r++) {
    for (var c = 0; c < cols; c++) {
      heights[r * cols + c] = 100 + r * 50.0 + c * 10.0;
    }
  }
  return TerrainPatch(
    cols: cols,
    rows: rows,
    heights: heights,
    minLat: 30.0,
    maxLat: 30.04,
    minLng: 114.0,
    maxLng: 114.04,
    minEle: 100,
    maxEle: 100 + (rows - 1) * 50.0 + (cols - 1) * 10.0,
  );
}

void main() {
  group('terrainGridShape', () {
    test('按长宽比分配行列，短边不小于下限', () {
      expect(terrainGridShape(10000, 5000, maxSide: 64), (cols: 64, rows: 32));
      expect(terrainGridShape(10000, 100, maxSide: 64), (cols: 64, rows: 16));
      expect(terrainGridShape(5000, 10000, maxSide: 64), (cols: 32, rows: 64));
    });
  });

  group('terrainTileRange', () {
    test('小范围轨迹取高层级，大范围轨迹自动降级，瓦片数不超上限', () {
      final small = terrainTileRange(
        minLat: 30.0,
        maxLat: 30.03,
        minLng: 114.0,
        maxLng: 114.03,
      )!;
      expect(small.z, greaterThanOrEqualTo(13));
      expect((small.x1 - small.x0 + 1) * (small.y1 - small.y0 + 1), lessThanOrEqualTo(16));

      final big = terrainTileRange(
        minLat: 30.0,
        maxLat: 30.5,
        minLng: 114.0,
        maxLng: 114.5,
      )!;
      expect(big.z, lessThan(small.z));
      expect((big.x1 - big.x0 + 1) * (big.y1 - big.y0 + 1), lessThanOrEqualTo(16));
    });
  });

  group('buildTerrainPatchFromTiles', () {
    Float32List flat(int n, double v) => Float32List(n * n)..fillRange(0, n * n, v);

    test('无高程的网格返回 null', () {
      final merged = Float32List(16 * 16)..fillRange(0, 256, -32768);
      expect(
        buildTerrainPatchFromTiles(
          merged: merged,
          mergedW: 16,
          mergedH: 16,
          tileX0: 0,
          tileY0: 0,
          tileSize: 8,
          zoom: 2,
          minLat: 10,
          maxLat: 20,
          minLng: 100,
          maxLng: 110,
          cols: 4,
          rows: 4,
        ),
        isNull,
      );
    });

    test('平地采样为常数，无效点用有效均值兜底', () {
      final merged = flat(16, 500);
      merged[0] = -32768; // 西北角无效
      final p = buildTerrainPatchFromTiles(
        merged: merged,
        mergedW: 16,
        mergedH: 16,
        tileX0: 0,
        tileY0: 0,
        tileSize: 8,
        zoom: 2,
        minLat: 10,
        maxLat: 20,
        minLng: 100,
        maxLng: 110,
        cols: 4,
        rows: 4,
      )!;
      expect(p.heights.every((h) => h == 500), isTrue);
      expect(p.minEle, 500);
      expect(p.maxEle, 500);
    });

    test('双线性采样与合并网格分布一致', () {
      // z=2、瓦片 4px：世界 16px。取左半世界（经度 -180..0；纬度 0..85.05），
      // 对应合并网格 8×8，值 = row*10 + col。
      final merged = Float32List(64);
      for (var r = 0; r < 8; r++) {
        for (var c = 0; c < 8; c++) {
          merged[r * 8 + c] = r * 10.0 + c;
        }
      }
      final p = buildTerrainPatchFromTiles(
        merged: merged,
        mergedW: 8,
        mergedH: 8,
        tileX0: 0,
        tileY0: 0,
        tileSize: 4,
        zoom: 2,
        minLat: _mercatorLat(0.5),
        maxLat: _mercatorLat(0.0),
        minLng: -180,
        maxLng: 0,
        cols: 4,
        rows: 4,
      )!;
      // 行 0 在南 = 网格第 7 行，列 0 在西 = 第 0 列
      expect(p.heights[0], closeTo(70, 0.01));
      expect(p.heights[3], closeTo(77, 0.01));
      // 行 3 在北 = 第 0 行
      expect(p.heights[12], closeTo(0, 0.01));
      expect(p.heights[15], closeTo(7, 0.01));
    });
  });

  group('buildTerrainScene', () {
    test('网格与轨迹点数、索引、颜色与坐标范围正常', () {
      final patch = _patch();
      final track = [
        const TrackPoint(lat: 30.005, lng: 114.01, ele: 120),
        const TrackPoint(lat: 30.02, lng: 114.02, ele: 180),
        const TrackPoint(lat: 30.035, lng: 114.03, ele: 150),
      ];
      final scene = buildTerrainScene(patch, track);
      expect(scene.vertexCount, 16);
      expect(scene.triCount, 9 * 2);
      expect(scene.tri.every((i) => i < scene.vertexCount), isTrue);
      expect(scene.colors.every((c) => (c & 0xFF000000) == 0xFF000000), isTrue);
      final xsMin = scene.xs.reduce(math.min);
      final xsMax = scene.xs.reduce(math.max);
      final ysMin = scene.ys.reduce(math.min);
      final ysMax = scene.ys.reduce(math.max);
      expect(xsMax - xsMin, closeTo(patch.widthMeters / patch.depthMeters, 0.02));
      expect(ysMax - ysMin, closeTo(1.0, 0.001));
      expect(scene.exaggeration, inInclusiveRange(1.6, 3.6));
      expect(scene.trackX.length, 3);
      expect(scene.trackX.every((v) => v >= -0.5 && v <= 0.5), isTrue);
      expect(scene.trackZ.every((v) => v.isFinite), isTrue);
      expect(scene.summitIndex, 1);
      expect(scene.minEle, patch.minEle);
      expect(scene.maxEle, patch.maxEle);
    });

    test('长轨迹按 maxTrackPoints 抽稀且保留首尾', () {
      final patch = _patch();
      final track = [
        for (var i = 0; i < 500; i++)
          TrackPoint(lat: 30.0 + i * 0.00008, lng: 114.02, ele: 100.0 + i),
      ];
      final scene = buildTerrainScene(patch, track, maxTrackPoints: 40);
      expect(scene.trackX.length, 40);
      expect(scene.trackZ.first < scene.trackZ.last, isTrue);
      expect(scene.summitIndex, 39);
    });
  });
}
