part of '../track_detail_page.dart';

/// 徒步详情页：默认展示整条轨迹全景；检测到人在轨迹中（已开始徒步）时自动放大锁定当前位置；
/// 离线读取已缓存瓦片秒开，查看期间保持屏幕常亮。
class _FullMapPage extends StatefulWidget {
  const _FullMapPage({
    required this.href,
    required this.title,
    required this.polylines,
    required this.markers,
    required this.points,
    required this.bounds,
  });

  final String href;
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

/// 徒步详情页路段配色：已走暖灰、选中日出橙（文字用加深版保证对比度 ≥4.5:1）。
const Color _kWalkedColor = AppColors.trackWalked;
const Color _kPickColor = AppColors.sunrise;
const Color _kPickTextColor = AppColors.sunriseInk;

/// 警示态（偏离 / 定位过期 / 撤回高亮）统一配色。
const Color _kOffColor = AppColors.offRoute;
const Color _kOffBg = AppColors.offRouteSoft;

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

  _LiveFix copyWith({DateTime? fixAt, double? accuracy, bool? stale}) =>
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

class _FullMapPageState extends State<_FullMapPage>
    with WidgetsBindingObserver {
  final MapController _map = MapController();
  late List<TileLayer> _baseLayers = buildBaseMapLayers(
    MapLayerPrefs.base.value,
    onError: _onTileError,
  );
  TileLayer? _hillshadeLayer;
  // 长按取点与测距：_pickPoint 兼作取点标记与测距起点 A
  LatLng? _pickPoint;
  bool _measuring = false;
  LatLng? _measureEnd;
  final LocationService _location = LocationService();
  StreamSubscription<MyLocation>? _posSub;
  StreamSubscription<double>? _compassSub;

  final ValueNotifier<_LiveFix> _live = ValueNotifier<_LiveFix>(
    const _LiveFix(),
  );
  // 方向单独通知：罗盘高频更新时只重绘箭头与方向文字，不重算轨迹线
  final ValueNotifier<double?> _heading = ValueNotifier<double?>(null);
  // 信息面板时效文字与预计到达时间的轻量时钟（5 秒一跳，不触发地图图层重建）
  final ValueNotifier<int> _clockTick = ValueNotifier<int>(0);
  // 地图手势期间临时关闭面板背景模糊
  final ValueNotifier<bool> _gestureMoving = ValueNotifier<bool>(false);
  // 底部比例尺读数与线宽
  final ValueNotifier<({String label, double width})> _scale =
      ValueNotifier<({String label, double width})>((label: '', width: 0));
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
  final TurnHintCache _turnHints = TurnHintCache();
  // 沿途标注点打卡：页面内实时更新，同时持久化以便中断后继续
  late final List<({int index, double along})> _routeMarkers =
      routeMarkersAlongTrack(widget.points, widget.markers);
  final Set<int> _checkedMarkers = <int>{};
  DateTime? _lastSessionSaveAt;
  bool _sessionCompleted = false;
  // 语音播报开关：默认关闭，记住上次选择；公里基线/终点只播一次
  static const String _voicePrefKey = 'rb.map.voice';
  bool _voiceOn = false;
  int? _lastKm;
  bool _arrivedSpoken = false;
  // 是否处于“人已在轨迹中”状态：默认全景，检测到进入轨迹（已出发）自动放大到当前位置并持续跟随
  bool _inTrack = false;
  static const double _followZoom = 16.5;
  // 距轨迹 3 km 内才展示“撤回/继续”等轨迹相关决策信息
  static const double _nearTrackMeters = 3000;

  // 定位状态：重新定位中 / 失败原因
  final LocationAttempt _locAttempt = LocationAttempt();
  bool get _locating => _locAttempt.locating;
  String? get _locErr => _locAttempt.error;
  DateTime? _lastAutoRetry;
  Timer? _locatingTimeout;
  Timer? _oneShotFallback;
  static const Duration _locateTimeout = Duration(seconds: 10);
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
  // 当前帧索引单独用 notifier：播放时只重绘雷达瓦片与时间轴面板，不重建整页
  final ValueNotifier<int> _radarIndex = ValueNotifier<int>(0);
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

  // 公里牌开关：默认关闭；开启后在轨迹上按 1 km 步进标出具体里程，低倍自动加大步进防重叠
  bool _kmOn = false;
  late final double _trackTotalMeters;
  late final bool _kmAvailable;
  MarkerLayer _kmMarkerLayer = const MarkerLayer(markers: []);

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
    backgroundColor: AppColors.paper,
    interactionOptions: const InteractionOptions(
      flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
    ),
    onMapReady: () {
      _mapReady = true;
      _applyInitialView();
      _updateScaleFromCamera();
      _refreshContours(showLoading: true);
    },
    onTap: (_, point) => _onMapTap(point),
    onLongPress: (_, point) => _onMapLongPress(point),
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
    _hillshadeLayer = _buildHillshadeLayer();
    MapLayerPrefs.base.addListener(_syncMapLayers);
    MapLayerPrefs.hillshade.addListener(_syncMapLayers);
    MapLayerPrefs.markerKinds.addListener(_syncMarkerFilter);
    _basePolylineLayer = PolylineLayer(
      simplificationTolerance: 0.45,
      polylines: widget.polylines,
    );
    _markerZoomBucket = 13 * 2;
    _baseMarkerLayer = MarkerLayer(markers: _buildBaseMarkers(13));
    _trackTotalMeters = trackDistanceMeters(widget.points);
    _kmAvailable = widget.points.length > 1 && _trackTotalMeters >= 1000;
    NativeBridge.setKeepScreenOn(true);
    // 定位只在这里实时开始：进入页面获取当前定位并持续跟随，不读取/保存历史位置
    _prepareProfile();
    unawaited(_restoreHikeSession());
    _startLocation();
    _startCompass();
    unawaited(_restoreProfilePref());
    unawaited(_restoreVoicePref());
    unawaited(_checkNetwork());
    unawaited(_loadWeather());
    // 时效文字/预计到达时间每 5 秒刷新（只通知信息面板）；前台断点时自动重试定位
    _clockTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (!mounted) return;
      if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed)
        return;
      _clockTick.value++;
      final v = _live.value;
      if (v.me == null) return;
      final staleNow = isFixStale(v.fixAt, DateTime.now());
      if (staleNow != v.stale) _live.value = v.copyWith(stale: staleNow);
      if (staleNow && !_locating) {
        final last = _lastAutoRetry;
        if (last == null ||
            DateTime.now().difference(last) >= const Duration(seconds: 30)) {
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
      _saveHikeSession();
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
      _hillshadeLayer = _buildHillshadeLayer();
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
    final cached = await WeatherService.instance.peek(
      at.latitude,
      at.longitude,
    );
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

  Future<void> _restoreVoicePref() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final on = prefs.getBool(_voicePrefKey);
      if (!mounted || on == null || on == _voiceOn) return;
      setState(() => _voiceOn = on);
    } catch (_) {}
  }

  Future<void> _saveVoicePref(bool on) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_voicePrefKey, on);
    } catch (_) {}
  }

  void _toggleVoice() {
    AppHaptics.selection();
    final next = !_voiceOn;
    setState(() => _voiceOn = next);
    unawaited(_saveVoicePref(next));
    if (next) {
      unawaited(NativeBridge.speak('语音播报已开启'));
    } else {
      unawaited(NativeBridge.stopSpeak());
    }
  }

  /// 只在语音开关打开时播报。
  void _speak(String text) {
    if (!_voiceOn) return;
    unawaited(NativeBridge.speak(text));
  }

  void _toggleKm() {
    if (!_kmAvailable) return;
    AppHaptics.selection();
    setState(() {
      _kmOn = !_kmOn;
      _kmMarkerLayer = _buildKmMarkerLayer(_markerZoomBucket / 2);
    });
  }

  /// 下方海拔剖面点选/拖动：同步把轨迹游标移到对应距离的轨迹点上。
  void _setProfileSel(double d) {
    if (_profileSelDist == d || widget.points.length < 2) return;
    final p = pointAtDistance(points: widget.points, distance: d);
    setState(() {
      _profileSelDist = d;
      _profileSelLayer = MarkerLayer(
        markers: [
          Marker(
            point: LatLng(p.lat, p.lng),
            width: 30,
            height: 36,
            // 针尖对准轨迹点（组件整体在点上方）
            alignment: Alignment.topCenter,
            child: const _TrackPointer(),
          ),
        ],
      );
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
      if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed)
        return;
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
          _radarIndex.value = 0;
        });
        if (autoPlay) _startRadarPlay(fromNow: true);
      }
      final fresh = await RadarService.instance.load(force: force);
      if (!mounted || fresh == null) return;
      if (identical(_radar, fresh)) return;
      final prevFrames = _radarFrames;
      final prevFrame = prevFrames.isEmpty
          ? null
          : prevFrames[_radarIndex.value.clamp(0, prevFrames.length - 1)];
      setState(() {
        _radar = fresh;
        // 定时刷新后按时间对齐到同一时刻附近，不打断正在播放的动画
        final vf = _radarFrames;
        _radarIndex.value = prevFrame == null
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
      _radarIndex.value = 0;
    } else if (_radarIndex.value >= _radarFrames.length - 1) {
      _radarIndex.value = 0;
    }
    if (_radarPlaying) return;
    setState(() => _radarPlaying = true);
    _radarPlayTimer?.cancel();
    _radarPlayTimer = Timer.periodic(const Duration(milliseconds: 1100), (_) {
      if (!mounted) return;
      final n = _radarFrames.length;
      if (n < 2) return;
      _radarIndex.value = nextRadarIndex(_radarIndex.value, n);
    });
  }

  /// 播放推进：播到最后一帧后回到第一帧（“现在”）循环。
  static int nextRadarIndex(int cur, int total) =>
      cur + 1 >= total ? 0 : cur + 1;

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
    _radarIndex.value = value.round().clamp(0, f.length - 1);
  }

  void _scheduleContours() {
    _contourDebounce?.cancel();
    _contourDebounce = Timer(const Duration(milliseconds: 550), () {
      if (mounted) _refreshContours();
    });
  }

  static int _contourBucketFor(double zoom) => zoom >= 16
      ? 4
      : (zoom >= 14.5 ? 3 : (zoom >= 12.5 ? 2 : (zoom >= 11 ? 1 : 0)));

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
    try {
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
          identical(res.lines, _lastContourLines) &&
          bucket == _contourLabelBucket;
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
            color: line.isIndex
                ? AppColors.contourIndex
                : AppColors.contourLine,
          ),
      ];
      setState(() {
        _contourLoading = false;
        _contourFailed = false;
        _contourLayer = PolylineLayer(polylines: polylines);
        _contourLabels = _buildContourLabels(res.lines, zoom, bounds);
        _contourLabelMax = _contourLabelCapFor(zoom);
      });
    } catch (_) {
      if (!mounted || seq != _contourSeq) return;
      _lastContourLines = null;
      _contourCovered = null;
      setState(() {
        _contourLoading = false;
        _contourFailed = true;
        _contourLayer = const PolylineLayer(polylines: []);
        _contourLabels = const [];
        _contourLabelMax = 0;
      });
    }
  }

  /// 屏幕上最多保留的等高线数字个数：只标计曲线，宁少勿乱。
  static int _contourLabelCapFor(double zoom) =>
      zoom >= 16 ? 12 : (zoom >= 14.5 ? 8 : (zoom >= 12.5 ? 4 : 0));

  /// 沿计曲线按较大间距生成海拔数字候选；实际显示数量与避让在 [_ContourLabelLayer] 处理。
  List<_ContourLabel> _buildContourLabels(
    List<ContourLine> lines,
    double zoom,
    LatLngBounds bounds,
  ) {
    if (zoom < 12.5) return const [];
    final dense = zoom >= 16;
    final spacing = dense
        ? 220.0 * metersPerPixel(bounds.center.latitude, zoom)
        : (zoom >= 14.5 ? 520.0 : 900.0);
    final cap = dense ? 60 : 24;
    final out = <_ContourLabel>[];
    for (final line in lines) {
      if (!line.isIndex) continue;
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
        final t = seg > 0
            ? ((target - cum[idx - 1]) / seg).clamp(0.0, 1.0)
            : 0.0;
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
        out.add(
          _ContourLabel(
            point: LatLng(lat, lng),
            text: '${line.elevation}',
            angle: ang,
            isIndex: line.isIndex,
          ),
        );
      }
    }
    return out;
  }

  MarkerLayer _buildBaseMarkerLayer(double zoom) =>
      MarkerLayer(markers: _buildBaseMarkers(zoom));

  List<Marker> _buildBaseMarkers(double zoom) {
    final points = widget.points;
    final start = points.isNotEmpty
        ? LatLng(points.first.lat, points.first.lng)
        : null;
    final end = points.isNotEmpty
        ? LatLng(points.last.lat, points.last.lng)
        : null;
    final mpp = metersPerPixel(
      widget.bounds.center.latitude,
      zoom.clamp(3.0, 20.0),
    );
    // 各缩放级别都展示标注点，只按屏幕间距抽稀，并遵守分类筛选
    final filtered = filterMarkersByKinds(
      widget.markers,
      MapLayerPrefs.markerKinds.value,
    );
    final shown = thinMarkers(filtered, 28 * mpp);
    return <Marker>[
      for (final m in shown) _buildMarkerPin(m),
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

  static String _markerName(TrackMarker m) {
    final n = m.name.trim();
    return n.isEmpty ? '标注点' : n;
  }

  /// 标注点图钉：未到为分类图标浅底徽标，打卡后为森林绿圆底白勾。
  Marker _buildMarkerPin(TrackMarker m) {
    final idx = widget.markers.indexWhere((x) => identical(x, m));
    final checked = idx >= 0 && _checkedMarkers.contains(idx);
    return Marker(
      point: LatLng(m.lat, m.lng),
      width: 34,
      height: 34,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _showMarkerDetailSheet(context, m),
        child: Center(
          child: checked
              ? Container(
                  width: 18,
                  height: 18,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: AppColors.forest,
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white, width: 2),
                    boxShadow: AppShadows.tiny,
                  ),
                  child: const Icon(
                    AppIcons.checkMark,
                    size: 11,
                    color: Colors.white,
                  ),
                )
              : _MarkerKindBadge(kind: markerKindOf(m)),
        ),
      ),
    );
  }

  /// 恢复上次中断的徒步进度（打卡与脚印），过期或轨迹不匹配则忽略。
  Future<void> _restoreHikeSession() async {
    if (widget.href.isEmpty) return;
    final s = await HikeSessionStore.read(widget.href);
    if (!mounted || s == null) return;
    final validIds = {for (final r in _routeMarkers) r.index};
    final restored = s.checkedMarkers.where(validIds.contains).toSet();
    final crumbs = <LatLng>[];
    LatLng? last;
    for (final c in s.breadcrumbs) {
      final p = LatLng(c[0], c[1]);
      if (last != null && _metersBetween(last, p) > 300) crumbs.clear();
      crumbs.add(p);
      last = p;
    }
    if (restored.isEmpty && crumbs.length < 2) return;
    setState(() {
      _checkedMarkers
        ..clear()
        ..addAll(restored);
      _breadcrumbs
        ..clear()
        ..addAll(crumbs);
      if (s.lastKm != null) _lastKm = s.lastKm;
      if (_checkedMarkers.isNotEmpty) {
        _baseMarkerLayer = _buildBaseMarkerLayer(_markerZoomBucket / 2);
      }
    });
    _lastSessionSaveAt = DateTime.now();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final parts = <String>[];
      if (restored.isNotEmpty) parts.add('打卡 ${restored.length} 处');
      if (crumbs.length >= 2) {
        var meters = 0.0;
        for (var i = 1; i < crumbs.length; i++) {
          meters += _metersBetween(crumbs[i - 1], crumbs[i]);
        }
        final km = meters / 1000;
        parts.add(
          '脚印 ${km >= 10 ? km.toStringAsFixed(0) : km.toStringAsFixed(1)} km',
        );
      }
      showIosToast(context, '已恢复上次进度：${parts.join(' · ')}');
    });
  }

  void _saveHikeSession({bool throttle = false}) {
    if (_sessionCompleted || widget.href.isEmpty) return;
    if (_checkedMarkers.isEmpty && _breadcrumbs.length < 2) return;
    final now = DateTime.now();
    if (throttle &&
        _lastSessionSaveAt != null &&
        now.difference(_lastSessionSaveAt!) < const Duration(seconds: 45)) {
      return;
    }
    _lastSessionSaveAt = now;
    unawaited(
      HikeSessionStore.save(
        widget.href,
        checkedMarkers: _checkedMarkers.toList(),
        breadcrumbs: [
          for (final p in _breadcrumbs) [p.latitude, p.longitude],
        ],
        lastKm: _lastKm,
      ),
    );
  }

  /// 定位落在贴身轨迹上且新鲜时，判定经过/到达了哪些沿途标注点。
  void _checkinMarkers(TrackProjection proj, double? prevAlong) {
    if (_routeMarkers.isEmpty) return;
    final newly = newlyPassedMarkers(
      _routeMarkers,
      _checkedMarkers,
      proj.distanceFromStart,
      prevAlong: prevAlong,
    );
    if (newly.isEmpty) return;
    _checkedMarkers.addAll(newly);
    final name = _markerName(widget.markers[newly.last]);
    AppHaptics.success();
    _speak(
      newly.length == 1
          ? markerArrivalSpeech(name)
          : '已到达 ${newly.length} 个标注点',
    );
    if (!mounted) return;
    setState(() {
      _baseMarkerLayer = _buildBaseMarkerLayer(_markerZoomBucket / 2);
    });
    _saveHikeSession();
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
        _kmMarkerLayer = _buildKmMarkerLayer(b / 2);
      });
    });
  }

  /// 公里牌：从 1 km 起按缩放后的步进落在轨迹点上；低倍抽稀到屏幕间距 ≥56px，
  /// 起终点徽标 20px 内让位，避免压住「起 / 终」。
  MarkerLayer _buildKmMarkerLayer(double zoom) {
    if (!_kmOn || !_kmAvailable) return const MarkerLayer(markers: []);
    final pts = widget.points;
    final total = _trackTotalMeters;
    final center = widget.bounds.center;
    final mpp = metersPerPixel(center.latitude, zoom);
    if (pts.length < 2 || total < 1000 || !mpp.isFinite || mpp <= 0) {
      return const MarkerLayer(markers: []);
    }
    final pxPerKm = 1000 / mpp;
    final stepKm = math.max(1, (56 / pxPerKm).ceil());
    final clearMeters = 20 * mpp;
    final start = LatLng(pts.first.lat, pts.first.lng);
    final end = LatLng(pts.last.lat, pts.last.lng);
    final markers = <Marker>[];
    for (var km = stepKm; km * 1000.0 < total; km += stepKm) {
      final ll = pointAtDistance(points: pts, distance: km * 1000.0);
      final point = LatLng(ll.lat, ll.lng);
      if (_metersBetween(point, start) < clearMeters ||
          _metersBetween(point, end) < clearMeters) {
        continue;
      }
      markers.add(
        Marker(
          point: point,
          width: 48,
          height: 24,
          child: IgnorePointer(
            child: Center(child: _KmBadge(km: km)),
          ),
        ),
      );
    }
    return MarkerLayer(markers: markers);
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

  bool _hasFreshFix() {
    final v = _live.value;
    return v.me != null && !isFixStale(v.fixAt, DateTime.now());
  }

  void _cancelLocateTimers() {
    _locatingTimeout?.cancel();
    _locatingTimeout = null;
    _oneShotFallback?.cancel();
    _oneShotFallback = null;
  }

  /// 取一次实时定位并持续跟随（进入页面、回到前台、手动重试都调用）。
  /// 顺序刻意是「权限 → 订阅持续定位 → 单点兜底」：GPS 首个点直接上图，
  /// 不再像以前那样先等一次可能超时 12 秒的 getCurrentPosition。
  /// [silent] 为自动重试：不再弹权限申请，失败也不打断用户。
  Future<void> _refreshLocation({bool silent = false}) async {
    final gen = _locAttempt.start(silent: silent);
    if (gen == null) return;
    if (mounted) setState(() {});

    // 进程内/系统缓存位置先点亮地图，不阻塞后面
    if (_live.value.me == null) unawaited(_primeFromLastKnown(gen));

    final perm = await _location.ensurePermission(ask: !silent);
    if (!mounted || !_locAttempt.isCurrent(gen)) return;
    if (!perm.ok) {
      setState(() {
        _locAttempt.permissionFailed(
          gen,
          perm.failure?.message,
          silent: silent,
          hasFix: _live.value.me != null,
        );
      });
      if (!silent) AppHaptics.warning();
      return;
    }

    _startWatching();
    unawaited(NativeBridge.setMapTracking(true));

    // 超过 10 秒仍拿不到新鲜定位就不再一直转圈，给出可重试的说明
    _cancelLocateTimers();
    _locatingTimeout = Timer(_locateTimeout, () {
      if (!mounted || !_locAttempt.isCurrent(gen)) return;
      setState(() {
        _locAttempt.timedOut(
          gen,
          '定位较慢：到开阔处或检查 GPS 后再试',
          currentFresh: _hasFreshFix(),
        );
      });
      if (!_locAttempt.locating) _cancelLocateTimers();
    });

    if (!_location.usesNativeStream) {
      // geolocator 弱信号兜底：持续定位迟迟不出点时，补一次单点
      unawaited(_oneShotFix(gen: gen));
    } else {
      // 原生流已同时订阅 GPS/网络/缓存；2.5 秒仍无新鲜定位再用单点兜底，避免重复请求
      _oneShotFallback = Timer(const Duration(milliseconds: 2500), () {
        _oneShotFallback = null;
        if (!mounted || !_locAttempt.isCurrent(gen) || !_locating) return;
        if (_hasFreshFix()) return;
        unawaited(_oneShotFix(gen: gen));
      });
    }
  }

  Future<void> _primeFromLastKnown(int gen) async {
    final last = await _location.lastKnown();
    if (!mounted ||
        last == null ||
        !_locAttempt.isCurrent(gen) ||
        _live.value.me != null) {
      return;
    }
    final fresh = !isFixStale(last.timestamp, DateTime.now());
    if (fresh) _cancelLocateTimers();
    _locAttempt.primeApplied(gen, fresh: fresh);
    setState(() {});
    _applyFix(last);
  }

  Future<void> _oneShotFix({required int gen}) async {
    final r = await _location.current(
      askPermission: false,
      timeLimit: const Duration(seconds: 6),
    );
    if (!mounted || !_locAttempt.isCurrent(gen)) return;
    final got = r.location;
    final freshNow = _hasFreshFix();
    if (got != null) {
      final v = _live.value;
      // 持续定位已经给了更新的点，就不要用单点结果覆盖
      if (v.me != null &&
          v.fixAt != null &&
          got.timestamp != null &&
          got.timestamp!.isBefore(v.fixAt!)) {
        if (freshNow) _cancelLocateTimers();
        setState(
          () => _locAttempt.oneShotSuperseded(gen, currentFresh: freshNow),
        );
        return;
      }
      _cancelLocateTimers();
      _locAttempt.fixArrived(gen);
      setState(() {});
      _applyFix(got);
      return;
    }
    _cancelLocateTimers();
    setState(() {
      _locAttempt.oneShotFailed(
        gen,
        r.failure?.message,
        currentFresh: freshNow,
      );
    });
  }

  /// 持续定位只订阅一次：首个新鲜点到达即刻清掉「定位中」并上图。
  /// 原生通道会先回显缓存点：缓存已过期时照常上图，但继续等待新点，不提前结束定位态。
  void _startWatching() {
    if (_posSub != null) return;
    _posSub = _location.watch().listen(
      (loc) {
        if (!mounted) return;
        final gen = _locAttempt.generation;
        final changed = _locating || _locErr != null;
        final settled = _locAttempt.settleOnFix(
          gen,
          fixAt: loc.timestamp,
          now: DateTime.now(),
        );
        if (settled) {
          _cancelLocateTimers();
          if (changed) setState(() {});
        }
        _applyFix(loc);
      },
      onError: (Object _) {
        if (!mounted) return;
        final gen = _locAttempt.generation;
        setState(() {
          _locAttempt.watchFailed(gen, '定位中断：请检查 GPS 是否开启、定位权限是否被收回');
        });
        _cancelLocateTimers();
      },
      cancelOnError: false,
    );
  }

  @override
  void dispose() {
    _saveHikeSession();
    WidgetsBinding.instance.removeObserver(this);
    MapLayerPrefs.base.removeListener(_syncMapLayers);
    MapLayerPrefs.hillshade.removeListener(_syncMapLayers);
    MapLayerPrefs.markerKinds.removeListener(_syncMarkerFilter);
    _contourDebounce?.cancel();
    _gestureTimer?.cancel();
    _clockTimer?.cancel();
    _locatingTimeout?.cancel();
    _oneShotFallback?.cancel();
    _radarPlayTimer?.cancel();
    _radarRefreshTimer?.cancel();
    final hadTracking = _posSub != null;
    _posSub?.cancel();
    _compassSub?.cancel();
    if (hadTracking) unawaited(NativeBridge.setMapTracking(false));
    unawaited(NativeBridge.stopSpeak());
    _live.dispose();
    _heading.dispose();
    _clockTick.dispose();
    _gestureMoving.dispose();
    _scale.dispose();
    _radarIndex.dispose();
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
      final advanced =
          v.fixAt == null ||
          fixAt.difference(v.fixAt!) >= const Duration(seconds: 1);
      if (advanced || stale != v.stale) {
        _live.value = v.copyWith(
          fixAt: fixAt,
          accuracy: loc.accuracy,
          stale: stale,
        );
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
    final prevAlong = v.proj?.distanceFromStart;
    if (proj != null && _offTrackGate.update(proj.offsetMeters, offThreshold)) {
      AppHaptics.error();
      _speak('已偏离轨迹，请回到轨迹上');
    }
    if (proj != null && near && !stale && proj.offsetMeters <= offThreshold) {
      final curAlong = proj.distanceFromStart;
      final key = _turnHints.alertKeyAt(widget.points, curAlong);
      if (key == null) {
        _turnAlertKey = null;
      } else if (key != _turnAlertKey) {
        _turnAlertKey = key;
        AppHaptics.medium();
        final hint = _turnHints.hintAt(widget.points, curAlong);
        if (hint != null) _speak(turnHintSpeech(hint));
      }
      _checkinMarkers(proj, prevAlong);
      final km = nextKmMilestone(_lastKm, curAlong);
      _lastKm ??= curAlong ~/ 1000;
      if (km != null) {
        _lastKm = km;
        _speak('已走 $km 公里');
      }
      if (!_arrivedSpoken && proj.distanceToEnd <= 30) {
        _arrivedSpoken = true;
        _sessionCompleted = true;
        unawaited(HikeSessionStore.clear(widget.href));
        AppHaptics.success();
        _speak('已到达终点');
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
        walkedPath = buildWalkedPath(
          _trackLatLngs,
          _cumDist,
          proj.distanceFromStart,
        );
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
        remainingPath = buildRemainingPath(
          _trackLatLngs,
          _cumDist,
          proj.distanceFromStart,
        );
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
    // 默认展示整条轨迹全景；检测到人在轨迹中（已出发）自动放大到当前位置并持续跟随；
    // 偏航时保持当前位置近景继续跟随，不把地图拉回全景，方便看清自己与最近轨迹点的位置。
    // 用户手动拖动/缩放或查看撤回/继续路线时暂停自动跟随，点“我的位置”恢复。
    final anchor = points.isNotEmpty
        ? LatLng(points.first.lat, points.first.lng)
        : widget.bounds.center;
    final threshold = inTrackThresholdMeters(loc.accuracy);
    final onTrack = proj != null
        ? proj.offsetMeters <= threshold
        : _metersBetween(gcj, anchor) <= threshold;
    final action = nextFollowAction(wasInTrack: _inTrack, nowOnTrack: onTrack);
    if (action == FollowAction.zoomToMe) {
      _inTrack = true;
      _userInteracted = false;
      if (_mapReady) _zoomToMe(gcj);
    }
    if (_inTrack && _mapReady && !_userInteracted) {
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
      retreatMinutes: conservativeMinutes(
        d,
        ra,
        speedKmh: PaceSettings.speedKmh,
      ),
      retreatBearing: bearingDegrees(
        me.latitude,
        me.longitude,
        start.latitude,
        start.longitude,
      ),
      continueDist: proj.distanceToEnd,
      continueAscent: ca,
      continueMinutes: conservativeMinutes(
        proj.distanceToEnd,
        ca,
        speedKmh: PaceSettings.speedKmh,
      ),
      continueBearing: bearingDegrees(
        me.latitude,
        me.longitude,
        end.latitude,
        end.longitude,
      ),
    );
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
          padding: EdgeInsets.fromLTRB(24, 148, 24, _bottomPanelInset),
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
    _zoomToMe(me);
    if (v.stale) unawaited(_refreshLocation());
  }

  void _refit() {
    if (widget.points.length < 2) return;
    AppHaptics.light();
    // 手动切到全景后暂停自动跟随，避免下一次定位又立刻拉回人所在位置
    _userInteracted = true;
    _fitOverview();
  }

  TileLayer? _buildHillshadeLayer() => MapLayerPrefs.hillshade.value
      ? buildHillshadeTileLayer(allowNetwork: !_offline)
      : null;

  void _syncMapLayers() {
    if (!mounted) return;
    setState(() {
      _baseLayers = buildBaseMapLayers(
        MapLayerPrefs.base.value,
        onError: _onTileError,
      );
      _hillshadeLayer = _buildHillshadeLayer();
    });
  }

  void _syncMarkerFilter() {
    if (!mounted) return;
    setState(() {
      _baseMarkerLayer = _buildBaseMarkerLayer(_markerZoomBucket / 2);
    });
  }

  /// 轻点地图：测距中选点（先 A 后 B，之后每次更新 B）。
  void _onMapTap(LatLng point) {
    if (!_measuring) return;
    AppHaptics.selection();
    setState(() {
      if (_pickPoint == null) {
        _pickPoint = point;
      } else {
        _measureEnd = point;
      }
    });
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
    final proj = widget.points.length >= 2
        ? projectToTrack(
            points: widget.points,
            myLat: point.latitude,
            myLng: point.longitude,
          )
        : null;
    final action = await _showPickPointSheet(
      context,
      gcj: point,
      projection: proj,
      trackTitle: widget.title,
    );
    if (!mounted) return;
    if (action == _PickAction.measure) {
      setState(() {
        _measuring = true;
        _measureEnd = null;
      });
    } else {
      setState(() => _pickPoint = null);
    }
  }

  void _beginMeasure() {
    AppHaptics.selection();
    _userInteracted = true;
    setState(() {
      _measuring = true;
      _pickPoint = null;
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

  Future<void> _openTools() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.18),
      builder: (_) => _MapToolsSheet(
        radarOn: _radarOn,
        radarLoading: _radarLoading,
        profileOn: _profileOn,
        profileAvailable: _profileSamples.length >= 2,
        kmOn: _kmOn,
        kmAvailable: _kmAvailable,
        voiceOn: _voiceOn,
        satelliteOn: MapLayerPrefs.base.value == BaseMapLayer.satellite,
        hillshadeOn: MapLayerPrefs.hillshade.value,
        onToggleRadar: _toggleRadar,
        onToggleProfile: _toggleProfile,
        onToggleKm: _toggleKm,
        onToggleVoice: _toggleVoice,
        onToggleSatellite: () {
          unawaited(
            MapLayerPrefs.setBase(
              MapLayerPrefs.base.value == BaseMapLayer.satellite
                  ? BaseMapLayer.standard
                  : BaseMapLayer.satellite,
            ),
          );
        },
        onToggleHillshade: () {
          unawaited(MapLayerPrefs.setHillshade(!MapLayerPrefs.hillshade.value));
        },
        onMeasure: _beginMeasure,
        onReturnBack: _startBacktracking,
        markerCounts: _markerKindCounts(widget.markers),
        onTerrain3d: _openTerrain3d,
      ),
    );
  }

  void _openTerrain3d() {
    AppHaptics.light();
    Navigator.of(context).push(
      PageRouteBuilder<void>(
        opaque: true,
        transitionDuration: const Duration(milliseconds: 260),
        reverseTransitionDuration: const Duration(milliseconds: 220),
        pageBuilder: (_, __, ___) =>
            _Terrain3DPage(title: widget.title, points: widget.points),
        transitionsBuilder: (_, animation, __, child) =>
            FadeTransition(opacity: animation, child: child),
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
    _saveHikeSession(throttle: true);
  }

  PolylineLayer _buildBreadcrumbLayer() => PolylineLayer(
    polylines: [
      if (_breadcrumbs.length >= 2)
        Polyline(
          points: List<LatLng>.of(_breadcrumbs),
          strokeWidth: 2.8,
          color: _kPickColor,
          strokeCap: StrokeCap.round,
          strokeJoin: StrokeJoin.round,
          pattern: StrokePattern.dashed(segments: const [8, 5]),
        ),
    ],
  );

  void _startBacktracking() {
    if (_breadcrumbs.length < 2) {
      showIosToast(context, '还没走出脚印，暂时不能原路返回');
      return;
    }
    AppHaptics.light();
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
        systemNavigationBarColor: AppColors.paper,
        systemNavigationBarIconBrightness: Brightness.dark,
      ),
      child: Scaffold(
        backgroundColor: AppColors.paper,
        body: Stack(
          children: [
            Positioned.fill(
              child: RepaintBoundary(
                child: FlutterMap(
                  mapController: _map,
                  options: _options,
                  children: [
                    ..._baseLayers,
                    if (_hillshadeLayer != null) _hillshadeLayer!,
                    // 降水雷达覆盖层：铺在底图之上、轨迹之下，不遮挡轨迹线与标记
                    if (_radarOn && _radar != null)
                      ValueListenableBuilder<int>(
                        valueListenable: _radarIndex,
                        builder: (_, idx, __) {
                          final frames = _radarFrames;
                          if (frames.isEmpty) return const SizedBox.shrink();
                          final frame = frames[idx.clamp(0, frames.length - 1)];
                          return Opacity(
                            opacity: 0.8,
                            child: TileLayer(
                              urlTemplate: _radar!.tileTemplate(frame),
                              userAgentPackageName: kTileUserAgent,
                              tileSize: 256,
                              maxNativeZoom: _radar!.nativeZoom,
                            ),
                          );
                        },
                      ),
                    _contourLayer,
                    _basePolylineLayer,
                    // 已走段与偏离虚线：只监听实时定位，不重建底图与主轨迹线
                    ListenableBuilder(
                      listenable: _live,
                      builder: (_, __) {
                        final fix = _live.value;
                        final me = fix.me;
                        final proj = fix.proj;
                        final walked = fix.walkedPath;
                        return PolylineLayer(
                          polylines: [
                            // 已走段用低饱和暖灰淡出，突出当前位置与前方未走段
                            if (walked != null && walked.length > 1)
                              Polyline(
                                points: walked,
                                strokeWidth: 3.2,
                                color: _kWalkedColor,
                                strokeCap: StrokeCap.round,
                                strokeJoin: StrokeJoin.round,
                              ),
                            // 偏离轨迹时：到轨迹最近点的连线
                            if (me != null &&
                                proj != null &&
                                proj.offsetMeters > 15 &&
                                proj.offsetMeters <= _nearTrackMeters)
                              Polyline(
                                points: [
                                  me,
                                  LatLng(proj.point.lat, proj.point.lng),
                                ],
                                strokeWidth: 2.4,
                                color: AppColors.sunrise,
                                pattern: StrokePattern.dashed(
                                  segments: const [6, 5],
                                ),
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
                        topInset: 138,
                        bottomInset: _bottomPanelInset + 6,
                      ),
                    _baseMarkerLayer,
                    if (_backtracking) _breadcrumbLayer,
                    // 未走轨迹上的方向箭头：低倍看全貌辨方向，近处只画当前位置前方
                    ListenableBuilder(
                      listenable: _live,
                      builder: (_, __) {
                        final fix = _live.value;
                        final p = fix.proj;
                        final near =
                            p != null &&
                            p.offsetMeters <= _nearTrackMeters &&
                            !fix.stale;
                        return _TrackDirectionLayer(
                          points: widget.points,
                          fromDist: near ? p.distanceFromStart : null,
                          topInset: 138,
                          bottomInset: _bottomPanelInset + 6,
                          avoidPoints: [
                            if (widget.points.isNotEmpty)
                              LatLng(
                                widget.points.first.lat,
                                widget.points.first.lng,
                              ),
                            if (widget.points.length > 1)
                              LatLng(
                                widget.points.last.lat,
                                widget.points.last.lng,
                              ),
                            for (final m in widget.markers)
                              LatLng(m.lat, m.lng),
                          ],
                        );
                      },
                    ),
                    _profileSelLayer,
                    _kmMarkerLayer,
                    ..._pickMeasureLayers(
                      anchor: _pickPoint,
                      end: _measureEnd,
                      measuring: _measuring,
                    ),
                    // 我的位置最后绘制，确保压在轨迹线与其他标记之上，一眼可见
                    ValueListenableBuilder<_LiveFix>(
                      valueListenable: _live,
                      builder: (_, fix, __) {
                        final me = fix.me;
                        if (me == null) return const MarkerLayer(markers: []);
                        return ValueListenableBuilder<double?>(
                          valueListenable: _heading,
                          builder: (_, headingDeg, __) => MarkerLayer(
                            markers: [
                              Marker(
                                point: me,
                                width: 56,
                                height: 56,
                                child: _LiveLocationBadge(
                                  headingDeg: headingDeg,
                                  stale: fix.stale,
                                ),
                              ),
                            ],
                          ),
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
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 10,
                              ),
                              blur: 12,
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      widget.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppText.nav.copyWith(
                                        color: AppColors.ink,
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
                        ]),
                        builder: (_, __) {
                          final fix = _live.value;
                          final meNow =
                              fix.me ??
                              (_breadcrumbs.isNotEmpty
                                  ? _breadcrumbs.last
                                  : null);
                          final backDist = (meNow != null && points.isNotEmpty)
                              ? _metersBetween(
                                  meNow,
                                  LatLng(points.first.lat, points.first.lng),
                                )
                              : null;
                          return Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (_measuring) ...[
                                _MeasureBar(
                                  start: _pickPoint,
                                  end: _measureEnd,
                                  onClose: _endMeasure,
                                ),
                                const SizedBox(height: 6),
                              ],
                              if (_tileError || _contourFailed) ...[
                                AppStateNotice(
                                  floating: true,
                                  tone: AppStateTone.warning,
                                  icon: AppIcons.wifiOff,
                                  title: _tileError && _contourFailed
                                      ? '底图与等高线未缓存 · 仅显示轨迹与定位'
                                      : (_tileError
                                            ? '底图未加载 · 仅显示轨迹与定位'
                                            : '等高线未缓存 · 仅显示轨迹'),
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
                                inTrack: _inTrack,
                                onRejoin: _rejoinTrack,
                                onRetry: () => unawaited(_refreshLocation()),
                                blur: _gestureMoving.value ? 0 : 12,
                                turnHints: _turnHints,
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
                                ValueListenableBuilder<int>(
                                  valueListenable: _radarIndex,
                                  builder: (_, idx, __) {
                                    final frames = _radarFrames;
                                    final frame = frames.isEmpty
                                        ? null
                                        : frames[idx.clamp(
                                            0,
                                            frames.length - 1,
                                          )];
                                    return _RadarPanel(
                                      compact: _showProfilePanel,
                                      collapsed: moving,
                                      timeline: _radar,
                                      frames: frames,
                                      frame: frame,
                                      index: idx,
                                      playing: _radarPlaying,
                                      loading: _radarLoading && _radar == null,
                                      advice: _weather?.advice(hours: 6) ?? '',
                                      onTogglePlay: _toggleRadarPlay,
                                      onSlide: _onRadarSlide,
                                      blur: moving ? 0 : 10,
                                    );
                                  },
                                ),
                              if (_showRadarPanel && _showProfilePanel)
                                const SizedBox(height: 8),
                              if (_showProfilePanel)
                                ValueListenableBuilder<_LiveFix>(
                                  valueListenable: _live,
                                  builder: (_, fix, __) {
                                    final p = fix.proj;
                                    final near =
                                        p != null &&
                                        p.offsetMeters <= _nearTrackMeters;
                                    // 距离量化到 0.1 m，避免同一点反复触发重绘
                                    final userDist = near
                                        ? (p.distanceFromStart * 10).round() /
                                              10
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
                      child: ValueListenableBuilder<bool>(
                        valueListenable: _gestureMoving,
                        builder: (_, moving, _) =>
                            ValueListenableBuilder<_LiveFix>(
                              valueListenable: _live,
                              builder: (_, fix, _) => GlassSurface(
                                borderRadius: BorderRadius.circular(22),
                                blur: moving ? 0 : 10,
                                padding: EdgeInsets.zero,
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    _MapDockButton(
                                      icon: AppIcons.layers,
                                      tooltip: '图层与工具',
                                      loading:
                                          _contourLoading ||
                                          (_radarOn &&
                                              _radarLoading &&
                                              _radar == null),
                                      onTap: _openTools,
                                    ),
                                    const _MapDockDivider(),
                                    _MapDockButton(
                                      icon: AppIcons.myLocation,
                                      tooltip: fix.me == null ? '开始定位' : '我的位置',
                                      onTap: _centerOnMe,
                                    ),
                                    if (points.length > 1) ...[
                                      const _MapDockDivider(),
                                      _MapDockButton(
                                        icon: AppIcons.fitTrack,
                                        tooltip: '适应轨迹',
                                        onTap: _refit,
                                      ),
                                    ],
                                  ],
                                ),
                              ),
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

/// 公里牌：贴在轨迹点上的小号纸色胶囊，字重与描边跟「起 / 终」徽标同一套语言。
class _KmBadge extends StatelessWidget {
  const _KmBadge({required this.km});

  final int km;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: AppColors.surface.withValues(alpha: 0.96),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(
          color: AppColors.forest.withValues(alpha: 0.45),
          width: 0.8,
        ),
      ),
      child: Text(
        '$km km',
        maxLines: 1,
        softWrap: false,
        // 地图标注固定像素，字号不低于全局下限 12
        textScaler: TextScaler.noScaling,
        style: AppText.captionStrong.copyWith(
          height: 1.15,
          color: AppColors.ink,
        ),
      ),
    );
  }
}
