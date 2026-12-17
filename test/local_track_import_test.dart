import 'package:flutter_test/flutter_test.dart';
import 'package:roadbook/services/local_track_import.dart';
import 'package:roadbook/utils/geo.dart';

void main() {
  group('本地 GPX 导入', () {
    const gpx = '''<?xml version="1.0" encoding="UTF-8"?>
<gpx version="1.1" creator="test" xmlns="http://www.topografix.com/GPX/1/1">
  <wpt lat="30.5000" lon="114.3000"><ele>120.5</ele><name>起点水站</name><desc>可补水</desc></wpt>
  <trk><name>测试路线</name><trkseg>
    <trkpt lat="30.5000" lon="114.3000"><ele>100.0</ele><time>2025-01-02T03:04:05Z</time></trkpt>
    <trkpt lat="30.5100" lon="114.3100"><ele>150.0</ele></trkpt>
    <trkpt lat="30.5200" lon="114.3200"><ele>130.0</ele></trkpt>
  </trkseg></trk>
</gpx>''';

    test('解析轨迹点、标注点并转为 GCJ-02', () {
      final r = parseLocalTrackFile(name: '徒步测试.gpx', content: gpx);
      expect(r.ok, isTrue);
      final detail = r.detail!;
      expect(detail.segments.single.length, 3);
      expect(detail.title, '徒步测试');
      expect(r.summary!.href, startsWith('local://'));
      expect(detail.markers.single.name, '起点水站');
      // WGS-84 → GCJ-02 后与原始值有数百米偏移，同时导出时会再转回
      final p = detail.segments.single.first;
      expect((p.lat - 30.5).abs() + (p.lng - 114.3).abs(), greaterThan(0.001));
      final back = gcj02ToWgs84(p.lat, p.lng);
      expect(back.latitude, closeTo(30.5, 1e-4));
      expect(back.longitude, closeTo(114.3, 1e-4));
      expect(detail.ascentMeters, greaterThan(0));
      expect(detail.startTimeMs, isNotNull);
    });

    test('空内容或无轨迹点返回明确错误', () {
      expect(parseLocalTrackFile(name: 'a.gpx', content: '').ok, isFalse);
      final r = parseLocalTrackFile(name: 'a.gpx', content: '<gpx></gpx>');
      expect(r.ok, isFalse);
      expect(r.error, contains('轨迹点'));
    });
  });

  group('本地 KML 导入', () {
    const kml = '''<?xml version="1.0" encoding="UTF-8"?>
<kml xmlns="http://www.opengis.net/kml/2.2">
  <Document>
    <Placemark><name>轨迹线</name>
      <LineString><coordinates>
        114.3000,30.5000,100
        114.3100,30.5100,160
        114.3200,30.5200,140
      </coordinates></LineString>
    </Placemark>
    <Placemark><name>观景台 &amp; 休息点</name>
      <Point><coordinates>114.3100,30.5100,160</coordinates></Point>
    </Placemark>
  </Document>
</kml>''';

    test('解析 LineString 与 Point 标注', () {
      final r = parseLocalTrackFile(name: '路线.kml', content: kml);
      expect(r.ok, isTrue);
      final detail = r.detail!;
      expect(detail.segments.single.length, 3);
      expect(detail.markers.length, 1);
      expect(detail.markers.single.name, '观景台 & 休息点');
      expect(detail.distanceMeters, greaterThan(1000));
    });
  });

  group('几何辅助', () {
    test('方位角与八方位', () {
      expect(bearingDegrees(30, 114, 31, 114), closeTo(0, 0.5));
      expect(bearingDegrees(30, 114, 30, 115), closeTo(90, 0.5));
      expect(compassDirection(0), '北');
      expect(compassDirection(45), '东北');
      expect(compassDirection(200), '南');
    });
  });
}
