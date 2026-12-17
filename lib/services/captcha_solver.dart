import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

/// 阿里云滑块验证码求解：用拼图块的 alpha 轮廓去匹配背景图的边缘强度，
/// 找到缺口横向位置，换算出滑块需要拖动的像素距离（CSS px）。
///
/// 背景图会被拉伸显示（源图宽度一般 296，显示宽度约 300），因此调用方需要
/// 传入背景图的实际显示宽度，返回值单位为 CSS px。
Future<double?> solveCaptchaDrag({
  required Uint8List bgPng,
  required Uint8List piecePng,
  required double displayedBgWidth,
}) async {
  final bg = await _decodeRgba(bgPng);
  final piece = await _decodeRgba(piecePng);
  if (bg == null || piece == null) return null;

  final int W = bg.width;
  final int H = bg.height;
  final int pw = piece.width;
  final int ph = piece.height;
  if (W <= 0 || H <= 0 || pw <= 0 || ph <= 0 || pw >= W || ph > H) return null;

  // 背景亮度 + 梯度强度
  final lum = Float32List(W * H);
  for (int i = 0; i < W * H; i++) {
    final o = i * 4;
    lum[i] = (bg.bytes[o] + bg.bytes[o + 1] + bg.bytes[o + 2]) / 3.0;
  }
  final grad = Float32List(W * H);
  for (int y = 0; y < H; y++) {
    final row = y * W;
    for (int x = 1; x < W - 1; x++) {
      final gx = (lum[row + x + 1] - lum[row + x - 1]) / 2.0;
      final gy = (y > 0 && y < H - 1)
          ? (lum[row + W + x] - lum[row - W + x]) / 2.0
          : 0.0;
      grad[row + x] = math.sqrt(gx * gx + gy * gy);
    }
  }

  // 拼图块不透明区域
  final alpha = Uint8List(pw * ph);
  for (int i = 0; i < pw * ph; i++) {
    alpha[i] = piece.bytes[i * 4 + 3] > 128 ? 1 : 0;
  }
  // 不透明区域边界（与透明像素相邻的像素）
  final bx = <int>[];
  final by = <int>[];
  for (int y = 0; y < ph; y++) {
    for (int x = 0; x < pw; x++) {
      final idx = y * pw + x;
      if (alpha[idx] == 0) continue;
      final edge = x == 0 ||
          x == pw - 1 ||
          y == 0 ||
          y == ph - 1 ||
          alpha[idx - 1] == 0 ||
          alpha[idx + 1] == 0 ||
          alpha[idx - pw] == 0 ||
          alpha[idx + pw] == 0;
      if (edge) {
        bx.add(x);
        by.add(y);
      }
    }
  }
  if (bx.isEmpty) return null;

  // 将轮廓在背景图上横移，边缘强度均值最高的位置即缺口位置
  double bestScore = -1;
  int bestS = 0;
  final maxS = W - pw;
  for (int s = 0; s <= maxS; s++) {
    double sum = 0;
    for (int i = 0; i < bx.length; i++) {
      sum += grad[by[i] * W + bx[i] + s];
    }
    final avg = sum / bx.length;
    if (avg > bestScore) {
      bestScore = avg;
      bestS = s;
    }
  }
  if (bestScore <= 0) return null;
  return bestS * displayedBgWidth / W;
}

class _RgbaImage {
  _RgbaImage(this.width, this.height, this.bytes);
  final int width;
  final int height;
  final Uint8List bytes;
}

Future<_RgbaImage?> _decodeRgba(Uint8List png) async {
  try {
    final codec = await ui.instantiateImageCodec(png);
    final frame = await codec.getNextFrame();
    final image = frame.image;
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (data == null) return null;
      return _RgbaImage(image.width, image.height, data.buffer.asUint8List());
    } finally {
      image.dispose();
      codec.dispose();
    }
  } catch (_) {
    return null;
  }
}
