import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../models/track_models.dart';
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
import '../widgets/alpine_motion.dart';
import '../widgets/outdoor_icons.dart';
import '../widgets/outdoor_states.dart';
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

  // 实时定位：蓝色“我的位置”点；点击定位按钮或蓝点即加载我附近的轨迹。
  // 用 ValueNotifier 只更新地图上的蓝点，定位刷新不再重建地图图层与底部列表。
  final ValueNotifier<LatLng?> _myGcjNotifier = ValueNotifier<LatLng?>(null);
  LatLng? get _myGcj => _myGcjNotifier.value;
  StreamSubscription<MyLocation>? _posSub;
  Future<LatLng?>? _locateTask;
  bool _locating = false;
  bool _centeredOnMe = false;
  bool _userMoved = false;

  bool _loading = false;
  ApiErrorInfo? _error;
  // 地图当前合并展示的轨迹（附近 + 已勾选的本地图层）
  List<NearbyTrack> _items = const [];
  int _selected = -1;
  int _seq = 0;

  // 浏览数据（选点附近）
  List<NearbyTrack> _nearbyItems = const [];
  int _page = 1;
  bool _hasMore = false;
  bool _loadingMore = false;
  ApiErrorInfo? _loadMoreError;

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
  List<({double minLat, double maxLat, double minLng, double maxLng})> _trackBounds = const [];

  late final MapOptions _mapOptions = MapOptions(
    initialCenter: _center,
    initialZoom: 12,
    minZoom: 3,
    maxZoom: 18,
    backgroundColor: const Color(0xFFE8EEE7),
    // 用户拖动/点按地图后不再自动移动视角
    onPointerDown: (_, __) => _userMoved = true,
    onTap: _onMapTap,
    interactionOptions: const InteractionOptions(
      flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
    ),
  );

  final _sheetController = DraggableScrollableController();
  ScrollController? _sheetScroll;

  static List<List<LatLng>> _toLatPaths(NearbyTrack item) => [
        for (final seg in item.paths)
          [for (final p in seg) LatLng(p.lat, p.lng)],
      ];

  @override
  void initState() {
    super.initState();
    // 进入页面实时定位，不读取/保存历史位置
    unawaited(_loadMyLocation());
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeShowGuide());
  }

  /// 首次进入路网页给一次轻引导。
  Future<void> _maybeShowGuide() async {
    try {
      final sp = await SharedPreferences.getInstance();
      if (sp.getBool('nearby_guide_seen') == true || !mounted) return;
      await sp.setBool('nearby_guide_seen', true);
      if (!mounted) return;
      showIosToast(context, '点地图选位置，或点右下角加载我的收藏');
    } catch (_) {}
  }

  @override
  void dispose() {
    _posSub?.cancel();
    unawaited(LocationService.clearSaved());
    _myGcjNotifier.dispose();
    _sheetController.dispose();
    super.dispose();
  }

  /// 获取实时定位（带清晰反馈），成功后开始持续跟踪。
  Future<LatLng?> _loadMyLocation({bool showFeedback = false}) {
    // 用户主动点定位时若首次定位还在进行中，等实时结果而不是用旧缓存
    if (showFeedback && _locateTask != null) return _locateTask!;
    final existing = _myGcj;
    if (existing != null) return Future.value(existing);
    final task = _locateNow(showFeedback: showFeedback);
    _locateTask = task;
    return task.whenComplete(() {
      if (identical(_locateTask, task)) _locateTask = null;
    });
  }

  Future<LatLng?> _locateNow({required bool showFeedback}) async {
    if (!mounted) return null;
    if (showFeedback) {
      AppHaptics.light();
      setState(() => _locating = true);
    }
    final r = await _location.current();
    if (!mounted) return null;
    if (r.location == null) {
      if (showFeedback) {
        setState(() => _locating = false);
        final msg = r.failure?.message ?? '';
        final friendly = msg.contains('未开启')
            ? '请先在系统设置中开启定位'
            : (msg.contains('权限') ? '未获得定位权限，请在系统设置中允许' : '无法获取当前位置，请检查系统定位设置');
        showIosToast(context, friendly);
      }
      return null;
    }
    final gcj = wgs84ToGcj02(r.location!.lat, r.location!.lng);
    _applyMyLocation(gcj, autoCenter: true);
    _startLocationWatch();
    return gcj;
  }

  void _startLocationWatch() {
    if (_posSub != null) return;
    _posSub = _location.watch().listen(
      (loc) {
        if (mounted) _applyMyLocation(wgs84ToGcj02(loc.lat, loc.lng));
      },
      onError: (_) {},
      cancelOnError: false,
    );
  }

  void _applyMyLocation(LatLng gcj, {bool autoCenter = false}) {
    if (!mounted) return;
    final prev = _myGcj;
    final moved = prev == null || _metersBetween(prev, gcj) >= 1.5;
    if (moved) {
      _myGcjNotifier.value = gcj;
      if (_locating) setState(() => _locating = false);
      // 位置变化后，收藏按离我距离重新排序
      if (_favActive && _favLoaded) {
        setState(() {
          _favItems = _sortByDistance(_favItems);
          _syncCombined();
        });
      }
    }
    if (autoCenter) _maybeAutoCenter(gcj);
  }

  /// 首次拿到实时定位后，如果用户还没操作地图，自动把地图移到我的位置附近
  /// （只展示位置，不自动加载附近轨迹，避免误消耗接口配额）。
  void _maybeAutoCenter(LatLng gcj) {
    if (_centeredOnMe || _userMoved || _picked != null) return;
    _centeredOnMe = true;
    _moveMap(gcj, 14);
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
    final h = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(a.latitude * math.pi / 180) *
            math.cos(b.latitude * math.pi / 180) *
            math.sin(dLng / 2) *
            math.sin(dLng / 2);
    return 2 * r * math.asin(math.sqrt(h.clamp(0.0, 1.0)));
  }

  /// 点击定位按钮（或地图上的蓝点）：回到我的位置并加载我附近的轨迹。
  Future<void> _goToMyLocation() async {
    _userMoved = true;
    final me = await _loadMyLocation(showFeedback: true);
    if (!mounted || me == null) return;
    _centeredOnMe = true;
    _moveMap(me, math.max(_currentZoom(13), 14));
    await _pick(me);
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

  void _syncCombined() {
    final items = <NearbyTrack>[
      ..._nearbyItems,
      if (_favActive) ..._favItems,
    ];
    final colors = <Color>[
      for (final _ in _nearbyItems) AppColors.tint,
      if (_favActive) for (final _ in _favItems) AppColors.sunrise,
    ];
    final paths = [for (final it in items) _toLatPaths(it)];
    _items = items;
    _latPaths = paths;
    _basePolylineLayer = _buildBasePolylineLayer(paths, colors);
    _highlightLayer = const PolylineLayer<Object>(polylines: []);
    _trackBounds = _computeBounds(paths);
    _selected = -1;
    _ensureActiveTab();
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

  Future<void> _pick(LatLng point) async {
    _userMoved = true;
    final seq = ++_seq;
    AppHaptics.selection();
    setState(() {
      _picked = point;
      _activeTab = _LayerTab.nearby;
      _nearbyItems = const [];
      _error = null;
      _loadMoreError = null;
      _loading = true;
      _loadingMore = false;
      _page = 1;
      _hasMore = false;
      _offlineNotice = false;
      _pointEle = null;
      // 保留已勾选的收藏图层，浏览数据与本地图层叠加显示
      _syncCombined();
    });
    unawaited(_loadPointElevation(point, seq));

    // 1) 缓存优先：无网/弱网时先显示上次查到的附近轨迹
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

    // 2) 联网刷新：短超时快速失败，失败保留缓存内容
    final online = await NativeBridge.isNetworkAvailable();
    if (!mounted || seq != _seq) return;
    if (!online) {
      if (cached != null && _nearbyItems.isNotEmpty) {
        setState(() {
          _loading = false;
          _offlineNotice = true;
        });
        showIosToast(context, '山里没信号，先看上次缓存的轨迹');
      } else {
        setState(() {
          _loading = false;
          _error = const ApiErrorInfo(ApiErrorKind.network, '山里没信号，附近轨迹需要联网加载');
          _nearbyItems = const [];
          _syncCombined();
        });
      }
      return;
    }
    final engine = EngineScope.of(context);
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
      if (cached != null && _nearbyItems.isNotEmpty) {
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
    unawaited(NearbyCache.save(point.latitude, point.longitude, sorted, outcome.hasMore));
    if (_items.isNotEmpty) _collapseSheet();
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
              TrackPoint(lat: p.lat, lng: p.lng, ele: p.ele, timeMs: p.timeMs, speed: p.speed),
          ],
    ];
    return NearbyTrack(
      id: s.href,
      title: s.cleanTitle.isNotEmpty ? s.cleanTitle : d.title,
      distanceKm: d.distanceKm,
      ascentMeters: d.ascentMeters,
      maxEle: d.maxEle,
      paths: paths,
      publishDate: s.publishDate,
      downloads: s.downloads,
      summary: s,
    );
  }

  double _nearestTrackMeters(NearbyTrack t, LatLng origin) {
    var best = double.infinity;
    for (final seg in t.paths) {
      final step = seg.length > 120 ? seg.length ~/ 120 : 1;
      for (var i = 0; i < seg.length; i += step) {
        final d = _metersBetween(origin, LatLng(seg[i].lat, seg[i].lng));
        if (d < best) best = d;
      }
    }
    return best;
  }

  /// 按轨迹离指定点（默认“我”或选点）的最近距离从近到远排序，并写回 distanceFromPointKm 供列表展示。
  List<NearbyTrack> _sortByDistance(List<NearbyTrack> list, {LatLng? origin}) {
    final ref = origin ?? _myGcj ?? _picked;
    if (ref == null || list.isEmpty) return list;
    final rows = [
      for (final t in list) (t: t, d: _nearestTrackMeters(t, ref)),
    ]..sort((a, b) => a.d.compareTo(b.d));
    return [
      for (final e in rows)
        NearbyTrack(
          id: e.t.id,
          title: e.t.title,
          distanceKm: e.t.distanceKm,
          distanceFromPointKm: e.d.isFinite ? e.d / 1000 : null,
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
    final pts = [for (final t in _latPaths) for (final seg in t) ...seg];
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
      if (d != null && d.segments.isNotEmpty) items.add(_nearbyFromDetail(s, d));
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
    setState(() {
      _loadingMore = true;
      _loadMoreError = null;
    });
    if (!await NativeBridge.isNetworkAvailable()) {
      if (!mounted) return;
      setState(() {
        _loadingMore = false;
        _loadMoreError = const ApiErrorInfo(ApiErrorKind.network, '山里没信号，加载更多需要联网');
      });
      return;
    }
    final engine = EngineScope.of(context);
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
        _nearbyItems = _sortByDistance([..._nearbyItems, ...fresh], origin: picked);
        _page = next;
        _hasMore = outcome.hasMore;
        // 只更新浏览数据，收藏图层保持叠加不受影响
        _syncCombined();
      } else {
        _hasMore = false;
      }
    });
    if (fresh.isNotEmpty) {
      unawaited(NearbyCache.save(picked.latitude, picked.longitude, _nearbyItems, _hasMore));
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
              strokeWidth: 2.6,
              color: (colors != null && i < colors.length ? colors[i] : AppColors.tint)
                  .withValues(alpha: 0.82),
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
            strokeWidth: 5.5,
            color: AppColors.accent,
            borderStrokeWidth: 1.5,
            borderColor: Colors.white.withValues(alpha: 0.9),
          ),
      ],
    );
  }

  List<({double minLat, double maxLat, double minLng, double maxLng})> _computeBounds(
    List<List<List<LatLng>>> paths,
  ) {
    final out = <({double minLat, double maxLat, double minLng, double maxLng})>[];
    for (final track in paths) {
      var minLat = 90.0, maxLat = -90.0, minLng = 180.0, maxLng = -180.0;
      for (final seg in track) {
        for (final p in seg) {
          if (p.latitude < minLat) minLat = p.latitude;
          if (p.latitude > maxLat) maxLat = p.latitude;
          if (p.longitude < minLng) minLng = p.longitude;
          if (p.longitude > maxLng) maxLng = p.longitude;
        }
      }
      out.add((minLat: minLat, maxLat: maxLat, minLng: minLng, maxLng: maxLng));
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
    // 列表滚动到选中项
    final sc = _sheetScroll;
    if (sc != null && sc.hasClients) {
      const itemExtent = 92.0;
      sc.animateTo(
        (index * itemExtent).clamp(0.0, sc.position.maxScrollExtent),
        duration: AppMotion.normal,
        curve: AppMotion.easeOut,
      );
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
    final cosLat = math.cos(tap.latitude * math.pi / 180).clamp(0.2, 1.0).toDouble();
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
      _sheetController.animateTo(0.62, duration: AppMotion.normal, curve: AppMotion.easeOut);
    }
  }

  void _collapseSheet() {
    if (_sheetController.isAttached) {
      _sheetController.animateTo(0.32, duration: AppMotion.normal, curve: AppMotion.easeOut);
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
        .push(CupertinoPageRoute<void>(builder: (_) => TrackDetailPage(summary: summary)))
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
    return Scaffold(
      backgroundColor: AppColors.background,
      body: Stack(
        children: [
          FlutterMap(
            mapController: _map,
            options: _mapOptions,
            children: [
              _tileLayer,
              _basePolylineLayer ?? const PolylineLayer<Object>(polylines: []),
              _highlightLayer,
              // 查询点 / 我的位置标记：只监听定位变化，不重建地图图层与列表
              ValueListenableBuilder<LatLng?>(
                valueListenable: _myGcjNotifier,
                builder: (_, me, __) {
                  final picked = _picked;
                  // 查询点就是我的位置（蓝点）时不再叠加橙色标记
                  final pickedIsMe =
                      picked != null && me != null && _metersBetween(picked, me) < 25;
                  return MarkerLayer(markers: [
                    if (picked != null && !pickedIsMe)
                      Marker(
                        point: picked,
                        width: 30,
                        height: 30,
                        child: Container(
                          decoration: BoxDecoration(
                            color: AppColors.accent,
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white, width: 2.5),
                            boxShadow: const [
                              BoxShadow(color: Color(0x44000000), blurRadius: 6, offset: Offset(0, 2)),
                            ],
                          ),
                          child: const Icon(AppIcons.location, size: 14, color: Colors.white),
                        ),
                      ),
                    if (me != null)
                      Marker(
                        point: me,
                        width: 36,
                        height: 36,
                        child: const _MyLocationBadge(),
                      ),
                  ]);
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
                      if (Navigator.of(context).canPop()) Navigator.of(context).pop();
                    },
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: GlassSurface(
                      borderRadius: BorderRadius.circular(22),
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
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
                              : _items.isNotEmpty
                                  ? '已加载 ${_items.length} 条轨迹'
                                  : '点地图查看附近轨迹',
                          key: ValueKey(_picked?.toString() ?? 'hint'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                            color: AppColors.textMain,
                          ),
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
                    iconColor: AppColors.textMain,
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
          if (_offlineNotice)
            Positioned(
              left: 12,
              right: 12,
              bottom: _items.isNotEmpty
                  ? MediaQuery.sizeOf(context).height * 0.32 + 14
                  : 24 + MediaQuery.paddingOf(context).bottom,
              child: Center(
                child: GlassSurface(
                  borderRadius: BorderRadius.circular(22),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(AppIcons.wifiOff, size: 14, color: AppColors.forest),
                      SizedBox(width: 6),
                      Text(
                        '无网络 · 显示上次缓存的轨迹',
                        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500, color: AppColors.forest),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          if (_loading)
            Positioned(
              left: 0,
              right: 0,
              bottom: 28 + MediaQuery.paddingOf(context).bottom,
              child: Center(
                child: GlassSurface(
                  borderRadius: BorderRadius.circular(22),
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AlpineLoader(size: 20),
                      SizedBox(width: 9),
                      Text(
                        '正在寻找附近轨迹…',
                        style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
                      ),
                    ],
                  ),
                ),
              ),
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
                          ? AppColors.tint
                          : AppColors.danger,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _error!.message,
                        style: const TextStyle(fontSize: 14, color: AppColors.textMain),
                      ),
                    ),
                    const SizedBox(width: 6),
                    if (_error!.kind == ApiErrorKind.needLogin)
                      TextButton(
                        onPressed: _login,
                        child: const Text('去登录', style: TextStyle(fontSize: 15)),
                      )
                    else
                      TextButton(
                        onPressed: _picked == null ? null : _retry,
                        child: const Text('重试', style: TextStyle(fontSize: 15)),
                      ),
                  ],
                ),
              ),
            ),
          if (!_loading && _error == null && _picked != null && _items.isEmpty)
            Positioned(
              left: 16,
              right: 16,
              bottom: 28 + MediaQuery.paddingOf(context).bottom,
              child: Center(
                child: GlassSurface(
                  borderRadius: BorderRadius.circular(22),
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                  child: const Text(
                    '这一带还没收录轨迹，换个位置试试',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
                  ),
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
                  selectedId: _selected >= 0 && _selected < _items.length
                      ? _items[_selected].id
                      : null,
                  hasMore: _activeTab == _LayerTab.nearby && _hasMore,
                  loadingMore: _loadingMore,
                  loadMoreError: _loadMoreError,
                  onSelect: _selectFromTab,
                  onOpen: (item) => _openDetail(item),
                  onToggle: _toggleSheet,
                  onLoadMore: _loadMore,
                );
              },
            ),
          // 右下角叠加按钮：无网也能加载我的收藏到路网页
          Positioned(
            right: 12,
            bottom: _items.isNotEmpty
                ? MediaQuery.sizeOf(context).height * 0.32 + 14
                : 24 + MediaQuery.paddingOf(context).bottom,
            child: _LocalMapButton(
              icon: AppIcons.favorite,
              label: '我的收藏',
              active: _favActive,
              loading: _favLoading,
              onTap: _toggleFavorites,
            ),
          ),
        ],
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
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: AppColors.textMain,
            ),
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
    final color = active ? AppColors.tint : AppColors.textMain;
    return AppPressable(
      onTap: loading ? null : onTap,
      borderRadius: BorderRadius.circular(18),
      semanticLabel: label,
      child: GlassSurface(
        borderRadius: BorderRadius.circular(22),
        padding: const EdgeInsets.all(11),
        child: SizedBox(
          width: 22,
          height: 22,
          child: Center(
            child: loading
                ? const AlpineLoader(size: 18)
                : Icon(icon, size: 22, color: color),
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
              boxShadow: const [
                BoxShadow(color: Color(0x55000000), blurRadius: 4, offset: Offset(0, 1)),
              ],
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
  final ValueChanged<int> onSelect;
  final ValueChanged<NearbyTrack> onOpen;
  final VoidCallback onToggle;
  final VoidCallback onLoadMore;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(AppRadius.sheet)),
        border: const Border(top: BorderSide(color: AppColors.lineSoft, width: 1)),
        boxShadow: const [
          BoxShadow(color: Color(0x1A0A3F31), blurRadius: 22, offset: Offset(0, -4)),
        ],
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
                    color: AppColors.textTertiary.withValues(alpha: 0.55),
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
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textMain,
                  ),
                ),
                const Spacer(),
                AnimatedSwitcher(
                  duration: AppMotion.fast,
                  switchInCurve: AppMotion.easeOut,
                  switchOutCurve: Curves.easeIn,
                  child: Text(
                    '共${items.length}条轨迹',
                    key: ValueKey(items.length),
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w400,
                      color: AppColors.textSub,
                    ),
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
                      color: AppColors.tint,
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
                ? const Center(
                    child: Text(
                      '这个图层还没有轨迹',
                      style: TextStyle(fontSize: 13, color: AppColors.textSub),
                    ),
                  )
                : ListView.separated(
              controller: scrollController,
              physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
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
                  if (!hasMore) return const SizedBox(height: 4);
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
                                    style: const TextStyle(fontSize: 12.5, color: AppColors.danger),
                                  ),
                                  const SizedBox(height: 2),
                                ],
                                if (loadMoreError == null || loadMoreError!.canRetry)
                                  TextButton(
                                    onPressed: onLoadMore,
                                    child: Text(
                                      loadMoreError != null ? '重试' : '加载更多',
                                      style: const TextStyle(fontSize: 15),
                                    ),
                                  ),
                              ],
                            ),
                    ),
                  );
                }
                final item = items[i];
                return FadeSlideIn(
                  key: ValueKey('n-${item.id}'),
                  delay: i < 6 ? Duration(milliseconds: 45 * i) : Duration.zero,
                  offset: 10,
                  child: _NearbyRow(
                    item: item,
                    selected: item.id == selectedId,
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
    final fg = active ? Colors.white : color;
    return AppPressable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      pressedScale: 0.94,
      semanticLabel: label,
      child: AnimatedContainer(
        duration: AppMotion.fast,
        curve: AppMotion.easeOut,
        padding: EdgeInsets.fromLTRB(8, 4, onClose == null ? 8 : 4, 4),
        decoration: BoxDecoration(
          color: active ? color : color.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: active ? color : color.withValues(alpha: 0.28),
            width: 1,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 12, color: fg),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                color: fg,
                height: 1.1,
              ),
            ),
            if (onClose != null) ...[
              const SizedBox(width: 2),
              AppPressable(
                onTap: onClose,
                borderRadius: BorderRadius.circular(8),
                semanticLabel: '取消附近图层',
                child: Padding(
                  padding: const EdgeInsets.all(2),
                  child: Icon(AppIcons.close, size: 11, color: fg),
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
    required this.onTap,
    required this.onOpen,
  });

  final NearbyTrack item;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final distance = item.distanceKm == null ? '--' : formatKm(item.distanceKm!);
    final date = (item.publishDate?.isNotEmpty ?? false) ? item.publishDate! : '--';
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
          color: selected ? AppColors.tint.withValues(alpha: 0.08) : Colors.transparent,
          borderRadius: BorderRadius.circular(AppRadius.control),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textMain,
                      height: 1.3,
                      letterSpacing: -0.1,
                    ),
                  ),
                  const SizedBox(height: 6),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _NearbyStat(
                          icon: AppIcons.route,
                          value: distance,
                          emphasized: true,
                        ),
                        const SizedBox(width: 12),
                        _NearbyStat(icon: AppIcons.date, value: date),
                        const SizedBox(width: 12),
                        if (item.distanceFromPointKm != null)
                          _NearbyStat(
                            icon: AppIcons.myLocation,
                            value: '距此点 ${formatKm(item.distanceFromPointKm!)}',
                          )
                        else
                          _NearbyStat(
                            icon: AppIcons.downloads,
                            value: formatCount(item.downloads),
                          ),
                      ],
                    ),
                  ),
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
                      color: selected ? AppColors.tint : AppColors.fill,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      AppIcons.forward,
                      size: 16,
                      color: selected ? Colors.white : AppColors.textSub,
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
    this.emphasized = false,
  });

  final IconData icon;
  final String value;
  final bool emphasized;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 13, color: emphasized ? AppColors.tint : AppColors.moss),
        const SizedBox(width: 3),
        Text(
          value,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: emphasized ? FontWeight.w600 : FontWeight.w400,
            color: emphasized ? AppColors.tint : AppColors.textSub,
            height: 1.2,
          ),
        ),
      ],
    );
  }
}
