import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart'
    show Clipboard, ClipboardData, SystemUiOverlayStyle;
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/track_models.dart';
import '../services/compass_service.dart';
import '../services/contour_service.dart';
import '../services/engine_scope.dart';
import '../services/favorites_store.dart';
import '../services/hike_session.dart';
import '../services/hillshade_service.dart';
import '../services/location_service.dart';
import '../services/map_layer_prefs.dart';
import '../services/map_tile_cache.dart';
import '../services/native_bridge.dart';
import '../services/offline_manager.dart';
import '../services/pace_settings.dart';
import '../services/photo_cache.dart';
import '../services/radar_service.dart';
import '../services/weather_service.dart';
import '../theme.dart';
import '../utils/error_sanitizer.dart';
import '../utils/formatters.dart';
import '../utils/geo.dart';
import '../utils/gpx.dart';
import '../utils/hike_cues.dart';
import '../utils/hike_plan.dart';
import '../utils/map_nav.dart';
import '../utils/map_pick.dart';
import '../utils/route_weather.dart';
import '../utils/slope_stats.dart';
import '../utils/sun_times.dart';
import '../utils/track_season.dart';
import '../widgets/alpine_decor.dart';
import '../widgets/alpine_motion.dart';
import '../widgets/api_error_view.dart';
import '../widgets/elevation_chart.dart';
import '../widgets/outdoor_icons.dart';
import '../widgets/outdoor_states.dart';
import '../widgets/ui_kit.dart';
import '../widgets/weather_widgets.dart';

part 'track_detail/detail_cards.dart';
part 'track_detail/full_map_page.dart';
part 'track_detail/map_layers.dart';
part 'track_detail/map_panels.dart';
part 'track_detail/pick_layers.dart';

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
    TrackFetchResult r;
    try {
      r = await engine.fetchTrack(widget.summary);
    } catch (_) {
      r = const TrackFetchResult.error('加载失败，请稍后重试');
    }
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
    TrackExtrasResult out;
    try {
      out = await engine.fetchTrackExtras(widget.summary);
    } catch (_) {
      if (notify && mounted) showIosToast(context, '附属信息加载失败，请稍后重试');
      return;
    }
    if (!mounted) return;
    final d = out.detail;
    if (d != null &&
        !identical(d, _result?.detail) &&
        _result?.detail != null) {
      setState(() => _result = TrackFetchResult.ok(d));
    }
    if (notify && out.error != null && mounted) {
      showIosToast(context, out.needLogin ? '部分内容暂时无法加载，可稍后下拉刷新' : out.error!);
    }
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
      added ? (online ? '已收藏 · 正在自动缓存离线包' : '已收藏 · 联网后自动缓存离线包') : '已取消收藏',
    );
  }

  /// 刷新：跳过本地缓存重新拉取；失败时保留当前内容并给出提示。
  Future<void> _refresh() async {
    if (_refreshing) return;
    AppHaptics.light();
    var online = true;
    try {
      online = await NativeBridge.isNetworkAvailable();
    } catch (_) {}
    if (!online) {
      if (mounted) showIosToast(context, '山里没信号，先看离线内容');
      return;
    }
    if (!mounted) return;
    setState(() => _refreshing = true);
    final engine = EngineScope.of(context);
    TrackFetchResult r;
    try {
      r = await engine.fetchTrack(widget.summary, forceRefresh: true);
    } catch (_) {
      r = const TrackFetchResult.error('刷新失败，请稍后重试');
    }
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
      backgroundColor: AppColors.paper,
      appBar: AppBar(
        leading: IosBackButton(
          onTap: () {
            if (Navigator.of(context).canPop()) Navigator.of(context).pop();
          },
        ),
        title: Text(
          () {
            final loaded = _result?.detail?.title.trim() ?? '';
            return TrackSummary.displayTitleOf(
              loaded.isNotEmpty ? loaded : widget.summary.cleanTitle,
            );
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
                    color: fav ? AppColors.sunrise : AppColors.inkSub,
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
        error: const ApiErrorInfo(ApiErrorKind.other, '轨迹加载失败，请稍后重试'),
        onRetry: _load,
      );
    }

    if (result.detail == null) {
      return ApiErrorView(
        key: ValueKey(result),
        error: classifyApiError(
          result.error,
          needLogin: result.needLogin,
          fallback: '轨迹加载失败，请稍后重试',
        ),
        onRetry: _load,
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

  // 剖面与轨迹线是否按坡度着色（false = 按海拔色阶）
  bool _slopeMode = false;

  // 未来一周天气（按当前起点坐标）
  int _weatherSeq = 0;
  List<DayWeather> _weather = const [];

  // 几何数据只算一次：剖面拖动 / 定位更新时不再重建几千个对象
  bool _reversed = false;
  late List<TrackPoint> _forwardFlat;
  late List<TrackPoint> _flat;
  late List<LatLng> _latLngs;
  late LatLngBounds _bounds;
  late MapOptions _mapOptions;
  late List<Polyline> _polylines;
  late List<Marker> _baseMarkers;
  // 图层 widget 实例固定复用：页面重建时 flutter_map 不会重新投影/抽稀轨迹线
  late PolylineLayer _basePolylineLayer;
  late MarkerLayer _baseMarkerLayer;

  // 标注点与轨迹起点的里程缓存：点按 / 打开列表时计算一次
  List<TrackMarker>? _markerDistMarkers;
  List<TrackPoint>? _markerDistSource;
  List<double?>? _markerDistCache;

  // 标注点按缩放档位抽稀（同徒步详情页），每 0.5 级重建一次
  int _markerZoomBucket = 13 * 2;
  bool _markerRebuildPending = false;

  // 底图图层：随底图偏好（标准 / 卫星）与山体阴影开关即时重建
  late List<TileLayer> _baseLayers = buildBaseMapLayers(MapLayerPrefs.base.value);
  TileLayer? _hillshadeLayer;

  // 长按取点与测距：_pickPoint 兼作取点标记与测距起点 A
  LatLng? _pickPoint;
  bool _measuring = false;
  LatLng? _measureEnd;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _hillshadeLayer = _buildHillshadeLayer();
    MapLayerPrefs.base.addListener(_syncMapLayers);
    MapLayerPrefs.hillshade.addListener(_syncMapLayers);
    _initGeometry();
    _startLocation();
    _loadWeather();
    unawaited(_checkNetwork());
    unawaited(_maybeShowChartHint());
  }

  TileLayer? _buildHillshadeLayer() => MapLayerPrefs.hillshade.value
      ? buildHillshadeTileLayer(allowNetwork: !_isOffline)
      : null;

  void _syncMapLayers() {
    if (!mounted) return;
    setState(() {
      _baseLayers = buildBaseMapLayers(MapLayerPrefs.base.value);
      _hillshadeLayer = _buildHillshadeLayer();
    });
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
    setState(() {
      _isOffline = !online;
      _hillshadeLayer = _buildHillshadeLayer();
    });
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
    MapLayerPrefs.base.removeListener(_syncMapLayers);
    MapLayerPrefs.hillshade.removeListener(_syncMapLayers);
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
    // 弱信号兜底：geolocator 路径直接单点兜底；原生流已在后台并发 GPS/网络，只有用户主动点定位时才补单点
    if (!_location.usesNativeStream || showFeedback) {
      unawaited(_oneShotFix(showFeedback: showFeedback));
    }
  }

  Future<void> _primeFromLastKnown() async {
    final last = await _location.lastKnown();
    if (!mounted || last == null || _myGcj.value != null) return;
    _applyLocation(last);
  }

  /// 持续定位只订阅一次：首个点到达即刻清掉「定位中」并上图。
  void _startWatching() {
    if (_posSub != null) return;
    _posSub = _location.watch().listen(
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
    final h =
        math.sin(dLat / 2) * math.sin(dLat / 2) +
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
    if (!identical(oldWidget.detail, widget.detail)) {
      if (!identical(oldWidget.detail.segments, widget.detail.segments)) {
        _initGeometry();
      } else if (!identical(oldWidget.detail.markers, widget.detail.markers)) {
        // 分阶段补拉到标注点：轨迹几何不变，只刷新地图上的标注点图层
        _buildMarkerLayer(zoom: _markerZoomBucket / 2);
      }
    }
  }

  void _initGeometry() {
    final d = widget.detail;
    _forwardFlat = d.flatPoints;
    final forwardLatLngs = [for (final p in _forwardFlat) LatLng(p.lat, p.lng)];
    _bounds = forwardLatLngs.isEmpty
        ? LatLngBounds.fromPoints(const [LatLng(30.5928, 114.3055)])
        : LatLngBounds.fromPoints(forwardLatLngs);

    _mapOptions = forwardLatLngs.length > 1
        ? MapOptions(
            initialCameraFit: CameraFit.bounds(
              bounds: _bounds,
              padding: const EdgeInsets.fromLTRB(28, 28, 28, 52),
            ),
            minZoom: 3,
            maxZoom: 18,
            backgroundColor: AppColors.paper,
            interactionOptions: const InteractionOptions(
              flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
            ),
            // 轻点地图直接进入徒步详情页；测距中改为选点，长按取点看坐标
            onTap: (_, point) => _onMapTap(point),
            onLongPress: (_, point) => _onMapLongPress(point),
            onMapReady: _onMapReady,
            onPositionChanged: _onMapMoved,
          )
        : MapOptions(
            initialCenter: forwardLatLngs.isEmpty
                ? const LatLng(30.5928, 114.3055)
                : forwardLatLngs.first,
            initialZoom: 15,
            minZoom: 3,
            maxZoom: 18,
            backgroundColor: AppColors.paper,
            interactionOptions: const InteractionOptions(
              flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
            ),
            onTap: (_, point) => _onMapTap(point),
            onLongPress: (_, point) => _onMapLongPress(point),
            onMapReady: _onMapReady,
            onPositionChanged: _onMapMoved,
          );

    _applyDirectionGeometry();
  }

  /// 按当前方向（正向 / 反向）重建点序、折线与起终点标记。
  void _applyDirectionGeometry() {
    _flat = _reversed
        ? _forwardFlat.reversed.toList(growable: false)
        : _forwardFlat;
    _latLngs = [for (final p in _flat) LatLng(p.lat, p.lng)];
    _polylines = _buildTrackPolylines();
    _buildMarkerLayer(zoom: _markerZoomBucket / 2);
    _basePolylineLayer = PolylineLayer(
      simplificationTolerance: 0.45,
      polylines: _polylines,
    );
    _markerDistCache = null;
  }

  /// 轨迹线：单一细实线，按海拔色阶分段着色（与海拔剖面共用色阶）；坡度模式下按坡度分档着色。
  /// 不加白描边与投影：那是高德「正规道路」的画法，会让山野轨迹看起来像铺装路。
  List<Polyline> _buildTrackPolylines() {
    if (_latLngs.length < 2) return const [];
    final eas = _flat.map((p) => p.ele).whereType<double>().toList();
    const width = 3.2;
    if (eas.length < 2) {
      return [
        Polyline(
          points: _latLngs,
          strokeWidth: width,
          color: AppColors.forest,
          strokeCap: StrokeCap.round,
          strokeJoin: StrokeJoin.round,
        ),
      ];
    }
    var minE = eas.first;
    var maxE = eas.first;
    for (final e in eas) {
      if (e < minE) minE = e;
      if (e > maxE) maxE = e;
    }
    final range = math.max(maxE - minE, 1.0);
    final n = _latLngs.length;
    // 按点序切成若干段、每段取平均海拔着色；段数给足，色阶过渡更平顺
    final chunks = math.min(64, math.max(1, n ~/ 4));
    final out = <Polyline>[];
    final cum = _slopeMode ? cumulativeDistances(_flat) : null;
    for (var c = 0; c < chunks; c++) {
      final start = (n - 1) * c ~/ chunks;
      final end = (n - 1) * (c + 1) ~/ chunks;
      if (end <= start) continue;
      Color color;
      if (_slopeMode) {
        // 坡度模式：该段首尾高差 / 水平距离，按坡度分档着色
        final seg = cum![end] - cum[start];
        final e0 = _flat[start].ele;
        final e1 = _flat[end].ele;
        final grade = (seg > 1 && e0 != null && e1 != null)
            ? (e1 - e0) / seg * 100
            : 0.0;
        color = AppColors.slopeRamp[slopeBandOf(grade).index];
      } else {
        var sum = 0.0;
        var cnt = 0;
        for (var i = start; i <= end; i++) {
          final e = _flat[i].ele;
          if (e != null) {
            sum += e;
            cnt++;
          }
        }
        final t = cnt == 0 ? 0.0 : ((sum / cnt - minE) / range).clamp(0.0, 1.0);
        color = AppColors.elevationColor(t);
      }
      // 前后各多带一个点，让相邻色段自然叠接、无接缝
      final from = math.max(0, start - 1);
      final to = math.min(n - 1, end + 1);
      out.add(
        Polyline(
          points: _latLngs.sublist(from, to + 1),
          strokeWidth: width,
          color: color,
          strokeCap: StrokeCap.round,
          strokeJoin: StrokeJoin.round,
        ),
      );
    }
    return out;
  }

  void _buildMarkerLayer({double zoom = 13}) {
    _baseMarkers = _buildBaseMarkers(zoom);
    _baseMarkerLayer = MarkerLayer(markers: _baseMarkers);
  }

  List<Marker> _buildBaseMarkers(double zoom) {
    final d = widget.detail;
    // 过滤空文本标注点（Dart 侧兜底，兼容旧缓存/桥接数据）
    final markers = d.markers
        .where(
          (m) => m.name.trim().isNotEmpty || (m.desc ?? '').trim().isNotEmpty,
        )
        .toList();
    // 与徒步详情页一致：低倍只看轨迹与起终点，放大后按屏幕间距抽稀
    final mpp = metersPerPixel(_bounds.center.latitude, zoom.clamp(3.0, 20.0));
    final shown = zoom < 14.5
        ? const <TrackMarker>[]
        : thinMarkers(markers, 24 * mpp);
    final loop =
        _latLngs.length > 1 && _looksLikeLoop(_latLngs, d.distanceMeters);
    return <Marker>[
      for (final m in shown)
        Marker(
          point: LatLng(m.lat, m.lng),
          width: 34,
          height: 34,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _showMarker(m),
            child: Center(
              child: Container(
                width: 12,
                height: 12,
                decoration: BoxDecoration(
                  color: AppColors.sunrise,
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 2),
                  boxShadow: AppShadows.tiny,
                ),
              ),
            ),
          ),
        ),
      // 环线起终点几乎重合：合并成一枚徽标，避免「终」压住「起」
      if (loop)
        Marker(
          point: _latLngs.first,
          width: 32,
          height: 32,
          child: const _EndpointBadge(label: '起终', color: AppColors.forestMid),
        )
      else ...[
        if (_latLngs.length > 1)
          Marker(
            point: _latLngs.first,
            width: 30,
            height: 30,
            child: const _EndpointBadge(label: '起', color: AppColors.forestMid),
          ),
        if (_latLngs.length > 1)
          Marker(
            point: _latLngs.last,
            width: 30,
            height: 30,
            child: const _EndpointBadge(label: '终', color: AppColors.sunrise),
          ),
      ],
    ];
  }

  void _onMapReady() {
    try {
      _scheduleMarkerRebuild(_map.camera.zoom);
    } catch (_) {}
  }

  /// 缩放档位变化（每 0.5 级）后按新间距重建标注点图层，与徒步详情页一致。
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
        _buildMarkerLayer(zoom: b / 2);
      });
    });
  }

  Future<void> _loadWeather() async {
    final pts = _flat;
    if (pts.isEmpty) return;
    final start = pts.first;
    final seq = ++_weatherSeq;
    final cached = await WeatherService.instance.peek(start.lat, start.lng);
    if (!mounted || seq != _weatherSeq) return;
    if (cached != null && cached.days.isNotEmpty) {
      setState(() {
        _weather = cached.days;
      });
    }
    final online = await NativeBridge.isNetworkAvailable();
    if (!online || !mounted || seq != _weatherSeq) return;
    final snap = await WeatherService.instance.refresh(start.lat, start.lng);
    if (!mounted || seq != _weatherSeq || snap == null || snap.days.isEmpty)
      return;
    setState(() {
      _weather = snap.days;
    });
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
    _scheduleMarkerRebuild(camera.zoom);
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

  List<double?> _markerDistances() {
    final markers = widget.detail.markers;
    final flat = _flat;
    final cached = _markerDistCache;
    if (cached != null &&
        identical(_markerDistMarkers, markers) &&
        identical(_markerDistSource, flat)) {
      return cached;
    }
    final result = <double?>[];
    if (flat.isEmpty) {
      result.addAll(List<double?>.filled(markers.length, null));
    } else {
      final cum = List<double>.filled(flat.length, 0);
      for (var i = 1; i < flat.length; i++) {
        final a = flat[i - 1];
        final b = flat[i];
        cum[i] =
            cum[i - 1] +
            _metersBetween(LatLng(a.lat, a.lng), LatLng(b.lat, b.lng));
      }
      for (final m in markers) {
        var best = 0;
        var bestD = double.infinity;
        for (var i = 0; i < flat.length; i++) {
          final dLat = flat[i].lat - m.lat;
          final dLng = flat[i].lng - m.lng;
          final d = dLat * dLat + dLng * dLng;
          if (d < bestD) {
            bestD = d;
            best = i;
          }
        }
        result.add(cum[best]);
      }
    }
    _markerDistMarkers = markers;
    _markerDistSource = flat;
    _markerDistCache = result;
    return result;
  }

  double? _distanceOfMarker(TrackMarker m) {
    final markers = widget.detail.markers;
    var index = markers.indexWhere((x) => identical(x, m));
    if (index < 0) {
      index = markers.indexWhere((x) => x.lat == m.lat && x.lng == m.lng);
    }
    if (index < 0) return null;
    final dists = _markerDistances();
    return index < dists.length ? dists[index] : null;
  }

  void _showMarker(TrackMarker m) {
    _showMarkerDetailSheet(context, m, distanceMeters: _distanceOfMarker(m));
  }

  /// 轻点地图：测距中选点（先 A 后 B，之后每次更新 B），平时进入徒步详情页。
  void _onMapTap(LatLng point) {
    if (_measuring) {
      AppHaptics.selection();
      setState(() {
        if (_pickPoint == null) {
          _pickPoint = point;
        } else {
          _measureEnd = point;
        }
      });
      return;
    }
    _openFullMap();
  }

  /// 长按地图：测距中重设起点 A；平时弹出取点信息（坐标 / 海拔 / 轨迹关系）。
  Future<void> _onMapLongPress(LatLng point) async {
    AppHaptics.medium();
    if (_measuring) {
      setState(() {
        _pickPoint = point;
        _measureEnd = null;
      });
      return;
    }
    setState(() {
      _pickPoint = point;
      _measureEnd = null;
    });
    final proj = _flat.length >= 2
        ? projectToTrack(
            points: _flat,
            myLat: point.latitude,
            myLng: point.longitude,
          )
        : null;
    final action = await _showPickPointSheet(
      context,
      gcj: point,
      projection: proj,
      trackTitle: widget.summary.displayTitle,
    );
    if (!mounted) return;
    if (action == _PickAction.measure) {
      setState(() => _measuring = true);
    } else {
      setState(() => _pickPoint = null);
    }
  }

  void _startMeasure() {
    AppHaptics.selection();
    setState(() {
      _measuring = true;
      _measureEnd = null;
    });
  }

  void _endMeasure() {
    AppHaptics.light();
    setState(() {
      _measuring = false;
      _pickPoint = null;
      _measureEnd = null;
    });
  }

  Future<void> _showLayerSheet() {
    AppHaptics.light();
    return showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.18),
      builder: (_) => _DetailLayerSheet(onMeasure: _startMeasure),
    );
  }

  void _showDetailActions() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _DetailActionSheet(
        reversed: _reversed,
        onNavigate: () {
          Navigator.of(ctx).pop();
          _navigateToStart();
        },
        onReverse: () {
          Navigator.of(ctx).pop();
          _toggleReverse();
        },
        onExport: () {
          Navigator.of(ctx).pop();
          _exportGpx();
        },
      ),
    );
  }

  /// 反向轨迹：起终点、海拔剖面、标注点里程、导航与导出全部按反向计算。
  void _toggleReverse() {
    AppHaptics.selection();
    setState(() {
      _reversed = !_reversed;
      _applyDirectionGeometry();
      _selectedDist.value = null;
      _weather = const [];
    });
    showIosToast(context, _reversed ? '已反向，从终点出发' : '已恢复正向轨迹', bottom: 78);
    unawaited(_loadWeather());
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
      name: widget.summary.displayTitle,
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
    final gpx = buildGpx(
      title: widget.summary.displayTitle,
      detail: widget.detail,
      reverse: _reversed,
    );
    var safe = widget.summary.cleanTitle
        .replaceAll(RegExp(r'[\\/:*?"<>|\s]+'), '_')
        .replaceAll(RegExp(r'\.{2,}'), '')
        .replaceAll(RegExp(r'_+'), '_');
    if (safe.length > 36) safe = safe.substring(0, 36);
    safe = safe.replaceAll(RegExp(r'^[_.]+|[_.]+$'), '');
    if (safe.isEmpty) safe = 'track';
    final idPart = widget.detail.trackId.replaceAll(
      RegExp(r'[^0-9A-Za-z]'),
      '',
    );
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

  /// 导出成功后的弹层：提示保存位置，并提供分享文件。
  Future<void> _showExportDone({
    required String fileName,
    required String path,
    required String content,
  }) async {
    final savedHint = path.startsWith('下载/')
        ? '已保存到 手机「下载 / 找轨迹」目录'
        : '已保存到应用目录';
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
            borderRadius: BorderRadius.vertical(
              top: Radius.circular(AppRadius.card),
            ),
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
                    child: const Icon(
                      AppIcons.check,
                      size: 20,
                      color: AppColors.forest,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'GPX 已导出',
                          style: AppText.headline.copyWith(
                            color: AppColors.ink,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          fileName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.bodySmall.copyWith(
                            color: AppColors.inkSub,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          savedHint,
                          style: AppText.bodySmall.copyWith(
                            color: AppColors.inkSub,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              _ExportActionButton(
                icon: AppIcons.share,
                label: '分享文件',
                onTap: () async {
                  Navigator.of(ctx).pop();
                  final ok = await NativeBridge.shareGpx(
                    fileName: fileName,
                    content: content,
                    title: widget.summary.displayTitle,
                  );
                  if (!mounted) return;
                  if (!ok) showIosToast(context, '没有可用的分享应用');
                },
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
        .where(
          (m) => m.name.trim().isNotEmpty || (m.desc ?? '').trim().isNotEmpty,
        )
        .toList();
    final route = Navigator.of(context).push(
      PageRouteBuilder<void>(
        opaque: true,
        transitionDuration: const Duration(milliseconds: 260),
        reverseTransitionDuration: const Duration(milliseconds: 220),
        pageBuilder: (_, __, ___) => _FullMapPage(
          href: widget.summary.href,
          title: widget.summary.displayTitle,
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
    unawaited(
      route.then((_) {
        if (mounted) unawaited(_checkNetwork());
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.detail;
    final meta = d.meta ?? widget.summary.meta;
    final flat = _flat;
    final latLngs = _latLngs;
    // 起终点相距不足 200 m 或不到总里程 3%（上限 500 m）判为环线
    final isLoop = _looksLikeLoop(latLngs, d.distanceMeters);
    final visiblePhotos = _isOffline
        ? d.images.where(_cachedPhotos.contains).toList()
        : d.images;
    final screenH = MediaQuery.sizeOf(context).height;
    // 剖面放大时压缩关键数据卡，把省出的空间让给地图，地图与剖面同屏联动
    final mapHeight = _chartZoomed
        ? (screenH * 0.54).clamp(340.0, 480.0)
        : (screenH * 0.44).clamp(290.0, 410.0);

    return CustomScrollView(
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      slivers: [
        CupertinoSliverRefreshControl(onRefresh: widget.onRefresh),
        SliverList.list(
          children: [
                FadeSlideIn(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                    child: Container(
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(AppRadius.card),
                      ),
                      padding: const EdgeInsets.all(1),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(AppRadius.card - 1),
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
                                    ..._baseLayers,
                                    if (_hillshadeLayer != null)
                                      _hillshadeLayer!,
                                    _basePolylineLayer,
                                    _baseMarkerLayer,
                                    ..._pickMeasureLayers(
                                      anchor: _pickPoint,
                                      end: _measureEnd,
                                      measuring: _measuring,
                                    ),
                                    // 剖面游标标记：只监听选中距离，拖动时不重建底图与页面
                                    ValueListenableBuilder<double?>(
                                      valueListenable: _selectedDist,
                                      builder: (_, dist, __) {
                                        if (dist == null || latLngs.isEmpty) {
                                          return const MarkerLayer(markers: []);
                                        }
                                        final p = pointAtDistance(
                                          points: flat,
                                          distance: dist,
                                        );
                                        return MarkerLayer(
                                          markers: [
                                            Marker(
                                              point: LatLng(p.lat, p.lng),
                                              width: 30,
                                              height: 36,
                                              // flutter_map 的 alignment 指组件相对点的方位：topCenter = 组件整体在点上方、底端落在点上
                                              alignment: Alignment.topCenter,
                                              child: const _TrackPointer(),
                                            ),
                                          ],
                                        );
                                      },
                                    ),
                                    // 我的位置蓝点：只监听定位变化
                                    ValueListenableBuilder<LatLng?>(
                                      valueListenable: _myGcj,
                                      builder: (_, me, __) => MarkerLayer(
                                        markers: [
                                          if (me != null)
                                            Marker(
                                              point: me,
                                              width: 40,
                                              height: 40,
                                              child: const _MyLocationBadge(),
                                            ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              // 轨迹操作放在地图控制区，悬在内容之上会遮住海拔剖面
                              Positioned(
                                top: 10,
                                right: 10,
                                child: GlassIconButton(
                                  icon: AppIcons.more,
                                  iconSize: 19,
                                  iconColor: AppColors.ink,
                                  tooltip: '轨迹操作',
                                  size: 42,
                                  onTap: _showDetailActions,
                                ),
                              ),
                              Positioned(
                                top: 60,
                                right: 10,
                                child: GlassIconButton(
                                  icon: AppIcons.layers,
                                  iconSize: 19,
                                  iconColor: AppColors.ink,
                                  tooltip: '底图与图层',
                                  size: 42,
                                  onTap: _showLayerSheet,
                                ),
                              ),
                              if (_measuring)
                                Positioned(
                                  left: 10,
                                  top: 10,
                                  right: 62,
                                  child: _MeasureBar(
                                    start: _pickPoint,
                                    end: _measureEnd,
                                    onClose: _endMeasure,
                                  ),
                                )
                              else if (_reversed)
                                Positioned(
                                  left: 10,
                                  top: 10,
                                  child: IgnorePointer(
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 4,
                                      ),
                                      decoration: BoxDecoration(
                                        color: Colors.white.withValues(
                                          alpha: 0.9,
                                        ),
                                        borderRadius: BorderRadius.circular(
                                          AppRadius.pill,
                                        ),
                                        border: Border.all(
                                          color: AppColors.sunrise.withValues(
                                            alpha: 0.45,
                                          ),
                                          width: 0.8,
                                        ),
                                        boxShadow: AppShadows.tiny,
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          const Icon(
                                            AppIcons.reverse,
                                            size: 13,
                                            color: AppColors.sunriseInk,
                                          ),
                                          const SizedBox(width: 4),
                                          Text(
                                            '反向',
                                            style: AppText.captionStrong
                                                .copyWith(
                                                  color: AppColors.sunriseInk,
                                                  height: 1.1,
                                                ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              Positioned(
                                right: 10,
                                bottom: 58,
                                child: GlassIconButton(
                                  icon: AppIcons.myLocation,
                                  iconSize: 18,
                                  iconColor: AppColors.ink,
                                  tooltip: '我的位置',
                                  size: 42,
                                  onTap: _locating ? null : _centerOnMe,
                                ),
                              ),
                              // 适应轨迹常驻，地图拖走/缩放后随时可一键回正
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
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.88),
                                    borderRadius: BorderRadius.circular(6),
                                    border: Border.all(
                                      color: AppColors.line.withValues(
                                        alpha: 0.8,
                                      ),
                                      width: 0.6,
                                    ),
                                  ),
                                  child: Text(
                                    '© 高德地图',
                                    style: AppText.caption.copyWith(
                                      color: AppColors.inkSub,
                                    ),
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
                        meta: meta,
                        isLoop: isLoop,
                        compact: _chartZoomed,
                        downloads: widget.summary.downloads ?? meta?.downloads,
                        publishDate:
                            widget.summary.publishDate ?? meta?.publishDate,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                // 海拔剖面紧跟地图与关键数据：点选曲线时地图游标同屏可见
                FadeSlideIn(
                  delay: const Duration(milliseconds: 95),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: SectionCard(
                      padding: const EdgeInsets.fromLTRB(16, 15, 16, 12),
                      child: ElevationChart(
                        points: flat,
                        totalKmOverride: d.displayDistanceKm,
                        selectedDist: _selectedDist,
                        onSelect: _onSelectDistance,
                        slopeMode: _slopeMode,
                        onSlopeModeChanged: (on) {
                          if (_slopeMode == on) return;
                          setState(() {
                            _slopeMode = on;
                            _polylines = _buildTrackPolylines();
                            _basePolylineLayer = PolylineLayer(
                              simplificationTolerance: 0.45,
                              polylines: _polylines,
                            );
                          });
                        },
                        onZoomChanged: (zoomed) {
                          if (!mounted || zoomed == _chartZoomed) return;
                          setState(() => _chartZoomed = zoomed);
                        },
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                FadeSlideIn(
                  delay: const Duration(milliseconds: 140),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: _SunsetPlanCard(points: flat),
                  ),
                ),
                if (flat.length >= 2) ...[
                  FadeSlideIn(
                    delay: const Duration(milliseconds: 160),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: _RouteWeatherCard(points: flat),
                    ),
                  ),
                ],
                if (_weather.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  FadeSlideIn(
                    delay: const Duration(milliseconds: 185),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: _WeatherCard(days: _weather),
                    ),
                  ),
                ],
                if (meta != null) ...[
                  const SizedBox(height: 24),
                  FadeSlideIn(
                    delay: const Duration(milliseconds: 230),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: _TrackInfoCard(
                        meta: meta,
                        isLoop: isLoop,
                        reversed: _reversed,
                      ),
                    ),
                  ),
                ],
                if (visiblePhotos.isNotEmpty) ...[
                  const SizedBox(height: 24),
                  FadeSlideIn(
                    delay: const Duration(milliseconds: 270),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: _PhotoStrip(images: visiblePhotos),
                    ),
                  ),
                ],
                // 底部留白：最后一段说明不被手势条遮挡
                SizedBox(height: 24 + MediaQuery.paddingOf(context).bottom),
              ],
            ),
          ],
        );
  }
}
