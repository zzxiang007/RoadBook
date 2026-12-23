import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:roadbook/models/track_models.dart';
import 'package:roadbook/utils/track_preview.dart';

void main() {
  test('buildTrackPreview 归一化范围与高程', () {
    final preview = buildTrackPreview([
      const [
        TrackPoint(lat: 30.0, lng: 114.0, ele: 100),
        TrackPoint(lat: 30.001, lng: 114.0, ele: 200),
        TrackPoint(lat: 30.001, lng: 114.001, ele: 150),
      ],
    ]);
    expect(preview, isNotNull);
    expect(preview!.segments, hasLength(1));
    expect(preview.segments.first.length, greaterThanOrEqualTo(2));
    expect(preview.hasElevation, isTrue);
    for (final p in preview.segments.first) {
      expect(p.offset.dx, inInclusiveRange(0.0, 1.0));
      expect(p.offset.dy, inInclusiveRange(0.0, 1.0));
      expect(p.elevation, inInclusiveRange(0.0, 1.0));
    }
    expect(preview.start, preview.segments.first.first.offset);
    expect(preview.end, preview.segments.first.last.offset);
    expect(preview.segments.first.first.elevation, 0.0);
    expect(preview.segments.first.last.elevation, 0.5);
  });

  test('buildTrackPreview 忽略空轨迹与退化轨迹', () {
    expect(buildTrackPreview(const []), isNull);
    expect(
      buildTrackPreview([
        const [TrackPoint(lat: 30.0, lng: 114.0, ele: 10)],
      ]),
      isNull,
    );
    expect(
      buildTrackPreview([
        const [TrackPoint(lat: 0, lng: 0), TrackPoint(lat: 0, lng: 0)],
      ]),
      isNull,
    );
    expect(
      buildTrackPreview([
        const [
          TrackPoint(lat: 30.001, lng: 114.001),
          TrackPoint(lat: 30.001, lng: 114.001),
        ],
      ]),
      isNull,
    );
  });

  test('buildTrackPreview 直线稀疏化并限制单段点数', () {
    final line = [
      for (var i = 0; i < 600; i++)
        TrackPoint(lat: 30.0 + i * 0.00001, lng: 114.0 + i * 0.00001),
    ];
    final preview = buildTrackPreview([line]);
    expect(preview, isNotNull);
    expect(preview!.segments.first.length, lessThanOrEqualTo(140));

    final dense = [
      for (var i = 0; i < 600; i++)
        TrackPoint(
          lat: 30.0 + (i.isEven ? 0.0001 : 0.0),
          lng: 114.0 + i * 0.00002,
        ),
    ];
    final capped = buildTrackPreview([dense], maxPointsPerSegment: 50);
    expect(capped, isNotNull);
    expect(capped!.segments.first.length, lessThanOrEqualTo(50));
  });

  test('buildTrackPreview 保持多段轨迹', () {
    final preview = buildTrackPreview([
      const [
        TrackPoint(lat: 30.0, lng: 114.0),
        TrackPoint(lat: 30.002, lng: 114.0),
      ],
      const [
        TrackPoint(lat: 30.003, lng: 114.001),
        TrackPoint(lat: 30.004, lng: 114.001),
      ],
    ]);
    expect(preview, isNotNull);
    expect(preview!.segments.length, lessThanOrEqualTo(2));
    expect(preview.hasElevation, isFalse);
  });

  test('trackPreviewToJson 往返保留简化点与高程', () {
    final preview = buildTrackPreview([
      const [
        TrackPoint(lat: 30.0, lng: 114.0, ele: 100),
        TrackPoint(lat: 30.001, lng: 114.001, ele: 200),
        TrackPoint(lat: 30.002, lng: 114.0, ele: 150),
      ],
    ]);
    expect(preview, isNotNull);
    final raw = jsonDecode(jsonEncode(trackPreviewToJson(preview)));
    final restored = trackPreviewFromJson(raw);
    expect(restored, isNotNull);
    expect(restored!.hasElevation, isTrue);
    expect(restored.segments.first.length, preview!.segments.first.length);
    expect(
      (restored.segments.first.first.offset.dx -
              preview.segments.first.first.offset.dx)
          .abs(),
      lessThan(0.0002),
    );
    expect(
      (restored.segments.first.first.elevation! -
              preview.segments.first.first.elevation!)
          .abs(),
      lessThan(0.002),
    );
  });

  test('trackPreviewToJson 空预览可缓存且读回为 null', () {
    final raw = jsonDecode(jsonEncode(trackPreviewToJson(null)));
    expect(raw['s'], isEmpty);
    expect(trackPreviewFromJson(raw), isNull);
    expect(trackPreviewFromJson(null), isNull);
  });
}