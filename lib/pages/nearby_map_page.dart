import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../models/track_models.dart';
import '../services/bulu_data_source.dart';
import '../services/contour_service.dart';
import '../services/detail_cache.dart';
import '../services/engine_scope.dart';
import '../services/favorites_store.dart';
import '../services/location_service.dart';
import '../services/map_tile_cache.dart';
import '../services/native_bridge.dart';
import '../services/nearby_cache.dart';
import '../services/session_store.dart';
import '../theme.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../utils/error_sanitizer.dart';
import '../utils/formatters.dart';
import '../utils/geo.dart';
import '../utils/track_filter.dart';
import '../widgets/alpine_motion.dart';
import '../widgets/outdoor_icons.dart';
import '../widgets/outdoor_states.dart';
import '../widgets/track_card.dart';
import '../widgets/track_grade_badge.dart';
import '../widgets/ui_kit.dart';
import 'login_page.dart';
import 'track_detail_page.dart';

/// 底部列表当前切换查看的图层。
enum _LayerTab { nearby, favorites }

/// 路网页：点选地图空白处加载附近轨迹；轨迹线与列表双向联动。
class NearbyMapPage extends StatefulWidget {
  const NearbyMapPage({super.key});

  @override
  State<NearbyMapPage> createState() => _NearbyMapPageState();
}

class _NearbyMapPageState extends State<NearbyMapPage> {
  final MapController _map = MapController();
  final LocationService _location = LocationService();
  static const LatLng _center = LatLng(30.5515, 114.4235);

  // 底图图层固定复用，选点/移动时跳过瓦片层重建
  final TileLayer _tileLayer = buildAmapTileLayer();
  LatLng? _picked;

  // 选点海拔（缓存优先，弱网后台刷新）
  double? _pointEle;
  bool _offlineNotice = false;

  // 实时定位：蓝色“我的位置”点；进入页面自动定位并加载我附近的轨迹。
  // 用 ValueNotifier 只更新地图上的蓝点，定位刷新不再重建地图图层与底部列表。
  final ValueNotifier<LatLng?> _myGcjNotifier = ValueNotifier<LatLng?>(null);
  LatLng? get _myGcj => _myGcjNotifier.value;
  StreamSubscription<MyLocation>? _posSub;
  bool _locating = false;
  bool _locDenied = false;
  bool _centeredOnMe = false;
  bool _userMoved = false;
  // 用户手动选过点后，定位刷新不再自动改选点
  bool _userPicked = false;
  // 上次按自动定位加载的中心点：GPS 小幅漂移（< 400 m）不重复请求
  LatLng? _autoPickedAt;
  Timer? _locateTimeout;

  bool _loading = false;
  ApiErrorInfo? _error;
  // 地图当前合并展示的轨迹（附近 + 已勾选的本地图层）
  List<NearbyTrack> _items = const [];
  int _selected = -1;
  int _seq = 0;
  String? get _selectedId =>
      _selected >= 0 && _selected < _items.length ? _items[_selected].id : null;

  // 浏览数据（选点附近）
  List<NearbyTrack> _nearbyItems = const [];
  int _page = 1;
  bool _hasMore = false;
  bool _loadingMore = false;
  ApiErrorInfo? _loadMoreError;

  // 两段式附近加载：列表先到，轨迹线随后分批补齐
  bool _pathsLoading = false;
  int _pathsDone = 0;
  int _pathsTotal = 0;
  final Set<String> _pathsFailed = {};

  // 可叠加/取消的本地图层：我的收藏
  List<NearbyTrack> _favItems = const [];
  bool _favActive = false;
  bool _favLoaded = false;
  bool _favLoading = false;

  // 底部胶囊只负责切换当前列表查看的图层，不负责叠加/取消
  _LayerTab _activeTab = _LayerTab.nearby;
  bool get _hasNearbyLayer => _picked != null || _nearbyItems.isNotEmpty;
  bool get _hasFavLayer => _favActive && _favItems.isNotEmpty;
  List<NearbyTrack> _tabItems() => switch (_activeTab) {
    _LayerTab.nearby => _nearbyItems,
    _LayerTab.favorites => _favItems,
  };

  // 缓存每个轨迹段转换后的 LatLng 列表：选中/刷新时不再重复转换几千个点
  List<List<List<LatLng>>> _latPaths = const [];
  // 底图轨迹层固定复用：flutter_map 只在列表数据变化时重新投影/抽稀折线
  PolylineLayer? _basePolylineLayer;
  PolylineLayer _highlightLayer = const PolylineLayer<Object>(polylines: []);
  // 每条轨迹的经纬度包围盒：点击命中时先快速排除远处轨迹
  List<({double minLat, double maxLat, double minLng, double maxLng})>
  _trackBounds = const [];

  late final MapOptions _mapOptions = MapOptions(
    initialCenter: _center,
    initialZoom: 12,
    minZoom: 3,
    maxZoom: 18,
    backgroundColor: AppColors.paper,
    // 用户拖动/点按地图后不再自动移动视角
    onPointerDown: (_, __) => _userMoved = true,
    onTap: _onMapTap,
    interactionOptions: const InteractionOptions(
      flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
    ),
  );

  final _sheetController = DraggableScrollableController();
  ScrollController? _sheetScroll;

  final Expando<List<List<LatLng>>> _latPathsMemo = Expando<List<List<LatLng>>>(
    'rb.nearbyLatPaths',
  );
  final Expando<({double minLat, double maxLat, double minLng, double maxLng})>
  _boundsMemo =
      Expando<({double minLat, double maxLat, double minLng, double maxLng})>(
        'rb.nearbyBounds',
      );

  /// 轨迹点 → 经纬度折线：按 paths 列表实例缓存，分阶段并线与重排序复用同一批 paths 时不再重转。
  List<List<LatLng>> _toLatPaths(NearbyTrack item) {
    final paths = item.paths;
    if (paths.isEmpty) return const [];
    final cached = _latPathsMemo[paths];
    if (cached != null) return cached;
    final out = [
      for (final seg in paths) [for (final p in seg) LatLng(p.lat, p.lng)],
    ];
    _latPathsMemo[paths] = out;
    return out;
  }

  @override
  void initState() {
    super.initState();
    // 先用上次的附近结果秒开，同时自动定位并加载我附近的轨迹
    unawaited(_restoreLastSnapshot());
    unawaited(_startAutoLocation());
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeShowGuide());
  }

  /// 首次进入路网页给一次轻引导。
  Future<void> _maybeShowGuide() async {
    try {
      final sp = await SharedPreferences.getInstance();
      if (sp.getBool('nearby_guide_seen') == true || !mounted) return;
      await sp.setBool('nearby_guide_seen', true);
      if (!mounted) return;
      showIosToast(context, '已自动加载附近轨迹，点地图任意位置可换一处查看');
    } catch (_) {}
  }

  @override
  void dispose() {
    _locateTimeout?.cancel();
    _posSub?.cancel();
    unawaited(LocationService.clearSaved());
    _myGcjNotifier.dispose();
    _sheetController.dispose();
    super.dispose();
  }

  /// 进入页面先用上次的附近结果铺地图与列表（秒开），随后定位/网络结果覆盖。
  Future<void> _restoreLastSnapshot() async {
    final last = await NearbyCache.readLast();
    if (!mounted || last == null || last.items.isEmpty) return;
    if (_picked != null || _userPicked || _nearbyItems.isNotEmpty) return;
    final origin = LatLng(last.lat, last.lng);
    final sorted = _sortByDistance(last.items, origin: origin);
    setState(() {
      _picked = origin;
      _nearbyItems = sorted;
      _hasMore = last.hasMore && sorted.isNotEmpty;
      _syncCombined();
    });
    _moveMap(origin, 13);
  }

  /// 进入页面自动定位并加载我附近的轨迹：
  /// 系统缓存位置先秒开 → 权限 → 持续定位订阅 → 单点兜底（不再先等一次可能超时的单点定位）。
  Future<void> _startAutoLocation() async {
    if (!mounted) return;
    final cached = await _location.lastKnown();
    if (!mounted) return;
    if (cached != null) {
      _applyMyLocation(wgs84ToGcj02(cached.lat, cached.lng), fromAuto: true);
    }

    final perm = await _location.ensurePermission();
    if (!mounted) return;
    if (!perm.ok) {
      if (!_locDenied) setState(() => _locDenied = true);
      return;
    }
    if (_locDenied) setState(() => _locDenied = false);
    _startLocationWatch();
    unawaited(_oneShotFix());
  }

  void _startLocationWatch() {
    if (_posSub != null) return;
    _posSub = _location
        .watch(distanceFilter: 5)
        .listen(
          (loc) {
            if (mounted) {
              _applyMyLocation(wgs84ToGcj02(loc.lat, loc.lng), fromAuto: true);
            }
          },
          onError: (_) {},
          cancelOnError: false,
        );
  }

  /// 弱信号兜底：持续定位迟迟不出点时补一次单点（不弹权限框）。
  Future<void> _oneShotFix() async {
    final r = await _location.current(
      askPermission: false,
      timeLimit: const Duration(seconds: 6),
    );
    if (!mounted) return;
    final got = r.location;
    if (got != null) {
      _applyMyLocation(wgs84ToGcj02(got.lat, got.lng), fromAuto: true);
      return;
    }
    if (_locating) {
      _locateTimeout?.cancel();
      setState(() => _locating = false);
      showIosToast(context, _friendlyLocationError(r.failure?.message));
    }
  }

  static String _friendlyLocationError(String? msg) {
    final m = msg ?? '';
    if (m.contains('未开启')) return '请先在系统设置中开启定位';
    if (m.contains('权限')) return '未获得定位权限，请在系统设置中允许';
    return '无法获取当前位置，请检查系统定位设置';
  }

  void _applyMyLocation(LatLng gcj, {bool fromAuto = false}) {
    if (!mounted) return;
    final prev = _myGcj;
    final moved = prev == null || _metersBetween(prev, gcj) >= 1.5;
    if (!moved && !_locating) {
      if (fromAuto) unawaited(_maybeAutoPick(gcj));
      return;
    }
    _myGcjNotifier.value = gcj;
    // 点了定位按钮：首个定位到达即回中并加载我附近
    if (_locating) {
      _locateTimeout?.cancel();
      setState(() => _locating = false);
      _centeredOnMe = true;
      _autoPickedAt = gcj;
      _moveMap(gcj, math.max(_currentZoom(13), 14));
      unawaited(_pick(gcj, auto: true));
      return;
    }
    // 位置变化后，收藏按离我距离重新排序
    if (_favActive && _favLoaded) {
      setState(() {
        _favItems = _sortByDistance(_favItems);
        _syncCombined(keepSelectedId: _selectedId);
      });
    }
    if (prev == null) _maybeAutoCenter(gcj);
    if (fromAuto) unawaited(_maybeAutoPick(gcj));
  }

  /// 首次拿到实时定位后，如果用户还没操作地图，自动把地图移到我的位置附近。
  void _maybeAutoCenter(LatLng gcj) {
    if (_centeredOnMe || _userMoved) return;
    _centeredOnMe = true;
    _moveMap(gcj, 14);
  }

  /// 自动定位后加载我附近的轨迹：用户手动选过点就不再自动改；
  /// 已按某个点加载过时，位移不足 400 m（GPS 抖动）不重复请求。
  Future<void> _maybeAutoPick(LatLng me) async {
    if (!mounted || _userPicked) return;
    final prev = _autoPickedAt;
    if (prev != null && _metersBetween(prev, me) < 400) return;
    _autoPickedAt = me;
    await _pick(me, auto: true);
  }

  void _moveMap(LatLng point, double zoom) {
    try {
      _map.move(point, zoom);
    } catch (_) {}
  }

  double _currentZoom(double fallback) {
    try {
      return _map.camera.zoom;
    } catch (_) {
      return fallback;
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

  /// 点击定位按钮（或地图上的蓝点）：回到我的位置并加载我附近的轨迹。
  Future<void> _goToMyLocation() async {
    _userMoved = true;
    AppHaptics.light();
    final existing = _myGcj;
    if (existing != null) {
      _centeredOnMe = true;
      _userPicked = false;
      _autoPickedAt = existing;
      _moveMap(existing, math.max(_currentZoom(13), 14));
      await _pick(existing, auto: true);
      return;
    }
    if (_locating) return;
    setState(() => _locating = true);
    _locateTimeout?.cancel();
    _locateTimeout = Timer(const Duration(seconds: 15), () {
      if (!mounted || !_locating) return;
      setState(() => _locating = false);
      showIosToast(context, '定位较慢，请到开阔处再试');
    });
    final perm = await _location.ensurePermission();
    if (!mounted) return;
    if (!perm.ok) {
      _locateTimeout?.cancel();
      setState(() => _locating = false);
      showIosToast(context, _friendlyLocationError(perm.failure?.message));
      return;
    }
    _locDenied = false;
    _startLocationWatch();
    unawaited(_oneShotFix());
  }

  /// 按图层合并数据：附近（浏览） + 我的收藏，可叠加。
  /// 当前切换的图层不存在时，自动切到其他已叠加的图层。
  void _ensureActiveTab() {
    final ok = switch (_activeTab) {
      _LayerTab.nearby => _hasNearbyLayer,
      _LayerTab.favorites => _hasFavLayer,
    };
    if (ok) return;
    if (_hasNearbyLayer) {
      _activeTab = _LayerTab.nearby;
    } else if (_hasFavLayer) {
      _activeTab = _LayerTab.favorites;
    }
  }

  void _syncCombined({String? keepSelectedId}) {
    final items = <NearbyTrack>[..._nearbyItems, if (_favActive) ..._favItems];
    final colors = <Color>[
      for (final _ in _nearbyItems) AppColors.forest,
      if (_favActive)
        for (final _ in _favItems) AppColors.sunrise,
    ];
    final paths = [for (final it in items) _toLatPaths(it)];
    _items = items;
    _latPaths = paths;
    _basePolylineLayer = _buildBasePolylineLayer(paths, colors);
    _highlightLayer = const PolylineLayer<Object>(polylines: []);
    _trackBounds = _computeBounds(paths);
    _selected = -1;
    _ensureActiveTab();
    if (keepSelectedId != null) {
      final idx = _items.indexWhere((e) => e.id == keepSelectedId);
      if (idx >= 0) {
        _selected = idx;
        _highlightLayer = _buildHighlightLayer(idx);
      }
    }
  }

  /// 列表项点击：把当前切换图层的索引映射回合并图层后选中。
  void _selectFromTab(int tabIndex) {
    final list = _tabItems();
    if (tabIndex < 0 || tabIndex >= list.length) return;
    final id = list[tabIndex].id;
    final idx = _items.indexWhere((e) => e.id == id);
    if (idx >= 0) _select(idx);
  }

  /// 底部胶囊：切换当前列表查看的图层，并聚焦到该图层的轨迹。
  void _switchTab(_LayerTab tab) {
    if (_activeTab == tab) return;
    final has = switch (tab) {
      _LayerTab.nearby => _hasNearbyLayer,
      _LayerTab.favorites => _hasFavLayer,
    };
    if (!has) return;
    AppHaptics.selection();
    setState(() {
      _activeTab = tab;
      _selected = -1;
      _highlightLayer = const PolylineLayer<Object>(polylines: []);
    });
    final list = _tabItems();
    final ids = list.map((e) => e.id).toSet();
    final pts = <LatLng>[];
    for (var i = 0; i < _items.length && i < _latPaths.length; i++) {
      if (!ids.contains(_items[i].id)) continue;
      for (final seg in _latPaths[i]) {
        pts.addAll(seg);
      }
    }
    if (pts.isEmpty) return;
    try {
      _map.fitCamera(
        CameraFit.bounds(
          bounds: LatLngBounds.fromPoints(pts),
          padding: const EdgeInsets.fromLTRB(40, 90, 40, 260),
        ),
      );
    } catch (_) {}
  }

  Future<void> _pick(LatLng point, {bool auto = false}) async {
    if (!auto) {
      _userMoved = true;
      _userPicked = true;
      AppHaptics.selection();
    }
    final seq = ++_seq;
    // 自动加载时保留上一次的轨迹在图上，直到新结果到达，避免闪空
    final keepVisible = auto && _nearbyItems.isNotEmpty;
    setState(() {
      _picked = point;
      _activeTab = _LayerTab.nearby;
      if (!keepVisible) _nearbyItems = const [];
      _error = null;
      _loadMoreError = null;
      _loading = true;
      _loadingMore = false;
      _pathsLoading = false;
      _pathsDone = 0;
      _pathsTotal = 0;
      _pathsFailed.clear();
      _page = 1;
      _hasMore = false;
      _offlineNotice = false;
      _pointEle = null;
      // 保留已勾选的收藏图层，浏览数据与本地图层叠加显示
      _syncCombined();
    });
    unawaited(_loadPointElevation(point, seq));

    // 1) 本地缓存：按 0.01° 网格秒开
    final cached = await NearbyCache.read(point.latitude, point.longitude);
    if (!mounted || seq != _seq) return;
    if (cached != null) {
      final sortedCached = _sortByDistance(cached.items, origin: point);
      setState(() {
        _nearbyItems = sortedCached;
        _hasMore = cached.hasMore && sortedCached.isNotEmpty;
        _loading = false;
        _syncCombined();
      });
      if (_items.isNotEmpty) _collapseSheet();
    }

    // 连续点选防抖：只让最后一次选点发网络请求，避免过时请求排在队列里堵住新请求
    await Future<void>.delayed(const Duration(milliseconds: 150));
    if (!mounted || seq != _seq) return;

    // 2) 联网刷新
    final online = await NativeBridge.isNetworkAvailable();
    if (!mounted || seq != _seq) return;
    if (!online) {
      await _showOfflineFallback(point, seq);
      return;
    }
    final engine = EngineScope.of(context);
    if (engine.supportsStagedNearby) {
      await _loadNearbyStaged(engine, point, seq);
      return;
    }
    // 不支持分阶段的数据源（Web 预览/演示）：一次性取完整结果
    NearbyOutcome outcome;
    try {
      outcome = await engine
          .fetchNearby(point.latitude, point.longitude, page: 1)
          .timeout(const Duration(seconds: 12));
    } catch (_) {
      outcome = const NearbyOutcome.error('网络连接失败，请检查网络后重试');
    }
    if (!mounted || seq != _seq) return;
    if (outcome.error != null) {
      if (_nearbyItems.isNotEmpty) {
        setState(() {
          _loading = false;
          _offlineNotice = true;
        });
        if (!outcome.needLogin) showIosToast(context, '山里没信号，先看上次缓存的轨迹');
        return;
      }
      setState(() {
        _loading = false;
        _offlineNotice = false;
        _error = classifyApiError(
          outcome.error,
          needLogin: outcome.needLogin,
          fallback: '附近轨迹加载失败，请重试',
        );
        _nearbyItems = const [];
        _syncCombined();
      });
      return;
    }
    final sorted = _sortByDistance(outcome.items, origin: point);
    setState(() {
      _loading = false;
      _offlineNotice = false;
      _error = null;
      _nearbyItems = sorted;
      _hasMore = outcome.hasMore && sorted.isNotEmpty;
      _syncCombined();
    });
    unawaited(
      NearbyCache.save(
        point.latitude,
        point.longitude,
        sorted,
        outcome.hasMore,
      ),
    );
    if (_items.isNotEmpty) _collapseSheet();
  }

  /// 无网：有缓存在手就直接看缓存；当前网格没缓存时回退到最近一次附近结果，
  /// 并明确提示当前展示的是离线缓存。
  Future<void> _showOfflineFallback(LatLng point, int seq) async {
    if (_nearbyItems.isNotEmpty) {
      setState(() {
        _loading = false;
        _offlineNotice = true;
      });
      showIosToast(context, '山里没信号，先看上次缓存的轨迹');
      return;
    }
    final last = await NearbyCache.readLast();
    if (!mounted || seq != _seq) return;
    if (last != null && last.items.isNotEmpty) {
      final sorted = _sortByDistance(last.items, origin: point);
      setState(() {
        _loading = false;
        _offlineNotice = true;
        _error = null;
        _nearbyItems = sorted;
        _hasMore = false;
        _syncCombined();
      });
      if (_items.isNotEmpty) _collapseSheet();
      showIosToast(context, '山里没信号，先看上次缓存的轨迹');
      return;
    }
    setState(() {
      _loading = false;
      _offlineNotice = false;
      _error = const ApiErrorInfo(ApiErrorKind.network, '山里没信号，附近轨迹需要联网加载');
      _nearbyItems = const [];
      _syncCombined();
    });
  }

  /// 两段式加载：第一段只取列表（一次请求），列表一到先上图；第二段按条补轨迹线，
  /// 每完成一批立即合并重绘，不等整批全部返回。
  Future<void> _loadNearbyStaged(
    BuluDataSource engine,
    LatLng point,
    int seq,
  ) async {
    NearbyOutcome outcome;
    try {
      outcome = await engine
          .fetchNearbyList(
            point.latitude,
            point.longitude,
            page: 1,
            isStale: () => !mounted || seq != _seq,
          )
          .timeout(const Duration(seconds: 10));
    } catch (_) {
      outcome = const NearbyOutcome.error('网络连接失败，请检查网络后重试');
    }
    if (!mounted || seq != _seq) return;
    if (outcome.error != null) {
      if (_nearbyItems.isNotEmpty) {
        setState(() {
          _loading = false;
          _offlineNotice = true;
        });
        if (!outcome.needLogin) showIosToast(context, '山里没信号，先看上次缓存的轨迹');
        return;
      }
      setState(() {
        _loading = false;
        _offlineNotice = false;
        _error = classifyApiError(
          outcome.error,
          needLogin: outcome.needLogin,
          fallback: '附近轨迹加载失败，请重试',
        );
        _nearbyItems = const [];
        _syncCombined();
      });
      return;
    }

    final sorted = _sortByDistance(outcome.items, origin: point);
    final needPaths = [
      for (final t in sorted)
        if (t.paths.isEmpty) t.id,
    ];
    setState(() {
      _loading = false;
      _offlineNotice = false;
      _error = null;
      _nearbyItems = sorted;
      _hasMore = outcome.hasMore && sorted.isNotEmpty;
      _pathsLoading = needPaths.isNotEmpty;
      _pathsDone = 0;
      _pathsTotal = needPaths.length;
      _pathsFailed.clear();
      _syncCombined();
    });
    unawaited(_loadNearbyMeta(engine, sorted, point, seq));
    if (_items.isNotEmpty) _collapseSheet();
    if (needPaths.isEmpty) {
      unawaited(
        NearbyCache.save(
          point.latitude,
          point.longitude,
          sorted,
          outcome.hasMore,
        ),
      );
      return;
    }

    // 第二段：补轨迹线；用户改选其他点时 isStale 会尽快退出并让出请求队列
    try {
      await engine.fetchNearbyPaths(
        needPaths,
        isStale: () => !mounted || seq != _seq,
        onPaths: (batch) {
          if (!mounted || seq != _seq) return;
          _applyNearbyPaths(batch, point);
        },
      );
    } catch (_) {}
    if (!mounted || seq != _seq) return;
    setState(() {
      _pathsLoading = false;
      // 结束时仍没有折线的条目记下来，列表行给出“无轨迹线”提示
      _pathsFailed
        ..clear()
        ..addAll([
          for (final t in _nearbyItems)
            if (t.paths.isEmpty) t.id,
        ]);
    });
    if (_nearbyItems.isNotEmpty) {
      unawaited(
        NearbyCache.save(
          point.latitude,
          point.longitude,
          _nearbyItems,
          _hasMore,
        ),
      );
    }
  }

  /// 把一批到达的轨迹线并入列表：立即重绘折线并更新距此点距离，保持当前选中项。
  void _applyNearbyPaths(
    Map<String, List<List<TrackPoint>>?> batch,
    LatLng point,
  ) {
    final selectedId = _selectedId;
    final merged = <NearbyTrack>[];
    var changed = false;
    for (final t in _nearbyItems) {
      final paths = batch[t.id];
      if (paths != null && paths.isNotEmpty) {
        changed = true;
        final d = _nearestMetersFromPaths(paths, point);
        merged.add(
          NearbyTrack(
            id: t.id,
            title: t.title,
            distanceKm: t.distanceKm,
            distanceFromPointKm: d.isFinite ? d / 1000 : t.distanceFromPointKm,
            ascentMeters: t.ascentMeters,
            maxEle: t.maxEle ?? _maxEleOfPaths(paths),
            paths: paths,
            publishDate: t.publishDate,
            downloads: t.downloads,
            summary: t.summary,
          ),
        );
      } else {
        merged.add(t);
      }
    }
    setState(() {
      _pathsDone = math.min(_pathsTotal, _pathsDone + batch.length);
      if (changed) {
        // 有折线后按几何再过滤一次异常轨迹（漂移/里程对不上）
        _nearbyItems = TrackFilter.filterNearby(merged);
        _syncCombined(keepSelectedId: selectedId);
      }
    });
  }

  /// 路网列表接口不带下载量、发布时间与最高海拔，按轨迹编号补拉基础信息。
  Future<void> _loadNearbyMeta(
    BuluDataSource engine,
    List<NearbyTrack> items,
    LatLng point,
    int seq,
  ) async {
    if (items.isEmpty) return;
    final queue = List<NearbyTrack>.from(items);
    Future<void> worker() async {
      while (queue.isNotEmpty) {
        if (!mounted || seq != _seq) return;
        final t = queue.removeAt(0);
        final meta = await engine.fetchTrackMeta(t.id);
        if (meta == null || !mounted || seq != _seq) continue;
        final nearbyIdx = _nearbyItems.indexWhere((e) => e.id == t.id);
        if (nearbyIdx < 0) continue;
        final cur = _nearbyItems[nearbyIdx];
        final updated = NearbyTrack(
          id: cur.id,
          title: cur.title,
          distanceKm: cur.distanceKm,
          distanceFromPointKm: cur.distanceFromPointKm,
          ascentMeters: cur.ascentMeters ?? meta.climbMeters,
          maxEle: cur.maxEle ?? meta.maxEle,
          paths: cur.paths,
          publishDate: cur.publishDate ?? meta.publishDate ?? meta.recordDate,
          downloads: cur.downloads ?? meta.downloads,
          summary: cur.summary,
        );
        final nextNearby = [..._nearbyItems]..[nearbyIdx] = updated;
        final itemIdx = _items.indexWhere((e) => e.id == t.id);
        final nextItems = [..._items];
        if (itemIdx >= 0) nextItems[itemIdx] = updated;
        setState(() {
          _nearbyItems = nextNearby;
          _items = nextItems;
        });
      }
    }

    await Future.wait([for (var i = 0; i < 4; i++) worker()]);
    if (!mounted || seq != _seq || _nearbyItems.isEmpty) return;
    unawaited(
      NearbyCache.save(point.latitude, point.longitude, _nearbyItems, _hasMore),
    );
  }

  /// 点位海拔：优先等高线缓存，无缓存时联网取一次。
  Future<void> _loadPointElevation(LatLng point, int seq) async {
    final online = await NativeBridge.isNetworkAvailable();
    final ele = await ContourService.elevationAt(
      point.latitude,
      point.longitude,
      allowNetwork: online,
    );
    if (mounted && seq == _seq && ele != null) {
      setState(() => _pointEle = ele);
    }
  }

  Future<void> _retry() async {
    final p = _picked;
    if (p != null) await _pick(p);
  }

  // ------------------------------------------------------------ 路网页离线图层

  static NearbyTrack _nearbyFromDetail(TrackSummary s, TrackDetail d) {
    final paths = [
      for (final seg in d.segments)
        if (seg.isNotEmpty)
          [
            for (final p in seg)
              TrackPoint(
                lat: p.lat,
                lng: p.lng,
                ele: p.ele,
                timeMs: p.timeMs,
                speed: p.speed,
              ),
          ],
    ];
    return NearbyTrack(
      id: s.href,
      title: s.cleanTitle.isNotEmpty ? s.cleanTitle : d.title,
      distanceKm: d.displayDistanceKm,
      ascentMeters: d.ascentMeters,
      maxEle: d.maxEle,
      paths: paths,
      publishDate: s.publishDate,
      downloads: s.downloads,
      summary: s,
    );
  }

  double? _maxEleOfPaths(List<List<TrackPoint>> paths) {
    double? max;
    for (final seg in paths) {
      for (final p in seg) {
        final e = p.ele;
        if (e != null && e.isFinite && (max == null || e > max)) max = e;
      }
    }
    return max;
  }

  double _nearestMetersFromPaths(List<List<TrackPoint>> paths, LatLng origin) {
    var best = double.infinity;
    for (final seg in paths) {
      final step = seg.length > 120 ? seg.length ~/ 120 : 1;
      for (var i = 0; i < seg.length; i += step) {
        final d = _metersBetween(origin, LatLng(seg[i].lat, seg[i].lng));
        if (d < best) best = d;
      }
    }
    return best;
  }

  double _nearestTrackMeters(NearbyTrack t, LatLng origin) =>
      _nearestMetersFromPaths(t.paths, origin);

  /// 按轨迹离指定点（默认“我”或选点）的最近距离从近到远排序，并写回 distanceFromPointKm 供列表展示。
  /// 还没有折线的条目（分阶段加载中）按接口给的距离估值排序并保留原值。
  List<NearbyTrack> _sortByDistance(List<NearbyTrack> list, {LatLng? origin}) {
    final ref = origin ?? _myGcj ?? _picked;
    if (ref == null || list.isEmpty) return list;
    double keyOf(NearbyTrack t, double d) =>
        d.isFinite ? d : (t.distanceFromPointKm ?? double.infinity) * 1000;
    final rows = [for (final t in list) (t: t, d: _nearestTrackMeters(t, ref))]
      ..sort((a, b) => keyOf(a.t, a.d).compareTo(keyOf(b.t, b.d)));
    return [
      for (final e in rows)
        NearbyTrack(
          id: e.t.id,
          title: e.t.title,
          distanceKm: e.t.distanceKm,
          distanceFromPointKm: e.d.isFinite
              ? e.d / 1000
              : e.t.distanceFromPointKm,
          ascentMeters: e.t.ascentMeters,
          maxEle: e.t.maxEle,
          paths: e.t.paths,
          publishDate: e.t.publishDate,
          downloads: e.t.downloads,
          summary: e.t.summary,
        ),
    ];
  }

  void _fitAllTracks() {
    final pts = [
      for (final t in _latPaths)
        for (final seg in t) ...seg,
    ];
    if (pts.isEmpty) return;
    try {
      _map.fitCamera(
        CameraFit.bounds(
          bounds: LatLngBounds.fromPoints(pts),
          padding: const EdgeInsets.fromLTRB(40, 90, 40, 260),
        ),
      );
    } catch (_) {}
  }

  /// 叠加/取消「我的收藏」图层；已加载过则直接切换，不重复读取。
  Future<void> _toggleFavorites() async {
    if (_favLoading) return;
    AppHaptics.selection();
    if (_favActive) {
      setState(() {
        _favActive = false;
        _syncCombined();
      });
      return;
    }
    if (_favLoaded) {
      setState(() {
        _favActive = _favItems.isNotEmpty;
        _favItems = _sortByDistance(_favItems);
        if (_favActive) _activeTab = _LayerTab.favorites;
        _syncCombined();
      });
      if (_favActive) {
        _fitAllTracks();
        _collapseSheet();
      }
      return;
    }
    final favs = List<TrackSummary>.from(FavoritesStore.items);
    if (favs.isEmpty) {
      showIosToast(context, '收藏夹还是空的，先收藏几条轨迹吧');
      return;
    }
    setState(() => _favLoading = true);
    final items = <NearbyTrack>[];
    for (final s in favs) {
      final d = await DetailCache.read(s.href);
      if (d != null && d.segments.isNotEmpty)
        items.add(_nearbyFromDetail(s, d));
    }
    if (!mounted) return;
    setState(() {
      _favLoading = false;
      _favLoaded = true;
      _favItems = _sortByDistance(items);
      _favActive = _favItems.isNotEmpty;
      if (_favActive) _activeTab = _LayerTab.favorites;
      _syncCombined();
    });
    if (_favItems.isEmpty) {
      showIosToast(context, '收藏的轨迹还没离线缓存，有网时打开一次即可');
      return;
    }
    if (_favItems.length < favs.length) {
      showIosToast(context, '已加载 ${_favItems.length} 条离线收藏，其余还没缓存');
    }
    _fitAllTracks();
    _collapseSheet();
  }

  /// 取消「附近」图层：保留收藏等已叠加图层。
  void _clearNearby() {
    AppHaptics.selection();
    setState(() {
      _seq++;
      _picked = null;
      _nearbyItems = const [];
      _loading = false;
      _loadingMore = false;
      _pathsLoading = false;
      _pathsDone = 0;
      _pathsTotal = 0;
      _pathsFailed.clear();
      _error = null;
      _loadMoreError = null;
      _page = 1;
      _hasMore = false;
      _offlineNotice = false;
      _pointEle = null;
      _syncCombined();
    });
  }

  Future<void> _login() async {
    final ok = await presentLogin(context);
    if (ok == true && mounted) await _retry();
  }

  Future<void> _loadMore() async {
    if (_loadingMore || !_hasMore || _picked == null) return;
    final seq = _seq;
    final picked = _picked!;
    final next = _page + 1;
    final engine = EngineScope.of(context);
    setState(() {
      _loadingMore = true;
      _loadMoreError = null;
    });
    if (!await NativeBridge.isNetworkAvailable()) {
      if (!mounted) return;
      setState(() {
        _loadingMore = false;
        _loadMoreError = const ApiErrorInfo(
          ApiErrorKind.network,
          '山里没信号，加载更多需要联网',
        );
      });
      return;
    }
    final outcome = await engine.fetchNearby(
      picked.latitude,
      picked.longitude,
      page: next,
    );
    if (!mounted) return;
    if (seq != _seq) {
      // 用户重新选点使请求过期：复位加载态，避免翻页永久卡死。
      if (mounted) setState(() => _loadingMore = false);
      return;
    }
    if (outcome.error != null) {
      setState(() {
        _loadingMore = false;
        _loadMoreError = classifyApiError(
          outcome.error,
          needLogin: outcome.needLogin,
          fallback: '加载更多失败，点击重试',
        );
      });
      return;
    }
    final existing = _nearbyItems.map((e) => e.id).toSet();
    final fresh = outcome.items.where((e) => !existing.contains(e.id)).toList();
    setState(() {
      _loadingMore = false;
      _loadMoreError = null;
      if (fresh.isNotEmpty) {
        _nearbyItems = _sortByDistance([
          ..._nearbyItems,
          ...fresh,
        ], origin: picked);
        _page = next;
        _hasMore = outcome.hasMore;
        _pathsFailed
          ..clear()
          ..addAll([
            for (final t in _nearbyItems)
              if (t.paths.isEmpty) t.id,
          ]);
        // 只更新浏览数据，收藏图层保持叠加不受影响
        _syncCombined();
      } else {
        _hasMore = false;
      }
    });
    if (fresh.isNotEmpty) {
      unawaited(
        NearbyCache.save(
          picked.latitude,
          picked.longitude,
          _nearbyItems,
          _hasMore,
        ),
      );
    }
  }

  PolylineLayer _buildBasePolylineLayer(
    List<List<List<LatLng>>> paths, [
    List<Color>? colors,
  ]) {
    return PolylineLayer(
      polylines: [
        for (var i = 0; i < paths.length; i++)
          for (final seg in paths[i])
            Polyline(
              points: seg,
              strokeWidth: 2.2,
              strokeCap: StrokeCap.round,
              strokeJoin: StrokeJoin.round,
              color:
                  (colors != null && i < colors.length
                          ? colors[i]
                          : AppColors.forest)
                      .withValues(alpha: 0.72),
            ),
      ],
    );
  }

  PolylineLayer _buildHighlightLayer(int index) {
    if (index < 0 || index >= _latPaths.length) {
      return const PolylineLayer<Object>(polylines: []);
    }
    return PolylineLayer(
      polylines: [
        for (final seg in _latPaths[index])
          Polyline(
            points: seg,
            strokeWidth: 3.8,
            strokeCap: StrokeCap.round,
            strokeJoin: StrokeJoin.round,
            color: AppColors.sunrise,
          ),
      ],
    );
  }

  List<({double minLat, double maxLat, double minLng, double maxLng})>
  _computeBounds(List<List<List<LatLng>>> paths) {
    final out =
        <({double minLat, double maxLat, double minLng, double maxLng})>[];
    for (final track in paths) {
      if (track.isEmpty) {
        out.add((minLat: 90.0, maxLat: -90.0, minLng: 180.0, maxLng: -180.0));
        continue;
      }
      var b = _boundsMemo[track];
      if (b == null) {
        var minLat = 90.0, maxLat = -90.0, minLng = 180.0, maxLng = -180.0;
        for (final seg in track) {
          for (final p in seg) {
            if (p.latitude < minLat) minLat = p.latitude;
            if (p.latitude > maxLat) maxLat = p.latitude;
            if (p.longitude < minLng) minLng = p.longitude;
            if (p.longitude > maxLng) maxLng = p.longitude;
          }
        }
        b = (minLat: minLat, maxLat: maxLat, minLng: minLng, maxLng: maxLng);
        _boundsMemo[track] = b;
      }
      out.add(b);
    }
    return out;
  }

  /// 选中某条轨迹：双向联动——地图高亮 + 相机平滑聚焦 + 列表滚动到对应项。
  void _select(int index, {bool focusMap = true}) {
    if (index < 0 || index >= _items.length) return;
    AppHaptics.selection();
    setState(() {
      _selected = index;
      _highlightLayer = _buildHighlightLayer(index);
    });
    if (focusMap) _focusTrack(index);
    // 列表滚动到选中项（按当前切换图层的下标定位，收藏图层下不会滚错）
    final sc = _sheetScroll;
    if (sc != null && sc.hasClients) {
      const itemExtent = 92.0;
      final tabItems = _tabItems();
      final tabIndex = tabItems.indexWhere((e) => e.id == _items[index].id);
      if (tabIndex >= 0) {
        sc.animateTo(
          (tabIndex * itemExtent).clamp(0.0, sc.position.maxScrollExtent),
          duration: AppMotion.normal,
          curve: AppMotion.easeOut,
        );
      }
    }
  }

  void _focusTrack(int index) {
    if (index < 0 || index >= _latPaths.length) return;
    final pts = [for (final seg in _latPaths[index]) ...seg];
    if (pts.isEmpty) return;
    try {
      _map.fitCamera(
        CameraFit.bounds(
          bounds: LatLngBounds.fromPoints(pts),
          padding: const EdgeInsets.fromLTRB(32, 80, 32, 240),
        ),
      );
    } catch (_) {}
  }

  /// 点地图时，先判断是否点在某条轨迹线上（容差随缩放级别变化）。
  /// 命中则返回轨迹索引并选中联动；未命中则返回 -1，交由上层选点加载。
  int _hitTestTrack(LatLng tap) {
    // 视觉容差：缩放越大容差越小（米）
    final zoom = _map.camera.zoom;
    final tolerance = (160 / math.pow(2, zoom - 12)).clamp(30.0, 400.0);
    // 先用每条轨迹的包围盒排除远处轨迹，避免逐点扫描全部折线
    final dLat = tolerance / 111000.0;
    final cosLat = math
        .cos(tap.latitude * math.pi / 180)
        .clamp(0.2, 1.0)
        .toDouble();
    final dLng = dLat / cosLat;
    var best = double.infinity;
    var bestIdx = -1;
    for (var i = 0; i < _items.length; i++) {
      if (i < _trackBounds.length) {
        final b = _trackBounds[i];
        if (tap.latitude < b.minLat - dLat ||
            tap.latitude > b.maxLat + dLat ||
            tap.longitude < b.minLng - dLng ||
            tap.longitude > b.maxLng + dLng) {
          continue;
        }
      }
      for (final seg in _items[i].paths) {
        for (var j = 1; j < seg.length; j++) {
          final a = seg[j - 1];
          final b = seg[j];
          final d = _distanceToSegmentMeters(
            tap.latitude,
            tap.longitude,
            a.lat,
            a.lng,
            b.lat,
            b.lng,
          );
          if (d < best) {
            best = d;
            bestIdx = i;
          }
        }
      }
    }
    return best <= tolerance ? bestIdx : -1;
  }

  /// 点到线段最短距离（米），等距圆柱近似，足够用于点击命中。
  static double _distanceToSegmentMeters(
    double plat,
    double plng,
    double alat,
    double alng,
    double blat,
    double blng,
  ) {
    const r = 6371000.0;
    final lat0 = alat * math.pi / 180;
    double toY(double lat) => lat * math.pi / 180 * r;
    double toX(double lng) => lng * math.pi / 180 * r * math.cos(lat0);
    double dist(double x, double y) => math.sqrt(x * x + y * y);
    final ax = toX(alng), ay = toY(alat);
    final bx = toX(blng), by = toY(blat);
    final px = toX(plng), py = toY(plat);
    final dx = bx - ax, dy = by - ay;
    final len2 = dx * dx + dy * dy;
    if (len2 == 0) return dist(px - ax, py - ay);
    var t = ((px - ax) * dx + (py - ay) * dy) / len2;
    t = t.clamp(0.0, 1.0);
    return dist(px - (ax + t * dx), py - (ay + t * dy));
  }

  void _expandSheet() {
    if (_sheetController.isAttached) {
      _sheetController.animateTo(
        0.62,
        duration: AppMotion.normal,
        curve: AppMotion.easeOut,
      );
    }
  }

  void _collapseSheet() {
    if (_sheetController.isAttached) {
      _sheetController.animateTo(
        0.32,
        duration: AppMotion.normal,
        curve: AppMotion.easeOut,
      );
    }
  }

  void _toggleSheet() {
    if (!_sheetController.isAttached) return;
    AppHaptics.selection();
    if (_sheetController.size < 0.5) {
      _expandSheet();
    } else {
      _collapseSheet();
    }
  }

  void _openDetail(NearbyTrack item) {
    AppHaptics.light();
    final summary = item.toSummary();
    // 记住当前正在看的详情，应用被系统回收后可恢复到这一页
    unawaited(SessionStore.saveDetail(summary));
    Navigator.of(context)
        .push(
          CupertinoPageRoute<void>(
            builder: (_) => TrackDetailPage(summary: summary),
          ),
        )
        .then((_) => SessionStore.clearDetail());
  }

  void _reset() {
    AppHaptics.selection();
    final hadNearby = _hasNearbyLayer;
    setState(() {
      if (hadNearby) {
        // 只清「附近」浏览图层，保留已叠加的收藏
        _seq++;
        _picked = null;
        _nearbyItems = const [];
        _error = null;
        _loadMoreError = null;
        _page = 1;
        _hasMore = false;
        _loading = false;
        _loadingMore = false;
        _pathsLoading = false;
        _pathsDone = 0;
        _pathsTotal = 0;
        _pathsFailed.clear();
        _syncCombined();
      } else {
        _seq++;
        _picked = null;
        _activeTab = _LayerTab.nearby;
        _nearbyItems = const [];
        _favActive = false;
        _items = const [];
        _latPaths = const [];
        _basePolylineLayer = null;
        _highlightLayer = const PolylineLayer<Object>(polylines: []);
        _trackBounds = const [];
        _error = null;
        _loadMoreError = null;
        _selected = -1;
        _page = 1;
        _hasMore = false;
        _loading = false;
        _loadingMore = false;
        _pathsLoading = false;
        _pathsDone = 0;
        _pathsTotal = 0;
        _pathsFailed.clear();
        _offlineNotice = false;
        _pointEle = null;
      }
    });
    if (!hadNearby || _items.isEmpty) {
      try {
        _map.move(_myGcj ?? _center, _myGcj != null ? 14 : 12);
      } catch (_) {}
    }
  }

  /// 点我的位置蓝点→加载我附近轨迹；点轨迹线→联动选中；点空白→选点加载。
  void _onMapTap(TapPosition tapPosition, LatLng point) {
    final me = _myGcj;
    if (me != null) {
      final zoom = _currentZoom(12);
      final tol = (160 / math.pow(2, zoom - 12)).clamp(30.0, 400.0) * 0.9;
      if (_metersBetween(point, me) <= tol) {
        unawaited(_goToMyLocation());
        return;
      }
    }
    if (_items.isNotEmpty) {
      final idx = _hitTestTrack(point);
      if (idx >= 0) {
        _select(idx);
        return;
      }
    }
    _pick(point);
  }

  @override
  Widget build(BuildContext context) {
    // 浅色路网底图：显式声明深色状态栏图标，避免从深色头图页返回后白字叠在浅底上看不清
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.dark,
        statusBarBrightness: Brightness.light,
        systemNavigationBarColor: AppColors.paper,
        systemNavigationBarIconBrightness: Brightness.dark,
      ),
      child: Scaffold(
        backgroundColor: AppColors.paper,
        body: Stack(
          children: [
            FlutterMap(
              mapController: _map,
              options: _mapOptions,
              children: [
                _tileLayer,
                _basePolylineLayer ??
                    const PolylineLayer<Object>(polylines: []),
                _highlightLayer,
                // 查询点 / 我的位置标记：只监听定位变化，不重建地图图层与列表
                ValueListenableBuilder<LatLng?>(
                  valueListenable: _myGcjNotifier,
                  builder: (_, me, __) {
                    final picked = _picked;
                    // 查询点就是我的位置（蓝点）时不再叠加橙色标记
                    final pickedIsMe =
                        picked != null &&
                        me != null &&
                        _metersBetween(picked, me) < 25;
                    return MarkerLayer(
                      markers: [
                        if (picked != null && !pickedIsMe)
                          Marker(
                            point: picked,
                            width: 30,
                            height: 30,
                            child: Container(
                              decoration: BoxDecoration(
                                color: AppColors.sunrise,
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: Colors.white,
                                  width: 2.5,
                                ),
                                boxShadow: AppShadows.pill,
                              ),
                              child: const Icon(
                                AppIcons.location,
                                size: 14,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        if (me != null)
                          Marker(
                            point: me,
                            width: 36,
                            height: 36,
                            child: const _MyLocationBadge(),
                          ),
                      ],
                    );
                  },
                ),
              ],
            ),
            // 顶部悬浮导航：返回 / 提示或坐标 / 重置
            SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                child: Row(
                  children: [
                    GlassIconButton(
                      icon: AppIcons.back,
                      iconSize: 22,
                      tooltip: '返回',
                      onTap: () {
                        if (Navigator.of(context).canPop())
                          Navigator.of(context).pop();
                      },
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: GlassSurface(
                        borderRadius: BorderRadius.circular(22),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 11,
                        ),
                        child: AnimatedSwitcher(
                          duration: AppMotion.fast,
                          switchInCurve: AppMotion.easeOut,
                          switchOutCurve: Curves.easeIn,
                          transitionBuilder: (child, anim) => FadeTransition(
                            opacity: anim,
                            child: SlideTransition(
                              position: Tween<Offset>(
                                begin: const Offset(0, 0.18),
                                end: Offset.zero,
                              ).animate(anim),
                              child: child,
                            ),
                          ),
                          child: Text(
                            _picked != null
                                ? '${_picked!.latitude.toStringAsFixed(4)}, ${_picked!.longitude.toStringAsFixed(4)}'
                                : _locating
                                ? '正在定位…'
                                : _locDenied
                                ? '未获得定位 · 点地图选位置'
                                : _items.isNotEmpty
                                ? '已加载 ${_items.length} 条轨迹'
                                : '点地图查看附近轨迹',
                            key: ValueKey(
                              '${_picked?.toString() ?? 'hint'}|$_locating|$_locDenied',
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: AppText.body.copyWith(color: AppColors.ink),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    if (_locating)
                      const GlassSurface(
                        borderRadius: BorderRadius.all(Radius.circular(22)),
                        padding: EdgeInsets.all(13),
                        child: SizedBox(
                          width: 18,
                          height: 18,
                          child: AlpineLoader(size: 18),
                        ),
                      )
                    else
                      GlassIconButton(
                        icon: AppIcons.myLocation,
                        iconSize: 20,
                        tooltip: '我附近的轨迹',
                        iconColor: AppColors.ink,
                        onTap: _goToMyLocation,
                      ),
                    const SizedBox(width: 8),
                    GlassIconButton(
                      icon: AppIcons.refresh,
                      iconSize: 21,
                      tooltip: '重置',
                      onTap: _reset,
                    ),
                  ],
                ),
              ),
            ),
            if (_picked != null && _pointEle != null)
              Positioned(
                top: MediaQuery.paddingOf(context).top + 60,
                left: 12,
                right: 12,
                child: _PointInfoCard(elevation: _pointEle!),
              ),
            if (_error != null)
              Positioned(
                left: 16,
                right: 16,
                bottom: 24 + MediaQuery.paddingOf(context).bottom,
                child: GlassSurface(
                  borderRadius: BorderRadius.circular(20),
                  padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
                  child: Row(
                    children: [
                      Icon(
                        _error!.kind == ApiErrorKind.needLogin
                            ? AppIcons.lock
                            : AppIcons.warning,
                        size: 18,
                        color: _error!.kind == ApiErrorKind.needLogin
                            ? AppColors.forest
                            : AppColors.danger,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _error!.message,
                          style: AppText.body.copyWith(color: AppColors.ink),
                        ),
                      ),
                      const SizedBox(width: 6),
                      if (_error!.kind == ApiErrorKind.needLogin)
                        TextButton(
                          onPressed: _login,
                          child: const Text('去登录', style: AppText.body),
                        )
                      else
                        TextButton(
                          onPressed: _picked == null ? null : _retry,
                          child: const Text('重试', style: AppText.body),
                        ),
                    ],
                  ),
                ),
              ),
            if (!_loading &&
                _error == null &&
                _picked != null &&
                _items.isEmpty)
              Positioned(
                left: 16,
                right: 16,
                bottom: 28 + MediaQuery.paddingOf(context).bottom,
                child: Center(
                  child: GlassSurface(
                    borderRadius: BorderRadius.circular(22),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 11,
                    ),
                    child: const Text('这一带还没收录轨迹，换个位置试试', style: AppText.body),
                  ),
                ),
              ),
            if (!_loading && _error == null && _items.isNotEmpty)
              DraggableScrollableSheet(
                controller: _sheetController,
                initialChildSize: 0.32,
                minChildSize: 0.16,
                maxChildSize: 0.72,
                snap: true,
                snapSizes: const [0.16, 0.32, 0.62],
                builder: (context, scrollController) {
                  _sheetScroll = scrollController;
                  return _ListSheet(
                    scrollController: scrollController,
                    title: '路网',
                    activeTab: _activeTab,
                    showNearby: _hasNearbyLayer,
                    showFavorites: _hasFavLayer,
                    onSwitchTab: _switchTab,
                    onCloseNearby: _clearNearby,
                    items: _tabItems(),
                    selectedId: _selectedId,
                    hasMore: _activeTab == _LayerTab.nearby && _hasMore,
                    loadingMore: _loadingMore,
                    loadMoreError: _loadMoreError,
                    pathsLoading:
                        _activeTab == _LayerTab.nearby && _pathsLoading,
                    pathsDone: _pathsDone,
                    pathsTotal: _pathsTotal,
                    pathsFailed: _pathsFailed,
                    onSelect: _selectFromTab,
                    onOpen: (item) => _openDetail(item),
                    onToggle: _toggleSheet,
                    onLoadMore: _loadMore,
                  );
                },
              ),
            // 底部悬浮层（加载胶囊 / 离线提示 / 我的收藏）随列表高度实时上移，展开列表不再被遮挡
            Positioned.fill(
              child: ListenableBuilder(
                listenable: _sheetController,
                builder: (context, _) {
                  final padBottom = MediaQuery.paddingOf(context).bottom;
                  final sheetVisible =
                      !_loading && _error == null && _items.isNotEmpty;
                  final sheetTop = sheetVisible
                      ? MediaQuery.sizeOf(context).height *
                            (_sheetController.isAttached
                                ? _sheetController.size
                                : 0.32)
                      : 0.0;
                  final bottom = sheetTop > 0 ? sheetTop + 14 : 24 + padBottom;
                  return Stack(
                    children: [
                      if (_loading)
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: sheetTop > 0 ? bottom : 28 + padBottom,
                          child: Center(
                            child: GlassSurface(
                              borderRadius: BorderRadius.circular(22),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 11,
                              ),
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  AlpineLoader(size: 20),
                                  SizedBox(width: 9),
                                  Text('正在寻找附近轨迹…', style: AppText.body),
                                ],
                              ),
                            ),
                          ),
                        ),
                      if (_offlineNotice)
                        Positioned(
                          left: 12,
                          right: 12,
                          bottom: bottom,
                          child: Center(
                            child: GlassSurface(
                              borderRadius: BorderRadius.circular(22),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 8,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    AppIcons.wifiOff,
                                    size: 15,
                                    color: AppColors.forest,
                                  ),
                                  SizedBox(width: 6),
                                  Text(
                                    '无网络 · 显示上次缓存的轨迹',
                                    style: AppText.label.copyWith(
                                      color: AppColors.forest,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      Positioned(
                        right: 12,
                        bottom: bottom,
                        child: _LocalMapButton(
                          icon: AppIcons.favorite,
                          label: '我的收藏',
                          active: _favActive,
                          loading: _favLoading,
                          onTap: _toggleFavorites,
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 选点信息卡：只展示海拔。
class _PointInfoCard extends StatelessWidget {
  const _PointInfoCard({required this.elevation});

  final double elevation;

  @override
  Widget build(BuildContext context) {
    return GlassSurface(
      borderRadius: BorderRadius.circular(16),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        children: [
          const Icon(AppIcons.elevation, size: 14, color: AppColors.moss),
          const SizedBox(width: 4),
          Text(
            '海拔 ${elevation.round()} m',
            style: AppText.label.copyWith(color: AppColors.ink),
          ),
        ],
      ),
    );
  }
}

/// 路网页右下角叠加的玻璃按钮：我的收藏。
class _LocalMapButton extends StatelessWidget {
  const _LocalMapButton({
    required this.icon,
    required this.label,
    required this.active,
    required this.loading,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool active;
  final bool loading;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = active ? AppColors.forest : AppColors.ink;
    return AppPressable(
      onTap: loading ? null : onTap,
      borderRadius: BorderRadius.circular(18),
      semanticLabel: label,
      child: GlassSurface(
        borderRadius: BorderRadius.circular(22),
        padding: const EdgeInsets.all(11),
        tint: active ? AppColors.forest : AppColors.glassTint,
        borderColor: active ? AppColors.forestDeep : AppColors.glassBorder,
        child: SizedBox(
          width: 22,
          height: 22,
          child: Center(
            child: loading
                ? AlpineLoader(size: 18, onDark: active)
                : Icon(icon, size: 22, color: active ? AppColors.snow : color),
          ),
        ),
      ),
    );
  }
}

/// iOS 地图风格的“我的位置”蓝点：蓝色实心点 + 白色描边 + 淡蓝光晕。
class _MyLocationBadge extends StatelessWidget {
  const _MyLocationBadge();

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 36,
      height: 36,
      child: Stack(
        alignment: Alignment.center,
        children: [
          BreathingHalo(
            minScale: 0.82,
            maxScale: 1.2,
            minOpacity: 0.35,
            maxOpacity: 1.0,
            child: Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: AppColors.blue.withValues(alpha: 0.16),
                shape: BoxShape.circle,
              ),
            ),
          ),
          Container(
            width: 18,
            height: 18,
            decoration: BoxDecoration(
              color: AppColors.blue,
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white, width: 2.5),
              boxShadow: AppShadows.marker,
            ),
          ),
        ],
      ),
    );
  }
}

class _ListSheet extends StatelessWidget {
  const _ListSheet({
    required this.scrollController,
    required this.title,
    required this.activeTab,
    required this.showNearby,
    required this.showFavorites,
    required this.onSwitchTab,
    required this.onCloseNearby,
    required this.items,
    required this.selectedId,
    required this.hasMore,
    required this.loadingMore,
    this.loadMoreError,
    required this.pathsLoading,
    required this.pathsDone,
    required this.pathsTotal,
    required this.pathsFailed,
    required this.onSelect,
    required this.onOpen,
    required this.onToggle,
    required this.onLoadMore,
  });

  final ScrollController scrollController;
  final String title;
  final _LayerTab activeTab;
  final bool showNearby;
  final bool showFavorites;
  final ValueChanged<_LayerTab> onSwitchTab;
  final VoidCallback onCloseNearby;
  final List<NearbyTrack> items;
  final String? selectedId;
  final bool hasMore;
  final bool loadingMore;
  final ApiErrorInfo? loadMoreError;
  final bool pathsLoading;
  final int pathsDone;
  final int pathsTotal;
  final Set<String> pathsFailed;
  final ValueChanged<int> onSelect;
  final ValueChanged<NearbyTrack> onOpen;
  final VoidCallback onToggle;
  final VoidCallback onLoadMore;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(AppRadius.card),
        ),
        border: const Border(
          top: BorderSide(color: AppColors.lineSoft, width: 1),
        ),
        boxShadow: AppShadows.floating,
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onToggle,
            child: Padding(
              padding: const EdgeInsets.only(top: 8, bottom: 4),
              child: Center(
                child: Container(
                  width: 36,
                  height: 5,
                  decoration: BoxDecoration(
                    color: AppColors.inkTertiary.withValues(alpha: 0.55),
                    borderRadius: BorderRadius.circular(2.5),
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 2, 20, 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Text(title, style: AppText.nav.copyWith(color: AppColors.ink)),
                const Spacer(),
                AnimatedSwitcher(
                  duration: AppMotion.fast,
                  switchInCurve: AppMotion.easeOut,
                  switchOutCurve: Curves.easeIn,
                  child: Text(
                    pathsLoading
                        ? '共 ${items.length} 条 · 轨迹线 $pathsDone/$pathsTotal'
                        : '共 ${items.length} 条轨迹',
                    key: ValueKey(
                      pathsLoading
                          ? 'p${items.length}-$pathsDone-$pathsTotal'
                          : 'c${items.length}',
                    ),
                    style: AppText.meta.copyWith(color: AppColors.inkSub),
                  ),
                ),
              ],
            ),
          ),
          // 小胶囊：仅已叠加的图层才出现，只负责切换当前列表
          if (showNearby || showFavorites)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Row(
                children: [
                  if (showNearby) ...[
                    _LayerChip(
                      icon: AppIcons.explore,
                      label: '附近',
                      color: AppColors.forest,
                      active: activeTab == _LayerTab.nearby,
                      onTap: () => onSwitchTab(_LayerTab.nearby),
                      onClose: onCloseNearby,
                    ),
                    const SizedBox(width: 6),
                  ],
                  if (showFavorites) ...[
                    _LayerChip(
                      icon: AppIcons.favorite,
                      label: '我的收藏',
                      color: AppColors.sunrise,
                      active: activeTab == _LayerTab.favorites,
                      onTap: () => onSwitchTab(_LayerTab.favorites),
                    ),
                    const SizedBox(width: 6),
                  ],
                ],
              ),
            ),
          Expanded(
            child: items.isEmpty
                ? Center(
                    child: Text(
                      '这个图层还没有轨迹',
                      style: AppText.bodySmall.copyWith(
                        color: AppColors.inkSub,
                      ),
                    ),
                  )
                : ListView.separated(
                    controller: scrollController,
                    physics: const BouncingScrollPhysics(
                      parent: AlwaysScrollableScrollPhysics(),
                    ),
                    padding: EdgeInsets.fromLTRB(
                      12,
                      0,
                      12,
                      16 + MediaQuery.paddingOf(context).bottom,
                    ),
                    itemCount: items.length + 1,
                    separatorBuilder: (_, __) => Container(
                      height: 1,
                      margin: const EdgeInsets.symmetric(horizontal: 16),
                      color: AppColors.lineSoft,
                    ),
                    itemBuilder: (_, i) {
                      if (i == items.length) {
                        if (!hasMore) {
                          return Padding(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            child: Center(
                              child: Text(
                                '没有更多了',
                                style: AppText.bodySmall.copyWith(
                                  color: AppColors.inkTertiary,
                                ),
                              ),
                            ),
                          );
                        }
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          child: Center(
                            child: loadingMore
                                ? const AlpineLoader(size: 20)
                                : Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (loadMoreError != null) ...[
                                        Text(
                                          loadMoreError!.message,
                                          textAlign: TextAlign.center,
                                          style: AppText.bodySmall.copyWith(
                                            color: AppColors.danger,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                      ],
                                      if (loadMoreError == null ||
                                          loadMoreError!.canRetry)
                                        TextButton(
                                          onPressed: onLoadMore,
                                          child: Text(
                                            loadMoreError != null
                                                ? '重试'
                                                : '加载更多',
                                            style: AppText.body,
                                          ),
                                        ),
                                    ],
                                  ),
                          ),
                        );
                      }
                      final item = items[i];
                      final missingPaths = item.paths.isEmpty;
                      return FadeSlideIn(
                        key: ValueKey('n-${item.id}'),
                        delay: i < 6
                            ? Duration(milliseconds: 45 * i)
                            : Duration.zero,
                        offset: 10,
                        child: _NearbyRow(
                          item: item,
                          selected: item.id == selectedId,
                          pathsPending: missingPaths && pathsLoading,
                          pathsMissing:
                              missingPaths &&
                              !pathsLoading &&
                              pathsFailed.contains(item.id),
                          onTap: () => onSelect(i),
                          onOpen: () => onOpen(item),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

/// 小胶囊：仅用于切换当前列表查看的图层，不负责叠加/取消。
class _LayerChip extends StatelessWidget {
  const _LayerChip({
    required this.icon,
    required this.label,
    required this.color,
    required this.active,
    required this.onTap,
    this.onClose,
  });

  final IconData icon;
  final String label;
  final Color color;
  final bool active;
  final VoidCallback onTap;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    // 日出橙直接配白字对比不足，统一压深一档，激活与未激活都能看清
    final base = color == AppColors.sunrise ? AppColors.sunriseInk : color;
    final fg = active ? Colors.white : base;
    return AppPressable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      pressedScale: 0.94,
      semanticLabel: label,
      child: AnimatedContainer(
        duration: AppMotion.fast,
        curve: AppMotion.easeOut,
        padding: EdgeInsets.fromLTRB(9, 5, onClose == null ? 9 : 5, 5),
        decoration: BoxDecoration(
          color: active ? base : base.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: active ? base : base.withValues(alpha: 0.32),
            width: 1,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: fg),
            const SizedBox(width: 4),
            Text(
              label,
              style: AppText.label.copyWith(color: fg, height: 1.1),
            ),
            if (onClose != null) ...[
              const SizedBox(width: 2),
              AppPressable(
                onTap: onClose,
                borderRadius: BorderRadius.circular(8),
                semanticLabel: '取消附近图层',
                child: Padding(
                  padding: const EdgeInsets.all(2),
                  child: Icon(AppIcons.close, size: 14, color: fg),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _NearbyRow extends StatelessWidget {
  const _NearbyRow({
    required this.item,
    required this.selected,
    required this.pathsPending,
    required this.pathsMissing,
    required this.onTap,
    required this.onOpen,
  });

  final NearbyTrack item;
  final bool selected;
  final bool pathsPending;
  final bool pathsMissing;
  final VoidCallback onTap;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final meta = item.summary?.meta;
    final date = (item.publishDate ??
            item.summary?.publishDate ??
            meta?.publishDate ??
            meta?.recordDate ??
            '')
        .trim();
    final climb = item.ascentMeters ?? meta?.climbMeters;
    final maxEle = item.maxEle ?? item.summary?.maxEle ?? meta?.maxEle;
    final downloads =
        item.downloads ?? item.summary?.downloads ?? meta?.downloads;
    final grade = TrackGradeBadge.resolve(
      difficultyName: meta?.difficultyName,
      distanceKm: item.distanceKm,
      ascentMeters: climb,
    );
    final Widget? pathStatus = pathsPending
        ? Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const AlpineLoader(size: 14),
              const SizedBox(width: 4),
              Text(
                '轨迹线加载中',
                style: AppText.meta.copyWith(
                  color: AppColors.inkSub,
                  height: 1.2,
                ),
              ),
            ],
          )
        : (pathsMissing
              ? const _NearbyStat(
                  icon: AppIcons.warning,
                  value: '无轨迹线',
                  warning: true,
                )
              : null);
    return AppPressable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.control),
      pressedScale: 0.99,
      haptic: false,
      child: AnimatedContainer(
        duration: AppMotion.fast,
        curve: AppMotion.easeOut,
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
        decoration: BoxDecoration(
          color: selected
              ? AppColors.forest.withValues(alpha: 0.10)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(AppRadius.control),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          TrackSummary.displayTitleOf(item.title),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.headline.copyWith(
                            color: AppColors.ink,
                            height: 1.3,
                            letterSpacing: -0.1,
                          ),
                        ),
                      ),
                      if (grade != null) ...[
                        const SizedBox(width: 8),
                        TrackGradeBadge(label: grade.label, color: grade.color),
                      ],
                    ],
                  ),
                  const SizedBox(height: 6),
                  // 与首页卡片保持同一套数据：距离 · 发布时间
                  Row(
                    children: [
                      Text(
                        item.distanceKm == null
                            ? '--'
                            : formatKm(item.distanceKm!),
                        style: AppText.metricSmall.copyWith(
                          color: AppColors.forest,
                        ),
                      ),
                      if (date.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 5),
                          child: Text(
                            '·',
                            style: AppText.bodySmall.copyWith(
                              color: AppColors.inkTertiary,
                            ),
                          ),
                        ),
                      if (date.isNotEmpty)
                        Expanded(
                          child: Text(
                            date,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppText.bodySmall.copyWith(
                              color: AppColors.inkSub,
                            ),
                          ),
                        ),
                    ],
                  ),
                  if (climb != null ||
                      maxEle != null ||
                      downloads != null ||
                      pathStatus != null) ...[
                    const SizedBox(height: 7),
                    TrackStatsRow(
                      ascentMeters: climb,
                      maxEle: maxEle,
                      downloads: downloads,
                      trailing: pathStatus,
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            AppPressable(
              onTap: onOpen,
              borderRadius: BorderRadius.circular(22),
              pressedScale: 0.9,
              semanticLabel: '查看详情',
              child: SizedBox(
                width: 44,
                height: 44,
                child: Center(
                  child: Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      color: selected ? AppColors.forest : AppColors.surfaceAlt,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      AppIcons.forward,
                      size: 16,
                      color: selected ? Colors.white : AppColors.inkSub,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NearbyStat extends StatelessWidget {
  const _NearbyStat({
    required this.icon,
    required this.value,
    this.warning = false,
  });

  final IconData icon;
  final String value;
  final bool warning;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          icon,
          size: 15,
          color: warning ? AppColors.danger : AppColors.moss,
        ),
        const SizedBox(width: 4),
        Text(
          value,
          style: AppText.meta.copyWith(
            color: warning ? AppColors.danger : AppColors.inkSub,
          ),
        ),
      ],
    );
  }
}
