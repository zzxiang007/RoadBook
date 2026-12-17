import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:roadbook/models/track_models.dart';
import 'package:roadbook/services/map_tile_cache.dart';

void main() {
  test('离线预下载瓦片：覆盖轨迹包围盒与 16~17 级高精度走廊，数量受控', () {
    final points = <TrackPoint>[
      const TrackPoint(lat: 30.50, lng: 114.38),
      const TrackPoint(lat: 30.52, lng: 114.40),
      const TrackPoint(lat: 30.54, lng: 114.42),
    ];
    final tiles = MapTileCache.tilesForTrack(points);
    expect(tiles, isNotEmpty);
    expect(tiles.length, lessThanOrEqualTo(780));
    expect(tiles.any((t) => t.$3 == 15), isTrue);
    expect(tiles.any((t) => t.$3 == 12), isTrue);
    expect(tiles.any((t) => t.$3 == 16), isTrue);
    expect(tiles.any((t) => t.$3 == 17), isTrue);
    // 去重
    final keys = tiles.map((t) => '${t.$3}/${t.$1}/${t.$2}').toSet();
    expect(keys.length, tiles.length);
  });

  test('离线预下载瓦片：长轨迹高精度走廊全覆盖且总量受控', () {
    // 约 18 公里的长轨迹
    final points = <TrackPoint>[
      for (var i = 0; i <= 400; i++)
        TrackPoint(lat: 30.40 + i * 0.0004, lng: 114.30 + i * 0.0005),
    ];
    final tiles = MapTileCache.tilesForTrack(points);
    expect(tiles.length, lessThanOrEqualTo(780));
    final z17 = tiles.where((t) => t.$3 == 17).toSet();
    expect(z17.length, greaterThan(40));
    // 轨迹末端的 17 级瓦片也要缓存到，避免只覆盖前半段
    final last = points.last;
    final n = 1 << 17;
    final lx = ((last.lng + 180.0) / 360.0 * n).floor();
    final rad = last.lat * 3.141592653589793 / 180.0;
    final ly = ((1.0 - math.log(math.tan(rad) + 1.0 / math.cos(rad)) / math.pi) / 2.0 * n).floor();
    expect(z17.any((t) => (t.$1 - lx).abs() <= 1 && (t.$2 - ly).abs() <= 1), isTrue);
    // 轨迹中段某个点的对角邻格也应覆盖（3×3 完整块）
    final mid = points[200];
    final mx = ((mid.lng + 180.0) / 360.0 * n).floor();
    final mrad = mid.lat * math.pi / 180.0;
    final my = ((1.0 - math.log(math.tan(mrad) + 1.0 / math.cos(mrad)) / math.pi) / 2.0 * n).floor();
    expect(z17.any((t) => t.$1 == mx - 1 && t.$2 == my - 1), isTrue);
  });

  test('离线预下载瓦片：空轨迹返回空列表', () {
    expect(MapTileCache.tilesForTrack(const []), isEmpty);
  });
}
