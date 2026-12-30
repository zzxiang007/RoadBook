import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:roadbook/services/hillshade_service.dart';

/// 构造 (size+2)² 高程网格，按 [elevAt] 填值。
Float32List _grid(int size, double Function(int x, int y) elevAt) {
  final w = size + 2;
  final g = Float32List(w * w);
  for (var y = 0; y < w; y++) {
    for (var x = 0; x < w; x++) {
      g[y * w + x] = elevAt(x, y);
    }
  }
  return g;
}

void main() {
  group('computeHillshadeRgba', () {
    test('平地完全透明', () {
      const size = 8;
      final out = computeHillshadeRgba(
        _grid(size, (x, y) => 500),
        size,
        10,
      );
      expect(out.length, size * size * 4);
      expect(out.every((v) => v == 0), isTrue);
    });

    test('向西升高的东坡背光被压暗', () {
      const size = 8;
      // 向东每像素降 10 m：东坡，西北来光下背光
      final out = computeHillshadeRgba(
        _grid(size, (x, y) => 1000 - 10.0 * x),
        size,
        10,
      );
      final p = (3 * size + 3) * 4;
      expect(out[p + 3], greaterThan(80));
      expect(out[p], 0x3A);
      expect(out[p + 1], 0x2E);
      expect(out[p + 2], 0x22);
    });

    test('向东升高的西坡向光透明', () {
      const size = 8;
      // 向东每像素升 10 m：西坡，正对西北来光
      final out = computeHillshadeRgba(
        _grid(size, (x, y) => 1000 + 10.0 * x),
        size,
        10,
      );
      expect(out.every((v) => v == 0), isTrue);
    });

    test('向南降低的南坡背光被压暗', () {
      const size = 8;
      // 向南（y 增大）每像素降 10 m：南坡，西北来光下背光
      final out = computeHillshadeRgba(
        _grid(size, (x, y) => 1000 - 10.0 * y),
        size,
        10,
      );
      expect(out[(2 * size + 2) * 4 + 3], greaterThan(80));
    });

    test('非法像素距离直接返回全透明', () {
      const size = 4;
      final out = computeHillshadeRgba(
        _grid(size, (x, y) => 100),
        size,
        0,
      );
      expect(out.every((v) => v == 0), isTrue);
    });

    test('网格过短不越界', () {
      final out = computeHillshadeRgba(Float32List(4), 4, 10);
      expect(out.length, 4 * 4 * 4);
      expect(out.every((v) => v == 0), isTrue);
    });
  });

  group('hillshadeRgbaFromGrid', () {
    test('常量合并网格采样后为全透明', () {
      const gw = 6;
      const gh = 6;
      final merged = Float32List(gw * gh)..fillRange(0, gw * gh, 800);
      final out = hillshadeRgbaFromGrid(merged, gw, gh, 0.5, 0.5, 2, 10);
      expect(out, isNotNull);
      expect(out!.every((v) => v == 0), isTrue);
    });

    test('向东倾斜的合并网格采样后压暗', () {
      const gw = 8;
      const gh = 8;
      final merged = Float32List(gw * gh);
      for (var y = 0; y < gh; y++) {
        for (var x = 0; x < gw; x++) {
          merged[y * gw + x] = 1000 - 10.0 * x;
        }
      }
      final out = hillshadeRgbaFromGrid(merged, gw, gh, 0.5, 0.5, 2, 10);
      expect(out, isNotNull);
      // 中心两像素都应被压暗
      expect(out![(0 * 2 + 0) * 4 + 3], greaterThan(0));
      expect(out[(1 * 2 + 1) * 4 + 3], greaterThan(0));
    });

    test('参数非法返回 null', () {
      final merged = Float32List(16);
      expect(hillshadeRgbaFromGrid(merged, 4, 4, 0, 0, 2, 0), isNull);
      expect(hillshadeRgbaFromGrid(Float32List(1), 1, 1, 0, 0, 2, 10), isNull);
    });
  });
}