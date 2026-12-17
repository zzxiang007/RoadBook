import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/track_models.dart';
import '../services/contour_service.dart';
import '../services/engine_scope.dart';
import '../services/favorites_store.dart';
import '../services/location_service.dart';
import '../services/map_tile_cache.dart';
import '../services/native_bridge.dart';
import '../services/offline_manager.dart';
import '../services/photo_cache.dart';
import '../services/weather_service.dart';
import '../theme.dart';
import '../utils/error_sanitizer.dart';
import '../utils/formatters.dart';
import '../utils/geo.dart';
import '../utils/gpx.dart';
import '../widgets/alpine_decor.dart';
import '../widgets/alpine_motion.dart';
import '../widgets/api_error_view.dart';
import '../widgets/elevation_chart.dart';
import '../widgets/outdoor_icons.dart';
import '../widgets/outdoor_states.dart';
import '../widgets/ui_kit.dart';
import 'login_page.dart';

/// 轨迹详情：高德底图 + 轨迹线 + 关键数据 + 海拔剖面 + 照片 + 天气。
class TrackDetailPage extends StatefulWidget {
  const TrackDetailPage({super.key, required this.summary});

  final TrackSummary summary;

  @override
  State<TrackDetailPage> createState() => _TrackDetailPageState();
}

class _TrackDetailPageState extends State<TrackDetailPage> {
  bool _loading = true;
  bool _refreshing = false;
  TrackFetchResult? _result;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 首帧前就发起读取（命中缓存时首帧即可展示），比 postFrameCallback 早一帧
    if (!_started) {
      _started = true;
      _load();
    }
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() => _loading = true);
    final engine = EngineScope.of(context);
    final r = await engine.fetchTrack(widget.summary);
    if (!mounted) return;
    setState(() {
      _result = r;
      _loading = false;
    });
    // 首屏（轨迹点/地图/海拔）先展示，缺失或上次失败的标注点/相册随后单独补拉
    final detail = r.detail;
    if (detail != null && !detail.extrasComplete) {
      unawaited(_loadExtras());
    }
  }

  /// 分阶段补拉附属模块：只补缺失或上次失败的模块，失败不打断当前页面，
  /// 且失败状态会保留到下次进入自动重试。
  Future<void> _loadExtras({bool notify = false}) async {
    if (!mounted) return;
    final engine = EngineScope.of(context);
    final out = await engine.fetchTrackExtras(widget.summary);
    if (!mounted) return;
    final d = out.detail;
    if (d != null && !identical(d, _result?.detail) && _result?.detail != null) {
      setState(() => _result = TrackFetchResult.ok(d));
    }
    if (notify && out.error != null && mounted) {
      showIosToast(
        context,
        out.needLogin ? '未登录两步路，请先登录' : out.error!,
      );
    }
  }

  Future<void> _login() async {
    final ok = await presentLogin(context);
    if (ok == true) _load();
  }

  Future<void> _toggleFavorite() async {
    AppHaptics.selection();
    final added = await FavoritesStore.toggle(widget.summary);
    if (!mounted) return;
    if (added) {
      AppHaptics.success();
      // 收藏即后台预缓存离线包：详情、照片、底图依次缓存，之后无网也能秒开
      final engine = EngineScope.of(context);
      unawaited(OfflineManager.enqueue(widget.summary, engine));
    }
    showIosToast(context, added ? '已收藏 · 正在后台备离线包' : '已取消收藏');
  }

  /// 刷新：跳过本地缓存重新拉取；失败时保留当前内容并给出提示。
  Future<void> _refresh() async {
    if (_refreshing) return;
    AppHaptics.light();
    setState(() => _refreshing = true);
    final engine = EngineScope.of(context);
    final r = await engine.fetchTrack(widget.summary, forceRefresh: true);
    if (!mounted) return;
    final bool replace = r.detail != null || _result?.detail == null;
    // 已有内容时刷新失败：保留当前详情，仅提示失败
    final String? toast = replace
        ? null
        : classifyApiError(
            r.error,
            needLogin: r.needLogin,
            fallback: '刷新失败，请稍后重试',
          ).message;
    setState(() {
      _refreshing = false;
      if (replace) {
        _result = r;
        _loading = false;
      }
    });
    if (toast != null && mounted) showIosToast(context, toast);
    // 刷新拿到新的轨迹点后，再分阶段补拉/刷新附属模块（标注点、相册）
    final detail = r.detail;
    if (replace && detail != null && !detail.extrasComplete) {
      unawaited(_loadExtras(notify: true));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        leading: IosBackButton(
          onTap: () {
            if (Navigator.of(context).canPop()) Navigator.of(context).pop();
          },
        ),
        title: Text(
          () {
            final loaded = _result?.detail?.title.trim() ?? '';
            return loaded.isNotEmpty ? loaded : widget.summary.cleanTitle;
          }(),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          ValueListenableBuilder<List<TrackSummary>>(
            valueListenable: FavoritesStore.changes,
            builder: (_, favs, __) {
              final fav = favs.any((e) => e.href == widget.summary.href);
              return IconButton(
                tooltip: fav ? '取消收藏' : '收藏',
                onPressed: _loading ? null : _toggleFavorite,
                icon: AnimatedSwitcher(
                  duration: AppMotion.fast,
                  switchInCurve: AppMotion.easeOut,
                  switchOutCurve: Curves.easeIn,
                  transitionBuilder: (child, anim) => ScaleTransition(
                    scale: Tween<double>(begin: 0.72, end: 1).animate(anim),
                    child: FadeTransition(opacity: anim, child: child),
                  ),
                  child: Icon(
                    AppIcons.favorite,
                    key: ValueKey(fav),
                    size: 21,
                    color: fav ? AppColors.sunrise : AppColors.textSub,
                  ),
                ),
              );
            },
          ),
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: _refreshing
                ? const SizedBox(
                    width: 44,
                    height: 44,
                    child: Center(
                      child: AlpineLoader(size: 22),
                    ),
                  )
                : IconButton(
                    tooltip: '刷新',
                    onPressed: _loading ? null : _refresh,
                    icon: const Icon(
                      AppIcons.refresh,
                      size: 21,
                      color: AppColors.textSub,
                    ),
                  ),
          ),
        ],
      ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return const IosStateView(loading: true, title: '正在铺开等高线…');
    }

    final result = _result;
    if (result == null) {
      return ApiErrorView(
        key: ValueKey(result),
        error: const ApiErrorInfo(ApiErrorKind.other, '请稍后重试'),
        onRetry: _load,
        onLogin: _login,
      );
    }

    if (result.needLogin) {
      return ApiErrorView(
        key: ValueKey(result),
        error: const ApiErrorInfo(ApiErrorKind.needLogin, '未登录两步路，请先登录'),
        onRetry: _load,
        onLogin: _login,
      );
    }

    if (result.detail == null) {
      return ApiErrorView(
        key: ValueKey(result),
        error: classifyApiError(result.error, fallback: '轨迹加载失败，请稍后重试'),
        onRetry: _load,
        onLogin: _login,
      );
    }

    return _DetailView(
      key: ValueKey(widget.summary.href),
      detail: result.detail!,
      summary: widget.summary,
      onRefresh: _refresh,
    );
  }
}

class _DetailView extends StatefulWidget {
  const _DetailView({
    super.key,
    required this.detail,
    required this.summary,
    required this.onRefresh,
  });

  final TrackDetail detail;
  final TrackSummary summary;
  final Future<void> Function() onRefresh;

  @override
  State<_DetailView> createState() => _DetailViewState();
}

class _DetailViewState extends State<_DetailView> {
  final MapController _map = MapController();
  final LocationService _location = LocationService();
  final bool _mapReady = true;

  // 实时定位：只在当前页面生命周期内使用，不保存历史位置。
  // 用 ValueNotifier 驱动地图标记，定位刷新不再重建整页。
  final ValueNotifier<LatLng?> _myGcj = ValueNotifier<LatLng?>(null);
  StreamSubscription<MyLocation>? _posSub;
  bool _locating = false;

  // 剖面图 / 地图联动选中的轨迹距离（米）：
  // 拖动游标只触发剖面重绘与游标标记更新，不重建页面与底图。
  final ValueNotifier<double?> _selectedDist = ValueNotifier<double?>(null);

  // 离线地图预下载进度：只重建工具按钮一行
  final ValueNotifier<({bool saving, int done, int total})> _offline =
      ValueNotifier<({bool saving, int done, int total})>((saving: false, done: 0, total: 0));

  // 海拔剖面是否处于放大查看状态：放大时压缩地图高度，让地图与剖面同屏联动
  bool _chartZoomed = false;

  // 未来一周天气（按轨迹起点坐标）
  List<DayWeather> _weather = const [];

  // 几何数据只算一次：剖面拖动 / 定位更新时不再重建几千个对象
  late List<TrackPoint> _flat;
  late List<LatLng> _latLngs;
  late LatLngBounds _bounds;
  late MapOptions _mapOptions;
  late List<Polyline> _polylines;
  late List<Marker> _baseMarkers;
  // 图层 widget 实例固定复用：页面重建时 flutter_map 不会重新投影/抽稀轨迹线
  late PolylineLayer _basePolylineLayer;
  late MarkerLayer _baseMarkerLayer;

  // 底图图层实例固定复用：拖动剖面 / 定位更新重建页面时跳过瓦片层子树重建
  final TileLayer _tileLayer = buildAmapTileLayer();

  @override
  void initState() {
    super.initState();
    _initGeometry();
    _startLocation();
    _loadWeather();
  }

  @override
  void dispose() {
    _posSub?.cancel();
    unawaited(LocationService.clearSaved());
    _myGcj.dispose();
    _selectedDist.dispose();
    _offline.dispose();
    super.dispose();
  }

  /// 获取定位权限并持续监听实时位置；只在详情页显示蓝点，不做其他功能。
  Future<void> _startLocation({bool showFeedback = false}) async {
    if (!mounted) return;
    if (showFeedback) {
      AppHaptics.light();
      setState(() => _locating = true);
    }
    final r = await _location.current();
    if (!mounted) return;
    if (r.failure != null || r.location == null) {
      if (showFeedback) {
        setState(() => _locating = false);
        final msg = r.failure?.message ?? '';
        final friendly = msg.contains('未开启')
            ? '请先在系统设置中开启定位'
            : (msg.contains('权限')
                ? '未获得定位权限，请在系统设置中允许'
                : '无法获取当前位置，请检查系统定位设置');
        showIosToast(context, friendly);
      }
      return;
    }
    _applyLocation(r.location!);
    _posSub?.cancel();
    _posSub = _location.watch().listen(
      (loc) {
        if (mounted) _applyLocation(loc);
      },
      onError: (_) {},
      cancelOnError: false,
    );
  }

  void _applyLocation(MyLocation loc) {
    if (!mounted) return;
    // GPS 是 WGS-84，轨迹点与高德底图是 GCJ-02
    final gcj = wgs84ToGcj02(loc.lat, loc.lng);
    final prev = _myGcj.value;
    // 原地 GPS 抖动（不足 1 米）不重算/重建页面
    if (prev != null && !_locating && _metersBetween(prev, gcj) < 1.0) return;
    _myGcj.value = gcj;
    if (_locating) setState(() => _locating = false);
  }

  static double _metersBetween(LatLng a, LatLng b) {
    const r = 6371000.0;
    final dLat = (b.latitude - a.latitude) * math.pi / 180;
    final dLng = (b.longitude - a.longitude) * math.pi / 180;
    final h = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(a.latitude * math.pi / 180) *
            math.cos(b.latitude * math.pi / 180) *
            math.sin(dLng / 2) *
            math.sin(dLng / 2);
    return 2 * r * math.asin(math.sqrt(h.clamp(0.0, 1.0)));
  }

  /// 我的位置按钮：已有位置则把地图移到我的位置；还没有则重新请求定位。
  void _centerOnMe() {
    AppHaptics.light();
    final me = _myGcj.value;
    if (me == null) {
      _startLocation(showFeedback: true);
      return;
    }
    try {
      _map.move(me, math.max(_map.camera.zoom, 15));
    } catch (_) {}
  }

  @override
  void didUpdateWidget(covariant _DetailView oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 刷新拿到新轨迹点时才重建几何数据，保留地图视角与定位/选中状态。
    // 补拉标注点/相册只会产生新的 TrackDetail 包装对象（segments 仍是同一列表），
    // 不应重复投影轨迹点、重建折线与底图配置，否则会连带触发剖面动画重播。
    if (!identical(oldWidget.detail, widget.detail) &&
        !identical(oldWidget.detail.segments, widget.detail.segments)) {
      _initGeometry();
    }
  }

  void _initGeometry() {
    final d = widget.detail;
    _flat = d.flatPoints;
    _latLngs = [for (final p in _flat) LatLng(p.lat, p.lng)];
    _bounds = LatLngBounds.fromPoints(_latLngs);

    _mapOptions = _latLngs.length > 1
        ? MapOptions(
            initialCameraFit: CameraFit.bounds(
              bounds: _bounds,
              padding: const EdgeInsets.fromLTRB(28, 28, 28, 52),
            ),
            minZoom: 3,
            maxZoom: 18,
            backgroundColor: const Color(0xFFE8EEE7),
            interactionOptions: const InteractionOptions(
              flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
            ),
            // 轻点地图直接进入全屏地图：不用刻意去找右上角的小按钮
            onTap: (_, __) => _openFullMap(),
          )
        : MapOptions(
            initialCenter: _latLngs.isEmpty ? const LatLng(30.5928, 114.3055) : _latLngs.first,
            initialZoom: 15,
            minZoom: 3,
            maxZoom: 18,
            backgroundColor: const Color(0xFFE8EEE7),
            interactionOptions: const InteractionOptions(
              flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
            ),
            onTap: (_, __) => _openFullMap(),
          );

    _polylines = [
      Polyline(
        points: _latLngs,
        strokeWidth: 7,
        color: Colors.white.withValues(alpha: 0.92),
      ),
      Polyline(
        points: _latLngs,
        strokeWidth: 4.2,
        color: AppColors.tint,
      ),
    ];

    // 过滤空文本标注点（Dart 侧兜底，兼容旧缓存/桥接数据）
    final markers = d.markers
        .where((m) => m.name.trim().isNotEmpty || (m.desc ?? '').trim().isNotEmpty)
        .toList();
    _baseMarkers = <Marker>[
      for (final m in markers)
        Marker(
          point: LatLng(m.lat, m.lng),
          width: 26,
          height: 26,
          child: GestureDetector(
            onTap: () => _showMarker(m),
            child: Container(
              decoration: BoxDecoration(
                color: AppColors.accent,
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 2.5),
                boxShadow: const [
                  BoxShadow(color: Color(0x44000000), blurRadius: 4, offset: Offset(0, 1)),
                ],
              ),
              child: const Icon(AppIcons.location, size: 12, color: Colors.white),
            ),
          ),
        ),
      if (_latLngs.length > 1)
        Marker(
          point: _latLngs.first,
          width: 28,
          height: 28,
          child: const _EndpointBadge(label: '起', color: AppColors.forestMid),
        ),
      if (_latLngs.length > 1)
        Marker(
          point: _latLngs.last,
          width: 28,
          height: 28,
          child: const _EndpointBadge(label: '终', color: AppColors.sunrise),
        ),
    ];
    _basePolylineLayer = PolylineLayer(polylines: _polylines);
    _baseMarkerLayer = MarkerLayer(markers: _baseMarkers);
  }

  Future<void> _loadWeather() async {
    final pts = widget.detail.flatPoints;
    if (pts.isEmpty) return;
    final start = pts.first;
    final list = await WeatherService.instance.forecast(start.lat, start.lng);
    if (!mounted) return;
    setState(() => _weather = list);
  }

  void _refit() {
    if (!_mapReady) return;
    AppHaptics.light();
    try {
      _map.fitCamera(
        CameraFit.bounds(
          bounds: _bounds,
          padding: const EdgeInsets.fromLTRB(28, 28, 28, 52),
        ),
      );
    } catch (_) {
      // 地图尚未完成挂载时忽略
    }
    _selectedDist.value = null;
  }

  /// 剖面图选中某段距离：只更新地图游标与剖面画布，保持地图视野稳定，
  /// 不重建整个详情页（拖动时 60fps 流畅）。
  void _onSelectDistance(double dist) {
    if (!mounted) return;
    if (_selectedDist.value == dist) return;
    _selectedDist.value = dist;
  }

  void _showMarker(TrackMarker m) {
    AppHaptics.light();
    showIosToast(context, m.name);
  }

  /// 导航到轨迹起点（调起高德/百度，未安装时退回系统地图）。
  Future<void> _navigateToStart() async {
    if (_flat.isEmpty) {
      showIosToast(context, '轨迹暂无起点信息');
      return;
    }
    AppHaptics.light();
    final p = _flat.first;
    final ok = await NativeBridge.openNavigation(
      lat: p.lat,
      lng: p.lng,
      name: widget.summary.cleanTitle,
    );
    if (!mounted) return;
    if (!ok) showIosToast(context, '未找到可用的地图应用');
  }

  /// 导出 GPX 到系统下载目录（GCJ-02 转 WGS-84）。
  Future<void> _exportGpx() async {
    AppHaptics.light();
    if (_flat.isEmpty) {
      showIosToast(context, '轨迹暂无坐标，无法导出');
      return;
    }
    final gpx = buildGpx(title: widget.summary.cleanTitle, detail: widget.detail);
    var safe = widget.summary.cleanTitle
        .replaceAll(RegExp(r'[\\/:*?"<>|\s]+'), '_')
        .replaceAll(RegExp(r'\.{2,}'), '')
        .replaceAll(RegExp(r'_+'), '_');
    if (safe.length > 36) safe = safe.substring(0, 36);
    safe = safe.replaceAll(RegExp(r'^[_.]+|[_.]+$'), '');
    if (safe.isEmpty) safe = 'track';
    final idPart = widget.detail.trackId.replaceAll(RegExp(r'[^0-9A-Za-z]'), '');
    final suffix = idPart.isEmpty
        ? DateTime.now().millisecondsSinceEpoch.toString()
        : (idPart.length > 12 ? idPart.substring(0, 12) : idPart);
    final fileName = '${safe}_$suffix.gpx';
    final path = await NativeBridge.saveGpx(fileName: fileName, content: gpx);
    if (!mounted) return;
    if (path == null) {
      showIosToast(context, '导出失败，请稍后重试');
      return;
    }
    AppHaptics.success();
    await _showExportDone(fileName: fileName, path: path, content: gpx);
  }

  /// 导出成功后的结果弹层：告知保存位置，并支持分享文件 / 复制路径。
  Future<void> _showExportDone({
    required String fileName,
    required String path,
    required String content,
  }) async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) {
        final bottom = MediaQuery.paddingOf(ctx).bottom;
        return Container(
          padding: EdgeInsets.fromLTRB(20, 10, 20, 16 + bottom),
          decoration: const BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.sheet)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: AppColors.line,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(height: 18),
              Container(
                width: 54,
                height: 54,
                decoration: BoxDecoration(
                  color: AppColors.forest.withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                ),
                child: const Icon(AppIcons.check, size: 30, color: AppColors.forest),
              ),
              const SizedBox(height: 12),
              const Text(
                'GPX 已导出',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textMain,
                ),
              ),
              const SizedBox(height: 5),
              Text(
                fileName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13, color: AppColors.textSub),
              ),
              const SizedBox(height: 16),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.fromLTRB(14, 11, 14, 12),
                decoration: BoxDecoration(
                  color: AppColors.surfaceAlt,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AppColors.lineSoft),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '保存位置',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textTertiary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    SelectableText(
                      path,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textMain,
                      ),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      '可在「文件管理 → 下载 → 找轨迹」里找到',
                      style: TextStyle(fontSize: 12, color: AppColors.textSub),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: _ExportActionButton(
                      icon: AppIcons.share,
                      label: '分享文件',
                      primary: true,
                      onTap: () async {
                        Navigator.of(ctx).pop();
                        final ok = await NativeBridge.shareGpx(
                          fileName: fileName,
                          content: content,
                          title: widget.summary.cleanTitle,
                        );
                        if (!mounted) return;
                        if (!ok) showIosToast(context, '没有可用的分享应用');
                      },
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _ExportActionButton(
                      icon: AppIcons.copy,
                      label: '复制路径',
                      onTap: () async {
                        await Clipboard.setData(ClipboardData(text: path));
                        if (!ctx.mounted) return;
                        Navigator.of(ctx).pop();
                        if (!mounted) return;
                        AppHaptics.selection();
                        showIosToast(context, '保存路径已复制');
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              AppPressable(
                onTap: () => Navigator.of(ctx).pop(),
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  height: 40,
                  alignment: Alignment.center,
                  child: const Text(
                    '完成',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textSub,
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  /// 一键离线：缓存整条轨迹的详情、相册照片与高精度底图瓦片，出发前有网时备好。
  Future<void> _saveOffline() async {
    final href = widget.summary.href;
    if (_offline.value.saving || OfflineManager.isBusy(href)) return;
    if (_flat.isEmpty) {
      showIosToast(context, '轨迹暂无坐标，无法离线缓存');
      return;
    }
    if (OfflineManager.isComplete(href)) {
      AppHaptics.light();
      showIosToast(context, '整条轨迹已离线，进山没信号也能看');
      return;
    }
    AppHaptics.light();
    _offline.value = (saving: true, done: 0, total: 0);
    final engine = EngineScope.of(context);
    final r = await OfflineManager.enqueue(
      widget.summary,
      engine,
      includeTiles: true,
      onProgress: (p) {
        if (!mounted) return;
        final f = p.fraction;
        _offline.value = (
          saving: true,
          done: f == null ? 0 : (f * 100).round(),
          total: f == null ? 0 : 100,
        );
      },
    );
    if (!mounted) return;
    _offline.value = (saving: false, done: 100, total: 100);
    final pack = r.pack ?? OfflineManager.packFor(href);
    if (!r.ok || pack == null) {
      showIosToast(context, r.error ?? '离线没备好，检查网络后再试');
      return;
    }
    if (pack.complete) {
      AppHaptics.success();
      showIosToast(context, '已离线：详情、照片和底图都备好了');
    } else if (!pack.photosReady) {
      showIosToast(
        context,
        '详情已缓存，照片 ${pack.photosCached}/${pack.photosTotal} 张，可稍后重试',
      );
    } else if (pack.hasTiles && !pack.tilesReady) {
      showIosToast(
        context,
        '照片已离线，底图已缓存 ${pack.tilesOk}/${pack.tilesTotal} 张，其余待联网重试',
      );
    } else {
      showIosToast(context, '离线缓存已完成');
    }
  }

  /// 全屏查看地图（保留当前视角与轨迹线，可缩放/回到我的位置/适应轨迹）。
  void _openFullMap() {
    AppHaptics.light();
    LatLng? center;
    double? zoom;
    try {
      center = _map.camera.center;
      zoom = _map.camera.zoom;
    } catch (_) {}
    LatLng? selected;
    final selectedDist = _selectedDist.value;
    if (selectedDist != null && _flat.isNotEmpty) {
      final p = pointAtDistance(points: _flat, distance: selectedDist);
      selected = LatLng(p.lat, p.lng);
    }
    final markers = widget.detail.markers
        .where((m) => m.name.trim().isNotEmpty || (m.desc ?? '').trim().isNotEmpty)
        .toList();
    final fallbackCenter = _latLngs.isNotEmpty
        ? _latLngs.first
        : const LatLng(30.5928, 114.3055);
    Navigator.of(context).push(
      PageRouteBuilder<void>(
        opaque: true,
        transitionDuration: const Duration(milliseconds: 260),
        reverseTransitionDuration: const Duration(milliseconds: 220),
        pageBuilder: (_, __, ___) => _FullMapPage(
          title: widget.summary.cleanTitle,
          polylines: _polylines,
          markers: markers,
          points: _flat,
          bounds: _bounds,
          initialCenter: center ?? fallbackCenter,
          initialZoom: zoom ?? 14.0,
          selectedPoint: selected,
        ),
        transitionsBuilder: (_, animation, __, child) =>
            FadeTransition(opacity: animation, child: child),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.detail;
    final flat = _flat;
    final latLngs = _latLngs;
    final screenH = MediaQuery.sizeOf(context).height;
    // 剖面放大时压缩关键数据卡，把省出的空间让给地图，地图与剖面同屏联动
    final mapHeight = _chartZoomed
        ? (screenH * 0.54).clamp(340.0, 480.0)
        : (screenH * 0.44).clamp(290.0, 410.0);

    return Column(
      children: [
        Expanded(
          child: CustomScrollView(
      physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
      slivers: [
        CupertinoSliverRefreshControl(
          onRefresh: widget.onRefresh,
        ),
        SliverList.list(
          children: [
        FadeSlideIn(
          child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          child: Container(
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(24),
              boxShadow: AppShadows.floating,
            ),
            padding: const EdgeInsets.all(1),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(23),
              child: AnimatedContainer(
                duration: AppMotion.normal,
                curve: AppMotion.easeOut,
                height: mapHeight,
                child: Stack(
                children: [
                  RepaintBoundary(
                    child: FlutterMap(
                      mapController: _map,
                      options: _mapOptions,
                      children: [
                        _tileLayer,
                        _basePolylineLayer,
                        _baseMarkerLayer,
                        // 剖面游标标记：只监听选中距离，拖动时不重建底图与页面
                        ValueListenableBuilder<double?>(
                          valueListenable: _selectedDist,
                          builder: (_, dist, __) {
                            if (dist == null || latLngs.isEmpty) {
                              return const MarkerLayer(markers: []);
                            }
                            final p = pointAtDistance(points: flat, distance: dist);
                            return MarkerLayer(markers: [
                              Marker(
                                point: LatLng(p.lat, p.lng),
                                width: 30,
                                height: 40,
                                // 箭头尖端对准轨迹点，不做信息气泡（信息已在剖面图展示，避免重复）。
                                alignment: Alignment.bottomCenter,
                                child: const _TrackPointer(),
                              ),
                            ]);
                          },
                        ),
                        // 我的位置蓝点：只监听定位变化
                        ValueListenableBuilder<LatLng?>(
                          valueListenable: _myGcj,
                          builder: (_, me, __) => MarkerLayer(markers: [
                            if (me != null)
                              Marker(
                                point: me,
                                width: 40,
                                height: 40,
                                child: const _MyLocationBadge(),
                              ),
                          ]),
                        ),
                      ],
                    ),
                  ),
                  Positioned(
                    top: 10,
                    right: 10,
                    child: GlassIconButton(
                      icon: AppIcons.fullscreen,
                      iconSize: 19,
                      iconColor: AppColors.textMain,
                      tooltip: '全屏地图',
                      size: 42,
                      onTap: _openFullMap,
                    ),
                  ),
                  Positioned(
                    right: 10,
                    bottom: 58,
                    child: ValueListenableBuilder<LatLng?>(
                      valueListenable: _myGcj,
                      builder: (_, me, __) => GlassIconButton(
                        icon: AppIcons.myLocation,
                        iconSize: 18,
                        iconColor: me != null ? AppColors.blue : AppColors.textMain,
                        tooltip: '我的位置',
                        size: 42,
                        onTap: _locating ? null : _centerOnMe,
                      ),
                    ),
                  ),
                  Positioned(
                    right: 10,
                    bottom: 10,
                    child: GlassIconButton(
                      icon: AppIcons.fitTrack,
                      iconSize: 19,
                      tooltip: '适应轨迹',
                      size: 42,
                      onTap: _refit,
                    ),
                  ),
                  Positioned(
                    left: 10,
                    bottom: 10,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.72),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: const Text(
                        '© 高德地图',
                        style: TextStyle(fontSize: 9.5, color: Color(0xFF5F6F69)),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          ),
        ),
        ),
        const SizedBox(height: 12),
        FadeSlideIn(
          delay: const Duration(milliseconds: 60),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: AnimatedSize(
              duration: AppMotion.normal,
              curve: AppMotion.easeOut,
              alignment: Alignment.topCenter,
              child: _KeyFactsCard(
                detail: d,
                publishDate: widget.summary.publishDate,
                compact: _chartZoomed,
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        FadeSlideIn(
          delay: const Duration(milliseconds: 130),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: SectionCard(
              padding: const EdgeInsets.fromLTRB(16, 15, 16, 12),
              child: ElevationChart(
                points: flat,
                selectedDist: _selectedDist,
                onSelect: _onSelectDistance,
                onZoomChanged: (zoomed) {
                  if (!mounted || zoomed == _chartZoomed) return;
                  setState(() => _chartZoomed = zoomed);
                },
              ),
            ),
          ),
        ),
        if (d.images.isNotEmpty) ...[
          const SizedBox(height: 12),
          FadeSlideIn(
            delay: const Duration(milliseconds: 190),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: _PhotoStrip(images: d.images),
            ),
          ),
        ],
        if (_weather.isNotEmpty) ...[
          const SizedBox(height: 12),
          FadeSlideIn(
            delay: const Duration(milliseconds: 190),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: _WeatherCard(days: _weather),
            ),
          ),
        ],
            const SizedBox(height: 24),
          ],
        ),
      ],
          ),
        ),
        _buildBottomActions(),
      ],
    );
  }

  /// 底部固定操作栏：导航到起点 / 导出 GPX / 一键离线，随时可点。
  Widget _buildBottomActions() {
    final href = widget.summary.href;
    return Container(
      decoration: const BoxDecoration(
        color: AppColors.surface,
        border: Border(top: BorderSide(color: AppColors.lineSoft, width: 1)),
        boxShadow: [
          BoxShadow(color: Color(0x140A3F31), blurRadius: 16, offset: Offset(0, -4)),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
          child: AnimatedBuilder(
            animation: Listenable.merge([
              _offline,
              OfflineManager.packs,
              OfflineManager.progress,
            ]),
            builder: (_, __) {
              final st = _offline.value;
              final busy = st.saving || OfflineManager.isBusy(href);
              final ready = OfflineManager.isComplete(href);
              var done = st.done;
              var total = st.total;
              if (!st.saving) {
                final p = OfflineManager.progressFor(href);
                if (p != null) {
                  final f = p.fraction;
                  done = f == null ? 0 : (f * 100).round();
                  total = f == null ? 0 : 100;
                }
              }
              return _DetailActions(
                savingOffline: busy,
                offlineReady: ready,
                offlineDone: done,
                offlineTotal: total,
                onNavigate: _navigateToStart,
                onExport: _exportGpx,
                onOffline: _saveOffline,
              );
            },
          ),
        ),
      ),
    );
  }
}

/// 详情页工具按钮：导航到起点 / 导出 GPX / 离线地图缓存，三个并排带底色。
class _DetailActions extends StatelessWidget {
  const _DetailActions({
    required this.savingOffline,
    required this.offlineReady,
    required this.offlineDone,
    required this.offlineTotal,
    required this.onNavigate,
    required this.onExport,
    required this.onOffline,
  });

  final bool savingOffline;
  final bool offlineReady;
  final int offlineDone;
  final int offlineTotal;
  final VoidCallback onNavigate;
  final VoidCallback onExport;
  final VoidCallback onOffline;

  String get _offlineLabel {
    if (savingOffline) {
      if (offlineTotal <= 0) return '离线中…';
      final pct = ((offlineDone / offlineTotal) * 100).clamp(0, 99).round();
      return '离线 $pct%';
    }
    return offlineReady ? '已离线' : '一键离线';
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: _ActionButton(
            icon: AppIcons.navigation,
            label: '导航到起点',
            onTap: onNavigate,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _ActionButton(
            icon: AppIcons.exportGpx,
            label: '导出 GPX',
            onTap: onExport,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _ActionButton(
            icon: offlineReady
                ? AppIcons.offlineDone
                : AppIcons.offline,
            label: _offlineLabel,
            busy: savingOffline,
            onTap: savingOffline ? null : onOffline,
          ),
        ),
      ],
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.icon,
    required this.label,
    this.onTap,
    this.busy = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final disabled = onTap == null && !busy;
    final color = disabled ? AppColors.textTertiary : AppColors.forest;
    return AppPressable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      pressedScale: 0.97,
      child: Container(
        height: 46,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        decoration: BoxDecoration(
          color: disabled ? AppColors.surfaceAlt : AppColors.forest.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: disabled
                ? AppColors.lineSoft
                : AppColors.forest.withValues(alpha: 0.16),
            width: 1,
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (busy)
              const SizedBox(
                width: 13,
                height: 13,
                child: AlpineLoader(size: 14),
              )
            else
              Icon(icon, size: 15, color: color),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: color,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 导出结果弹层里的操作按钮：分享文件 / 复制路径。
class _ExportActionButton extends StatelessWidget {
  const _ExportActionButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.primary = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final fg = primary ? AppColors.snow : AppColors.forest;
    return AppPressable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      pressedScale: 0.97,
      child: Container(
        height: 46,
        decoration: BoxDecoration(
          color: primary
              ? AppColors.forest
              : AppColors.forest.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: primary
                ? AppColors.forest
                : AppColors.forest.withValues(alpha: 0.16),
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 17, color: fg),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w600,
                color: fg,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 全屏地图：实时定位 + 零交互信息面板（距起点/距终点/剩余爬升/偏离/方向），
/// 离线读取已缓存瓦片秒开，查看期间保持屏幕常亮。
class _FullMapPage extends StatefulWidget {
  const _FullMapPage({
    required this.title,
    required this.polylines,
    required this.markers,
    required this.points,
    required this.bounds,
    required this.initialCenter,
    required this.initialZoom,
    required this.selectedPoint,
  });

  final String title;
  final List<Polyline> polylines;
  final List<TrackMarker> markers;
  final List<TrackPoint> points;
  final LatLngBounds bounds;
  final LatLng initialCenter;
  final double initialZoom;
  final LatLng? selectedPoint;

  @override
  State<_FullMapPage> createState() => _FullMapPageState();
}

/// 全屏地图的实时定位快照：一次定位更新只通知监听它的少量小组件。
typedef _LiveFix = ({LatLng? me, TrackProjection? proj, double? remain, double? heading});

class _FullMapPageState extends State<_FullMapPage> {
  final MapController _map = MapController();
  final TileLayer _tileLayer = buildAmapTileLayer();
  final LocationService _location = LocationService();
  StreamSubscription<MyLocation>? _posSub;

  final ValueNotifier<_LiveFix> _live =
      ValueNotifier<_LiveFix>((me: null, proj: null, remain: null, heading: null));
  double? _heading;
  LatLng? _lastGcj;
  bool _userInteracted = false;

  // 底图轨迹与基础标记固定复用：定位刷新时不再重新投影整条轨迹线
  late final PolylineLayer _basePolylineLayer;
  late final MarkerLayer _baseMarkerLayer;

  // 等高线开关与图层：打开后按视口范围拉取高程瓦片并本地生成等高线
  static const String _contourPrefKey = 'rb.map.contours';
  bool _contourOn = false;
  bool _contourLoading = false;
  bool _mapReady = false;
  PolylineLayer _contourLayer = const PolylineLayer(polylines: []);
  Timer? _contourDebounce;
  int _contourSeq = 0;

  late final MapOptions _options = MapOptions(
    initialCenter: widget.initialCenter,
    initialZoom: widget.initialZoom,
    minZoom: 3,
    maxZoom: 18,
    backgroundColor: const Color(0xFFE8EEE7),
    interactionOptions: const InteractionOptions(
      flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
    ),
    onMapReady: () {
      _mapReady = true;
      if (_contourOn) _refreshContours();
    },
    onPositionChanged: (camera, hasGesture) {
      if (hasGesture) _userInteracted = true;
      if (_contourOn && _mapReady) _scheduleContours();
    },
  );

  @override
  void initState() {
    super.initState();
    _basePolylineLayer = PolylineLayer(polylines: widget.polylines);
    _baseMarkerLayer = MarkerLayer(markers: _buildBaseMarkers());
    NativeBridge.setKeepScreenOn(true);
    // 定位只在这里实时开始：进入页面获取当前定位并持续跟随，不读取/保存历史位置
    _startLocation();
    _restoreContourPref();
  }

  Future<void> _restoreContourPref() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final on = prefs.getBool(_contourPrefKey) ?? false;
      if (!mounted || !on) return;
      setState(() => _contourOn = true);
      if (_mapReady) _refreshContours();
    } catch (_) {}
  }

  Future<void> _saveContourPref(bool on) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_contourPrefKey, on);
    } catch (_) {}
  }

  void _scheduleContours() {
    _contourDebounce?.cancel();
    _contourDebounce = Timer(const Duration(milliseconds: 320), () {
      if (mounted && _contourOn) _refreshContours();
    });
  }

  Future<void> _refreshContours() async {
    if (!_contourOn || !_mapReady || !mounted) return;
    final LatLngBounds bounds;
    final double zoom;
    try {
      final cam = _map.camera;
      bounds = cam.visibleBounds;
      zoom = cam.zoom;
    } catch (_) {
      return;
    }
    final seq = ++_contourSeq;
    if (!_contourLoading) setState(() => _contourLoading = true);
    final res = await ContourService.load(
      south: bounds.south,
      north: bounds.north,
      west: bounds.west,
      east: bounds.east,
      zoom: zoom,
    );
    if (!mounted || seq != _contourSeq) return;
    if (res.failed) {
      setState(() {
        _contourLoading = false;
        _contourOn = false;
        _contourLayer = const PolylineLayer(polylines: []);
      });
      unawaited(_saveContourPref(false));
      showIosToast(context, '等高线加载失败，有网时打开一次即可缓存');
      return;
    }
    final polylines = <Polyline>[
      for (final line in res.lines)
        Polyline(
          points: line.points,
          strokeWidth: line.isIndex ? 1.5 : 0.9,
          color: line.isIndex ? const Color(0x998A5A36) : const Color(0x66A06B45),
        ),
    ];
    setState(() {
      _contourLoading = false;
      _contourLayer = PolylineLayer(polylines: polylines);
    });
  }

  void _toggleContours() {
    if (_contourLoading && _contourOn) {
      // 加载中点击可关闭
      _contourSeq++;
      _contourDebounce?.cancel();
      setState(() {
        _contourOn = false;
        _contourLoading = false;
        _contourLayer = const PolylineLayer(polylines: []);
      });
      unawaited(_saveContourPref(false));
      return;
    }
    final next = !_contourOn;
    setState(() {
      _contourOn = next;
      if (!next) {
        _contourLoading = false;
        _contourLayer = const PolylineLayer(polylines: []);
      }
    });
    unawaited(_saveContourPref(next));
    if (next) {
      _refreshContours();
    } else {
      _contourDebounce?.cancel();
      _contourSeq++;
    }
  }

  List<Marker> _buildBaseMarkers() {
    final points = widget.points;
    final start = points.isNotEmpty ? LatLng(points.first.lat, points.first.lng) : null;
    final end = points.isNotEmpty ? LatLng(points.last.lat, points.last.lng) : null;
    return <Marker>[
      for (final m in widget.markers)
        Marker(
          point: LatLng(m.lat, m.lng),
          width: 26,
          height: 26,
          child: GestureDetector(
            onTap: () {
              AppHaptics.light();
              if (m.name.trim().isNotEmpty) showIosToast(context, m.name);
            },
            child: Container(
              decoration: BoxDecoration(
                color: AppColors.accent,
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 2.5),
                boxShadow: const [
                  BoxShadow(color: Color(0x44000000), blurRadius: 4, offset: Offset(0, 1)),
                ],
              ),
              child: const Icon(AppIcons.location, size: 12, color: Colors.white),
            ),
          ),
        ),
      if (points.length > 1 && start != null)
        Marker(
          point: start,
          width: 28,
          height: 28,
          child: const _EndpointBadge(label: '起', color: AppColors.forestMid),
        ),
      if (points.length > 1 && end != null)
        Marker(
          point: end,
          width: 28,
          height: 28,
          child: const _EndpointBadge(label: '终', color: AppColors.sunrise),
        ),
      if (widget.selectedPoint != null)
        Marker(
          point: widget.selectedPoint!,
          width: 30,
          height: 40,
          alignment: Alignment.bottomCenter,
          child: const _TrackPointer(),
        ),
    ];
  }

  Future<void> _startLocation() async {
    final r = await _location.current();
    if (!mounted) return;
    if (r.location != null) _applyFix(r.location!);
    _posSub?.cancel();
    _posSub = _location.watch().listen(
      (loc) {
        if (mounted) _applyFix(loc);
      },
      onError: (_) {},
      cancelOnError: false,
    );
  }

  @override
  void dispose() {
    _contourDebounce?.cancel();
    _posSub?.cancel();
    _live.dispose();
    NativeBridge.setKeepScreenOn(false);
    // 离开页面即丢弃本次定位数据，并清掉旧版本可能留下的定位缓存
    unawaited(LocationService.clearSaved());
    super.dispose();
  }

  void _applyFix(MyLocation loc) {
    final gcj = wgs84ToGcj02(loc.lat, loc.lng);
    final prev = _live.value.me;
    // 原地 GPS 抖动（不足 1 米）不重算投影、不重建页面
    if (prev != null && _metersBetween(prev, gcj) < 1.0) return;
    // 系统没有给出可靠方向时，用连续两次定位点推算行进方向
    if (_lastGcj != null && _metersBetween(_lastGcj!, gcj) >= 2.0) {
      _heading = bearingDegrees(
        _lastGcj!.latitude,
        _lastGcj!.longitude,
        gcj.latitude,
        gcj.longitude,
      );
    }
    if (loc.heading != null) _heading = loc.heading;
    _lastGcj = gcj;

    final proj = projectToTrack(
      points: widget.points,
      myLat: gcj.latitude,
      myLng: gcj.longitude,
    );
    final rem = proj == null ? null : remainingAscentMeters(widget.points, proj.distanceFromStart);
    final firstFix = prev == null;
    _live.value = (me: gcj, proj: proj, remain: rem, heading: _heading);
    // 只有人离轨迹 500 m 以内才自动跟随（按到轨迹线最近点算，人在轨迹中段也生效）；
    // 超过 500 m 说明定位有问题或根本不在现场，先把整条轨迹完整呈现出来。
    final anchor = widget.points.isNotEmpty
        ? LatLng(widget.points.first.lat, widget.points.first.lng)
        : widget.bounds.center;
    final nearTrack = proj != null
        ? proj.offsetMeters <= 500
        : _metersBetween(gcj, anchor) <= 500;
    if (!_userInteracted && nearTrack) {
      try {
        if (firstFix) {
          _map.move(gcj, math.max(_map.camera.zoom, 15.5));
        } else if (_metersBetween(_map.camera.center, gcj) > 0.4) {
          _map.move(gcj, _map.camera.zoom);
        }
      } catch (_) {}
    }
  }

  static double _metersBetween(LatLng a, LatLng b) {
    const r = 6371000.0;
    final dLat = (b.latitude - a.latitude) * math.pi / 180;
    final dLng = (b.longitude - a.longitude) * math.pi / 180;
    final h = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(a.latitude * math.pi / 180) *
            math.cos(b.latitude * math.pi / 180) *
            math.sin(dLng / 2) *
            math.sin(dLng / 2);
    return 2 * r * math.asin(math.sqrt(h.clamp(0.0, 1.0)));
  }

  void _centerOnMe() {
    final me = _live.value.me;
    if (me == null) return;
    AppHaptics.light();
    _userInteracted = false;
    try {
      _map.move(me, math.max(_map.camera.zoom, 15.5));
    } catch (_) {}
  }

  void _refit() {
    if (widget.points.length < 2) return;
    AppHaptics.light();
    try {
      _map.fitCamera(
        CameraFit.bounds(
          bounds: widget.bounds,
          padding: const EdgeInsets.fromLTRB(24, 128, 24, 88),
        ),
      );
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final points = widget.points;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.dark,
        statusBarBrightness: Brightness.light,
        systemNavigationBarColor: Color(0xFFE8EEE7),
        systemNavigationBarIconBrightness: Brightness.dark,
      ),
      child: Scaffold(
        backgroundColor: const Color(0xFFE8EEE7),
        body: Stack(
          children: [
            Positioned.fill(
              child: RepaintBoundary(
                child: FlutterMap(
                  mapController: _map,
                  options: _options,
                  children: [
                    _tileLayer,
                    _contourLayer,
                    _basePolylineLayer,
                    // 偏离轨迹虚线：仅监听实时定位，不重建底图与主轨迹线
                    ValueListenableBuilder<_LiveFix>(
                      valueListenable: _live,
                      builder: (_, fix, __) {
                        final me = fix.me;
                        final proj = fix.proj;
                        return PolylineLayer(
                          polylines: [
                            if (me != null && proj != null && proj.offsetMeters > 15)
                              Polyline(
                                points: [me, LatLng(proj.point.lat, proj.point.lng)],
                                strokeWidth: 2.4,
                                color: const Color(0xFFF2A03D),
                                pattern: StrokePattern.dashed(segments: const [6, 5]),
                              ),
                          ],
                        );
                      },
                    ),
                    _baseMarkerLayer,
                    // 我的位置最后绘制，确保压在轨迹线与其他标记之上，一眼可见
                    ValueListenableBuilder<_LiveFix>(
                      valueListenable: _live,
                      builder: (_, fix, __) => MarkerLayer(markers: [
                        if (fix.me != null)
                          Marker(
                            point: fix.me!,
                            width: 56,
                            height: 56,
                            child: _LiveLocationBadge(headingDeg: fix.heading),
                          ),
                      ]),
                    ),
                  ],
                ),
              ),
            ),
            Positioned.fill(
              child: SafeArea(
                child: Stack(
                  children: [
                    Positioned(
                      top: 6,
                      left: 12,
                      child: GlassIconButton(
                        icon: AppIcons.back,
                        iconSize: 22,
                        tooltip: '返回',
                        onTap: () => Navigator.of(context).pop(),
                      ),
                    ),
                    Positioned(
                      top: 8,
                      left: 68,
                      right: 68,
                      child: Center(
                        child: GlassSurface(
                          borderRadius: BorderRadius.circular(22),
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 230),
                            child: Text(
                              widget.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: AppColors.textMain,
                                letterSpacing: -0.1,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      top: 60,
                      left: 12,
                      right: 12,
                      child: ValueListenableBuilder<_LiveFix>(
                        valueListenable: _live,
                        builder: (_, fix, __) => _MapInfoPanel(
                          projection: fix.proj,
                          remainingAscent: fix.remain,
                          headingDeg: fix.heading,
                          hasLocation: fix.me != null,
                        ),
                      ),
                    ),
                    Positioned(
                      left: 12,
                      bottom: 12,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.72),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: const Text(
                          '© 高德地图',
                          style: TextStyle(fontSize: 9.5, color: Color(0xFF5F6F69)),
                        ),
                      ),
                    ),
                    Positioned(
                      right: 12,
                      bottom: 12,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: _ContourButton(
                              on: _contourOn,
                              loading: _contourLoading,
                              onTap: _toggleContours,
                            ),
                          ),
                          ValueListenableBuilder<_LiveFix>(
                            valueListenable: _live,
                            builder: (_, fix, __) => fix.me == null
                                ? const SizedBox.shrink()
                                : Padding(
                                    padding: const EdgeInsets.only(bottom: 8),
                                    child: GlassIconButton(
                                      icon: AppIcons.myLocation,
                                      iconSize: 18,
                                      iconColor: AppColors.blue,
                                      tooltip: '我的位置',
                                      size: 44,
                                      onTap: _centerOnMe,
                                    ),
                                  ),
                          ),
                          if (points.length > 1)
                            GlassIconButton(
                              icon: AppIcons.fitTrack,
                              iconSize: 19,
                              tooltip: '适应轨迹',
                              size: 44,
                              onTap: _refit,
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 全屏地图等高线开关：和“我的位置 / 适应轨迹”统一为圆形玻璃图标按钮。
/// 开启时整颗按钮变为森林绿，白色山形图标表示等高线已打开。
class _ContourButton extends StatelessWidget {
  const _ContourButton({
    required this.on,
    required this.loading,
    required this.onTap,
  });

  final bool on;
  final bool loading;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final btn = AppPressable(
      onTap: onTap,
      pressedScale: 0.92,
      semanticLabel: on ? '等高线，已开启' : '等高线，已关闭',
      borderRadius: BorderRadius.circular(22),
      child: GlassSurface(
        borderRadius: BorderRadius.circular(22),
        padding: EdgeInsets.zero,
        tint: on ? AppColors.forest : AppColors.glassTint,
        borderColor: on ? AppColors.forest : AppColors.glassBorder,
        shadow: true,
        child: SizedBox(
          width: 44,
          height: 44,
          child: Center(
            child: loading
                ? AlpineLoader(size: 20, onDark: on)
                : Icon(
                    AppIcons.contour,
                    size: 20,
                    color: on ? AppColors.snow : AppColors.textMain,
                  ),
          ),
        ),
      ),
    );
    return Tooltip(
      message: on ? '关闭等高线' : '打开等高线',
      child: Semantics(button: true, toggled: on, label: '等高线', child: btn),
    );
  }
}

/// 全屏地图顶部信息面板：进入即显示、无需任何操作。
/// 主读数突出“距终点 / 剩余爬升 / 距起点”，辅助显示偏离距离与行进方向；
/// 偏离轨迹超过 60 米时用柔和的琥珀色提示（无弹窗、无震动）。
class _MapInfoPanel extends StatelessWidget {
  const _MapInfoPanel({
    required this.projection,
    required this.remainingAscent,
    required this.headingDeg,
    required this.hasLocation,
  });

  final TrackProjection? projection;
  final double? remainingAscent;
  final double? headingDeg;
  final bool hasLocation;

  static const Color _offColor = Color(0xFFB25E00);
  static const Color _offBg = Color(0xFFFFF2DE);
  static const double _offThreshold = 60;

  static String _fmtDist(double meters) {
    if (meters < 1000) return '${meters.round()} m';
    final km = meters / 1000;
    return '${km >= 10 ? km.toStringAsFixed(1) : km.toStringAsFixed(2)} km';
  }

  @override
  Widget build(BuildContext context) {
    final p = projection;
    // 偏离轨迹超过 500 m 视为定位异常/不在现场：不展示具有误导性的“距终点/剩余爬升”
    final farAway = p != null && p.offsetMeters > 500;
    final showStats = p != null && !farAway;
    final offTrack = p != null && !farAway && p.offsetMeters > _offThreshold;
    final dirText = headingDeg == null ? '--' : compassDirection(headingDeg!);
    final dirDeg = headingDeg == null ? '' : ' ${headingDeg!.round()}°';

    return GlassSurface(
      borderRadius: BorderRadius.circular(20),
      blur: 22,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _PanelStat(
                  label: '距终点',
                  value: !showStats ? '--' : _fmtDist(p.distanceToEnd),
                  emphasized: true,
                ),
              ),
              Expanded(
                child: _PanelStat(
                  label: '剩余爬升',
                  value: (!showStats || remainingAscent == null)
                      ? '--'
                      : '${remainingAscent!.round()} m',
                  emphasized: true,
                ),
              ),
              Expanded(
                child: _PanelStat(
                  label: '距起点',
                  value: !showStats ? '--' : _fmtDist(p.distanceFromStart),
                ),
              ),
            ],
          ),
          const SizedBox(height: 9),
          Container(height: 0.5, color: AppColors.line.withValues(alpha: 0.8)),
          const SizedBox(height: 8),
          Row(
            children: [
              if (!hasLocation)
                const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AlpineLoader(size: 14),
                    SizedBox(width: 6),
                    Text('正在定位…', style: TextStyle(fontSize: 12, color: AppColors.textSub)),
                  ],
                )
              else if (p == null || farAway)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(AppIcons.warning, size: 12, color: AppColors.textSub),
                    const SizedBox(width: 4),
                    Text(
                      p == null ? '不在轨迹附近，靠近后自动显示' : '偏离轨迹超过 500 m，请检查定位',
                      style: const TextStyle(fontSize: 12, color: AppColors.textSub),
                    ),
                  ],
                )
              else if (offTrack)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                  decoration: BoxDecoration(
                    color: _offBg,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        AppIcons.warning,
                        size: 11,
                        color: _offColor,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        '偏离轨迹 ${p.offsetMeters.round()} m',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: _offColor,
                        ),
                      ),
                    ],
                  ),
                )
              else
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(AppIcons.check, size: 12, color: AppColors.forestMid),
                    const SizedBox(width: 4),
                    Text(
                      '偏离轨迹 ${p.offsetMeters.round()} m',
                      style: const TextStyle(fontSize: 12, color: AppColors.textSub),
                    ),
                  ],
                ),
              const Spacer(),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Transform.rotate(
                    angle: (headingDeg ?? 0) * math.pi / 180,
                    child: Icon(
                      AppIcons.heading,
                      size: 13,
                      color: headingDeg == null ? AppColors.textTertiary : AppColors.blue,
                    ),
                  ),
                  const SizedBox(width: 3),
                  Text(
                    '方向 $dirText$dirDeg',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: headingDeg == null ? AppColors.textSub : AppColors.textMain,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _PanelStat extends StatelessWidget {
  const _PanelStat({
    required this.label,
    required this.value,
    this.emphasized = false,
  });

  final String label;
  final String value;
  final bool emphasized;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: const TextStyle(fontSize: 11, color: AppColors.textSub, height: 1.2),
        ),
        const SizedBox(height: 3),
        // 三列统一字号与行高，保证标签、数值各自在同一基线上对齐
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w700,
            color: emphasized ? AppColors.tintDark : AppColors.textMain,
            letterSpacing: -0.4,
            height: 1.15,
          ),
        ),
      ],
    );
  }
}

/// 全屏地图上醒目的实时定位标记：大蓝点 + 白圈 + 光晕 + 行进方向箭头。
class _LiveLocationBadge extends StatelessWidget {
  const _LiveLocationBadge({this.headingDeg});

  final double? headingDeg;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 56,
      height: 56,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              color: AppColors.blue.withValues(alpha: 0.16),
              shape: BoxShape.circle,
            ),
          ),
          if (headingDeg != null)
            Transform.rotate(
              angle: headingDeg! * math.pi / 180,
              child: const CustomPaint(
                size: Size(56, 56),
                painter: _HeadingArrowPainter(),
              ),
            ),
          Container(
            width: 30,
            height: 30,
            decoration: const BoxDecoration(
              color: Colors.white,
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(color: Color(0x55000000), blurRadius: 8, offset: Offset(0, 2)),
              ],
            ),
          ),
          Container(
            width: 21,
            height: 21,
            decoration: const BoxDecoration(
              color: AppColors.blue,
              shape: BoxShape.circle,
            ),
          ),
        ],
      ),
    );
  }
}

/// 定位标记上方的方向小箭头（默认指北，随 heading 旋转）。
class _HeadingArrowPainter extends CustomPainter {
  const _HeadingArrowPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final path = ui.Path()
      ..moveTo(cx, 1.5)
      ..lineTo(cx - 6.5, 11)
      ..lineTo(cx + 6.5, 11)
      ..close();
    canvas.drawPath(
      path,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.6
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.drawPath(path, Paint()..color = AppColors.blue);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// 地图上的定位箭头：尖端对准剖面图选中的轨迹点，不展示重复信息。
class _TrackPointer extends StatelessWidget {
  const _TrackPointer();

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 26,
          height: 26,
          decoration: BoxDecoration(
            color: AppColors.tintDark,
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: 2.5),
            boxShadow: const [
              BoxShadow(color: Color(0x66000000), blurRadius: 6, offset: Offset(0, 2)),
            ],
          ),
        ),
        const CustomPaint(
          size: Size(14, 14),
          painter: _ArrowPainter(),
        ),
      ],
    );
  }
}

class _ArrowPainter extends CustomPainter {
  const _ArrowPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = AppColors.tintDark
      ..style = PaintingStyle.fill;
    final path = ui.Path()
      ..moveTo(0, 0)
      ..lineTo(size.width, 0)
      ..lineTo(size.width / 2, size.height)
      ..close();
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// 轨迹图片横向展示条：可横滑，点击进全屏大图浏览。
class _PhotoStrip extends StatelessWidget {
  const _PhotoStrip({required this.images});

  final List<String> images;

  void _openGallery(BuildContext context, int initial) {
    AppHaptics.light();
    Navigator.of(context).push(
      CupertinoPageRoute(
        builder: (_) => _GalleryPage(images: images, initial: initial),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SectionCard(
      padding: const EdgeInsets.fromLTRB(16, 15, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              const Text(
                '照片',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textMain,
                  letterSpacing: -0.2,
                ),
              ),
              const Spacer(),
              Text('${images.length} 张', style: AppText.footnote),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 124,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.zero,
              physics: const BouncingScrollPhysics(),
              itemCount: images.length,
              separatorBuilder: (_, __) => const SizedBox(width: 10),
              itemBuilder: (_, i) => AppPressable(
                onTap: () => _openGallery(context, i),
                borderRadius: BorderRadius.circular(14),
                pressedScale: 0.96,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: Container(
                    width: 160,
                    height: 124,
                    color: AppColors.fill,
                    child: Image(
                      image: PhotoImageProvider(images[i], decodeWidth: 480),
                      fit: BoxFit.cover,
                      frameBuilder: (c, child, frame, wasSynchronouslyLoaded) {
                        if (wasSynchronouslyLoaded) return child;
                        if (frame == null) return const SizedBox.shrink();
                        if (!motionAllowed(c)) return child;
                        return TweenAnimationBuilder<double>(
                          tween: Tween(begin: 0, end: 1),
                          duration: AppMotion.normal,
                          curve: AppMotion.easeOut,
                          builder: (_, t, ch) => Opacity(
                            opacity: t.clamp(0.0, 1.0),
                            child: Transform.scale(scale: 0.96 + 0.04 * t, child: ch),
                          ),
                          child: child,
                        );
                      },
                      loadingBuilder: (c, child, progress) {
                        if (progress == null) return child;
                        return const Center(child: AlpineLoader(size: 22));
                      },
                      errorBuilder: (_, __, ___) => const Center(
                        child: Icon(
                          AppIcons.landscape,
                          size: 28,
                          color: AppColors.mossSoft,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 全屏图片浏览器：左右滑动切换，双指缩放，点击返回。
class _GalleryPage extends StatefulWidget {
  const _GalleryPage({required this.images, required this.initial});

  final List<String> images;
  final int initial;

  @override
  State<_GalleryPage> createState() => _GalleryPageState();
}

class _GalleryPageState extends State<_GalleryPage> {
  late final PageController _ctrl;
  late int _current;

  @override
  void initState() {
    super.initState();
    _current = widget.initial;
    _ctrl = PageController(initialPage: widget.initial);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 按屏幕物理宽度限制解码尺寸：大图浏览不再解码原始超大图，切换不卡顿
    final cacheW = (MediaQuery.sizeOf(context).width * MediaQuery.devicePixelRatioOf(context))
        .round()
        .clamp(480, 2160);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
        systemNavigationBarColor: Colors.black,
        systemNavigationBarIconBrightness: Brightness.light,
      ),
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          children: [
            PageView.builder(
            controller: _ctrl,
            itemCount: widget.images.length,
            onPageChanged: (i) {
              AppHaptics.selection();
              setState(() => _current = i);
            },
            itemBuilder: (_, i) => GestureDetector(
              behavior: HitTestBehavior.opaque,
              // 看图时轻点画面任意处即可返回，和系统相册一致
              onTap: () {
                AppHaptics.light();
                Navigator.of(context).pop();
              },
              child: InteractiveViewer(
                minScale: 1,
                maxScale: 4,
                child: Center(
                  child: Image(
                    image: PhotoImageProvider(widget.images[i], decodeWidth: cacheW),
                    fit: BoxFit.contain,
                    gaplessPlayback: true,
                    frameBuilder: (c, child, frame, wasSynchronouslyLoaded) {
                      if (wasSynchronouslyLoaded || frame != null) return child;
                      return const AlpineLoader(size: 30, onDark: true);
                    },
                    errorBuilder: (_, __, ___) => const Icon(
                      AppIcons.landscape,
                      size: 48,
                      color: Colors.white30,
                    ),
                  ),
                ),
              ),
            ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Row(
                children: [
                  GlassIconButton(
                    icon: AppIcons.back,
                    iconSize: 22,
                    iconColor: Colors.white,
                    tooltip: '返回',
                    tint: const Color(0x33FFFFFF),
                    borderColor: const Color(0x33FFFFFF),
                    shadow: false,
                    onTap: () => Navigator.of(context).pop(),
                  ),
                  const Spacer(),
                  GlassSurface(
                    borderRadius: BorderRadius.circular(16),
                    tint: const Color(0x33FFFFFF),
                    borderColor: const Color(0x2EFFFFFF),
                    shadow: false,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                    child: Text(
                      '${_current + 1} / ${widget.images.length}',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  const Spacer(),
                  const SizedBox(width: 44, height: 44),
                ],
              ),
            ),
          ),
          ],
        ),
      ),
    );
  }
}

/// 未来一周天气卡片：7 天等宽列，每行固定高度严格对齐。
class _WeatherCard extends StatelessWidget {
  const _WeatherCard({required this.days});

  final List<DayWeather> days;

  @override
  Widget build(BuildContext context) {
    final show = days.take(7).toList();
    return SectionCard(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: Row(
              children: [
                const Icon(AppIcons.partlyCloudy, size: 14, color: AppColors.sunrise),
                const SizedBox(width: 5),
                const Text(
                  '起点天气',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: AppColors.textSub,
                  ),
                ),
                const Spacer(),
                const Text('未来 7 天', style: AppText.footnote),
              ],
            ),
          ),
          const SizedBox(height: 8),
          const Divider(height: 0.5, thickness: 0.5, color: AppColors.line),
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var i = 0; i < show.length; i++) ...[
                if (i > 0)
                  Container(
                    width: 0.5,
                    height: 88,
                    color: AppColors.line.withValues(alpha: 0.6),
                  ),
                Expanded(child: _WeatherDay(d: show[i])),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

/// 单日天气：固定各元素高度，保证 7 列逐行对齐。
class _WeatherDay extends StatelessWidget {
  const _WeatherDay({required this.d});

  final DayWeather d;

  ({IconData icon, Color color}) get _glyph {
    final c = d.code;
    if (c == 0 || c == 1) return (icon: AppIcons.sunny, color: const Color(0xFFF5A623));
    if (c == 2) return (icon: AppIcons.partlyCloudy, color: const Color(0xFFF5A623));
    if (c == 3) return (icon: AppIcons.cloudy, color: AppColors.textSub);
    if (c == 45 || c == 48) return (icon: AppIcons.cloudy, color: AppColors.textTertiary);
    if (c >= 51 && c <= 57) return (icon: AppIcons.drizzle, color: AppColors.blue);
    if (c >= 61 && c <= 67) return (icon: AppIcons.rain, color: AppColors.blue);
    if (c >= 71 && c <= 77) return (icon: AppIcons.snow, color: AppColors.blue);
    if (c >= 80 && c <= 82) return (icon: AppIcons.drizzle, color: AppColors.blue);
    if (c >= 85 && c <= 86) return (icon: AppIcons.snow, color: AppColors.blue);
    if (c >= 95) return (icon: AppIcons.thunder, color: const Color(0xFFF5A623));
    return (icon: AppIcons.partlyCloudy, color: AppColors.textSub);
  }

  @override
  Widget build(BuildContext context) {
    final g = _glyph;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          height: 16,
          child: Text(d.weekday, style: const TextStyle(fontSize: 12, color: AppColors.textSub)),
        ),
        SizedBox(
          height: 28,
          child: Center(child: Icon(g.icon, size: 21, color: g.color)),
        ),
        SizedBox(
          height: 19,
          child: Text(
            '${d.maxTemp.round()}°',
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: AppColors.textMain,
            ),
          ),
        ),
        SizedBox(
          height: 17,
          child: Text(
            '${d.minTemp.round()}°',
            style: const TextStyle(fontSize: 13, color: AppColors.textSub),
          ),
        ),
        SizedBox(
          height: 14,
          child: d.precipProb >= 30
              ? Text(
                  '${d.precipProb}%',
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w500,
                    color: AppColors.blue,
                  ),
                )
              : const SizedBox.shrink(),
        ),
      ],
    );
  }
}

/// 详情地图上的“我的位置”蓝点：醒目清晰，一眼能看出与轨迹的相对位置。
class _MyLocationBadge extends StatelessWidget {
  const _MyLocationBadge();

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 40,
      height: 40,
      child: Stack(
        alignment: Alignment.center,
        children: [
          BreathingHalo(
            minScale: 0.82,
            maxScale: 1.18,
            minOpacity: 0.35,
            maxOpacity: 1.0,
            child: Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: AppColors.blue.withValues(alpha: 0.16),
                shape: BoxShape.circle,
              ),
            ),
          ),
          Container(
            width: 20,
            height: 20,
            decoration: BoxDecoration(
              color: AppColors.blue,
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white, width: 3),
              boxShadow: const [
                BoxShadow(color: Color(0x66000000), blurRadius: 5, offset: Offset(0, 1)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _EndpointBadge extends StatelessWidget {
  const _EndpointBadge({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white, width: 2),
        boxShadow: const [
          BoxShadow(color: Color(0x40000000), blurRadius: 4, offset: Offset(0, 1)),
        ],
      ),
      child: Text(
        label,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 12,
          fontWeight: FontWeight.w700,
          height: 1.0,
        ),
      ),
    );
  }
}

/// 轨迹关键数据：距离为主视觉，右侧发布日期，下方爬升 / 最高海拔 / 用时并列。
class _KeyFactsCard extends StatelessWidget {
  const _KeyFactsCard({
    required this.detail,
    required this.publishDate,
    this.compact = false,
  });

  final TrackDetail detail;
  final String? publishDate;

  /// 海拔剖面放大时收起为一行摘要，把纵向空间让给地图。
  final bool compact;

  @override
  Widget build(BuildContext context) {
    String date = publishDate ?? '--';
    if (date == '--' && detail.startTimeMs != null) {
      final dt = DateTime.fromMillisecondsSinceEpoch(detail.startTimeMs!);
      date = '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
    }

    if (compact) {
      final distDecimals = detail.distanceKm >= 10 ? 1 : 2;
      final maxEle = detail.maxEle == null ? '--' : '${detail.maxEle!.round()} m';
      return Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppRadius.card),
          boxShadow: AppShadows.floating,
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          children: [
            const Positioned.fill(
              child: CustomPaint(
                painter: AlpineScenePainter(
                  showTrail: true,
                  showContours: true,
                  showSun: true,
                  ridges: 2,
                  sunCenter: Offset(0.90, 0.46),
                  denseRidges: true,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
              child: Row(
                children: [
                  Text(
                    '${detail.distanceKm.toStringAsFixed(distDecimals)} km',
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                      color: AppColors.snow,
                      letterSpacing: -0.3,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      '爬升 ${detail.ascentMeters.round()} m · 最高 $maxEle · ${formatDuration(detail.duration)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: AppColors.mossSoft,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    final facts = <(String, Widget)>[
      (
        '累计爬升',
        CountUpText(
          value: detail.ascentMeters,
          format: (v) => '${v.round()} m',
          style: _factValueStyle,
        ),
      ),
      (
        '最高海拔',
        detail.maxEle == null
            ? const Text('--', style: _factValueStyle)
            : CountUpText(
                value: detail.maxEle!,
                format: (v) => '${v.round()} m',
                style: _factValueStyle,
              ),
      ),
      (
        '用时',
        detail.duration == null
            ? Text(formatDuration(detail.duration), style: _factValueStyle)
            : CountUpText(
                value: detail.duration!.inSeconds.toDouble(),
                format: (v) => formatDuration(Duration(seconds: v.round())),
                style: _factValueStyle,
              ),
      ),
    ];

    final distDecimals = detail.distanceKm >= 10 ? 1 : 2;
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadius.card),
        boxShadow: AppShadows.floating,
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          const Positioned.fill(
            child: CustomPaint(
              painter: AlpineScenePainter(
                showTrail: true,
                showContours: true,
                showSun: true,
                ridges: 2,
                sunCenter: Offset(0.90, 0.46),
                denseRidges: true,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        CountUpText(
                          value: detail.distanceKm,
                          format: (v) => v.toStringAsFixed(distDecimals),
                          style: const TextStyle(
                            fontSize: 42,
                            fontWeight: FontWeight.w800,
                            color: AppColors.snow,
                            letterSpacing: -1.0,
                            height: 1,
                          ),
                        ),
                        const SizedBox(width: 5),
                        const Text(
                          'km',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: AppColors.mossSoft,
                          ),
                        ),
                      ],
                    ),
                    const Spacer(),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text(
                          '发布日期',
                          style: TextStyle(fontSize: 12, color: AppColors.mossSoft),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          date,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: AppColors.snow,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 15),
                Divider(
                  height: 0.5,
                  thickness: 0.5,
                  color: Colors.white.withValues(alpha: 0.16),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    for (var i = 0; i < facts.length; i++) ...[
                      if (i > 0)
                        Container(
                          width: 0.5,
                          height: 32,
                          color: Colors.white.withValues(alpha: 0.16),
                        ),
                      Expanded(
                        child: _FactCell(label: facts[i].$1, value: facts[i].$2),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

const _factValueStyle = TextStyle(
  fontSize: 17,
  fontWeight: FontWeight.w700,
  color: AppColors.snow,
  letterSpacing: -0.2,
);

class _FactCell extends StatelessWidget {
  const _FactCell({required this.label, required this.value});

  final String label;
  final Widget value;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        value,
        const SizedBox(height: 4),
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 12, color: AppColors.mossSoft),
        ),
      ],
    );
  }
}
