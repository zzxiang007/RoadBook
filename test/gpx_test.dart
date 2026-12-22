import 'package:flutter_test/flutter_test.dart';
import 'package:roadbook/models/track_models.dart';
import 'package:roadbook/utils/geo.dart';
import 'package:roadbook/utils/gpx.dart';

void main() {
  test('GPX 导出：包含 WGS84 轨迹点、高程、时间、标注点并正确转义', () {
    const p1 = TrackPoint(lat: 30.5928, lng: 114.3055, ele: 25.4, timeMs: 1700000000000);
    const p2 = TrackPoint(lat: 30.5938, lng: 114.3065, ele: 38.2, timeMs: 1700000060000);
    final detail = TrackDetail(
      trackId: '123456',
      title: '太平&山<顶>',
      segments: [
        [p1, p2],
      ],
      markers: const [
        TrackMarker(lat: 30.5930, lng: 114.3060, name: '山顶', desc: '休息点'),
      ],
    );
    final xml = buildGpx(title: '太平&山<顶>', detail: detail);

    expect(xml, contains('<gpx version="1.1"'));
    expect(xml, contains('<name>太平&amp;山&lt;顶&gt;</name>'));
    expect(xml, contains('<wpt '));
    expect(xml, contains('<name>山顶</name>'));
    expect(xml, contains('<desc>休息点</desc>'));
    expect(xml, contains('<trkseg>'));
    expect(xml, contains('<ele>25.4</ele>'));
    expect(xml, contains('<time>2023-11-14T22:13:20.000Z</time>'));

    // 轨迹点坐标为 GCJ-02 转为 WGS-84 后的结果
    final w = gcj02ToWgs84(p1.lat, p1.lng);
    expect(
      xml,
      contains(
        'lat="${w.latitude.toStringAsFixed(6)}" lon="${w.longitude.toStringAsFixed(6)}"',
      ),
    );
  });

  test('GPX 导出：reverse 时按反向顺序输出轨迹点', () {
    const p1 = TrackPoint(lat: 30.5928, lng: 114.3055, ele: 25.4);
    const p2 = TrackPoint(lat: 30.5938, lng: 114.3065, ele: 38.2);
    final detail = TrackDetail(
      trackId: '123456',
      title: '反向测试',
      segments: [
        [p1, p2],
      ],
      markers: const [],
    );
    final xml = buildGpx(title: '反向测试', detail: detail, reverse: true);
    final first = gcj02ToWgs84(p1.lat, p1.lng);
    final last = gcj02ToWgs84(p2.lat, p2.lng);
    final p1Tag =
        'lat="${first.latitude.toStringAsFixed(6)}" lon="${first.longitude.toStringAsFixed(6)}"';
    final p2Tag =
        'lat="${last.latitude.toStringAsFixed(6)}" lon="${last.longitude.toStringAsFixed(6)}"';
    expect(xml.indexOf(p2Tag), isNonNegative);
    expect(xml.indexOf(p1Tag), isNonNegative);
    expect(xml.indexOf(p2Tag), lessThan(xml.indexOf(p1Tag)));
  });
}
