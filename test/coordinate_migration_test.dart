import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:roadbook/models/track_models.dart';
import 'package:roadbook/services/detail_cache.dart';
import 'package:roadbook/services/nearby_cache.dart';
import 'package:roadbook/utils/geo.dart';

TrackDetail _rawDetail() => TrackDetail(
  trackId: 'old',
  title: '旧缓存',
  segments: const [
    [
      TrackPoint(lat: 31.292080, lng: 114.240225, ele: 94),
      TrackPoint(lat: 31.292029, lng: 114.240235, ele: 94),
    ],
  ],
  markers: const [
    TrackMarker(lat: 31.295264, lng: 114.216635, name: '清凉寨度假酒店'),
  ],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;

  setUp(() {
    root = Directory.systemTemp.createTempSync('rb_coord_migrate_test_');
    DetailCache.debugRootPath = root.path;
    DetailCache.resetForTest();
  });

  tearDown(() {
    try {
      root.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('旧版两步路详情缓存读取时 WGS-84 → GCJ-02，并写回标记避免重复转换', () async {
    const href = '/track/t-old.htm';
    final dir = Directory('${root.path}${Platform.pathSeparator}track_cache')
      ..createSync(recursive: true);
    final file = File(
      '${dir.path}${Platform.pathSeparator}${Uri.encodeComponent(href)}.json',
    );
    file.writeAsStringSync(jsonEncode(_rawDetail().toJson()));

    final got = (await DetailCache.read(href))!;
    final point = wgs84ToGcj02(31.292080, 114.240225);
    final marker = wgs84ToGcj02(31.295264, 114.216635);
    expect(got.flatPoints.first.lat, closeTo(point.latitude, 1e-9));
    expect(got.flatPoints.first.lng, closeTo(point.longitude, 1e-9));
    expect(got.markers.single.lat, closeTo(marker.latitude, 1e-9));
    expect(got.markers.single.lng, closeTo(marker.longitude, 1e-9));
    expect(file.readAsStringSync(), contains('"coordSystem":"gcj02"'));

    DetailCache.resetForTest();
    final again = (await DetailCache.read(href))!;
    expect(again.flatPoints.first.lat, closeTo(point.latitude, 1e-6));
    expect(again.flatPoints.first.lng, closeTo(point.longitude, 1e-6));
  });

  test('旧版本地导入缓存（local://）已是 GCJ-02，不重复转换', () async {
    const href = 'local://old-local';
    final dir = Directory('${root.path}${Platform.pathSeparator}track_cache')
      ..createSync(recursive: true);
    final file = File(
      '${dir.path}${Platform.pathSeparator}${Uri.encodeComponent(href)}.json',
    );
    file.writeAsStringSync(jsonEncode(_rawDetail().toJson()));

    final got = (await DetailCache.read(href))!;
    expect(got.flatPoints.first.lat, closeTo(31.292080, 1e-9));
    expect(got.flatPoints.first.lng, closeTo(114.240225, 1e-9));
    expect(got.markers.single.lat, closeTo(31.295264, 1e-9));
  });

  test('旧版附近缓存 v1 的路径 WGS-84 → GCJ-02，并丢弃旧距离', () {
    final raw = jsonEncode({
      'at': 1,
      'hasMore': false,
      'items': [
        {
          'id': 'a',
          'title': '旧附近',
          'distanceFromPointKm': 0.12,
          'paths': [
            [
              [31.292080, 114.240225, 94.0, null, null],
            ],
          ],
        },
      ],
    });
    final decoded = decodeNearbyCachePayload(raw)!;
    final item = decoded.items.single;
    final p = wgs84ToGcj02(31.292080, 114.240225);
    expect(item.paths.single.single.lat, closeTo(p.latitude, 1e-9));
    expect(item.paths.single.single.lng, closeTo(p.longitude, 1e-9));
    expect(item.distanceFromPointKm, isNull);
  });

  test('新版附近缓存 v2 已是 GCJ-02，读取不再转换', () {
    final p = wgs84ToGcj02(31.292080, 114.240225);
    final raw = jsonEncode({
      'v': 2,
      'at': 1,
      'hasMore': false,
      'items': [
        {
          'id': 'b',
          'title': '新附近',
          'paths': [
            [
              [p.latitude, p.longitude, 94.0, null, null],
            ],
          ],
        },
      ],
    });
    final decoded = decodeNearbyCachePayload(raw)!;
    final got = decoded.items.single.paths.single.single;
    expect(got.lat, closeTo(p.latitude, 1e-9));
    expect(got.lng, closeTo(p.longitude, 1e-9));
  });
}