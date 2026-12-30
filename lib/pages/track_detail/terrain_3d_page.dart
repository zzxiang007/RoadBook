part of '../track_detail_page.dart';

/// 3D 地形预览：本地高程渲染地形网格 + 轨迹，单指拖动旋转、双指缩放。
class _Terrain3DPage extends StatefulWidget {
  const _Terrain3DPage({required this.title, required this.points});

  final String title;
  final List<TrackPoint> points;

  @override
  State<_Terrain3DPage> createState() => _Terrain3DPageState();
}

class _Terrain3DPageState extends State<_Terrain3DPage> {
  TerrainScene? _scene;
  bool _loading = true;
  String? _error;
  double _yaw = 0;
  double _pitch = 0.62;
  double _zoom = 1.0;
  double _scaleStartZoom = 1.0;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    bool online = true;
    try {
      online = await NativeBridge.isNetworkAvailable();
    } catch (_) {}
    try {
      final patch = await loadTerrainPatch(
        widget.points,
        allowNetwork: online,
      );
      if (!mounted) return;
      if (patch == null) {
        setState(() {
          _loading = false;
          _error = '该区域的地形数据暂时无法获取，请检查网络后重试；已缓存等高线的区域可离线预览。';
        });
        return;
      }
      final scene = buildTerrainScene(patch, widget.points);
      setState(() {
        _scene = scene;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '地形数据解析失败，请稍后重试。';
      });
    }
  }

  void _onScaleStart(ScaleStartDetails details) {
    _scaleStartZoom = _zoom;
  }

  void _onScaleUpdate(ScaleUpdateDetails details) {
    setState(() {
      if (details.pointerCount <= 1) {
        _yaw = (_yaw + details.focalPointDelta.dx * 0.008) % (2 * math.pi);
        _pitch = (_pitch - details.focalPointDelta.dy * 0.006).clamp(
          0.30,
          1.15,
        );
      } else {
        _zoom = (_scaleStartZoom * details.scale).clamp(0.75, 2.0);
      }
    });
  }

  void _resetView() {
    AppHaptics.selection();
    setState(() {
      _yaw = 0;
      _pitch = 0.62;
      _zoom = 1.0;
    });
  }

  Widget _buildState() {
    if (_loading) {
      return const SafeArea(
        child: Center(
          child: IosStateView(
            loading: true,
            title: '正在生成 3D 地形',
            message: '读取高程瓦片并构建地形网格',
            scrollable: false,
            compact: true,
          ),
        ),
      );
    }
    return SafeArea(
      child: Center(
        child: IosStateView(
          icon: AppIcons.warning,
          title: '无法加载 3D 地形',
          message: _error,
          scrollable: false,
          compact: true,
          actions: [
            AppStateButton(label: '重试', primary: true, onPressed: _load),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final padding = MediaQuery.paddingOf(context);
    final scene = _scene;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.dark.copyWith(
        statusBarColor: Colors.transparent,
      ),
      child: Scaffold(
        backgroundColor: AppColors.paper,
        body: Stack(
          children: [
            Positioned.fill(
              child: scene != null
                  ? GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onScaleStart: _onScaleStart,
                      onScaleUpdate: _onScaleUpdate,
                      child: CustomPaint(
                        painter: _TerrainPainter(
                          scene: scene,
                          yaw: _yaw,
                          pitch: _pitch,
                          zoom: _zoom,
                          topInset: padding.top,
                          bottomInset: padding.bottom,
                        ),
                        size: Size.infinite,
                      ),
                    )
                  : _buildState(),
            ),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(8, 6, 14, 0),
                  child: Row(
                    children: [
                      const IosBackButton(glass: true),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '3D 地形',
                              style: AppText.nav.copyWith(color: AppColors.ink),
                            ),
                            Text(
                              widget.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppText.bodySmall.copyWith(
                                color: AppColors.inkSub,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (scene != null)
              Positioned(
                top: padding.top + 80,
                right: 14,
                child: _TerrainCompass(angle: _yaw),
              ),
            if (scene != null)
              Positioned(
                left: 14,
                right: 14,
                bottom: padding.bottom + 14,
                child: Row(
                  children: [
                    Expanded(
                      child: GlassSurface(
                        borderRadius: BorderRadius.circular(16),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              AppIcons.terrain3d,
                              size: 18,
                              color: AppColors.forest,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    '拖动旋转 · 双指缩放',
                                    style: AppText.label.copyWith(
                                      color: AppColors.ink,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '海拔 ${scene.minEle.round()} ~ ${scene.maxEle.round()} m',
                                    style: AppText.bodySmall.copyWith(
                                      color: AppColors.inkSub,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    GlassIconButton(
                      icon: AppIcons.refresh,
                      tooltip: '复位视角',
                      onTap: _resetView,
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 右上角罗盘：指针随视角旋转，始终指向北方。
class _TerrainCompass extends StatelessWidget {
  const _TerrainCompass({required this.angle});

  final double angle;

  @override
  Widget build(BuildContext context) {
    return GlassSurface(
      borderRadius: BorderRadius.circular(22),
      padding: const EdgeInsets.all(10),
      child: SizedBox(
        width: 22,
        height: 22,
        child: Transform.rotate(
          angle: angle,
          child: const Icon(
            AppIcons.navigation,
            size: 22,
            color: AppColors.forest,
          ),
        ),
      ),
    );
  }
}

/// 3D 地形绘制：透视投影 + 远到近三角面排序 + 轨迹/起终点/最高点标注。
class _TerrainPainter extends CustomPainter {
  _TerrainPainter({
    required this.scene,
    required this.yaw,
    required this.pitch,
    required this.zoom,
    required this.topInset,
    required this.bottomInset,
  });

  final TerrainScene scene;
  final double yaw;
  final double pitch;
  final double zoom;
  final double topInset;
  final double bottomInset;

  static const double _cameraDistance = 2.6;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = ui.Gradient.linear(
          rect.topCenter,
          rect.bottomCenter,
          const [Color(0xFFF8F5EC), Color(0xFFE6EDE3)],
        ),
    );

    final n = scene.vertexCount;
    final cosY = math.cos(yaw);
    final sinY = math.sin(yaw);
    final cosP = math.cos(pitch);
    final sinP = math.sin(pitch);

    // 1) 归一化透视投影，并按投影范围自适应铺满可用区域
    final un = Float32List(n);
    final vn = Float32List(n);
    final depth = Float32List(n);
    var minU = double.infinity;
    var maxU = double.negativeInfinity;
    var minV = double.infinity;
    var maxV = double.negativeInfinity;
    for (var i = 0; i < n; i++) {
      final x = scene.xs[i];
      final y = scene.ys[i];
      final z = scene.zs[i];
      final xr = x * cosY + y * sinY;
      final yr = -x * sinY + y * cosY;
      final dep = yr * cosP - z * sinP + _cameraDistance;
      final safe = math.max(dep, 0.2);
      final u = xr / safe;
      final v = (yr * sinP + z * cosP) / safe;
      un[i] = u;
      vn[i] = v;
      depth[i] = dep;
      if (u < minU) minU = u;
      if (u > maxU) maxU = u;
      if (v < minV) minV = v;
      if (v > maxV) maxV = v;
    }
    final area = Rect.fromLTRB(
      20,
      topInset + 96,
      size.width - 20,
      size.height - bottomInset - 104,
    );
    final spanU = math.max(maxU - minU, 1e-4);
    final spanV = math.max(maxV - minV, 1e-4);
    final fit = math.min(area.width / spanU, area.height / spanV);
    final scale = fit * zoom;
    final cu = (minU + maxU) / 2;
    final cv = (minV + maxV) / 2;
    final cx = area.center.dx;
    final cy = area.center.dy;

    final positions = Float32List(n * 2);
    for (var i = 0; i < n; i++) {
      positions[i * 2] = cx + (un[i] - cu) * scale;
      positions[i * 2 + 1] = cy - (vn[i] - cv) * scale;
    }

    // 2) 三角面按平均深度从远到近排序，避免前后穿插
    final tri = scene.tri;
    final triCount = scene.triCount;
    final order = List<int>.generate(triCount, (i) => i);
    order.sort((a, b) {
      final ia = a * 3;
      final ib = b * 3;
      final da = depth[tri[ia]] + depth[tri[ia + 1]] + depth[tri[ia + 2]];
      final db = depth[tri[ib]] + depth[tri[ib + 1]] + depth[tri[ib + 2]];
      return db.compareTo(da);
    });
    final sorted = Uint16List(triCount * 3);
    for (var i = 0; i < triCount; i++) {
      final src = order[i] * 3;
      sorted[i * 3] = tri[src];
      sorted[i * 3 + 1] = tri[src + 1];
      sorted[i * 3 + 2] = tri[src + 2];
    }
    final vertices = ui.Vertices.raw(
      ui.VertexMode.triangles,
      positions,
      colors: scene.colors,
      indices: sorted,
    );
    canvas.drawVertices(vertices, BlendMode.srcOver, Paint()..isAntiAlias = false);

    // 3) 轨迹与标注点
    Offset? projectPoint(double x, double y, double z) {
      final xr = x * cosY + y * sinY;
      final yr = -x * sinY + y * cosY;
      final dep = yr * cosP - z * sinP + _cameraDistance;
      if (dep <= 0.2) return null;
      final u = xr / dep;
      final v = (yr * sinP + z * cosP) / dep;
      return Offset(cx + (u - cu) * scale, cy - (v - cv) * scale);
    }

    final tn = scene.trackX.length;
    if (tn >= 2) {
      final path = ui.Path();
      var started = false;
      // 逐点投影并构建折线（保持首尾可见点用于起终点徽标）
      final screen = <Offset>[];
      for (var i = 0; i < tn; i++) {
        final pt = projectPoint(
          scene.trackX[i],
          scene.trackY[i],
          scene.trackZ[i],
        );
        if (pt == null) continue;
        screen.add(pt);
        if (!started) {
          path.moveTo(pt.dx, pt.dy);
          started = true;
        } else {
          path.lineTo(pt.dx, pt.dy);
        }
      }
      if (started) {
        canvas.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3.4
            ..strokeJoin = StrokeJoin.round
            ..strokeCap = StrokeCap.round
            ..color = AppColors.sunrise,
        );
      }
      if (screen.isNotEmpty) {
        _drawEndpointBadge(canvas, screen.first, '起', AppColors.forest);
        _drawEndpointBadge(canvas, screen.last, '终', AppColors.sunrise);
      }

      // 最高点：小圆点 + 海拔胶囊
      final si = scene.summitIndex.clamp(0, tn - 1);
      final summit = projectPoint(
        scene.trackX[si],
        scene.trackY[si],
        scene.trackZ[si],
      );
      if (summit != null) {
        canvas.drawCircle(summit, 5, Paint()..color = AppColors.surface);
        canvas.drawCircle(
          summit,
          5,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2
            ..color = AppColors.sunriseInk,
        );
        _drawSummitPill(canvas, summit, size);
      }
    }
  }

  void _drawEndpointBadge(Canvas canvas, Offset center, String label, Color color) {
    canvas.drawCircle(center, 11, Paint()..color = color);
    canvas.drawCircle(
      center,
      11,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8
        ..color = Colors.white,
    );
    final tp = TextPainter(
      text: TextSpan(
        text: label,
        style: const TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: Colors.white,
          height: 1.0,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, center - Offset(tp.width / 2, tp.height / 2));
  }

  void _drawSummitPill(Canvas canvas, Offset anchor, Size size) {
    final tp = TextPainter(
      text: TextSpan(
        text: '最高 ${scene.maxEle.round()} m',
        style: const TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w500,
          color: AppColors.ink,
          height: 1.1,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    const padX = 8.0;
    const padY = 4.0;
    final w = tp.width + padX * 2;
    final h = tp.height + padY * 2;
    var left = anchor.dx + 10;
    if (left + w > size.width - 10) left = anchor.dx - 10 - w;
    left = left.clamp(8.0, math.max(8.0, size.width - w - 8));
    var top = anchor.dy - h - 8;
    if (top < topInset + 84) top = anchor.dy + 10;
    final rrect = RRect.fromRectAndRadius(
      Rect.fromLTWH(left, top, w, h),
      const Radius.circular(AppRadius.pill),
    );
    canvas.drawRRect(rrect, Paint()..color = AppColors.surface.withValues(alpha: 0.94));
    canvas.drawRRect(
      rrect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.8
        ..color = AppColors.lineSoft,
    );
    tp.paint(canvas, Offset(left + padX, top + padY));
  }

  @override
  bool shouldRepaint(covariant _TerrainPainter oldDelegate) =>
      oldDelegate.scene != scene ||
      oldDelegate.yaw != yaw ||
      oldDelegate.pitch != pitch ||
      oldDelegate.zoom != zoom ||
      oldDelegate.topInset != topInset ||
      oldDelegate.bottomInset != bottomInset;
}
