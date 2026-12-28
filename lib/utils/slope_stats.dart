import 'dart:math' as math;

import '../models/track_models.dart';
import 'geo.dart';

/// 坡度等级（按 |坡度%| 分档，徒步体感口径）。
enum SlopeBand {
  /// < 8%
  gentle,

  /// 8% – 15%
  moderate,

  /// 15% – 25%
  steep,

  /// ≥ 25%
  severe,
}

const double slopeModeratePercent = 8;
const double slopeSteepPercent = 15;
const double slopeSeverePercent = 25;

/// 坡度百分数（正=爬升，负=下降）→ 等级。
SlopeBand slopeBandOf(double gradePercent) {
  final g = gradePercent.abs();
  if (g < slopeModeratePercent) return SlopeBand.gentle;
  if (g < slopeSteepPercent) return SlopeBand.moderate;
  if (g < slopeSeverePercent) return SlopeBand.steep;
  return SlopeBand.severe;
}

/// 最陡 1 km：沿轨迹任意 1 km 窗口（不足 1 km 时取全程）的最大平均坡度。
class SteepestKilometer {
  const SteepestKilometer({
    required this.startDistance,
    required this.gradePercent,
  });

  final double startDistance;
  final double gradePercent;
}

/// 最长连续爬升段。
class ClimbStretch {
  const ClimbStretch({
    required this.startDistance,
    required this.lengthMeters,
    required this.gainMeters,
  });

  final double startDistance;
  final double lengthMeters;
  final double gainMeters;
}

class SlopeStats {
  const SlopeStats({this.steepestKm, this.longestClimb});

  final SteepestKilometer? steepestKm;
  final ClimbStretch? longestClimb;

  bool get isEmpty => steepestKm == null && longestClimb == null;
}

const double _gridStep = 100.0;
const double _kmWindow = 1000.0;
const double _climbMinLength = 200.0;
const double _climbMinGain = 20.0;
const double _climbMinGrade = 2.0;
const double _climbDipTolerance = 3.0;
const double _climbMaxFlat = 150.0;

class _Pt {
  const _Pt(this.d, this.e);
  final double d;
  final double e;
}

/// 按 [step] 米等距重采样出 (距离, 海拔) 网格，便于按固定窗口统计坡度。
List<_Pt> _grid(List<TrackPoint> points, double step) {
  final cum = cumulativeDistances(points);
  final total = cum.last;
  if (total <= 0 || points.length < 2) return const [];
  final withEle = <_Pt>[];
  for (var i = 0; i < points.length; i++) {
    final e = points[i].ele;
    if (e != null) withEle.add(_Pt(cum[i], e));
  }
  if (withEle.length < 2) return const [];
  final out = <_Pt>[];
  var k = 0;
  for (var d = 0.0; d < total; d += step) {
    while (k < withEle.length - 2 && withEle[k + 1].d < d) {
      k++;
    }
    final a = withEle[k];
    final b = withEle[k + 1];
    final span = b.d - a.d;
    final t = span > 0 ? ((d - a.d) / span).clamp(0.0, 1.0) : 0.0;
    out.add(_Pt(d, a.e + (b.e - a.e) * t));
  }
  out.add(_Pt(total, withEle.last.e));
  return out;
}

double _eleAt(List<_Pt> g, double d) {
  if (d <= g.first.d) return g.first.e;
  if (d >= g.last.d) return g.last.e;
  var lo = 1;
  var hi = g.length - 1;
  while (lo < hi) {
    final mid = (lo + hi) >> 1;
    if (g[mid].d >= d) {
      hi = mid;
    } else {
      lo = mid + 1;
    }
  }
  final a = g[lo - 1];
  final b = g[lo];
  final span = b.d - a.d;
  final t = span > 0 ? (d - a.d) / span : 0.0;
  return a.e + (b.e - a.e) * t;
}

double _gradeOver(List<_Pt> g, double from, double to) {
  final span = to - from;
  if (span <= 0) return 0;
  return (_eleAt(g, to) - _eleAt(g, from)) / span * 100;
}

/// 统计一条轨迹的坡度特征：最陡 1 km 平均坡度、最长连续爬升段。
SlopeStats computeSlopeStats(List<TrackPoint> points) {
  final g = _grid(points, _gridStep);
  if (g.length < 3) return const SlopeStats();
  final total = g.last.d;
  if (total <= 0) return const SlopeStats();

  // 最陡 1 km：滑动窗口取 |平均坡度| 最大者
  SteepestKilometer? steepest;
  final window = math.min(_kmWindow, total);
  var bestAbs = 0.0;
  for (var from = 0.0; from <= total - window + 1e-6; from += _gridStep) {
    final to = from + window;
    final grade = _gradeOver(g, from, to);
    if (steepest == null || grade.abs() > bestAbs) {
      bestAbs = grade.abs();
      steepest = SteepestKilometer(startDistance: from, gradePercent: grade);
    }
  }

  // 最长连续爬升：坡度 ≥2% 连续上升段；平段/轻微回落（≤3 m）不超过 150 m
  // 可视为同一段，更长的平段或明显下降会打断连续性。
  ClimbStretch? longest;
  var inRun = false;
  var runStart = 0.0;
  var runEnd = 0.0;
  var runGain = 0.0;
  var flatStart = -1.0;

  void closeRun() {
    if (inRun) {
      final length = runEnd - runStart;
      if (length >= _climbMinLength && runGain >= _climbMinGain) {
        if (longest == null || length > longest!.lengthMeters) {
          longest = ClimbStretch(
            startDistance: runStart,
            lengthMeters: length,
            gainMeters: runGain,
          );
        }
      }
    }
    inRun = false;
    runGain = 0;
    flatStart = -1;
  }

  for (var i = 1; i < g.length; i++) {
    final step = g[i].d - g[i - 1].d;
    final delta = g[i].e - g[i - 1].e;
    final grade = step > 0 ? delta / step * 100 : 0.0;
    if (grade >= _climbMinGrade) {
      if (!inRun) {
        inRun = true;
        runStart = g[i - 1].d;
        runGain = 0;
      }
      runGain += delta;
      runEnd = g[i].d;
      flatStart = -1;
    } else if (inRun && delta >= -_climbDipTolerance) {
      final from = flatStart < 0 ? g[i - 1].d : flatStart;
      if (g[i].d - from > _climbMaxFlat) {
        closeRun();
      } else {
        flatStart = from;
      }
    } else {
      closeRun();
    }
  }
  closeRun();

  return SlopeStats(steepestKm: steepest, longestClimb: longest);
}