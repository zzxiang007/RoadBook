import 'dart:math' as math;

import 'package:flutter/painting.dart';

import '../models/track_models.dart';

/// 列表卡片的轨迹缩略图数据：归一化到 0~1 的多段折线与起终点。
class TrackPreviewPoint {
  const TrackPreviewPoint(this.offset, {this.elevation});

  final Offset offset;

  /// 归一化高程 0~1；无高程数据时为 null。
  final double? elevation;
}

class TrackPreview {
  const TrackPreview({
    required this.segments,
    required this.start,
    required this.end,
    required this.hasElevation,
  });

  final List<List<TrackPreviewPoint>> segments;
  final Offset start;
  final Offset end;
  final bool hasElevation;
}

class _SourcePoint {
  const _SourcePoint(this.ele, this.x, this.y);

  final double? ele;
  final double x;
  final double y;
}

/// 把轨迹点简化、等比缩放并居中到缩略图画布。
TrackPreview? buildTrackPreview(
  List<List<TrackPoint>> rawSegments, {
  double aspectRatio = 92 / 80,
  double padding = 0.11,
  int maxPointsPerSegment = 140,
}) {
  final valid = <List<TrackPoint>>[];
  var sumLat = 0.0;
  var count = 0;
  for (final seg in rawSegments) {
    final points = <TrackPoint>[];
    for (final p in seg) {
      if (!p.lat.isFinite || !p.lng.isFinite) continue;
      if (p.lat.abs() > 90 || p.lng.abs() > 180) continue;
      if (p.lat == 0 && p.lng == 0) continue;
      points.add(p);
      sumLat += p.lat;
      count++;
    }
    if (points.length >= 2) valid.add(points);
  }
  if (valid.isEmpty || count == 0) return null;

  final cosLat = math.cos((sumLat / count) * math.pi / 180).clamp(0.2, 1.0);
  final projected = <List<_SourcePoint>>[];
  var minX = double.infinity;
  var maxX = double.negativeInfinity;
  var minY = double.infinity;
  var maxY = double.negativeInfinity;
  for (final seg in valid) {
    final out = <_SourcePoint>[];
    for (final p in seg) {
      final x = p.lng * cosLat;
      final y = -p.lat;
      out.add(_SourcePoint(p.ele, x, y));
      if (x < minX) minX = x;
      if (x > maxX) maxX = x;
      if (y < minY) minY = y;
      if (y > maxY) maxY = y;
    }
    projected.add(out);
  }
  final spanX = maxX - minX;
  final spanY = maxY - minY;
  final maxSpan = math.max(spanX, spanY);
  if (!maxSpan.isFinite || maxSpan < 1e-9) return null;

  final epsilon = maxSpan * 0.006;
  final simplified = <List<_SourcePoint>>[];
  for (final seg in projected) {
    var kept = _douglasPeucker(seg, epsilon);
    if (kept.length > maxPointsPerSegment) {
      kept = _uniformSample(kept, maxPointsPerSegment);
    }
    if (kept.length >= 2) simplified.add(kept);
  }
  if (simplified.isEmpty) return null;

  final pad = padding.clamp(0.0, 0.35);
  final drawW = aspectRatio * (1 - pad * 2);
  final drawH = 1 - pad * 2;
  final scaleX = spanX > 1e-12 ? drawW / spanX : double.infinity;
  final scaleY = spanY > 1e-12 ? drawH / spanY : double.infinity;
  final scale = math.min(scaleX, scaleY);
  if (!scale.isFinite) return null;

  final cx = (minX + maxX) / 2;
  final cy = (minY + maxY) / 2;

  double? minEle;
  double? maxEle;
  for (final seg in simplified) {
    for (final p in seg) {
      final e = p.ele;
      if (e == null || !e.isFinite) continue;
      if (minEle == null || e < minEle) minEle = e;
      if (maxEle == null || e > maxEle) maxEle = e;
    }
  }
  final eleRange = (minEle != null && maxEle != null)
      ? maxEle - minEle
      : 0.0;
  final hasElevation = eleRange >= 0.5;

  Offset normalize(_SourcePoint p) {
    final px = (p.x - cx) * scale + aspectRatio / 2;
    final py = (p.y - cy) * scale + 0.5;
    return Offset(
      (px / aspectRatio).clamp(0.0, 1.0),
      py.clamp(0.0, 1.0),
    );
  }

  final segments = <List<TrackPreviewPoint>>[];
  for (final seg in simplified) {
    final out = <TrackPreviewPoint>[];
    for (final p in seg) {
      final e = p.ele;
      double? norm;
      if (hasElevation && e != null && e.isFinite) {
        norm = ((e - minEle!) / eleRange).clamp(0.0, 1.0);
      }
      out.add(TrackPreviewPoint(normalize(p), elevation: norm));
    }
    segments.add(out);
  }
  if (segments.isEmpty) return null;
  return TrackPreview(
    segments: segments,
    start: segments.first.first.offset,
    end: segments.last.last.offset,
    hasElevation: hasElevation,
  );
}

List<_SourcePoint> _douglasPeucker(List<_SourcePoint> points, double epsilon) {
  final n = points.length;
  if (n <= 2) return points;
  final keep = List<bool>.filled(n, false);
  keep[0] = true;
  keep[n - 1] = true;
  final stack = <(int, int)>[(0, n - 1)];
  final eps2 = epsilon * epsilon;
  while (stack.isNotEmpty) {
    final (a, b) = stack.removeLast();
    if (b <= a + 1) continue;
    final ax = points[a].x;
    final ay = points[a].y;
    final bx = points[b].x;
    final by = points[b].y;
    final dx = bx - ax;
    final dy = by - ay;
    final len2 = dx * dx + dy * dy;
    var maxDist2 = -1.0;
    var index = -1;
    for (var i = a + 1; i < b; i++) {
      final px = points[i].x - ax;
      final py = points[i].y - ay;
      final double dist2;
      if (len2 <= 1e-18) {
        dist2 = px * px + py * py;
      } else {
        final cross = px * dy - py * dx;
        dist2 = cross * cross / len2;
      }
      if (dist2 > maxDist2) {
        maxDist2 = dist2;
        index = i;
      }
    }
    if (index > 0 && maxDist2 > eps2) {
      keep[index] = true;
      stack.add((a, index));
      stack.add((index, b));
    }
  }
  return [
    for (var i = 0; i < n; i++)
      if (keep[i]) points[i],
  ];
}

Map<String, dynamic> trackPreviewToJson(TrackPreview? preview) {
  if (preview == null) return const {'s': []};
  return {
    'e': preview.hasElevation ? 1 : 0,
    's': [
      for (final seg in preview.segments)
        [
          for (final p in seg)
            [
              (p.offset.dx * 10000).round(),
              (p.offset.dy * 10000).round(),
              p.elevation == null ? -1 : (p.elevation! * 1000).round(),
            ],
        ],
    ],
  };
}

TrackPreview? trackPreviewFromJson(Object? raw) {
  if (raw is! Map) return null;
  final rawSegments = raw['s'];
  final hasElevation = raw['e'] == 1;
  if (rawSegments is! List) return null;
  final segments = <List<TrackPreviewPoint>>[];
  for (final seg in rawSegments) {
    if (seg is! List) continue;
    final points = <TrackPreviewPoint>[];
    for (final p in seg) {
      if (p is! List || p.length < 2) continue;
      final x = (p[0] as num?)?.toDouble();
      final y = (p[1] as num?)?.toDouble();
      if (x == null || y == null) continue;
      final eRaw = p.length > 2 ? (p[2] as num?)?.toInt() : null;
      points.add(
        TrackPreviewPoint(
          Offset((x / 10000).clamp(0.0, 1.0), (y / 10000).clamp(0.0, 1.0)),
          elevation: eRaw == null || eRaw < 0
              ? null
              : (eRaw / 1000).clamp(0.0, 1.0),
        ),
      );
    }
    if (points.length >= 2) segments.add(points);
  }
  if (segments.isEmpty) return null;
  return TrackPreview(
    segments: segments,
    start: segments.first.first.offset,
    end: segments.last.last.offset,
    hasElevation: hasElevation,
  );
}

List<_SourcePoint> _uniformSample(List<_SourcePoint> points, int limit) {
  if (points.length <= limit || limit < 2) return points;
  final out = <_SourcePoint>[];
  final step = (points.length - 1) / (limit - 1);
  for (var i = 0; i < limit; i++) {
    final idx = (i * step).round().clamp(0, points.length - 1).toInt();
    if (out.isEmpty || !identical(out.last, points[idx])) {
      out.add(points[idx]);
    }
  }
  return out;
}