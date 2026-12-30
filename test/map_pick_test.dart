import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

import 'package:roadbook/models/track_models.dart';
import 'package:roadbook/utils/geo.dart';
import 'package:roadbook/utils/map_pick.dart';

TrackProjection _proj({required double along, required double offset}) =>
    TrackProjection(
      point: const TrackPoint(lat: 30.0, lng: 114.0),
      distanceFromStart: along,
      distanceToEnd: 5000,
      offsetMeters: offset,
      progress: 0.4,
    );

void main() {
  group('formatPickCoord', () {
    test('WGS-84 保留 5 位小数', () {
      expect(
        formatPickCoord(const LatLng(30.592801, 114.305497)),
        '30.59280, 114.30550',
      );
      expect(formatPickCoord(const LatLng(-33.8688, 151.2093)), '-33.86880, 151.20930');
    });
  });

  group('formatMeasureDistance', () {
    test('1 km 内取整米，10 km 内两位小数，再远一位小数', () {
      expect(formatMeasureDistance(0), '0 m');
      expect(formatMeasureDistance(856.4), '856 m');
      expect(formatMeasureDistance(1234.5), '1.23 km');
      expect(formatMeasureDistance(12345.6), '12.3 km');
    });
  });

  group('pickTrackRelation', () {
    test('15 m 内算在轨迹上，超过给出偏离距离与对应里程', () {
      expect(pickTrackRelation(_proj(along: 3250, offset: 8)), '在轨迹上 · 3.25 km 处');
      expect(
        pickTrackRelation(_proj(along: 3250, offset: 120)),
        '距轨迹 120 m · 最近 3.25 km 处',
      );
      expect(
        pickTrackRelation(_proj(along: 1200, offset: 1500)),
        '距轨迹 1.5 km · 最近 1.20 km 处',
      );
      expect(pickTrackRelation(null), isNull);
    });
  });

  group('measureSummary', () {
    test('同一点返回 0 m', () {
      expect(measureSummary(const LatLng(30, 114), const LatLng(30, 114)), '0 m');
    });

    test('正北两点给出距离与方位', () {
      final s = measureSummary(const LatLng(30.0, 114.0), const LatLng(30.01, 114.0));
      expect(s, startsWith('1.11 km'));
      expect(s, endsWith(' · 北'));
    });

    test('正东两点方位为东', () {
      final s = measureSummary(const LatLng(30.0, 114.0), const LatLng(30.0, 114.01));
      expect(s, startsWith('963 m'));
      expect(s, endsWith(' · 东'));
    });
  });

  group('buildPickShareText', () {
    test('包含坐标、海拔与轨迹关系', () {
      final text = buildPickShareText(
        trackTitle: '武汉之巅',
        wgs: const LatLng(30.59280, 114.30550),
        elevation: 1234.4,
        projection: _proj(along: 3250, offset: 120),
      );
      expect(
        text,
        '【坐标】30.59280, 114.30550（WGS-84）\n'
        '【海拔】1234 m\n'
        '【轨迹】武汉之巅 · 距轨迹 120 m · 最近 3.25 km 处',
      );
    });

    test('缺海拔与轨迹时只保留已有字段，标题为空不输出空轨迹行', () {
      final text = buildPickShareText(
        trackTitle: '  ',
        wgs: const LatLng(30.0, 114.0),
      );
      expect(text, '【坐标】30.00000, 114.00000（WGS-84）');
    });
  });
}