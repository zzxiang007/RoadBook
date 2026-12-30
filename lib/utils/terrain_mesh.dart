import 'dart:math' as math;
import 'dart:typed_data';

import '../models/track_models.dart';
import 'geo.dart';

/// 3D 地形水平网格最大边数：控制三角面数量，保证旋转 / 缩放交互流畅。
const int kTerrainMaxGridSide = 64;
const int kTerrainMinGridSide = 16;

/// 轨迹线抬离地表的高度（占水平跨度的比例），避免与地形面 z-fighting。
const double kTerrainTrackLift = 0.007;

/// 3D 预览的地形网格：WGS-84 包围盒 + 行主序高程（第 0 行在南、第 0 列在西）。
class TerrainPatch {
  TerrainPatch({
    required this.cols,
    required this.rows,
    required this.heights,
    required this.minLat,
    required this.maxLat,
    required this.minLng,
    required this.maxLng,
    required this.minEle,
    required this.maxEle,
  });

  final int cols;
  final int rows;
  final Float32List heights;
  final double minLat;
  final double maxLat;
  final double minLng;
  final double maxLng;
  final double minEle;
  final double maxEle;

  double get centerLat => (minLat + maxLat) / 2;
  double get centerLng => (minLng + maxLng) / 2;
  double get widthMeters =>
      (maxLng - minLng) * 111320.0 * math.cos(centerLat * math.pi / 180.0);
  double get depthMeters => (maxLat - minLat) * 110540.0;
  double get relief => maxEle - minEle;
}

/// 按包围盒长宽比分配网格行列数：长边最多 [maxSide] 格，短边不少于 [minSide]。
({int cols, int rows}) terrainGridShape(
  double widthMeters,
  double depthMeters, {
  int maxSide = kTerrainMaxGridSide,
  int minSide = kTerrainMinGridSide,
}) {
  final w = math.max(widthMeters, 1.0);
  final d = math.max(depthMeters, 1.0);
  final span = math.max(w, d);
  final cols = (maxSide * w / span).round().clamp(minSide, maxSide);
  final rows = (maxSide * d / span).round().clamp(minSide, maxSide);
  return (cols: cols, rows: rows);
}

double _mercatorY(double lat, double worldPx) {
  final rad = lat.clamp(-85.05112878, 85.05112878) * math.pi / 180.0;
  return (1.0 - math.log(math.tan(rad) + 1.0 / math.cos(rad)) / math.pi) /
      2.0 *
      worldPx;
}

double _bilinear(
  Float32List grid,
  int gw,
  int gh,
  double gx,
  double gy,
) {
  final x = gx.clamp(0.0, gw - 1.0);
  final y = gy.clamp(0.0, gh - 1.0);
  final x0 = x.floor().clamp(0, gw - 2);
  final y0 = y.floor().clamp(0, gh - 2);
  final fx = x - x0;
  final fy = y - y0;
  final i = y0 * gw + x0;
  final top = grid[i] + (grid[i + 1] - grid[i]) * fx;
  final bot = grid[i + gw] + (grid[i + gw + 1] - grid[i + gw]) * fx;
  return top + (bot - top) * fy;
}

/// 从合并的 Terrarium 高程瓦片网格（[mergedW]×[mergedH]，瓦片原点 [tileX0]/[tileY0]）
/// 在 WGS-84 包围盒内双线性采样，生成 [cols]×[rows] 的 [TerrainPatch]。
/// 无效高程用有效值均值兜底；全部无效返回 null。
TerrainPatch? buildTerrainPatchFromTiles({
  required Float32List merged,
  required int mergedW,
  required int mergedH,
  required int tileX0,
  required int tileY0,
  required int tileSize,
  required int zoom,
  required double minLat,
  required double maxLat,
  required double minLng,
  required double maxLng,
  required int cols,
  required int rows,
}) {
  if (cols < 2 || rows < 2 || mergedW < 2 || mergedH < 2) return null;
  if (merged.length < mergedW * mergedH) return null;
  final worldPx = ((1 << zoom) * tileSize).toDouble();
  final originX = tileX0 * tileSize.toDouble();
  final originY = tileY0 * tileSize.toDouble();
  final out = Float32List(cols * rows);
  final valid = Uint8List(cols * rows);
  var minE = double.infinity;
  var maxE = double.negativeInfinity;
  var validCount = 0;
  for (var r = 0; r < rows; r++) {
    final lat = minLat + (maxLat - minLat) * r / (rows - 1);
    final py = _mercatorY(lat, worldPx) - originY;
    for (var c = 0; c < cols; c++) {
      final lng = minLng + (maxLng - minLng) * c / (cols - 1);
      final px = (lng + 180.0) / 360.0 * worldPx - originX;
      final v = _bilinear(merged, mergedW, mergedH, px, py);
      final idx = r * cols + c;
      if (v.isFinite && v > -12000 && v < 9000) {
        out[idx] = v;
        valid[idx] = 1;
        validCount++;
        if (v < minE) minE = v;
        if (v > maxE) maxE = v;
      }
    }
  }
  if (validCount == 0) return null;
  final fallback = (minE + maxE) / 2;
  for (var i = 0; i < out.length; i++) {
    if (valid[i] == 0) out[i] = fallback;
  }
  return TerrainPatch(
    cols: cols,
    rows: rows,
    heights: out,
    minLat: minLat,
    maxLat: maxLat,
    minLng: minLng,
    maxLng: maxLng,
    minEle: minE,
    maxEle: maxE,
  );
}

/// 3D 地形场景：单位化局部坐标（x 向东、y 向北，水平最大跨度约 1），
/// z 以高程中点为 0 并乘垂直夸张；颜色已烘焙西北来光的光照明暗。
class TerrainScene {
  TerrainScene({
    required this.cols,
    required this.rows,
    required this.xs,
    required this.ys,
    required this.zs,
    required this.colors,
    required this.tri,
    required this.trackX,
    required this.trackY,
    required this.trackZ,
    required this.summitIndex,
    required this.minEle,
    required this.maxEle,
    required this.exaggeration,
    required this.spanMeters,
  });

  final int cols;
  final int rows;
  final Float32List xs;
  final Float32List ys;
  final Float32List zs;

  /// 顶点 ARGB 颜色（已乘光照亮度）。
  final Int32List colors;

  /// 三角形顶点索引（每 3 个一组）。
  final Uint16List tri;

  final Float32List trackX;
  final Float32List trackY;
  final Float32List trackZ;

  /// 轨迹最高点在 track 数组中的下标。
  final int summitIndex;
  final double minEle;
  final double maxEle;
  final double exaggeration;
  final double spanMeters;

  int get vertexCount => cols * rows;
  int get triCount => tri.length ~/ 3;
}

const List<double> _terrainStops = [0.0, 0.35, 0.65, 0.88, 1.0];
const List<int> _terrainRgb = [
  0x86A88F, // 低处：鼠尾草绿
  0x9FB394, // 中低：橄榄绿
  0xBDB78D, // 中部：草黄
  0xD0B68E, // 中高：暖砂
  0xE3D7C3, // 高处：浅岩
];

int _terrainRgbAt(double t) {
  final v = t.clamp(0.0, 1.0);
  for (var i = 1; i < _terrainStops.length; i++) {
    if (v <= _terrainStops[i]) {
      final span = _terrainStops[i] - _terrainStops[i - 1];
      final f = span <= 0 ? 0.0 : (v - _terrainStops[i - 1]) / span;
      final a = _terrainRgb[i - 1];
      final b = _terrainRgb[i];
      int mix(int shift) {
        final ca = (a >> shift) & 0xFF;
        final cb = (b >> shift) & 0xFF;
        return (ca + (cb - ca) * f).round().clamp(0, 255);
      }
      return (mix(16) << 16) | (mix(8) << 8) | mix(0);
    }
  }
  return _terrainRgb.last;
}

double _samplePatchGrid(TerrainPatch patch, double rowF, double colF) {
  return _bilinear(patch.heights, patch.cols, patch.rows, colF, rowF);
}

/// 把地形网格与轨迹（GCJ-02 轨迹点）组合成可直接投影绘制的 3D 场景。
TerrainScene buildTerrainScene(
  TerrainPatch patch,
  List<TrackPoint> track, {
  int maxTrackPoints = 260,
}) {
  final cols = patch.cols;
  final rows = patch.rows;
  final n = cols * rows;
  final span = math.max(math.max(patch.widthMeters, patch.depthMeters), 1.0);
  final reliefFrac = patch.relief / span;
  final ex = (0.18 / math.max(reliefFrac, 1e-4)).clamp(1.6, 3.6).toDouble();
  final midEle = (patch.minEle + patch.maxEle) / 2;
  final relief = math.max(patch.relief, 1.0);
  final xScale = patch.widthMeters / span;
  final yScale = patch.depthMeters / span;

  double normZ(double ele) => (ele - midEle) * ex / span;

  final xs = Float32List(n);
  final ys = Float32List(n);
  final zs = Float32List(n);
  final colors = Int32List(n);
  final dxM = math.max(patch.widthMeters / (cols - 1), 1.0);
  final dyM = math.max(patch.depthMeters / (rows - 1), 1.0);

  for (var r = 0; r < rows; r++) {
    final y = (r / (rows - 1) - 0.5) * yScale;
    for (var c = 0; c < cols; c++) {
      final i = r * cols + c;
      final h = patch.heights[i];
      xs[i] = (c / (cols - 1) - 0.5) * xScale;
      ys[i] = y;
      zs[i] = normZ(h);

      // 未夸张的地形梯度求光照，避免把垂直夸张放大成过硬的明暗
      final c0 = math.max(c - 1, 0);
      final c1 = math.min(c + 1, cols - 1);
      final r0 = math.max(r - 1, 0);
      final r1 = math.min(r + 1, rows - 1);
      final gx = (patch.heights[r * cols + c1] - patch.heights[r * cols + c0]) /
          ((c1 - c0) * dxM);
      final gy = (patch.heights[r1 * cols + c] - patch.heights[r0 * cols + c]) /
          ((r1 - r0) * dyM);
      const lx = -0.7071067811865476; // 西北来光：西
      const ly = 0.7071067811865476; // 北
      const lz = 0.7071067811865476;
      final shade = (-gx * lx - gy * ly + lz) /
          math.sqrt(gx * gx + gy * gy + 1.0);
      final brightness = (0.60 + 0.58 * shade).clamp(0.58, 1.20);
      final rgb = _terrainRgbAt((h - patch.minEle) / relief);
      int ch(int shift) =>
          (((rgb >> shift) & 0xFF) * brightness).round().clamp(0, 255);
      colors[i] = 0xFF000000 | (ch(16) << 16) | (ch(8) << 8) | ch(0);
    }
  }

  final tri = Uint16List((cols - 1) * (rows - 1) * 6);
  var t = 0;
  for (var r = 0; r < rows - 1; r++) {
    for (var c = 0; c < cols - 1; c++) {
      final a = r * cols + c;
      final b = a + 1;
      final d = a + cols + 1;
      final e = a + cols;
      tri[t++] = a;
      tri[t++] = b;
      tri[t++] = d;
      tri[t++] = a;
      tri[t++] = d;
      tri[t++] = e;
    }
  }

  // 轨迹抽稀到最多 maxTrackPoints 个点，保留首尾
  final picked = <TrackPoint>[];
  if (track.isNotEmpty) {
    if (track.length <= maxTrackPoints) {
      picked.addAll(track);
    } else {
      final step = (track.length - 1) / (maxTrackPoints - 1);
      for (var i = 0; i < maxTrackPoints; i++) {
        picked.add(track[(i * step).round().clamp(0, track.length - 1)]);
      }
    }
  }
  final tn = picked.length;
  final tx = Float32List(tn);
  final ty = Float32List(tn);
  final tz = Float32List(tn);
  var summit = 0;
  var summitEle = double.negativeInfinity;
  final minLng = patch.minLng;
  final latSpan = math.max(patch.maxLat - patch.minLat, 1e-9);
  final lngSpan = math.max(patch.maxLng - patch.minLng, 1e-9);
  for (var i = 0; i < tn; i++) {
    final p = picked[i];
    final w = gcj02ToWgs84(p.lat, p.lng);
    final colF = ((w.longitude - minLng) / lngSpan * (cols - 1))
        .clamp(0.0, cols - 1.0);
    final rowF = ((w.latitude - patch.minLat) / latSpan * (rows - 1))
        .clamp(0.0, rows - 1.0);
    final h = _samplePatchGrid(patch, rowF, colF);
    tx[i] = (colF / (cols - 1) - 0.5) * xScale;
    ty[i] = (rowF / (rows - 1) - 0.5) * yScale;
    tz[i] = normZ(h) + kTerrainTrackLift;
    final ele = p.ele;
    final e = ele != null && ele.isFinite ? ele : h;
    if (e > summitEle) {
      summitEle = e;
      summit = i;
    }
  }

  return TerrainScene(
    cols: cols,
    rows: rows,
    xs: xs,
    ys: ys,
    zs: zs,
    colors: colors,
    tri: tri,
    trackX: tx,
    trackY: ty,
    trackZ: tz,
    summitIndex: summit,
    minEle: patch.minEle,
    maxEle: patch.maxEle,
    exaggeration: ex,
    spanMeters: span,
  );
}

/// 给定 WGS-84 坐标在 [patch] 上双线性采样地形高度（米）。
double samplePatchHeight(TerrainPatch patch, double lat, double lng) {
  final colF = ((lng - patch.minLng) /
          math.max(patch.maxLng - patch.minLng, 1e-9) *
          (patch.cols - 1))
      .clamp(0.0, patch.cols - 1.0);
  final rowF = ((lat - patch.minLat) /
          math.max(patch.maxLat - patch.minLat, 1e-9) *
          (patch.rows - 1))
      .clamp(0.0, patch.rows - 1.0);
  return _samplePatchGrid(patch, rowF, colF);
}
