import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/track_models.dart';
import '../services/compass_service.dart';
import '../services/contour_service.dart';
import '../services/engine_scope.dart';
import '../services/favorites_store.dart';
import '../services/location_service.dart';
import '../services/map_tile_cache.dart';
import '../services/native_bridge.dart';
import '../services/offline_manager.dart';
import '../services/photo_cache.dart';
import '../services/radar_service.dart';
import '../services/weather_service.dart';
import '../theme.dart';
import '../utils/error_sanitizer.dart';
import '../utils/formatters.dart';
import '../utils/geo.dart';
import '../utils/gpx.dart';
import '../utils/map_nav.dart';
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
    var online = true;
    if (added) {
      AppHaptics.success();
      // 收藏即后台预缓存离线包：详情、照片、底图、等高线依次缓存，之后无网也能秒开
      online = await NativeBridge.isNetworkAvailable();
      if (online && mounted) {
        final engine = EngineScope.of(context);
        unawaited(OfflineManager.enqueue(widget.summary, engine));
      }
    }
    if (!mounted) return;
    showIosToast(
      context,
      added
          ? (online ? '已收藏 · 正在自动缓存离线包' : '已收藏 · 联网后自动缓存离线包')
          : '已取消收藏',
    );
  }

  /// 刷新：跳过本地缓存重新拉取；失败时保留当前内容并给出提示。
  Future<void> _refresh() async {
    if (_refreshing) return;
    AppHaptics.light();
    if (!await NativeBridge.isNetworkAvailable()) {
      if (mounted) showIosToast(context, '山里没信号，先看离线内容');
      return;
    }
    if (!mounted) return;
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
        ],
      ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return const IosStateView(loading: true, title: '正在加载轨迹…');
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

class _DetailViewState extends State<_DetailView> with WidgetsBindingObserver {
  final MapController _map = MapController();
  final LocationService _location = LocationService();
  final bool _mapReady = true;

  // 无网时轨迹详情页收敛到核心内容（地图/轨迹/关键数据/剖面/定位/已缓存天气与照片）
  bool _isOffline = false;
  final Set<String> _cachedPhotos = {};

  // 实时定位：只在当前页面生命周期内使用，不保存历史位置。
  // 用 ValueNotifier 驱动地图标记，定位刷新不再重建整页。
  final ValueNotifier<LatLng?> _myGcj = ValueNotifier<LatLng?>(null);
  StreamSubscription<MyLocation>? _posSub;
  bool _locating = false;
  Timer? _locatingTimeout;

  // 地图是否已被用户拖走/缩放：只有离开全景视角后才显示「适应轨迹」按钮
  bool _mapMoved = false;

  // 剖面图 / 地图联动选中的轨迹距离（米）：
  // 拖动游标只触发剖面重绘与游标标记更新，不重建页面与底图。
  final ValueNotifier<double?> _selectedDist = ValueNotifier<double?>(null);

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
    WidgetsBinding.instance.addObserver(this);
    _initGeometry();
    _startLocation();
    _loadWeather();
    unawaited(_checkNetwork());
    unawaited(_maybeShowChartHint());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_checkNetwork());
    }
  }

  Future<void> _checkNetwork() async {
    final online = await NativeBridge.isNetworkAvailable();
    if (!mounted) return;
    if (_isOffline == !online) return;
    setState(() => _isOffline = !online);
    if (online) {
      unawaited(_loadWeather());
    } else {
      await _loadCachedPhotos();
    }
  }

  Future<void> _loadCachedPhotos() async {
    final images = widget.detail.images;
    if (images.isEmpty) return;
    final cached = <String>{};
    for (final url in images) {
      if (await PhotoCache.isCached(url)) cached.add(url);
    }
    if (!mounted) return;
    setState(() {
      _cachedPhotos
        ..clear()
        ..addAll(cached);
    });
  }

  /// 首次进入轨迹详情页提示一次：海拔剖面支持双指缩放看细节。
  Future<void> _maybeShowChartHint() async {
    try {
      final sp = await SharedPreferences.getInstance();
      if (sp.getBool('chart_zoom_hint_seen') == true) return;
      await sp.setBool('chart_zoom_hint_seen', true);
      if (!mounted) return;
      showIosToast(context, '双指捏合海拔剖面可放大看细节，再捏合还原');
    } catch (_) {}
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _locatingTimeout?.cancel();
    _posSub?.cancel();
    unawaited(LocationService.clearSaved());
    _myGcj.dispose();
    _selectedDist.dispose();
    super.dispose();
  }

  /// 获取定位权限并持续监听实时位置；只在轨迹详情页显示蓝点，不做其他功能。
  /// 顺序是「缓存位置 → 权限 → 持续定位订阅 → 单点兜底」：首点直接上图，
  /// 不再先等一次可能超时 12 秒的单点定位。
  Future<void> _startLocation({bool showFeedback = false}) async {
    if (!mounted) return;
    if (showFeedback) {
      AppHaptics.light();
      setState(() => _locating = true);
    }
    // 系统缓存位置先上图，毫秒级返回，不阻塞后面
    if (_myGcj.value == null) unawaited(_primeFromLastKnown());
    final perm = await _location.ensurePermission();
    if (!mounted) return;
    if (!perm.ok) {
      if (showFeedback) {
        _locatingTimeout?.cancel();
        setState(() => _locating = false);
        showIosToast(context, _friendlyLocationError(perm.failure?.message));
      }
      return;
    }
    _startWatching();
    if (showFeedback) {
      // 15 秒还拿不到点就恢复按钮可点，不一直转圈
      _locatingTimeout?.cancel();
      _locatingTimeout = Timer(const Duration(seconds: 15), () {
        if (!mounted || _myGcj.value != null) return;
        if (_locating) setState(() => _locating = false);
      });
    }
    // 弱信号兜底：持续定位迟迟不出点时，补一次单点
    unawaited(_oneShotFix(showFeedback: showFeedback));
  }

  Future<void> _primeFromLastKnown() async {
    final last = await _location.lastKnown();
    if (!mounted || last == null || _myGcj.value != null) return;
    _applyLocation(last);
  }

  /// 持续定位只订阅一次：首个点到达即刻清掉「定位中」并上图。
  void _startWatching() {
    if (_posSub != null) return;
    _posSub = _location.watch(distanceFilter: 5).listen(
      (loc) {
        if (mounted) _applyLocation(loc);
      },
      onError: (_) {},
      cancelOnError: false,
    );
  }

  Future<void> _oneShotFix({required bool showFeedback}) async {
    final r = await _location.current(
      askPermission: false,
      timeLimit: const Duration(seconds: 6),
    );
    if (!mounted) return;
    final got = r.location;
    if (got != null) {
      _locatingTimeout?.cancel();
      _applyLocation(got);
      return;
    }
    // 持续定位已经给了点就不提示失败
    if (_myGcj.value != null) return;
    if (showFeedback) {
      _locatingTimeout?.cancel();
      if (_locating) setState(() => _locating = false);
      showIosToast(context, _friendlyLocationError(r.failure?.message));
    }
  }

  static String _friendlyLocationError(String? msg) {
    final m = msg ?? '';
    if (m.contains('未开启')) return '请先在系统设置中开启定位';
    if (m.contains('权限')) return '未获得定位权限，请在系统设置中允许';
    return '无法获取当前位置，请检查系统定位设置';
  }

  void _applyLocation(MyLocation loc) {
    if (!mounted) return;
    // GPS 是 WGS-84，轨迹点与高德底图是 GCJ-02
    final gcj = wgs84ToGcj02(loc.lat, loc.lng);
    final prev = _myGcj.value;
    // 原地 GPS 抖动（不足 1 米）不重算/重建页面
    if (prev != null && !_locating && _metersBetween(prev, gcj) < 1.0) return;
    _myGcj.value = gcj;
    if (_locating) {
      _locatingTimeout?.cancel();
      setState(() => _locating = false);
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

  /// 环线判定：起终点相距不足 200 m，或不到总里程 3%（上限 500 m）。
  static bool _looksLikeLoop(List<LatLng> pts, double distanceMeters) {
    if (pts.length < 2) return false;
    final tolerance = math.max(200.0, math.min(500.0, distanceMeters * 0.03));
    return _metersBetween(pts.first, pts.last) <= tolerance;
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
      // 视角已离开整条轨迹，出现「适应轨迹」按钮供一键还原
      if (!_mapMoved) setState(() => _mapMoved = true);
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
            // 轻点地图直接进入徒步详情页：不用刻意去找右上角的小按钮
            onTap: (_, __) => _openFullMap(),
            onPositionChanged: _onMapMoved,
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
            onPositionChanged: _onMapMoved,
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
            behavior: HitTestBehavior.opaque,
            onTap: () => _showMarker(m),
            child: Center(
              child: Container(
                width: 14,
                height: 14,
                decoration: BoxDecoration(
                  color: AppColors.accent,
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 2.2),
                  boxShadow: const [
                    BoxShadow(color: Color(0x33000000), blurRadius: 3, offset: Offset(0, 1)),
                  ],
                ),
              ),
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
    final cached = await WeatherService.instance.peek(start.lat, start.lng);
    if (!mounted) return;
    if (cached != null && cached.days.isNotEmpty) {
      setState(() => _weather = cached.days);
    }
    final online = await NativeBridge.isNetworkAvailable();
    if (!online) return;
    final snap = await WeatherService.instance.refresh(start.lat, start.lng);
    if (!mounted || snap == null || snap.days.isEmpty) return;
    setState(() => _weather = snap.days);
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
    if (_mapMoved) setState(() => _mapMoved = false);
  }

  /// 用户手势拖动/缩放地图后才出现「适应轨迹」按钮；程序移动不触发。
  void _onMapMoved(MapCamera camera, bool hasGesture) {
    if (!hasGesture || _mapMoved || !mounted) return;
    setState(() => _mapMoved = true);
  }

  /// 剖面图选中某段距离：只更新地图游标与剖面画布，保持地图视野稳定，
  /// 不重建整个轨迹详情页（拖动时 60fps 流畅）。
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

  /// 导出成功后的精简弹层：只保留分享文件 / 复制路径。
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
          padding: EdgeInsets.fromLTRB(20, 10, 20, 18 + bottom),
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
              const SizedBox(height: 16),
              Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: AppColors.forest.withValues(alpha: 0.12),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(AppIcons.check, size: 20, color: AppColors.forest),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text(
                          'GPX 已导出',
                          style: TextStyle(
                            fontSize: 16.5,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textMain,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          fileName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12.5, color: AppColors.textSub),
                        ),
                      ],
                    ),
                  ),
                ],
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
            ],
          ),
        );
      },
    );
  }

  /// 进入徒步详情页（默认展示整条轨迹全景，检测到人在轨迹中再自动放大到当前位置）。
  void _openFullMap() {
    AppHaptics.light();
    final markers = widget.detail.markers
        .where((m) => m.name.trim().isNotEmpty || (m.desc ?? '').trim().isNotEmpty)
        .toList();
    final route = Navigator.of(context).push(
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
        ),
        transitionsBuilder: (_, animation, __, child) =>
            FadeTransition(opacity: animation, child: child),
      ),
    );
    // 从徒步详情页返回时网络可能已变化：重新判断离线状态并收敛内容
    unawaited(route.then((_) {
      if (mounted) unawaited(_checkNetwork());
    }));
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.detail;
    final flat = _flat;
    final latLngs = _latLngs;
    // 起终点相距不足 200 m 或不到总里程 3%（上限 500 m）判为环线
    final isLoop = _looksLikeLoop(latLngs, d.distanceMeters);
    final screenH = MediaQuery.sizeOf(context).height;
    // 剖面放大时压缩关键数据卡，把省出的空间让给地图，地图与剖面同屏联动
    final mapHeight = _chartZoomed
        ? (screenH * 0.54).clamp(340.0, 480.0)
        : (screenH * 0.44).clamp(290.0, 410.0);

    return Stack(
      children: [
        CustomScrollView(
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
                                height: 36,
                                // flutter_map 的 alignment 指组件相对点的方位：topCenter = 组件整体在点上方、底端落在点上
                                alignment: Alignment.topCenter,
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
                      tooltip: '徒步详情页',
                      size: 42,
                      onTap: _openFullMap,
                    ),
                  ),
                  Positioned(
                    right: 10,
                    bottom: 58,
                    child: GlassIconButton(
                      icon: AppIcons.myLocation,
                      iconSize: 18,
                      iconColor: AppColors.textMain,
                      tooltip: '我的位置',
                      size: 42,
                      onTap: _locating ? null : _centerOnMe,
                    ),
                  ),
                  // 只有地图被拖走/缩放后才出现，平时不占地图角落
                  if (_mapMoved)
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
                        color: Colors.white.withValues(alpha: 0.88),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: AppColors.line.withValues(alpha: 0.8), width: 0.6),
                      ),
                      child: const Text(
                        '© 高德地图',
                        style: TextStyle(fontSize: 10, fontWeight: FontWeight.w500, color: Color(0xFF42524C)),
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
                author: widget.summary.author,
                downloads: widget.summary.downloads,
                isLoop: isLoop,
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
        if ((_isOffline ? d.images.where(_cachedPhotos.contains).toList() : d.images)
            .isNotEmpty) ...[
          const SizedBox(height: 12),
          FadeSlideIn(
            delay: const Duration(milliseconds: 190),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: _PhotoStrip(
                images: _isOffline
                    ? d.images.where(_cachedPhotos.contains).toList()
                    : d.images,
              ),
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
            // 底部留白：足够让最后一张卡片滚到悬浮双圆钮上方，不被遮挡
            SizedBox(height: 176 + MediaQuery.paddingOf(context).bottom),
          ],
        ),
      ],
        ),
        Positioned(
          right: 14,
          bottom: 16 + MediaQuery.paddingOf(context).bottom,
          child: _DetailActions(
            onNavigate: _navigateToStart,
            onExport: _exportGpx,
          ),
        ),
      ],
    );
  }
}

/// 轨迹详情页右侧悬浮工具：两个同样的白底圆钮（导航到起点 / 导出 GPX）。
/// 不用实底区分主次，避免看起来像被选中；长按有 Tooltip、读屏有语义标签。
class _DetailActions extends StatelessWidget {
  const _DetailActions({
    required this.onNavigate,
    required this.onExport,
  });

  final VoidCallback onNavigate;
  final VoidCallback onExport;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _ActionButton(
          icon: AppIcons.navigation,
          // 箭头顺时针倾斜 45° 指向右上，避免竖直箭头被看成「返回顶部」
          iconAngle: math.pi / 4,
          label: '导航到起点',
          onTap: onNavigate,
        ),
        const SizedBox(height: 12),
        _ActionButton(
          icon: AppIcons.exportGpx,
          label: '导出 GPX',
          onTap: onExport,
        ),
      ],
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.icon,
    required this.label,
    this.iconAngle = 0,
    this.onTap,
  });

  final IconData icon;
  final String label;
  final double iconAngle;
  final VoidCallback? onTap;

  static const double _size = 52;

  @override
  Widget build(BuildContext context) {
    final disabled = onTap == null;
    final Color bg;
    final Color fg;
    final Color border;
    if (disabled) {
      bg = AppColors.surfaceAlt;
      fg = AppColors.textTertiary;
      border = AppColors.line;
    } else {
      bg = AppColors.surface;
      fg = AppColors.forest;
      border = AppColors.forest.withValues(alpha: 0.30);
    }
    final glyph = Icon(icon, size: 25, color: fg);
    final btn = AppPressable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(_size / 2),
      pressedScale: 0.94,
      semanticLabel: label,
      child: Container(
        width: _size,
        height: _size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: bg,
          shape: BoxShape.circle,
          border: Border.all(color: border, width: 1),
          boxShadow: disabled ? null : AppShadows.floating,
        ),
        child: iconAngle == 0 ? glyph : Transform.rotate(angle: iconAngle, child: glyph),
      ),
    );
    return Tooltip(message: label, child: btn);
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

/// 徒步详情页：默认展示整条轨迹全景；检测到人在轨迹中（已开始徒步）时自动放大锁定当前位置；
/// 离线读取已缓存瓦片秒开，查看期间保持屏幕常亮。
class _FullMapPage extends StatefulWidget {
  const _FullMapPage({
    required this.title,
    required this.polylines,
    required this.markers,
    required this.points,
    required this.bounds,
  });

  final String title;
  final List<Polyline> polylines;
  final List<TrackMarker> markers;
  final List<TrackPoint> points;
  final LatLngBounds bounds;

  @override
  State<_FullMapPage> createState() => _FullMapPageState();
}

/// 撤回起点 vs 继续到终点的对比数据。
typedef _RouteDecision = ({
  double retreatDist,
  double retreatAscent,
  int retreatMinutes,
  double retreatBearing,
  double continueDist,
  double continueAscent,
  int continueMinutes,
  double continueBearing,
});

/// 决策块选中态：无 / 撤回起点 / 继续到终点。
enum _DecisionSel { retreat, proceed }

/// 徒步详情页路段与决策块共用的配色：已走暖灰、剩余松绿、选中日出橙（文字用加深版保证对比度 ≥4.5:1）。
const Color _kWalkedColor = Color(0xFF7C6B55);
const Color _kRemainColor = AppColors.tint;
const Color _kPickColor = Color(0xFFE9763A);
const Color _kPickTextColor = Color(0xFFB5501A);
/// 警示态（偏离 / 定位过期 / 撤回高亮）统一配色。
const Color _kOffColor = Color(0xFFB25E00);
const Color _kOffBg = Color(0xFFFFF2DE);

/// 徒步详情页的实时定位快照：一次定位更新只通知监听它的少量小组件。
class _LiveFix {
  const _LiveFix({
    this.me,
    this.proj,
    this.fixAt,
    this.accuracy,
    this.walkedPath,
    this.remainingPath,
    this.decision,
    this.stale = false,
  });

  final LatLng? me;
  final TrackProjection? proj;
  final DateTime? fixAt;
  final double? accuracy;
  final List<LatLng>? walkedPath;
  final List<LatLng>? remainingPath;
  final _RouteDecision? decision;
  final bool stale;

  _LiveFix copyWith({
    DateTime? fixAt,
    double? accuracy,
    bool? stale,
  }) =>
      _LiveFix(
        me: me,
        proj: proj,
        fixAt: fixAt ?? this.fixAt,
        accuracy: accuracy ?? this.accuracy,
        walkedPath: walkedPath,
        remainingPath: remainingPath,
        decision: decision,
        stale: stale ?? this.stale,
      );
}

class _FullMapPageState extends State<_FullMapPage> with WidgetsBindingObserver {
  final MapController _map = MapController();
  late final TileLayer _tileLayer = buildAmapTileLayer(onError: _onTileError);
  final LocationService _location = LocationService();
  StreamSubscription<MyLocation>? _posSub;
  StreamSubscription<double>? _compassSub;

  final ValueNotifier<_LiveFix> _live = ValueNotifier<_LiveFix>(const _LiveFix());
  // 方向单独通知：罗盘高频更新时只重绘箭头与方向文字，不重算轨迹线
  final ValueNotifier<double?> _heading = ValueNotifier<double?>(null);
  // 信息面板时效文字与预计到达时间的轻量时钟（5 秒一跳，不触发地图图层重建）
  final ValueNotifier<int> _clockTick = ValueNotifier<int>(0);
  // 地图手势期间临时关闭面板背景模糊
  final ValueNotifier<bool> _gestureMoving = ValueNotifier<bool>(false);
  // 底部比例尺读数与线宽
  final ValueNotifier<({String label, double width})> _scale =
      ValueNotifier<({String label, double width})>((label: '', width: 0));
  // 决策块选中态（撤回起点 / 继续到终点）
  final ValueNotifier<_DecisionSel?> _decision = ValueNotifier<_DecisionSel?>(null);
  Timer? _gestureTimer;
  double? _gpsHeading;
  double? _compassHeading;
  double? _speed;
  LatLng? _lastGcj;
  double? _walkedBuiltDist;
  double? _remainBuiltDist;
  bool _userInteracted = false;
  // 拐弯 / 偏航震动提醒状态
  final OffTrackAlertGate _offTrackGate = OffTrackAlertGate();
  int? _turnAlertKey;
  // 是否处于“人已在轨迹中”状态：默认全景，检测到进入轨迹（已出发）自动放大到当前位置并持续跟随
  bool _inTrack = false;
  static const double _followZoom = 16.5;
  // 距轨迹 3 km 内才展示“撤回/继续”等轨迹相关决策信息
  static const double _nearTrackMeters = 3000;

  // 定位状态：重新定位中 / 失败原因
  bool _locating = false;
  String? _locErr;
  DateTime? _lastAutoRetry;
  Timer? _locatingTimeout;
  // 整条轨迹的 LatLng 与累计距离只算一次，高亮折线复用其中的坐标对象
  late final List<LatLng> _trackLatLngs = [
    for (final p in widget.points) LatLng(p.lat, p.lng),
  ];
  late final List<double> _cumDist = cumulativeDistances(widget.points);

  // 网络 / 底图 / 天气
  bool _offline = false;
  int _tileErrorCount = 0;
  bool _tileError = false;
  WeatherSnapshot? _weather;
  Timer? _clockTimer;

  // 降水雷达图层：整张地图覆盖 + 时间轴播放（默认关闭，每次进入由用户主动打开，不记忆开关）
  static const Duration _radarRefreshEvery = Duration(minutes: 5);
  RadarTimeline? _radar;
  int _radarIndex = 0;
  bool _radarOn = false;
  bool _radarLoading = false;
  bool _radarPlaying = false;
  Timer? _radarPlayTimer;
  Timer? _radarRefreshTimer;
  int _radarRefreshTicks = 0;

  // 海拔剖面面板：默认开启，固定在底部；与天气同时开启时天气在上并压缩
  static const String _profilePrefKey = 'rb.map.profile';
  bool _profileOn = true;
  List<_ProfileSample> _profileSamples = const [];
  double _profileTotalDist = 0;
  double _profileMinEle = 0;
  double _profileMaxEle = 0;
  // 剖面图点选/拖动选中的距离（米）：只由下方剖面图驱动，地图同步显示对应游标
  double? _profileSelDist;
  MarkerLayer _profileSelLayer = const MarkerLayer(markers: []);

  // 底图轨迹固定复用：定位刷新时不再重新投影整条轨迹线；标记按缩放档位抽稀重建
  late final PolylineLayer _basePolylineLayer;
  late MarkerLayer _baseMarkerLayer;
  int _markerZoomBucket = -1;
  bool _markerRebuildPending = false;

  // 等高线图层：始终开启，按视口拉取高程瓦片并本地生成；失败时静默降级为仅轨迹
  bool _contourLoading = false;
  bool _contourFailed = false;
  bool _mapReady = false;
  PolylineLayer _contourLayer = const PolylineLayer(polylines: []);
  List<_ContourLabel> _contourLabels = const [];
  int _contourLabelMax = 0;
  Timer? _contourDebounce;
  int _contourSeq = 0;
  List<ContourLine>? _lastContourLines;
  int _contourLabelBucket = -2;
  double _contourZoomLoaded = -1;
  ({double s, double n, double w, double e})? _contourCovered;

  // 原路返回：记录本次实际走过的脚印（约每 15 m 一个点），断网也能沿脚印退回去
  final List<LatLng> _breadcrumbs = [];
  bool _backtracking = false;
  PolylineLayer _breadcrumbLayer = const PolylineLayer(polylines: []);

  late final MapOptions _options = MapOptions(
    // 首帧先落在轨迹中心，map ready 后立即 fit 整条轨迹全景（或定位到人）
    initialCenter: widget.bounds.center,
    initialZoom: 13,
    minZoom: 3,
    maxZoom: 18,
    backgroundColor: const Color(0xFFE8EEE7),
    interactionOptions: const InteractionOptions(
      flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
    ),
    onMapReady: () {
      _mapReady = true;
      _applyInitialView();
      _updateScaleFromCamera();
      _refreshContours(showLoading: true);
    },
    onPositionChanged: (camera, hasGesture) {
      if (hasGesture) {
        _userInteracted = true;
        _flagGesture();
        if (_mapReady) _scheduleContours();
      } else if (_mapReady &&
          _contourNeedsRefresh(camera.visibleBounds, camera.zoom)) {
        // 自动跟随等程序移动只在离开已加载范围时才重算，避免每秒重建等高线图层
        _scheduleContours();
      }
      _updateScale(camera);
      _scheduleMarkerRebuild(camera.zoom);
    },
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _basePolylineLayer = PolylineLayer(polylines: widget.polylines);
    _markerZoomBucket = 13 * 2;
    _baseMarkerLayer = MarkerLayer(markers: _buildBaseMarkers(13));
    NativeBridge.setKeepScreenOn(true);
    // 定位只在这里实时开始：进入页面获取当前定位并持续跟随，不读取/保存历史位置
    _prepareProfile();
    _startLocation();
    _startCompass();
    unawaited(_restoreProfilePref());
    unawaited(_checkNetwork());
    unawaited(_loadWeather());
    // 时效文字/预计到达时间每 5 秒刷新（只通知信息面板）；前台断点时自动重试定位
    _clockTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (!mounted) return;
      if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) return;
      _clockTick.value++;
      final v = _live.value;
      if (v.me == null) return;
      final staleNow = isFixStale(v.fixAt, DateTime.now());
      if (staleNow != v.stale) _live.value = v.copyWith(stale: staleNow);
      if (staleNow && !_locating) {
        final last = _lastAutoRetry;
        if (last == null || DateTime.now().difference(last) >= const Duration(seconds: 30)) {
          _lastAutoRetry = DateTime.now();
          unawaited(_refreshLocation(silent: true));
        }
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // 回前台：刷新网络、定位、天气，重开罗盘与等高线
      unawaited(_checkNetwork());
      unawaited(_refreshLocation());
      unawaited(_loadWeather());
      _startCompass();
      if (_mapReady) _refreshContours();
      if (_radarOn) unawaited(_loadRadar());
      _updateHeading();
      final v = _live.value;
      if (mounted && v.me != null) {
        final staleNow = isFixStale(v.fixAt, DateTime.now());
        if (staleNow != v.stale) _live.value = v.copyWith(stale: staleNow);
        _clockTick.value++;
      }
    } else if (state == AppLifecycleState.paused) {
      // 退后台/熄屏：定位与罗盘由定位前台服务持续维持，不取消订阅；只停雷达播放省电。
      _stopRadarPlay();
    }
  }

  void _startCompass() {
    if (_compassSub != null) return;
    _compassSub = CompassService.watch().listen(
      (deg) {
        if (!mounted) return;
        _compassHeading = deg;
        _updateHeading();
      },
      onError: (_) {},
      cancelOnError: false,
    );
  }

  /// 行进中用 GPS 方位，静止时用原生罗盘朝向（都没有则沿用最后一次）。
  double? _pickHeading() {
    final moving = (_speed ?? 0) >= 0.5;
    if (moving) return _gpsHeading ?? _compassHeading;
    return _compassHeading ?? _gpsHeading;
  }

  void _updateHeading() {
    final h = _pickHeading();
    final prev = _heading.value;
    if (h == null && prev == null) return;
    if (h != null && prev != null) {
      var d = (h - prev).abs() % 360;
      if (d > 180) d = 360 - d;
      if (d < 1.5) return;
    }
    _heading.value = h;
  }

  void _onTileError() {
    _tileErrorCount++;
    if (!mounted || _tileError || _tileErrorCount < 3) return;
    setState(() => _tileError = true);
  }

  Future<void> _checkNetwork() async {
    final online = await NativeBridge.isNetworkAvailable();
    if (!mounted) return;
    if (_offline == !online) return;
    setState(() {
      _offline = !online;
      if (online) {
        _tileErrorCount = 0;
        _tileError = false;
      }
    });
    if (online) {
      unawaited(_loadWeather());
      if (_mapReady) _refreshContours();
      if (_radarOn) unawaited(_loadRadar());
    }
  }

  LatLng get _weatherPoint => widget.points.isNotEmpty
      ? LatLng(widget.points.first.lat, widget.points.first.lng)
      : widget.bounds.center;

  Future<void> _loadWeather({bool force = false}) async {
    final at = _weatherPoint;
    final cached = await WeatherService.instance.peek(at.latitude, at.longitude);
    if (mounted && cached != null && !cached.isEmpty) {
      setState(() => _weather = cached);
    }
    final online = await NativeBridge.isNetworkAvailable();
    if (!online) return;
    final fresh = await WeatherService.instance.refresh(
      at.latitude,
      at.longitude,
      force: force,
    );
    if (!mounted || fresh == null || fresh.isEmpty) return;
    setState(() => _weather = fresh);
  }

  // ---------------------------------------------------------------- 降水雷达图层

  // ---------------------------------------------------------------- 海拔剖面面板

  void _prepareProfile() {
    final samples = _buildProfileSamples(widget.points);
    _profileSamples = samples;
    if (samples.isEmpty) {
      _profileOn = false;
      return;
    }
    var lo = double.infinity;
    var hi = -double.infinity;
    for (final s in samples) {
      if (s.ele < lo) lo = s.ele;
      if (s.ele > hi) hi = s.ele;
    }
    _profileMinEle = lo;
    _profileMaxEle = hi;
    _profileTotalDist = samples.last.dist;
  }

  Future<void> _restoreProfilePref() async {
    if (_profileSamples.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final on = prefs.getBool(_profilePrefKey);
      if (!mounted || on == null || on == _profileOn) return;
      setState(() => _profileOn = on);
    } catch (_) {}
  }

  Future<void> _saveProfilePref(bool on) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_profilePrefKey, on);
    } catch (_) {}
  }

  void _toggleProfile() {
    if (_profileSamples.isEmpty) return;
    AppHaptics.selection();
    final next = !_profileOn;
    setState(() {
      _profileOn = next;
      if (!next) {
        _profileSelDist = null;
        _profileSelLayer = const MarkerLayer(markers: []);
      }
    });
    unawaited(_saveProfilePref(next));
  }

  /// 下方海拔剖面点选/拖动：同步把轨迹游标移到对应距离的轨迹点上。
  void _setProfileSel(double d) {
    if (_profileSelDist == d || widget.points.length < 2) return;
    final p = pointAtDistance(points: widget.points, distance: d);
    setState(() {
      _profileSelDist = d;
      _profileSelLayer = MarkerLayer(markers: [
        Marker(
          point: LatLng(p.lat, p.lng),
          width: 30,
          height: 36,
          // 针尖对准轨迹点（组件整体在点上方）
          alignment: Alignment.topCenter,
          child: const _TrackPointer(),
        ),
      ]);
    });
  }

  // 用户主动打开天气图层就展示面板（无数据/离线时面板内给出提示）
  bool get _showRadarPanel => _radarOn;

  bool get _showProfilePanel => _profileOn && _profileSamples.length >= 2;

  /// 底部面板占用高度，用于“适应轨迹”留白，避免轨迹被面板挡住。
  double get _bottomPanelInset {
    final radar = _showRadarPanel;
    final profile = _showProfilePanel;
    if (!radar && !profile) return 64;
    var h = 0.0;
    if (radar) h += profile ? 86 : 106;
    if (profile) h += radar ? 8 + 96 : 96;
    return h + 64;
  }

  /// 雷达打开期间每 5 分钟自动刷新一次，停留在界面不动也能跟上最新回波。
  void _startRadarRefresh() {
    _radarRefreshTimer?.cancel();
    _radarRefreshTicks = 0;
    _radarRefreshTimer = Timer.periodic(_radarRefreshEvery, (_) {
      if (!mounted || !_radarOn) return;
      if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) return;
      unawaited(_loadRadar(force: true));
      _radarRefreshTicks++;
      // 面板里的“未来几小时”一句话结论来自天气快照，每半小时顺带刷新一次
      if (_radarRefreshTicks % 6 == 0) unawaited(_loadWeather(force: true));
    });
  }

  Future<void> _loadRadar({bool force = false, bool autoPlay = false}) async {
    if (_radarLoading) return;
    _radarLoading = true;
    try {
      final cached = await RadarService.instance.peek();
      if (!mounted) return;
      if (cached != null && _radar == null) {
        setState(() {
          _radar = cached;
          _radarIndex = 0;
        });
        if (autoPlay) _startRadarPlay(fromNow: true);
      }
      final fresh = await RadarService.instance.load(force: force);
      if (!mounted || fresh == null) return;
      if (identical(_radar, fresh)) return;
      final prevFrames = _radarFrames;
      final prevFrame = prevFrames.isEmpty
          ? null
          : prevFrames[_radarIndex.clamp(0, prevFrames.length - 1)];
      setState(() {
        _radar = fresh;
        // 定时刷新后按时间对齐到同一时刻附近，不打断正在播放的动画
        final vf = _radarFrames;
        _radarIndex = prevFrame == null
            ? 0
            : (vf.isEmpty ? 0 : _nearestFrameIndex(vf, prevFrame.time));
      });
      if (autoPlay && !_radarPlaying) _startRadarPlay(fromNow: true);
    } finally {
      _radarLoading = false;
      if (mounted) setState(() {});
    }
  }

  /// 时间轴只展示“现在及以后”：有预报帧时从最新实况帧开始，否则展示全部实况帧。
  List<RadarFrame> get _radarFrames {
    final r = _radar;
    if (r == null || r.frames.isEmpty) return const [];
    if (r.hasForecast) return r.frames.sublist(r.nowIndex);
    return r.frames;
  }

  static int _nearestFrameIndex(List<RadarFrame> list, DateTime t) {
    if (list.isEmpty) return 0;
    var best = 0;
    var bestDiff = list[0].time.difference(t).inMilliseconds.abs();
    for (var i = 1; i < list.length; i++) {
      final d = list[i].time.difference(t).inMilliseconds.abs();
      if (d < bestDiff) {
        best = i;
        bestDiff = d;
      }
    }
    return best;
  }

  RadarFrame? get _radarFrame {
    final f = _radarFrames;
    if (f.isEmpty) return null;
    return f[_radarIndex.clamp(0, f.length - 1)];
  }

  void _toggleRadar() {
    AppHaptics.selection();
    final next = !_radarOn;
    _stopRadarPlay();
    setState(() => _radarOn = next);
    if (next) {
      _startRadarRefresh();
      unawaited(_loadRadar(force: true, autoPlay: true));
    } else {
      _radarRefreshTimer?.cancel();
      _radarRefreshTimer = null;
    }
  }

  /// 自动播放：从“现在”这一帧开始往后循环播放预报时间轴。
  void _startRadarPlay({bool fromNow = false}) {
    if (_radarFrames.length < 2) return;
    if (fromNow) {
      setState(() => _radarIndex = 0);
    } else if (_radarIndex >= _radarFrames.length - 1) {
      setState(() => _radarIndex = 0);
    }
    if (_radarPlaying) return;
    setState(() => _radarPlaying = true);
    _radarPlayTimer?.cancel();
    _radarPlayTimer = Timer.periodic(const Duration(milliseconds: 1100), (_) {
      if (!mounted) return;
      final n = _radarFrames.length;
      if (n < 2) return;
      setState(() => _radarIndex = nextRadarIndex(_radarIndex, n));
    });
  }

  /// 播放推进：播到最后一帧后回到第一帧（“现在”）循环。
  static int nextRadarIndex(int cur, int total) => cur + 1 >= total ? 0 : cur + 1;

  void _toggleRadarPlay() {
    if (_radarPlaying) {
      _stopRadarPlay();
      return;
    }
    if (_radarFrames.length < 2) return;
    AppHaptics.light();
    _startRadarPlay();
  }

  void _stopRadarPlay() {
    _radarPlayTimer?.cancel();
    _radarPlayTimer = null;
    if (_radarPlaying && mounted) setState(() => _radarPlaying = false);
  }

  void _onRadarSlide(double value) {
    _stopRadarPlay();
    final f = _radarFrames;
    if (f.isEmpty) return;
    setState(() => _radarIndex = value.round().clamp(0, f.length - 1));
  }

  void _scheduleContours() {
    _contourDebounce?.cancel();
    _contourDebounce = Timer(const Duration(milliseconds: 550), () {
      if (mounted) _refreshContours();
    });
  }

  static int _contourBucketFor(double zoom) =>
      zoom >= 16 ? 4 : (zoom >= 14.5 ? 3 : (zoom >= 12.5 ? 2 : (zoom >= 11 ? 1 : 0)));

  /// 自动跟随等程序移动时，只有离开已加载范围或缩放变化较大才需要重算。
  bool _contourNeedsRefresh(LatLngBounds b, double zoom) {
    final c = _contourCovered;
    if (c == null || _lastContourLines == null) return true;
    if ((zoom - _contourZoomLoaded).abs() >= 0.75) return true;
    return b.south < c.s || b.north > c.n || b.west < c.w || b.east > c.e;
  }

  Future<void> _refreshContours({bool showLoading = false}) async {
    if (!_mapReady || !mounted) return;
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
    // 已有数据时静默刷新，只在首次加载/手动打开时显示 loading，避免按钮闪烁
    if ((showLoading || _lastContourLines == null) && !_contourLoading) {
      setState(() => _contourLoading = true);
    }
    final online = await NativeBridge.isNetworkAvailable();
    if (!mounted || seq != _contourSeq) return;
    final res = await ContourService.load(
      south: bounds.south,
      north: bounds.north,
      west: bounds.west,
      east: bounds.east,
      zoom: zoom,
      allowNetwork: online,
    );
    if (!mounted || seq != _contourSeq) return;
    if (res.failed) {
      _lastContourLines = null;
      _contourCovered = null;
      // 未缓存/离线时安静降级为仅轨迹，不弹窗打扰，由顶部状态条统一标明
      setState(() {
        _contourLoading = false;
        _contourFailed = true;
        _contourLayer = const PolylineLayer(polylines: []);
        _contourLabels = const [];
        _contourLabelMax = 0;
      });
      return;
    }
    // 记录与 service 相同的 10% 外扩覆盖范围，自动跟随移动时据此判断是否需要重算
    final padLat = (bounds.north - bounds.south) * 0.10 + 0.0004;
    final padLng = (bounds.east - bounds.west) * 0.10 + 0.0004;
    _contourCovered = (
      s: bounds.south - padLat,
      n: bounds.north + padLat,
      w: bounds.west - padLng,
      e: bounds.east + padLng,
    );
    _contourZoomLoaded = zoom;
    final bucket = _contourBucketFor(zoom);
    final unchanged =
        identical(res.lines, _lastContourLines) && bucket == _contourLabelBucket;
    if (unchanged) {
      if (_contourLoading || _contourFailed) {
        setState(() {
          _contourLoading = false;
          _contourFailed = false;
        });
      }
      return;
    }
    _lastContourLines = res.lines;
    _contourLabelBucket = bucket;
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
      _contourFailed = false;
      _contourLayer = PolylineLayer(polylines: polylines);
      _contourLabels = _buildContourLabels(res.lines, zoom, bounds);
      _contourLabelMax = _contourLabelCapFor(zoom);
    });
  }

  /// 屏幕上最多保留的等高线数字个数（候选更多，由图层按屏幕避让后截断）。
  static int _contourLabelCapFor(double zoom) =>
      zoom >= 16 ? 80 : (zoom >= 14.5 ? 40 : (zoom >= 12.5 ? 30 : 20));

  /// 沿等高线按间距生成海拔数字候选（计曲线排前面优先）；
  /// 实际显示数量、互相避让、屏幕边距和水平回正都在 [_ContourLabelLayer] 里按屏幕坐标处理。
  List<_ContourLabel> _buildContourLabels(
    List<ContourLine> lines,
    double zoom,
    LatLngBounds bounds,
  ) {
    if (zoom < 11) return const [];
    final dense = zoom >= 16;
    // 高倍按屏幕像素定间距（约 110 逻辑像素一个读数），放大后读数密度不下降
    final spacing = dense
        ? 110.0 * metersPerPixel(bounds.center.latitude, zoom)
        : (zoom >= 14.5 ? 380.0 : (zoom >= 12.5 ? 780.0 : 1600.0));
    // 候选上限放宽，多留给屏幕避让去筛
    final cap = dense ? 360 : (zoom >= 14.5 ? 90 : (zoom >= 12.5 ? 60 : 40));
    final out = <_ContourLabel>[];
    for (final indexPass in const [true, false]) {
      for (final line in lines) {
        if (line.isIndex != indexPass) continue;
        if (!line.isIndex && !dense) continue;
        final pts = line.points;
        if (pts.length < 2) continue;
        final cum = List<double>.filled(pts.length, 0);
        for (var i = 1; i < pts.length; i++) {
          cum[i] = cum[i - 1] + _metersBetween(pts[i - 1], pts[i]);
        }
        final len = cum.last;
        if (len < (dense ? math.max(35.0, spacing * 0.45) : 140.0)) continue;
        // 短于间距的线段在中点放一个，避免整条线没有读数
        final targets = <double>[];
        if (len < spacing) {
          targets.add(len * 0.5);
        } else {
          for (var t = spacing * 0.5; t < len; t += spacing) {
            targets.add(t);
          }
        }
        var idx = 1;
        for (final target in targets) {
          if (out.length >= cap) break;
          while (idx < pts.length && cum[idx] < target) {
            idx++;
          }
          if (idx >= pts.length) break;
          final a = pts[idx - 1];
          final b = pts[idx];
          final seg = cum[idx] - cum[idx - 1];
          final t = seg > 0 ? ((target - cum[idx - 1]) / seg).clamp(0.0, 1.0) : 0.0;
          final lat = a.latitude + (b.latitude - a.latitude) * t;
          final lng = a.longitude + (b.longitude - a.longitude) * t;
          if (lat < bounds.south ||
              lat > bounds.north ||
              lng < bounds.west ||
              lng > bounds.east) {
            continue;
          }
          // 屏幕为北朝上：按线段在屏幕上的斜率旋转数字，保持文字不倒置；过陡（竖排）时回正水平
          final dx = (b.longitude - a.longitude) * math.cos(lat * math.pi / 180);
          final dy = b.latitude - a.latitude;
          var ang = math.atan2(-dy, dx);
          if (ang > math.pi / 2) ang -= math.pi;
          if (ang < -math.pi / 2) ang += math.pi;
          if (ang.abs() > math.pi / 4) ang = 0;
          out.add(_ContourLabel(
            point: LatLng(lat, lng),
            text: '${line.elevation}m',
            angle: ang,
            isIndex: line.isIndex,
          ));
        }
      }
    }
    return out;
  }

  MarkerLayer _buildBaseMarkerLayer(double zoom) =>
      MarkerLayer(markers: _buildBaseMarkers(zoom));

  List<Marker> _buildBaseMarkers(double zoom) {
    final points = widget.points;
    final start = points.isNotEmpty ? LatLng(points.first.lat, points.first.lng) : null;
    final end = points.isNotEmpty ? LatLng(points.last.lat, points.last.lng) : null;
    final mpp = metersPerPixel(widget.bounds.center.latitude, zoom.clamp(3.0, 20.0));
    final shown = thinMarkers(widget.markers, 14 * mpp);
    return <Marker>[
      for (final m in shown)
        Marker(
          point: LatLng(m.lat, m.lng),
          width: 26,
          height: 26,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              AppHaptics.light();
              if (m.name.trim().isNotEmpty) showIosToast(context, m.name);
            },
            child: Center(
              child: Container(
                width: 14,
                height: 14,
                decoration: BoxDecoration(
                  color: AppColors.accent,
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 2.2),
                  boxShadow: const [
                    BoxShadow(color: Color(0x33000000), blurRadius: 3, offset: Offset(0, 1)),
                  ],
                ),
              ),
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
    ];
  }

  /// 缩放档位变化（每 0.5 级）后按新间距重建标注点图层。
  void _scheduleMarkerRebuild(double zoom) {
    final bucket = (zoom * 2).floor();
    if (bucket == _markerZoomBucket || _markerRebuildPending) return;
    _markerRebuildPending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _markerRebuildPending = false;
      if (!mounted) return;
      double z;
      try {
        z = _map.camera.zoom;
      } catch (_) {
        return;
      }
      final b = (z * 2).floor();
      if (b == _markerZoomBucket) return;
      setState(() {
        _markerZoomBucket = b;
        _baseMarkerLayer = _buildBaseMarkerLayer(b / 2);
      });
    });
  }

  void _flagGesture() {
    if (!_gestureMoving.value) _gestureMoving.value = true;
    _gestureTimer?.cancel();
    _gestureTimer = Timer(const Duration(milliseconds: 240), () {
      if (mounted) _gestureMoving.value = false;
    });
  }

  void _updateScale(MapCamera camera) {
    final bar = niceScaleBar(
      metersPerPixel(camera.center.latitude, camera.zoom),
      maxWidthPx: 72,
    );
    if (bar == null) return;
    final w = bar.widthPx.roundToDouble();
    final prev = _scale.value;
    if (prev.label == bar.label && (prev.width - w).abs() < 1.5) return;
    _scale.value = (label: bar.label, width: w);
  }

  void _updateScaleFromCamera() {
    try {
      _updateScale(_map.camera);
    } catch (_) {}
  }

  Future<void> _startLocation() => _refreshLocation();

  /// 取一次实时定位并持续跟随（进入页面、回到前台、手动重试都调用）。
  /// 顺序刻意是「权限 → 订阅持续定位 → 单点兜底」：GPS 首个点直接上图，
  /// 不再像以前那样先等一次可能超时 12 秒的 getCurrentPosition。
  /// [silent] 为自动重试：不再弹权限申请，失败也不打断用户。
  Future<void> _refreshLocation({bool silent = false}) async {
    if (_locating) return;
    if (mounted) {
      setState(() {
        _locating = true;
        if (!silent) _locErr = null;
      });
    }

    // 系统缓存位置先点亮地图，毫秒级返回，不阻塞后面
    if (_live.value.me == null) unawaited(_primeFromLastKnown());

    final perm = await _location.ensurePermission(ask: !silent);
    if (!mounted) return;
    if (!perm.ok) {
      if (!silent || _live.value.me == null) {
        setState(() {
          _locating = false;
          _locErr = perm.failure?.message ?? '无法获取当前位置，请检查系统定位设置';
        });
        if (!silent) AppHaptics.warning();
      } else {
        setState(() => _locating = false);
      }
      return;
    }

    _startWatching();
    unawaited(NativeBridge.setMapTracking(true));

    // 15 秒还拿不到点就不再一直转圈，给出可重试的说明
    _locatingTimeout?.cancel();
    _locatingTimeout = Timer(const Duration(seconds: 15), () {
      if (!mounted || _live.value.me != null) return;
      setState(() {
        _locating = false;
        _locErr ??= '定位较慢：到开阔处或检查 GPS 后再试';
      });
    });

    // 弱信号兜底：持续定位迟迟不出点时，补一次单点
    unawaited(_oneShotFix(silent: silent));
  }

  Future<void> _primeFromLastKnown() async {
    final last = await _location.lastKnown();
    if (!mounted || last == null || _live.value.me != null) return;
    _applyFix(last);
  }

  Future<void> _oneShotFix({bool silent = false}) async {
    final r = await _location.current(
      askPermission: false,
      timeLimit: const Duration(seconds: 6),
    );
    if (!mounted) return;
    final got = r.location;
    if (got != null) {
      final v = _live.value;
      // 持续定位已经给了更新的点，就不要用单点结果覆盖
      if (v.me != null && v.fixAt != null && got.timestamp != null &&
          got.timestamp!.isBefore(v.fixAt!)) {
        return;
      }
      if (_locErr != null) setState(() => _locErr = null);
      if (_locating) setState(() => _locating = false);
      _locatingTimeout?.cancel();
      _applyFix(got);
    } else if (_live.value.me == null && !silent) {
      setState(() {
        _locating = false;
        _locErr = r.failure?.message ?? '无法获取当前位置，请检查系统定位设置';
      });
    }
  }

  /// 持续定位只订阅一次：首个点到达即刻清掉「定位中」并上图。
  void _startWatching() {
    if (_posSub != null) return;
    // 徒步场景 5 m / 3 秒：静止也会按间隔回报，定位时效不会误报过期，同时明显省电
    _posSub = _location.watch(distanceFilter: 5).listen(
      (loc) {
        if (!mounted) return;
        if (_locErr != null) setState(() => _locErr = null);
        if (_locating) setState(() => _locating = false);
        _locatingTimeout?.cancel();
        _applyFix(loc);
      },
      onError: (Object _) {
        if (!mounted) return;
        setState(() {
          _locating = false;
          _locErr = '定位中断：请检查 GPS 是否开启、定位权限是否被收回';
        });
      },
      cancelOnError: false,
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _contourDebounce?.cancel();
    _gestureTimer?.cancel();
    _clockTimer?.cancel();
    _locatingTimeout?.cancel();
    _radarPlayTimer?.cancel();
    _radarRefreshTimer?.cancel();
    final hadTracking = _posSub != null;
    _posSub?.cancel();
    _compassSub?.cancel();
    if (hadTracking) unawaited(NativeBridge.setMapTracking(false));
    _live.dispose();
    _heading.dispose();
    _clockTick.dispose();
    _gestureMoving.dispose();
    _scale.dispose();
    _decision.dispose();
    NativeBridge.setKeepScreenOn(false);
    // 离开页面即丢弃本次定位数据，并清掉旧版本可能留下的定位缓存
    unawaited(LocationService.clearSaved());
    super.dispose();
  }

  void _applyFix(MyLocation loc) {
    final gcj = wgs84ToGcj02(loc.lat, loc.lng);
    final v = _live.value;
    final prev = v.me;
    final fixAt = loc.timestamp ?? DateTime.now();
    final stale = isFixStale(fixAt, DateTime.now());
    _speed = loc.speed;
    // 原地 GPS 抖动（不足 1 米）：不重算投影，只刷新定位时间与精度（1 秒节流）
    if (prev != null && _metersBetween(prev, gcj) < 1.0) {
      _updateHeading();
      final advanced = v.fixAt == null ||
          fixAt.difference(v.fixAt!) >= const Duration(seconds: 1);
      if (advanced || stale != v.stale) {
        _live.value = v.copyWith(fixAt: fixAt, accuracy: loc.accuracy, stale: stale);
      }
      return;
    }
    // 行进方向：系统方位优先，否则用连续两次定位点推算
    if (_lastGcj != null && _metersBetween(_lastGcj!, gcj) >= 2.0) {
      _gpsHeading = bearingDegrees(
        _lastGcj!.latitude,
        _lastGcj!.longitude,
        gcj.latitude,
        gcj.longitude,
      );
    }
    if (loc.heading != null) _gpsHeading = loc.heading;
    _lastGcj = gcj;
    _updateHeading();

    final points = widget.points;
    final proj = projectToTrack(
      points: points,
      myLat: gcj.latitude,
      myLng: gcj.longitude,
      hintAlong: v.proj?.distanceFromStart,
    );
    final near = proj != null && proj.offsetMeters <= _nearTrackMeters;
    // 只记录轨迹 3 km 内的脚印，远离轨迹时的缓存定位/瞬移不进脚印
    if (near) _recordBreadcrumb(gcj);
    final decision = near ? _buildDecision(gcj, proj) : null;

    // 偏航 / 拐弯震动提醒（不依赖界面聚焦，锁屏时也能收到）
    final offThreshold = offTrackThresholdMeters(loc.accuracy);
    if (proj != null && _offTrackGate.update(proj.offsetMeters, offThreshold)) {
      AppHaptics.error();
    }
    if (proj != null && near && !stale && proj.offsetMeters <= offThreshold) {
      final key = turnAlertKey(widget.points, proj.distanceFromStart);
      if (key == null) {
        _turnAlertKey = null;
      } else if (key != _turnAlertKey) {
        _turnAlertKey = key;
        AppHaptics.medium();
      }
    } else if (!near) {
      _turnAlertKey = null;
    }

    // 已走 / 未走折线：每移动 50 m 才重建一次前缀/后缀列表
    List<LatLng>? walkedPath;
    List<LatLng>? remainingPath;
    if (near && proj.distanceFromStart > 20) {
      final built = _walkedBuiltDist;
      if (built == null ||
          (built - proj.distanceFromStart).abs() >= 50 ||
          built > proj.distanceFromStart) {
        _walkedBuiltDist = proj.distanceFromStart;
        walkedPath = buildWalkedPath(_trackLatLngs, _cumDist, proj.distanceFromStart);
      } else {
        walkedPath = v.walkedPath;
      }
    } else {
      _walkedBuiltDist = null;
    }
    if (near) {
      final built = _remainBuiltDist;
      if (built == null || (built - proj.distanceFromStart).abs() >= 50) {
        _remainBuiltDist = proj.distanceFromStart;
        remainingPath = buildRemainingPath(_trackLatLngs, _cumDist, proj.distanceFromStart);
      } else {
        remainingPath = v.remainingPath;
      }
    } else {
      _remainBuiltDist = null;
    }

    _live.value = _LiveFix(
      me: gcj,
      proj: proj,
      fixAt: fixAt,
      accuracy: loc.accuracy,
      walkedPath: walkedPath,
      remainingPath: remainingPath,
      decision: decision,
      stale: stale,
    );

    // 轨迹展示逻辑：
    // 默认展示整条轨迹全景；检测到人在轨迹中（偏差在 inTrackThreshold 内，说明已经出发），
    // 自动放大到当前位置并持续跟随；离开轨迹后恢复全景。
    // 用户手动拖动/缩放或查看撤回/继续路线时暂停自动跟随，点“我的位置”恢复。
    final anchor = points.isNotEmpty
        ? LatLng(points.first.lat, points.first.lng)
        : widget.bounds.center;
    final threshold = inTrackThresholdMeters(loc.accuracy);
    final onTrack = proj != null
        ? proj.offsetMeters <= threshold
        : _metersBetween(gcj, anchor) <= threshold;
    final action = nextFollowAction(wasInTrack: _inTrack, nowOnTrack: onTrack);
    final canFollow = _decision.value == null;
    if (action == FollowAction.zoomToMe) {
      _inTrack = true;
      _userInteracted = false;
      if (canFollow && _mapReady) _zoomToMe(gcj);
    } else if (action == FollowAction.fitOverview) {
      _inTrack = false;
      if (canFollow && _mapReady && !_userInteracted) _fitOverview();
    }
    if (_inTrack && canFollow && _mapReady && !_userInteracted) {
      if (_metersBetween(_map.camera.center, gcj) > 0.4) {
        try {
          _map.move(gcj, _map.camera.zoom);
        } catch (_) {}
      }
    }
  }

  /// 撤回起点 vs 继续到终点：距离 / 需爬升 / 保守耗时 / 方位（仅轨迹 3 km 内显示）。
  _RouteDecision? _buildDecision(LatLng me, TrackProjection proj) {
    final points = widget.points;
    if (points.length < 2) return null;
    final start = LatLng(points.first.lat, points.first.lng);
    final end = LatLng(points.last.lat, points.last.lng);
    final d = proj.distanceFromStart;
    final ra = retreatAscentMeters(points, d);
    final ca = remainingAscentMeters(points, d);
    return (
      retreatDist: d,
      retreatAscent: ra,
      retreatMinutes: conservativeMinutes(d, ra),
      retreatBearing: bearingDegrees(me.latitude, me.longitude, start.latitude, start.longitude),
      continueDist: proj.distanceToEnd,
      continueAscent: ca,
      continueMinutes: conservativeMinutes(proj.distanceToEnd, ca),
      continueBearing: bearingDegrees(me.latitude, me.longitude, end.latitude, end.longitude),
    );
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

  /// 地图首次就绪：人在轨迹中则直接放大精准展示当前位置，否则展示整条轨迹全景。
  void _applyInitialView() {
    final me = _lastGcj;
    if (_inTrack && me != null) {
      _zoomToMe(me);
    } else {
      _fitOverview();
    }
  }

  /// 放大到当前位置（至少 16.5 级，能看清所在路段与轨迹细节）。
  void _zoomToMe(LatLng gcj) {
    try {
      _map.move(gcj, math.max(_map.camera.zoom, _followZoom));
    } catch (_) {}
  }

  /// 适应轨迹：完整展示整条轨迹，留出顶部信息面板与底部面板空间。
  void _fitOverview() {
    if (widget.points.length < 2) return;
    try {
      _map.fitCamera(
        CameraFit.bounds(
          bounds: widget.bounds,
          padding: EdgeInsets.fromLTRB(24, 128, 24, _bottomPanelInset),
        ),
      );
    } catch (_) {}
  }

  void _fitPath(List<LatLng>? path) {
    if (path == null || path.length < 2 || !_mapReady) return;
    try {
      _map.fitCamera(
        CameraFit.bounds(
          bounds: LatLngBounds.fromPoints(path),
          padding: EdgeInsets.fromLTRB(28, 200, 28, _bottomPanelInset + 24),
        ),
      );
    } catch (_) {}
  }

  void _centerOnMe() {
    final v = _live.value;
    final me = v.me;
    if (me == null) {
      AppHaptics.light();
      unawaited(_refreshLocation());
      return;
    }
    AppHaptics.light();
    _userInteracted = false;
    _decision.value = null;
    _zoomToMe(me);
    if (v.stale) unawaited(_refreshLocation());
  }

  void _refit() {
    if (widget.points.length < 2) return;
    AppHaptics.light();
    // 手动切到全景后暂停自动跟随，避免下一次定位又立刻拉回人所在位置
    _userInteracted = true;
    _decision.value = null;
    _fitOverview();
  }

  /// 点击“撤回起点 / 继续到终点”：高亮对应路段并适应到该段；再次点击取消。
  void _onDecisionTap(_DecisionSel sel) {
    final v = _live.value;
    if (v.stale) {
      showIosToast(context, '定位已过期，请先重新定位后再选择路线');
      unawaited(_refreshLocation());
      return;
    }
    final next = _decision.value == sel ? null : sel;
    _decision.value = next;
    if (next == null) {
      _userInteracted = false;
      final me = v.me;
      if (_inTrack && me != null) {
        _zoomToMe(me);
      } else {
        _fitOverview();
      }
      return;
    }
    _fitPath(next == _DecisionSel.retreat ? v.walkedPath : v.remainingPath);
  }

  Future<void> _openTools() async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.18),
      builder: (_) => _MapToolsSheet(
        radarOn: _radarOn,
        radarLoading: _radarLoading,
        profileOn: _profileOn,
        profileAvailable: _profileSamples.length >= 2,
        onToggleRadar: _toggleRadar,
        onToggleProfile: _toggleProfile,
        onReturnBack: _startBacktracking,
      ),
    );
  }

  // ---------------------------------------------------------------- 原路返回与回到轨迹

  void _recordBreadcrumb(LatLng p) {
    if (_breadcrumbs.isNotEmpty) {
      final step = _metersBetween(_breadcrumbs.last, p);
      if (step < 15) return;
      // 定位瞬移（切换定位源、回到前台等）时丢弃旧脚印重记，避免脚印连成跨城直线
      if (step > 300) _breadcrumbs.clear();
    }
    _breadcrumbs.add(p);
    if (_breadcrumbs.length > 4000) _breadcrumbs.removeAt(0);
    if (_backtracking && mounted) {
      setState(() => _breadcrumbLayer = _buildBreadcrumbLayer());
    }
  }

  PolylineLayer _buildBreadcrumbLayer() => PolylineLayer(
        polylines: [
          if (_breadcrumbs.length >= 2)
            Polyline(
              points: List<LatLng>.of(_breadcrumbs),
              strokeWidth: 4.0,
              color: _kPickColor,
              borderStrokeWidth: 1.4,
              borderColor: Colors.white.withValues(alpha: 0.9),
              pattern: StrokePattern.dashed(segments: const [10, 6]),
            ),
        ],
      );

  void _startBacktracking() {
    if (_breadcrumbs.length < 2) {
      showIosToast(context, '还没走出脚印，暂时不能原路返回');
      return;
    }
    AppHaptics.light();
    _decision.value = null;
    _userInteracted = true;
    setState(() {
      _backtracking = true;
      _breadcrumbLayer = _buildBreadcrumbLayer();
    });
    if (_mapReady) {
      try {
        _map.fitCamera(
          CameraFit.bounds(
            bounds: LatLngBounds.fromPoints(_breadcrumbs),
            padding: EdgeInsets.fromLTRB(28, 230, 28, _bottomPanelInset + 24),
          ),
        );
      } catch (_) {}
    }
  }

  void _stopBacktracking() {
    if (!_backtracking) return;
    AppHaptics.light();
    setState(() {
      _backtracking = false;
      _breadcrumbLayer = const PolylineLayer(polylines: []);
    });
    _userInteracted = false;
    final me = _live.value.me;
    if (_inTrack && me != null) {
      _zoomToMe(me);
    } else {
      _fitOverview();
    }
  }

  /// 偏离轨迹后点击提示：镜头包住“我”和轨迹最近点，方便直接沿连线走回去。
  void _rejoinTrack() {
    final v = _live.value;
    final me = v.me;
    final proj = v.proj;
    if (me == null || proj == null || !_mapReady) return;
    AppHaptics.light();
    _decision.value = null;
    _userInteracted = true;
    final target = LatLng(proj.point.lat, proj.point.lng);
    try {
      _map.fitCamera(
        CameraFit.bounds(
          bounds: LatLngBounds.fromPoints([me, target]),
          padding: EdgeInsets.fromLTRB(56, 250, 56, _bottomPanelInset + 40),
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
                    // 降水雷达覆盖层：铺在底图之上、轨迹之下，不遮挡轨迹线与标记
                    if (_radarOn && _radarFrame != null)
                      Opacity(
                        opacity: 0.8,
                        child: TileLayer(
                          urlTemplate: _radar!.tileTemplate(_radarFrame!),
                          userAgentPackageName: kTileUserAgent,
                          tileSize: 256,
                          maxNativeZoom: _radar!.nativeZoom,
                        ),
                      ),
                    _contourLayer,
                    _basePolylineLayer,
                    // 已走/未走折线与偏离虚线：只监听实时定位，不重建底图与主轨迹线
                    ListenableBuilder(
                      listenable: Listenable.merge([_live, _decision]),
                      builder: (_, __) {
                        final fix = _live.value;
                        final me = fix.me;
                        final proj = fix.proj;
                        final walked = fix.walkedPath;
                        final remain = fix.remainingPath;
                        final sel = _decision.value;
                        return PolylineLayer(
                          polylines: [
                            // 默认：已走段用低饱和暖灰淡出，突出当前位置与前方未走段
                            if (sel == null && walked != null && walked.length > 1)
                              Polyline(
                                points: walked,
                                strokeWidth: 4.2,
                                color: _kWalkedColor,
                                borderStrokeWidth: 1.4,
                                borderColor: Colors.white.withValues(alpha: 0.8),
                              ),
                            // 选中“撤回起点”：高亮来时路，淡出未走段
                            if (sel == _DecisionSel.retreat && walked != null && walked.length > 1)
                              Polyline(
                                points: walked,
                                strokeWidth: 5.0,
                                color: _kPickColor,
                                borderStrokeWidth: 1.8,
                                borderColor: Colors.white.withValues(alpha: 0.95),
                              ),
                            if (sel == _DecisionSel.retreat && remain != null && remain.length > 1)
                              Polyline(
                                points: remain,
                                strokeWidth: 4.6,
                                color: AppColors.surface.withValues(alpha: 0.72),
                              ),
                            // 选中“继续到终点”：高亮未走段，淡出已走段
                            if (sel == _DecisionSel.proceed && remain != null && remain.length > 1)
                              Polyline(
                                points: remain,
                                strokeWidth: 5.0,
                                color: _kPickColor,
                                borderStrokeWidth: 1.8,
                                borderColor: Colors.white.withValues(alpha: 0.95),
                              ),
                            if (sel == _DecisionSel.proceed && walked != null && walked.length > 1)
                              Polyline(
                                points: walked,
                                strokeWidth: 4.6,
                                color: AppColors.surface.withValues(alpha: 0.72),
                              ),
                            // 偏离轨迹时：到轨迹最近点的连线
                            if (me != null &&
                                proj != null &&
                                proj.offsetMeters > 15 &&
                                proj.offsetMeters <= _nearTrackMeters)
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
                    if (_contourLabels.isNotEmpty)
                      _ContourLabelLayer(
                        labels: _contourLabels,
                        avoid: [
                          if (points.length > 1) ...[
                            LatLng(points.first.lat, points.first.lng),
                            LatLng(points.last.lat, points.last.lng),
                          ],
                          for (final m in widget.markers) LatLng(m.lat, m.lng),
                        ],
                        maxLabels: _contourLabelMax,
                        topInset: 118,
                        bottomInset: _bottomPanelInset + 6,
                      ),
                    _baseMarkerLayer,
                    if (_backtracking) _breadcrumbLayer,
                    // 未走轨迹上的方向箭头：低倍看全貌辨方向，近处只画当前位置前方
                    ListenableBuilder(
                      listenable: Listenable.merge([_live, _decision]),
                      builder: (_, __) {
                        if (_decision.value == _DecisionSel.retreat) {
                          return const SizedBox.shrink();
                        }
                        final fix = _live.value;
                        final p = fix.proj;
                        final near = p != null &&
                            p.offsetMeters <= _nearTrackMeters &&
                            !fix.stale;
                        return _TrackDirectionLayer(
                          points: widget.points,
                          fromDist: near ? p.distanceFromStart : null,
                          topInset: 118,
                          bottomInset: _bottomPanelInset + 6,
                        );
                      },
                    ),
                    _profileSelLayer,
                    // 我的位置最后绘制，确保压在轨迹线与其他标记之上，一眼可见
                    ValueListenableBuilder<_LiveFix>(
                      valueListenable: _live,
                      builder: (_, fix, __) {
                        final me = fix.me;
                        if (me == null) return const MarkerLayer(markers: []);
                        return ValueListenableBuilder<double?>(
                          valueListenable: _heading,
                          builder: (_, headingDeg, __) => MarkerLayer(markers: [
                            Marker(
                              point: me,
                              width: 56,
                              height: 56,
                              child: _LiveLocationBadge(
                                headingDeg: headingDeg,
                                stale: fix.stale,
                              ),
                            ),
                          ]),
                        );
                      },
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
                      right: 12,
                      child: Row(
                        children: [
                          GlassIconButton(
                            icon: AppIcons.back,
                            iconSize: 22,
                            tooltip: '返回',
                            onTap: () => Navigator.of(context).pop(),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: GlassSurface(
                              borderRadius: BorderRadius.circular(22),
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                              blur: 12,
                              child: Row(
                                children: [
                                  const Icon(AppIcons.route, size: 15, color: AppColors.forest),
                                  const SizedBox(width: 7),
                                  Expanded(
                                    child: Text(
                                      widget.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 14.5,
                                        fontWeight: FontWeight.w700,
                                        color: AppColors.textMain,
                                        letterSpacing: -0.1,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Positioned(
                      top: 60,
                      left: 12,
                      right: 12,
                      child: ListenableBuilder(
                        listenable: Listenable.merge([
                          _live,
                          _clockTick,
                          _gestureMoving,
                          _decision,
                        ]),
                        builder: (_, __) {
                          final fix = _live.value;
                          final meNow = fix.me ?? (_breadcrumbs.isNotEmpty ? _breadcrumbs.last : null);
                          final backDist = (meNow != null && points.isNotEmpty)
                              ? _metersBetween(meNow, LatLng(points.first.lat, points.first.lng))
                              : null;
                          return Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (_tileError || _contourFailed) ...[
                                Center(
                                  child: GlassSurface(
                                    borderRadius: BorderRadius.circular(18),
                                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                                    blur: 0,
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const Icon(AppIcons.wifiOff, size: 14, color: Color(0xFFB26A00)),
                                        const SizedBox(width: 6),
                                        Text(
                                          _tileError && _contourFailed
                                              ? '底图与等高线未缓存 · 仅显示轨迹与定位'
                                              : (_tileError
                                                  ? '底图未加载 · 仅显示轨迹与定位'
                                                  : '等高线未缓存 · 仅显示轨迹'),
                                          style: const TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600,
                                            color: Color(0xFFB26A00),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 6),
                              ],
                              if (_backtracking) ...[
                                _BacktrackBanner(
                                  distanceMeters: backDist,
                                  onExit: _stopBacktracking,
                                ),
                                const SizedBox(height: 6),
                              ],
                              _MapInfoPanel(
                                me: fix.me,
                                points: widget.points,
                                projection: fix.proj,
                                hasLocation: fix.me != null,
                                accuracy: fix.accuracy,
                                decision: fix.decision,
                                stale: fix.stale,
                                locating: _locating,
                                locErr: _locErr,
                                selected: _decision.value,
                                onDecisionTap: _onDecisionTap,
                                onRejoin: _rejoinTrack,
                                onRetry: () => unawaited(_refreshLocation()),
                                blur: _gestureMoving.value ? 0 : 12,
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                    if (_showRadarPanel || _showProfilePanel)
                      Positioned(
                        left: 12,
                        right: 68,
                        bottom: 40,
                        child: ValueListenableBuilder<bool>(
                          valueListenable: _gestureMoving,
                          builder: (_, moving, __) => Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              // 同时开启时天气在上并压缩，把下方空间让给海拔剖面
                              if (_showRadarPanel)
                                _RadarPanel(
                                  compact: _showProfilePanel,
                                  collapsed: moving,
                                  timeline: _radar,
                                  frames: _radarFrames,
                                  frame: _radarFrame,
                                  index: _radarIndex,
                                  playing: _radarPlaying,
                                  loading: _radarLoading && _radar == null,
                                  advice: _weather?.advice(hours: 6) ?? '',
                                  onTogglePlay: _toggleRadarPlay,
                                  onSlide: _onRadarSlide,
                                  blur: moving ? 0 : 10,
                                ),
                              if (_showRadarPanel && _showProfilePanel) const SizedBox(height: 8),
                              if (_showProfilePanel)
                                ValueListenableBuilder<_LiveFix>(
                                  valueListenable: _live,
                                  builder: (_, fix, __) {
                                    final p = fix.proj;
                                    final near = p != null && p.offsetMeters <= _nearTrackMeters;
                                    // 距离量化到 0.1 m，避免同一点反复触发重绘
                                    final userDist = near
                                        ? (p.distanceFromStart * 10).round() / 10
                                        : null;
                                    return _MapElevationPanel(
                                      samples: _profileSamples,
                                      totalDist: _profileTotalDist,
                                      minEle: _profileMinEle,
                                      maxEle: _profileMaxEle,
                                      userDist: userDist,
                                      selDist: _profileSelDist,
                                      onSelect: _setProfileSel,
                                      blur: moving ? 0 : 10,
                                    );
                                  },
                                ),
                            ],
                          ),
                        ),
                      ),
                    Positioned(
                      left: 12,
                      // 版权+比例尺固定在地图底部，不随面板上移（面板底边留出了空隙）
                      bottom: 10,
                      child: _ScaleAttribution(scale: _scale),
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
                            child: _MapToolsButton(
                              loading: _contourLoading ||
                                  (_radarOn && _radarLoading && _radar == null),
                              onTap: _openTools,
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: ValueListenableBuilder<_LiveFix>(
                              valueListenable: _live,
                              builder: (_, fix, __) => GlassIconButton(
                                icon: AppIcons.myLocation,
                                iconSize: 18,
                                iconColor: AppColors.textMain,
                                tooltip: fix.me == null ? '开始定位' : '我的位置',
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

/// 轨迹方向箭头层：每隔约 120 逻辑像素沿轨迹画一个箭头，北朝上按线段方向旋转。
/// 在轨迹附近时只从当前位置开始画未走段；全景时画整条轨迹；高倍近处箭头间距按米自动放大。
class _TrackDirectionLayer extends StatelessWidget {
  const _TrackDirectionLayer({
    required this.points,
    required this.fromDist,
    required this.topInset,
    required this.bottomInset,
  });

  final List<TrackPoint> points;
  final double? fromDist;
  final double topInset;
  final double bottomInset;

  @override
  Widget build(BuildContext context) {
    final camera = MapCamera.of(context);
    return Positioned.fill(
      child: IgnorePointer(
        child: RepaintBoundary(
          child: CustomPaint(
            painter: _TrackDirectionPainter(
              camera: camera,
              points: points,
              fromDist: fromDist,
              topInset: topInset,
              bottomInset: bottomInset,
            ),
          ),
        ),
      ),
    );
  }
}

class _TrackDirectionPainter extends CustomPainter {
  _TrackDirectionPainter({
    required this.camera,
    required this.points,
    required this.fromDist,
    required this.topInset,
    required this.bottomInset,
  });

  final MapCamera camera;
  final List<TrackPoint> points;
  final double? fromDist;
  final double topInset;
  final double bottomInset;

  static const double _spacingPx = 120;
  static final Paint _borderPaint = Paint()
    ..color = Colors.white.withValues(alpha: 0.92)
    ..style = PaintingStyle.stroke
    ..strokeWidth = 3.4
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;
  static final Paint _fillPaint = Paint()
    ..color = _kRemainColor
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.9
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;

  @override
  void paint(Canvas canvas, Size size) {
    if (points.length < 2) return;
    final total = trackDistanceMeters(points);
    if (total <= 0) return;
    final mpp = metersPerPixel(camera.center.latitude, camera.zoom);
    if (!mpp.isFinite || mpp <= 0) return;
    final spacingM = _spacingPx * mpp;
    final start = fromDist == null ? spacingM * 0.5 : fromDist! + spacingM * 0.35;
    if (start >= total) return;
    final delta = math.min(18.0, spacingM * 0.25);
    final bounds = camera.visibleBounds;
    final padLat = (bounds.north - bounds.south) * 0.15;
    final padLng = (bounds.east - bounds.west) * 0.15;
    final south = bounds.south - padLat;
    final north = bounds.north + padLat;
    final west = bounds.west - padLng;
    final east = bounds.east + padLng;
    var d = start;
    var guard = 0;
    while (d < total && guard < 400) {
      guard++;
      final cur = pointAtDistance(points: points, distance: d);
      final lat = cur.lat, lng = cur.lng;
      if (lat >= south && lat <= north && lng >= west && lng <= east) {
        final p0 = pointAtDistance(
          points: points,
          distance: math.max(0.0, d - delta),
        );
        final p1 = pointAtDistance(
          points: points,
          distance: math.min(total, d + delta),
        );
        final c = camera.latLngToScreenOffset(LatLng(lat, lng));
        final a = camera.latLngToScreenOffset(LatLng(p0.lat, p0.lng));
        final b = camera.latLngToScreenOffset(LatLng(p1.lat, p1.lng));
        final onScreen = c.dx >= 10 &&
            c.dx <= size.width - 10 &&
            c.dy >= topInset &&
            c.dy <= size.height - bottomInset;
        final dx = b.dx - a.dx;
        final dy = b.dy - a.dy;
        if (onScreen && (dx.abs() + dy.abs()) > 0.01) {
          final ang = math.atan2(dy, dx);
          canvas.save();
          canvas.translate(c.dx, c.dy);
          canvas.rotate(ang);
          final path = ui.Path()
            ..moveTo(-4.5, -5.0)
            ..lineTo(4.5, 0)
            ..lineTo(-4.5, 5.0);
          canvas.drawPath(path, _borderPaint);
          canvas.drawPath(path, _fillPaint);
          canvas.restore();
        }
      }
      d += spacingM;
    }
  }

  @override
  bool shouldRepaint(_TrackDirectionPainter old) =>
      old.fromDist != fromDist ||
      old.topInset != topInset ||
      old.bottomInset != bottomInset ||
      !identical(old.points, points) ||
      old.camera.center != camera.center ||
      old.camera.zoom != camera.zoom ||
      old.camera.nonRotatedSize != camera.nonRotatedSize;
}

/// 原路返回状态条：显示距起点直线距离 + 退出按钮。
class _BacktrackBanner extends StatelessWidget {
  const _BacktrackBanner({required this.distanceMeters, required this.onExit});

  final double? distanceMeters;
  final VoidCallback onExit;

  @override
  Widget build(BuildContext context) {
    final distText = distanceMeters == null
        ? '沿橙色脚印往回走'
        : '距起点 ${_MapInfoPanel._fmtDist(distanceMeters!)} · 沿橙色脚印往回走';
    return GlassSurface(
      borderRadius: BorderRadius.circular(18),
      padding: const EdgeInsets.fromLTRB(12, 7, 8, 7),
      blur: 10,
      child: Row(
        children: [
          const Icon(Icons.undo_rounded, size: 15, color: _kPickTextColor),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              '原路返回中 · $distText',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: _kPickTextColor,
              ),
            ),
          ),
          const SizedBox(width: 6),
          AppPressable(
            onTap: onExit,
            borderRadius: BorderRadius.circular(8),
            semanticLabel: '退出原路返回',
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: AppColors.forest.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Text(
                '退出',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: AppColors.forest,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 一条等高线海拔数字候选（屏幕位置在绘制层按当前地图相机投影）。
class _ContourLabel {
  const _ContourLabel({
    required this.point,
    required this.text,
    required this.angle,
    required this.isIndex,
  });

  final LatLng point;
  final String text;
  final double angle;
  final bool isIndex;
}

class _ContourLabelPlacement {
  const _ContourLabelPlacement({
    required this.center,
    required this.angle,
    required this.isIndex,
    required this.text,
    required this.painter,
  });

  final Offset center;
  final double angle;
  final bool isIndex;
  final String text;
  final TextPainter painter;
}

final Map<String, TextPainter> _contourLabelTextCache = {};

/// 缓存的数字 TextPainter（同一数字反复绘制，不重复排版；描边版用于普通等高线）。
TextPainter _contourLabelPainter(String text, {required bool isIndex, bool stroke = false}) {
  final key = '$text|${isIndex ? 'i' : 'n'}|${stroke ? 's' : 'f'}';
  final cached = _contourLabelTextCache[key];
  if (cached != null) return cached;
  final style = stroke
      ? TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w600,
          height: 1.05,
          foreground: Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.4
            ..strokeJoin = StrokeJoin.round
            ..color = Colors.white.withValues(alpha: 0.92),
        )
      : TextStyle(
          fontSize: isIndex ? 11 : 10.5,
          fontWeight: isIndex ? FontWeight.w700 : FontWeight.w600,
          height: 1.05,
          color: const Color(0xFF7A4A28),
        );
  final tp = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: TextDirection.ltr,
  )..layout();
  _contourLabelTextCache[key] = tp;
  return tp;
}

/// 等高线数字层：按当前相机把候选投影到屏幕坐标，做屏幕边距、标签间隔、
/// 起终点/地标避让后，用单个 CustomPaint 统一绘制（替代几十个 Marker widget）。
class _ContourLabelLayer extends StatelessWidget {
  const _ContourLabelLayer({
    required this.labels,
    required this.avoid,
    required this.maxLabels,
    required this.topInset,
    required this.bottomInset,
  });

  final List<_ContourLabel> labels;
  final List<LatLng> avoid;
  final int maxLabels;
  final double topInset;
  final double bottomInset;

  static const double _edgeMargin = 14;
  static const double _avoidRadius = 24;
  static const double _gap = 6;

  @override
  Widget build(BuildContext context) {
    final camera = MapCamera.of(context);
    final size = camera.nonRotatedSize;
    final avoidOffsets = [for (final p in avoid) camera.latLngToScreenOffset(p)];
    final boxes = <Rect>[];
    final placements = <_ContourLabelPlacement>[];
    for (final l in labels) {
      if (placements.length >= maxLabels) break;
      final c = camera.latLngToScreenOffset(l.point);
      if (c.dx < _edgeMargin ||
          c.dx > size.width - _edgeMargin ||
          c.dy < topInset ||
          c.dy > size.height - bottomInset) {
        continue;
      }
      var blocked = false;
      for (final a in avoidOffsets) {
        if ((a - c).distanceSquared < _avoidRadius * _avoidRadius) {
          blocked = true;
          break;
        }
      }
      if (blocked) continue;
      final tp = _contourLabelPainter(l.text, isIndex: l.isIndex);
      final w = tp.width + (l.isIndex ? 8 : 2);
      final h = tp.height + 3;
      final ca = math.cos(l.angle).abs();
      final sa = math.sin(l.angle).abs();
      final box = Rect.fromCenter(
        center: c,
        width: w * ca + h * sa + _gap,
        height: w * sa + h * ca + _gap,
      );
      if (boxes.any((b) => b.overlaps(box))) continue;
      boxes.add(box);
      placements.add(_ContourLabelPlacement(
        center: c,
        angle: l.angle,
        isIndex: l.isIndex,
        text: l.text,
        painter: tp,
      ));
    }
    return Positioned.fill(
      child: IgnorePointer(
        child: RepaintBoundary(
          child: CustomPaint(painter: _ContourLabelPainter(placements)),
        ),
      ),
    );
  }
}

class _ContourLabelPainter extends CustomPainter {
  _ContourLabelPainter(this.placements);

  final List<_ContourLabelPlacement> placements;

  static final Paint _bgPaint = Paint()..color = Colors.white.withValues(alpha: 0.9);

  @override
  void paint(Canvas canvas, Size size) {
    for (final p in placements) {
      final tp = p.painter;
      canvas.save();
      canvas.translate(p.center.dx, p.center.dy);
      if (p.angle != 0) canvas.rotate(p.angle);
      if (p.isIndex) {
        // 计曲线（每 5 条）：白底小标签，方便一眼找到主等高线读数
        final rect = RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset.zero, width: tp.width + 8, height: tp.height + 3),
          const Radius.circular(4),
        );
        canvas.drawRRect(rect, _bgPaint);
        tp.paint(canvas, Offset(-tp.width / 2, -tp.height / 2));
      } else {
        // 普通等高线：白色描边 + 棕色文字，不铺白底块，减少对底图的遮挡
        final outline = _contourLabelPainter(p.text, isIndex: false, stroke: true);
        outline.paint(canvas, Offset(-outline.width / 2, -outline.height / 2));
        tp.paint(canvas, Offset(-tp.width / 2, -tp.height / 2));
      }
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_ContourLabelPainter oldDelegate) =>
      !identical(oldDelegate.placements, placements);
}

/// 徒步详情页“图层与工具”入口：点开底部面板统一开关各图层，不再占一列图标按钮。
class _MapToolsButton extends StatelessWidget {
  const _MapToolsButton({
    required this.loading,
    required this.onTap,
  });

  final bool loading;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final btn = AppPressable(
      onTap: onTap,
      pressedScale: 0.92,
      semanticLabel: '图层与工具',
      borderRadius: BorderRadius.circular(22),
      child: GlassSurface(
        borderRadius: BorderRadius.circular(22),
        padding: EdgeInsets.zero,
        blur: 0,
        tint: AppColors.glassTint,
        borderColor: AppColors.glassBorder,
        shadow: true,
        child: SizedBox(
          width: 44,
          height: 44,
          child: Center(
            child: loading
                ? const AlpineLoader(size: 20)
                : const Icon(
                    AppIcons.layers,
                    size: 20,
                    color: AppColors.textMain,
                  ),
          ),
        ),
      ),
    );
    return Tooltip(
      message: '图层与工具',
      child: Semantics(button: true, label: '图层与工具', child: btn),
    );
  }
}

/// 底部“图层与工具”面板：降水雷达（默认关，打开才运行）/ 海拔剖面 / 原路返回。
class _MapToolsSheet extends StatefulWidget {
  const _MapToolsSheet({
    required this.radarOn,
    required this.radarLoading,
    required this.profileOn,
    required this.profileAvailable,
    required this.onToggleRadar,
    required this.onToggleProfile,
    required this.onReturnBack,
  });

  final bool radarOn;
  final bool radarLoading;
  final bool profileOn;
  final bool profileAvailable;
  final VoidCallback onToggleRadar;
  final VoidCallback onToggleProfile;
  final VoidCallback onReturnBack;

  @override
  State<_MapToolsSheet> createState() => _MapToolsSheetState();
}

class _MapToolsSheetState extends State<_MapToolsSheet> {
  late bool _radar = widget.radarOn;
  late bool _profile = widget.profileOn;

  Widget _row({
    required IconData icon,
    required String title,
    String? subtitle,
    Widget? trailing,
    VoidCallback? onTap,
    bool loading = false,
  }) {
    return AppPressable(
      onTap: onTap,
      pressedScale: 0.99,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 9),
        child: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: AppColors.fill,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Center(
                child: loading
                    ? const AlpineLoader(size: 16)
                    : Icon(icon, size: 18, color: AppColors.textMain),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textMain,
                    ),
                  ),
                  if (subtitle != null) ...[
                    const SizedBox(height: 1),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: AppColors.textSub),
                    ),
                  ],
                ],
              ),
            ),
            ?trailing,
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Container(
        margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: AppColors.lineSoft),
          boxShadow: AppShadows.floating,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: AppColors.line,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 8),
            _row(
              icon: AppIcons.rain,
              title: '降水雷达',
              subtitle: '未来 1 小时降雨预报，打开即自动播放',
              loading: _radar && widget.radarLoading,
              trailing: CupertinoSwitch(
                value: _radar,
                activeTrackColor: AppColors.forest,
                onChanged: (_) {
                  setState(() => _radar = !_radar);
                  widget.onToggleRadar();
                },
              ),
              onTap: () {
                setState(() => _radar = !_radar);
                widget.onToggleRadar();
              },
            ),
            if (widget.profileAvailable)
              _row(
                icon: AppIcons.profile,
                title: '海拔剖面',
                subtitle: '地图底部显示海拔曲线与当前位置',
                trailing: CupertinoSwitch(
                  value: _profile,
                  activeTrackColor: AppColors.forest,
                  onChanged: (_) {
                    setState(() => _profile = !_profile);
                    widget.onToggleProfile();
                  },
                ),
                onTap: () {
                  setState(() => _profile = !_profile);
                  widget.onToggleProfile();
                },
              ),
            Container(
              height: 0.5,
              margin: const EdgeInsets.symmetric(vertical: 8),
              color: AppColors.lineSoft,
            ),
            AppPressable(
              onTap: () {
                Navigator.of(context).pop();
                widget.onReturnBack();
              },
              pressedScale: 0.98,
              borderRadius: BorderRadius.circular(14),
              semanticLabel: '原路返回',
              child: Container(
                height: 48,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: AppColors.forest,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.undo_rounded, size: 18, color: Colors.white),
                    SizedBox(width: 8),
                    Text(
                      '原路返回',
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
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

/// 左下角版权 + 比例尺（随地图缩放实时更新）。
class _ScaleAttribution extends StatelessWidget {
  const _ScaleAttribution({required this.scale});

  final ValueListenable<({String label, double width})> scale;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.88),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: AppColors.line.withValues(alpha: 0.8), width: 0.6),
      ),
      child: ValueListenableBuilder<({String label, double width})>(
        valueListenable: scale,
        builder: (_, s, __) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('© 高德地图', style: TextStyle(fontSize: 10, color: Color(0xFF42524C))),
            if (s.label.isNotEmpty) ...[
              const SizedBox(width: 5),
              Container(width: 0.5, height: 10, color: const Color(0x335F6F69)),
              const SizedBox(width: 5),
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    s.label,
                    style: const TextStyle(
                      fontSize: 9.5,
                      height: 1.05,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF42524C),
                    ),
                  ),
                  const SizedBox(height: 1),
                  Container(
                    width: s.width.clamp(20.0, 72.0),
                    height: 1.8,
                    color: const Color(0xFF42524C),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 徒步详情页顶部信息面板：
/// - 距轨迹 3 km 内展示完整导航信息（在轨迹上/偏离、剩余里程/爬升/耗时/预计到达、前方拐弯、撤回/继续对比）；
/// - 3 km 外或无定位时压成单行，只说明状态；
/// - 定位过期不写长文字，只用“定位已过期”一个警示标签 + 数据降透明度，位置点本身也会变空心。
class _MapInfoPanel extends StatelessWidget {
  const _MapInfoPanel({
    required this.me,
    required this.points,
    required this.projection,
    required this.hasLocation,
    required this.accuracy,
    required this.decision,
    required this.stale,
    required this.locating,
    required this.locErr,
    required this.selected,
    required this.onDecisionTap,
    required this.onRejoin,
    required this.onRetry,
    required this.blur,
  });

  final LatLng? me;
  final List<TrackPoint> points;
  final TrackProjection? projection;
  final bool hasLocation;
  final double? accuracy;
  final _RouteDecision? decision;
  final bool stale;
  final bool locating;
  final String? locErr;
  final _DecisionSel? selected;
  final ValueChanged<_DecisionSel> onDecisionTap;
  final VoidCallback onRejoin;
  final VoidCallback onRetry;
  final double blur;

  static const Color _offColor = _kOffColor;
  static const Color _offBg = _kOffBg;
  static const double _nearTrackMeters = 3000;

  static String _fmtDist(double meters) {
    if (meters < 1000) return '${meters.round()} m';
    final km = meters / 1000;
    return '${km >= 10 ? km.toStringAsFixed(1) : km.toStringAsFixed(2)} km';
  }

  static String _fmtDuration(int minutes) {
    if (minutes < 60) return '$minutes 分';
    final h = minutes ~/ 60;
    final m = minutes % 60;
    return m == 0 ? '$h 小时' : '$h 小时 $m 分';
  }

  static String _clock(DateTime now, int minutes) {
    final t = now.add(Duration(minutes: minutes));
    return '${two(t.hour)}:${two(t.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final p = projection;
    final nearTrack = p != null && p.offsetMeters <= _nearTrackMeters;
    final offLimit = offTrackThresholdMeters(accuracy);
    final offTrack = nearTrack && p.offsetMeters > offLimit;
    final isStale = hasLocation && stale;

    final now = DateTime.now();
    final d = nearTrack ? decision : null;
    final showRetry = locating || isStale || locErr != null || !hasLocation;
    final offset = p?.offsetMeters;
    final String? rejoinDirection =
        offTrack && me != null
            ? compassDirection(bearingDegrees(me!.latitude, me!.longitude, p.point.lat, p.point.lng))
            : null;

    // 第一行：一句话状态（在轨迹上 / 偏离多少 / 距轨迹多远 / 定位状态）
    final Widget statusLeft;
    if (!hasLocation) {
      statusLeft = locErr != null
          ? const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(AppIcons.warning, size: 13, color: AppColors.danger),
                SizedBox(width: 4),
                Flexible(
                  child: Text(
                    '未获取到定位',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.danger),
                  ),
                ),
              ],
            )
          : const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                AlpineLoader(size: 15),
                SizedBox(width: 6),
                Text('正在定位…', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: AppColors.textSub)),
              ],
            );
    } else if (isStale) {
      statusLeft = const Align(
        alignment: Alignment.centerLeft,
        child: _StatusChip(
          icon: AppIcons.warning,
          text: '定位已过期',
          color: _offColor,
          bg: _offBg,
        ),
      );
    } else if (offTrack) {
      statusLeft = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const _StatusChip(
            icon: AppIcons.warning,
            text: '偏离轨迹',
            color: _offColor,
            bg: _offBg,
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              rejoinDirection == null
                  ? '${offset!.round()} m'
                  : '${offset!.round()} m · 往$rejoinDirection方向回轨迹',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: _offColor),
            ),
          ),
        ],
      );
    } else if (nearTrack) {
      statusLeft = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(AppIcons.check, size: 15, color: AppColors.forest),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              offset! <= 15 ? '在轨迹上' : '距轨迹 ${offset.round()} m',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w800,
                color: AppColors.forestDeep,
                letterSpacing: -0.1,
              ),
            ),
          ),
        ],
      );
    } else {
      statusLeft = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(AppIcons.route, size: 13, color: AppColors.textSub),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              p == null
                  ? '不在轨迹附近'
                  : p.offsetMeters > 100000
                      ? '不在轨迹附近 · 100 km 外'
                      : '不在轨迹附近 · 距轨迹 ${_fmtDist(p.offsetMeters)}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: AppColors.textSub),
            ),
          ),
        ],
      );
    }

    final Widget? retryChip = showRetry
        ? AppPressable(
            onTap: locating ? null : onRetry,
            borderRadius: BorderRadius.circular(8),
            semanticLabel: '重新定位',
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
              decoration: BoxDecoration(
                color: AppColors.forest.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (locating) ...[
                    const AlpineLoader(size: 10),
                    const SizedBox(width: 4),
                  ],
                  Text(
                    locating ? '定位中…' : '重新定位',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppColors.forest,
                    ),
                  ),
                ],
              ),
            ),
          )
        : null;

    // 前方拐弯预告：在轨迹附近、定位正常且没有偏离时算一次
    TurnHint? turn;
    if (nearTrack && hasLocation && !isStale && !offTrack) {
      turn = nextTurnHint(points, p.distanceFromStart);
    }

    final showDetails = hasLocation && nearTrack && d != null;

    final panel = GlassSurface(
      borderRadius: BorderRadius.circular(20),
      blur: blur,
      padding: const EdgeInsets.fromLTRB(14, 11, 14, 11),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: statusLeft),
              if (retryChip != null) ...[
                const SizedBox(width: 8),
                retryChip,
              ] else if (offTrack && rejoinDirection != null) ...[
                const SizedBox(width: 8),
                AppPressable(
                  onTap: onRejoin,
                  borderRadius: BorderRadius.circular(8),
                  semanticLabel: '查看回到轨迹的路线',
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                    decoration: BoxDecoration(
                      color: _offBg,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(AppIcons.myLocation, size: 12, color: _offColor),
                        SizedBox(width: 4),
                        Text(
                          '回轨迹',
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: _offColor),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
          if (showDetails) ...[
            const SizedBox(height: 9),
            Container(height: 0.5, color: AppColors.line.withValues(alpha: 0.8)),
            const SizedBox(height: 9),
            Opacity(
              opacity: isStale ? 0.45 : 1,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // 第一层：按轨迹继续走的主指标，行进中扫一眼就够
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: _Metric(label: '距终点', value: _fmtDist(d.continueDist)),
                      ),
                      const _MetricDivider(),
                      Expanded(
                        child: _Metric(label: '剩余爬升', value: '${d.continueAscent.round()} m'),
                      ),
                      const _MetricDivider(),
                      Expanded(
                        child: _Metric(label: '预计到达', value: _clock(now, d.continueMinutes)),
                      ),
                    ],
                  ),
                  if (turn != null) ...[
                    const SizedBox(height: 9),
                    Row(
                      children: [
                        Icon(
                          turn.left ? Icons.turn_left_rounded : Icons.turn_right_rounded,
                          size: 15,
                          color: AppColors.textMain,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          '前方 ${_fmtDist(turn.distanceMeters)} 后${turn.left ? '左转' : '右转'}',
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textMain,
                          ),
                        ),
                      ],
                    ),
                  ],
                  // 第二层：备选方案（撤回起点），点按高亮已走路段；已接近起点时没意义，不占位
                  if (d.retreatDist >= 300) ...[
                    const SizedBox(height: 9),
                    _RetreatRow(
                      bearing: compassDirection(d.retreatBearing),
                      dist: _fmtDist(d.retreatDist),
                      ascent: d.retreatAscent.round(),
                      minutes: _fmtDuration(d.retreatMinutes),
                      selected: selected == _DecisionSel.retreat,
                      onTap: () => onDecisionTap(_DecisionSel.retreat),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );

    // 没有可展开的轨迹信息时只有一行，保持与标题栏同宽同左边界
    return panel;
  }
}

/// 顶部状态条里的小胶囊标签（偏离 / 过期等警示态）。
class _StatusChip extends StatelessWidget {
  const _StatusChip({
    required this.icon,
    required this.text,
    required this.color,
    required this.bg,
  });

  final IconData icon;
  final String text;
  final Color color;
  final Color bg;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(8)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: color),
          const SizedBox(width: 4),
          Text(
            text,
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: color),
          ),
        ],
      ),
    );
  }
}

/// 行进主指标：大号读数在上、说明标签在下，行进中扫一眼即可。
class _Metric extends StatelessWidget {
  const _Metric({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w800,
            color: AppColors.textMain,
            height: 1.1,
            letterSpacing: -0.2,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w500, color: AppColors.textSub),
        ),
      ],
    );
  }
}

class _MetricDivider extends StatelessWidget {
  const _MetricDivider();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 0.5,
      height: 26,
      margin: const EdgeInsets.only(right: 10),
      color: AppColors.line,
    );
  }
}

/// 备选方案：撤回起点。点按高亮已走路段，再点取消。
class _RetreatRow extends StatelessWidget {
  const _RetreatRow({
    required this.bearing,
    required this.dist,
    required this.ascent,
    required this.minutes,
    required this.selected,
    required this.onTap,
  });

  final String bearing;
  final String dist;
  final int ascent;
  final String minutes;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fg = selected ? _kOffColor : AppColors.textMain;
    return AppPressable(
      onTap: onTap,
      pressedScale: 0.99,
      borderRadius: BorderRadius.circular(10),
      semanticLabel: '撤回起点，$bearing $dist，需爬升 $ascent 米，约 $minutes',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? _kOffBg : AppColors.forest.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: selected ? _kOffColor.withValues(alpha: 0.45) : Colors.transparent,
            width: 1,
          ),
        ),
        child: Row(
          children: [
            Icon(Icons.u_turn_left_rounded, size: 15, color: selected ? _kOffColor : AppColors.textSub),
            const SizedBox(width: 6),
            Text(
              '撤回起点',
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: fg),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                '$bearing $dist · 爬升 $ascent m · 约 $minutes',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: AppColors.textSub,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ),
            Icon(
              selected ? AppIcons.check : Icons.chevron_right_rounded,
              size: selected ? 15 : 17,
              color: selected ? _kOffColor : AppColors.textTertiary,
            ),
          ],
        ),
      ),
    );
  }
}

/// 徒步详情页底部的降水雷达面板：标题/一句话结论 + 时间轴播放 + 强度图例。
class _RadarPanel extends StatelessWidget {
  const _RadarPanel({
    required this.compact,
    required this.collapsed,
    required this.timeline,
    required this.frames,
    required this.frame,
    required this.index,
    required this.playing,
    required this.loading,
    required this.advice,
    required this.onTogglePlay,
    required this.onSlide,
    required this.blur,
  });

  /// 与海拔剖面同时显示时压缩：收起天气建议行、缩小内边距。
  final bool compact;

  /// 拖动/缩放地图时自动半收起：只留标题行，松手后恢复。
  final bool collapsed;
  final RadarTimeline? timeline;

  /// 时间轴实际展示的帧（“现在”及以后）。
  final List<RadarFrame> frames;
  final RadarFrame? frame;
  final int index;
  final bool playing;
  final bool loading;
  final String advice;
  final VoidCallback onTogglePlay;
  final ValueChanged<double> onSlide;
  final double blur;

  static String _hm(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  static List<RadarFrame> _ticks(List<RadarFrame> frames) {
    if (frames.length <= 5) return frames;
    return [
      for (var i = 0; i < 5; i++)
        frames[(i * (frames.length - 1) / 4).round()],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final t = timeline;
    final f = frame;
    final hasTimeline = f != null && frames.length > 1;
    final title = (t?.hasForecast ?? false) ? '降水预报' : '降水雷达';
    final frameText = f == null ? '' : '${_hm(f.time)}${f.forecast ? ' 预报' : ''}';
    final fallback = loading
        ? '正在加载天气图层…'
        : (t == null ? '离线或暂无雷达图层' : '');
    final subtitle = compact
        ? (t == null ? fallback : '')
        : (advice.isNotEmpty ? advice : fallback);

    if (collapsed) {
      // 拖图时只保留标题行（标题 + 当前帧时间），把地图视野让出来
      return GlassSurface(
        borderRadius: BorderRadius.circular(18),
        blur: blur,
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
        child: Row(
          children: [
            const Icon(AppIcons.rain, size: 13, color: AppColors.blue),
            const SizedBox(width: 4),
            Text(
              title,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: AppColors.textMain,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, color: AppColors.textSub),
              ),
            ),
            if (frameText.isNotEmpty)
              Text(
                frameText,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textMain,
                ),
              ),
          ],
        ),
      );
    }

    return GlassSurface(
      borderRadius: BorderRadius.circular(18),
      blur: blur,
      padding: compact
          ? const EdgeInsets.fromLTRB(12, 7, 12, 6)
          : const EdgeInsets.fromLTRB(12, 9, 12, 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(AppIcons.rain, size: 13, color: AppColors.blue),
              const SizedBox(width: 4),
              Text(
                title,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textMain,
                ),
              ),
              const Spacer(),
              if (frameText.isNotEmpty)
                Text(
                  frameText,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textMain,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
            ],
          ),
          if (subtitle.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, color: AppColors.textSub, height: 1.25),
              ),
            ),
          if (hasTimeline) ...[
            const SizedBox(height: 2),
            Row(
              children: [
                AppPressable(
                  onTap: onTogglePlay,
                  borderRadius: BorderRadius.circular(14),
                  semanticLabel: playing ? '暂停雷达播放' : '播放雷达',
                  child: Container(
                    width: 26,
                    height: 26,
                    decoration: const BoxDecoration(
                      color: AppColors.forest,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                      size: 17,
                      color: AppColors.snow,
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        height: 24,
                        child: SliderTheme(
                          data: SliderThemeData(
                            trackHeight: 2.5,
                            activeTrackColor: AppColors.forest,
                            inactiveTrackColor: AppColors.line,
                            thumbColor: AppColors.forest,
                            overlayShape: const RoundSliderOverlayShape(overlayRadius: 9),
                            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
                            trackShape: const RectangularSliderTrackShape(),
                          ),
                          child: Slider(
                            value: index.clamp(0, frames.length - 1).toDouble(),
                            min: 0,
                            max: (frames.length - 1).toDouble(),
                            divisions: frames.length - 1,
                            onChanged: onSlide,
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            for (final tf in _ticks(frames))
                              Text(
                                _hm(tf.time),
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w500,
                                  color: tf.forecast ? AppColors.blue : AppColors.textSub,
                                  fontFeatures: const [FontFeature.tabularFigures()],
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                const Text('弱', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w500, color: AppColors.textSub)),
                const SizedBox(width: 5),
                Expanded(
                  child: Container(
                    height: 5,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(3),
                      // 与 LibreWXR 实际回波瓦片取到的调色板一致：浅青 → 蓝 → 深蓝
                      gradient: const LinearGradient(
                        colors: [
                          Color(0xFFB9F2FF),
                          Color(0xFF7FD3F2),
                          Color(0xFF3FA9D9),
                          Color(0xFF0E7FB0),
                          Color(0xFF005588),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 5),
                const Text('强', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w500, color: AppColors.textSub)),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _ProfileSample {
  const _ProfileSample(this.dist, this.ele);

  final double dist;
  final double ele;
}

/// 从轨迹点抽样生成剖面点：只保留有高程的点，最多 360 个，够画满一条剖面。
List<_ProfileSample> _buildProfileSamples(List<TrackPoint> points) {
  if (points.length < 2) return const [];
  final cum = cumulativeDistances(points);
  final total = cum.last;
  if (total <= 0) return const [];
  final withEle = <_ProfileSample>[];
  for (var i = 0; i < points.length; i++) {
    final e = points[i].ele;
    if (e != null) withEle.add(_ProfileSample(cum[i], e));
  }
  if (withEle.length < 2) return const [];
  const maxSamples = 360;
  if (withEle.length <= maxSamples) return withEle;
  final out = <_ProfileSample>[];
  final step = (withEle.length - 1) / (maxSamples - 1);
  for (var i = 0; i < maxSamples; i++) {
    out.add(withEle[(i * step).round()]);
  }
  return out;
}

/// 徒步详情页底部的紧凑海拔剖面：标出当前轨迹位置，点按/拖动可读任意距离的海拔。
class _MapElevationPanel extends StatefulWidget {
  const _MapElevationPanel({
    required this.samples,
    required this.totalDist,
    required this.minEle,
    required this.maxEle,
    required this.userDist,
    required this.selDist,
    required this.onSelect,
    required this.blur,
  });

  final List<_ProfileSample> samples;
  final double totalDist;
  final double minEle;
  final double maxEle;
  final double? userDist;
  final double? selDist;

  /// 海拔剖面是导航必需信息，拖动地图时始终保持完整曲线可见。
  final ValueChanged<double> onSelect;
  final double blur;

  @override
  State<_MapElevationPanel> createState() => _MapElevationPanelState();
}

class _MapElevationPanelState extends State<_MapElevationPanel> {
  final _chartKey = GlobalKey();

  double _eleAt(double d) {
    final s = widget.samples;
    if (s.isEmpty) return widget.minEle;
    if (s.length == 1) return s.first.ele;
    var lo = 1;
    var hi = s.length - 1;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (s[mid].dist >= d) {
        hi = mid;
      } else {
        lo = mid + 1;
      }
    }
    final a = s[lo - 1];
    final b = s[lo];
    final seg = b.dist - a.dist;
    final t = seg > 0 ? ((d - a.dist) / seg).clamp(0.0, 1.0) : 0.0;
    return a.ele + (b.ele - a.ele) * t;
  }

  void _selectAt(double x) {
    final box = _chartKey.currentContext?.findRenderObject() as RenderBox?;
    final w = box?.size.width ?? 0;
    if (w <= 0 || widget.totalDist <= 0) return;
    final d = (x / w).clamp(0.0, 1.0) * widget.totalDist;
    if (widget.selDist == d) return;
    widget.onSelect(d);
  }

  @override
  Widget build(BuildContext context) {
    final sel = widget.selDist;
    final user = widget.userDist;
    final totalKm = widget.totalDist / 1000;
    final String info;
    if (sel != null) {
      info = '${(sel / 1000).toStringAsFixed(2)} km · 海拔 ${_eleAt(sel).round()} m';
    } else if (user != null) {
      info = '已走 ${(user / 1000).toStringAsFixed(2)} km · 海拔 ${_eleAt(user).round()} m';
    } else {
      info = '全程 ${totalKm.toStringAsFixed(totalKm >= 10 ? 1 : 2)} km';
    }

    final header = Row(
      children: [
        const Icon(AppIcons.profile, size: 13, color: AppColors.forest),
        const SizedBox(width: 4),
        const Text(
          '海拔剖面',
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: AppColors.textMain,
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            info,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: AppColors.textSub,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ),
        const SizedBox(width: 4),
        Text(
          '${widget.minEle.round()}–${widget.maxEle.round()} m',
          style: const TextStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w500,
            color: AppColors.textSub,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );

    return GlassSurface(
      borderRadius: BorderRadius.circular(18),
      blur: widget.blur,
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header,
          const SizedBox(height: 4),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (d) => _selectAt(d.localPosition.dx),
            onHorizontalDragUpdate: (d) => _selectAt(d.localPosition.dx),
            child: SizedBox(
              key: _chartKey,
              height: 58,
              width: double.infinity,
              child: CustomPaint(
                painter: _MapProfilePainter(
                  samples: widget.samples,
                  totalDist: widget.totalDist,
                  minEle: widget.minEle,
                  maxEle: widget.maxEle,
                  userDist: user,
                  selDist: sel,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MapProfilePainter extends CustomPainter {
  _MapProfilePainter({
    required this.samples,
    required this.totalDist,
    required this.minEle,
    required this.maxEle,
    this.userDist,
    this.selDist,
  });

  final List<_ProfileSample> samples;
  final double totalDist;
  final double minEle;
  final double maxEle;
  final double? userDist;
  final double? selDist;

  static const double _axisH = 10.0;

  double _eleAt(double d) {
    if (samples.isEmpty) return minEle;
    if (samples.length == 1) return samples.first.ele;
    var lo = 1;
    var hi = samples.length - 1;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (samples[mid].dist >= d) {
        hi = mid;
      } else {
        lo = mid + 1;
      }
    }
    final a = samples[lo - 1];
    final b = samples[lo];
    final seg = b.dist - a.dist;
    final t = seg > 0 ? ((d - a.dist) / seg).clamp(0.0, 1.0) : 0.0;
    return a.ele + (b.ele - a.ele) * t;
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (samples.length < 2 || totalDist <= 0) return;
    final w = size.width;
    final chartH = size.height - _axisH;
    if (w <= 0 || chartH <= 4) return;
    final range = math.max(maxEle - minEle, 1.0);
    double xOf(double d) => (d / totalDist).clamp(0.0, 1.0) * w;
    double yOf(double e) =>
        2 + (1 - ((e - minEle) / range).clamp(0.0, 1.0)) * (chartH - 4);

    final grid = Paint()
      ..color = AppColors.line.withValues(alpha: 0.75)
      ..strokeWidth = 0.8;
    canvas.drawLine(Offset(0, chartH), Offset(w, chartH), grid);
    canvas.drawLine(
      Offset(0, chartH * 0.5),
      Offset(w, chartH * 0.5),
      grid..color = AppColors.line.withValues(alpha: 0.35),
    );

    final line = ui.Path();
    final area = ui.Path();
    for (var i = 0; i < samples.length; i++) {
      final x = xOf(samples[i].dist);
      final y = yOf(samples[i].ele);
      if (i == 0) {
        line.moveTo(x, y);
        area.moveTo(x, chartH);
        area.lineTo(x, y);
      } else {
        line.lineTo(x, y);
        area.lineTo(x, y);
      }
    }
    area.lineTo(xOf(samples.last.dist), chartH);
    area.close();
    canvas.drawPath(
      area,
      Paint()
        ..shader = ui.Gradient.linear(
          Offset(0, 0),
          Offset(0, chartH),
          [
            AppColors.forestLight.withValues(alpha: 0.36),
            AppColors.forest.withValues(alpha: 0.03),
          ],
        ),
    );
    canvas.drawPath(
      line,
      Paint()
        ..color = AppColors.forest
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round,
    );

    // 当前轨迹位置：蓝色竖线 + 蓝点
    final u = userDist;
    if (u != null && u >= 0 && u <= totalDist) {
      final ux = xOf(u);
      final uy = yOf(_eleAt(u));
      canvas.drawLine(
        Offset(ux, 0),
        Offset(ux, chartH),
        Paint()
          ..color = AppColors.blue.withValues(alpha: 0.5)
          ..strokeWidth = 1.2,
      );
      canvas.drawCircle(
        Offset(ux, uy),
        5.5,
        Paint()..color = AppColors.blue.withValues(alpha: 0.16),
      );
      canvas.drawCircle(Offset(ux, uy), 3.2, Paint()..color = AppColors.blue);
      canvas.drawCircle(
        Offset(ux, uy),
        3.2,
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2,
      );
    }

    // 选中游标：橙色圆点 + 细竖线
    final s = selDist;
    if (s != null && s >= 0 && s <= totalDist) {
      final sx = xOf(s);
      final sy = yOf(_eleAt(s));
      canvas.drawLine(
        Offset(sx, 0),
        Offset(sx, chartH),
        Paint()
          ..color = AppColors.forestDeep.withValues(alpha: 0.55)
          ..strokeWidth = 1.0,
      );
      canvas.drawCircle(Offset(sx, sy), 3.8, Paint()..color = AppColors.sunrise);
      canvas.drawCircle(
        Offset(sx, sy),
        3.8,
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4,
      );
    }

    // 距离轴：起点 0，终点总里程
    const labelStyle = TextStyle(fontSize: 8.5, color: AppColors.textTertiary);
    void drawLabel(String text, double x, {bool alignRight = false}) {
      final tp = TextPainter(
        text: TextSpan(text: text, style: labelStyle),
        textDirection: TextDirection.ltr,
      )..layout();
      final dx = (alignRight
              ? (x - tp.width).clamp(0.0, math.max(0.0, w - tp.width))
              : x.clamp(0.0, math.max(0.0, w - tp.width)))
          .toDouble();
      tp.paint(canvas, Offset(dx, chartH + 1));
    }

    drawLabel('0', 0);
    final km = totalDist / 1000;
    drawLabel('${km.toStringAsFixed(km >= 10 ? 1 : 2)} km', w, alignRight: true);
  }

  @override
  bool shouldRepaint(covariant _MapProfilePainter oldDelegate) =>
      !identical(oldDelegate.samples, samples) ||
      oldDelegate.totalDist != totalDist ||
      oldDelegate.minEle != minEle ||
      oldDelegate.maxEle != maxEle ||
      oldDelegate.userDist != userDist ||
      oldDelegate.selDist != selDist;
}

/// 徒步详情页上醒目的实时定位标记：大蓝点 + 白圈 + 光晕 + 行进方向箭头。
/// 定位过期（[stale]）时改为空心灰点、隐藏箭头，避免被当成实时位置。
class _LiveLocationBadge extends StatelessWidget {
  const _LiveLocationBadge({this.headingDeg, this.stale = false});

  final double? headingDeg;
  final bool stale;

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
              color: AppColors.blue.withValues(alpha: stale ? 0.07 : 0.16),
              shape: BoxShape.circle,
            ),
          ),
          if (headingDeg != null && !stale)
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
            decoration: BoxDecoration(
              color: stale ? Colors.white.withValues(alpha: 0.82) : Colors.white,
              shape: BoxShape.circle,
              boxShadow: const [
                BoxShadow(color: Color(0x55000000), blurRadius: 8, offset: Offset(0, 2)),
              ],
            ),
          ),
          if (stale)
            Container(
              width: 21,
              height: 21,
              decoration: BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
                border: Border.all(color: AppColors.moss, width: 2.4),
              ),
            )
          else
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

/// 剖面图选中的轨迹点标记：橙色水滴针，尖端对准轨迹点，与剖面游标同色。
class _TrackPointer extends StatelessWidget {
  const _TrackPointer();

  @override
  Widget build(BuildContext context) {
    return const SizedBox(
      width: 30,
      height: 36,
      child: CustomPaint(painter: _TrackPointerPainter()),
    );
  }
}

class _TrackPointerPainter extends CustomPainter {
  const _TrackPointerPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final r = size.width * 0.36;
    final headY = r + 2.6;
    final tipY = size.height - 1.5;
    final path = ui.Path()
      ..moveTo(cx, tipY)
      ..cubicTo(cx - r * 0.50, tipY - 7.2, cx - r, headY + r * 0.78, cx - r, headY)
      ..arcTo(Rect.fromCircle(center: Offset(cx, headY), radius: r), math.pi, math.pi, false)
      ..cubicTo(cx + r, headY + r * 0.78, cx + r * 0.50, tipY - 7.2, cx, tipY)
      ..close();
    canvas.drawShadow(path, const Color(0x40000000), 2.0, false);
    canvas.drawPath(path, Paint()..color = AppColors.sunrise);
    canvas.drawPath(
      path,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.drawCircle(Offset(cx, headY), r * 0.33, Paint()..color = Colors.white);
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
                    fontSize: 11,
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

/// 轨迹关键数据：距离为主视觉，旁边标环线；右侧作者与下载量，发布日期降为小字；
/// 下方爬升 / 最高海拔 / 用时并列。
class _KeyFactsCard extends StatelessWidget {
  const _KeyFactsCard({
    required this.detail,
    required this.publishDate,
    this.author,
    this.downloads,
    this.isLoop = false,
    this.compact = false,
  });

  final TrackDetail detail;
  final String? publishDate;
  final String? author;
  final int? downloads;
  final bool isLoop;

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
                  // 右侧留给作者/下载量/发布日期，不放太阳避免文字压在亮色圆盘上
                  showSun: false,
                  ridges: 2,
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
                        fontSize: 13,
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
    final hasAuthor = author != null && author!.trim().isNotEmpty;
    final meta = <Widget>[
      if (hasAuthor)
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 132),
          child: Text(
            author!.trim(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: AppColors.snow,
              height: 1.2,
            ),
          ),
        ),
      if (downloads != null)
        Text(
          '${formatCount(downloads)} 人下载',
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: AppColors.mossSoft,
            height: 1.2,
          ),
        ),
      if (date != '--')
        Text(
          '$date 发布',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w500,
            color: AppColors.mossSoft.withValues(alpha: 0.85),
            height: 1.2,
          ),
        ),
    ];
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
                showSun: false,
                ridges: 2,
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
                    if (isLoop) ...[
                      const SizedBox(width: 8),
                      Padding(
                        padding: const EdgeInsets.only(bottom: 5),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.38),
                              width: 0.8,
                            ),
                          ),
                          child: const Text(
                            '环线',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: AppColors.snow,
                              height: 1.2,
                            ),
                          ),
                        ),
                      ),
                    ],
                    const Spacer(),
                    if (meta.isNotEmpty)
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (var i = 0; i < meta.length; i++) ...[
                            if (i > 0) const SizedBox(height: 3),
                            meta[i],
                          ],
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
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: AppColors.mossSoft),
        ),
      ],
    );
  }
}
