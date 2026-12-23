import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/track_models.dart';
import '../services/auth_store.dart';
import '../services/bulu_data_source.dart';
import '../services/detail_cache.dart';
import '../services/engine_scope.dart';
import '../services/favorites_store.dart';
import '../services/local_track_import.dart';
import '../services/location_service.dart';
import '../services/native_bridge.dart';
import '../services/offline_manager.dart';
import '../services/search_cache.dart';
import '../services/session_store.dart';
import '../services/thumb_cache.dart';
import '../services/track_link_parser.dart';
import '../services/track_preview_cache.dart';
import '../services/update_service.dart';
import '../theme.dart';
import '../utils/error_sanitizer.dart';
import '../utils/track_filter.dart';
import '../widgets/alpine_decor.dart';
import '../widgets/alpine_motion.dart';
import '../widgets/api_error_view.dart';
import '../widgets/outdoor_icons.dart';
import '../widgets/outdoor_states.dart';
import '../widgets/track_card.dart';
import '../widgets/ui_kit.dart';
import '../widgets/weather_widgets.dart';
import 'cache_page.dart';
import 'favorites_page.dart';
import 'login_page.dart';
import 'nearby_map_page.dart';
import 'track_detail_page.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final TextEditingController _ctrl = TextEditingController();
  final FocusNode _focus = FocusNode();

  static const String _defaultKeyword = '徒步';

  bool _loading = false;
  bool _searched = false;
  ApiErrorInfo? _error;
  String _lastKeyword = '';
  List<TrackSummary> _items = const [];
  // 本地筛选/排序：仅作用于当前已加载列表，不改变底层分页数据
  TrackListFilter _filter = const TrackListFilter();
  final ScrollController _scroll = ScrollController();
  final ValueNotifier<bool> _showBackToTop = ValueNotifier<bool>(false);

  // 分页
  int _page = 1;
  bool _hasMore = false;
  bool _loadingMore = false;
  ApiErrorInfo? _loadMoreError;
  // 仅驱动底部 footer 重建，开始加载时不触发整页 setState
  final ValueNotifier<int> _loadMoreTick = ValueNotifier<int>(0);

  // 城市热门（自动定位当前城市）；定位未完成时不预设城市，先展示通用热门
  String _city = '';
  bool _cityConfirmed = false;
  bool _loadingCity = true;

  // 登录态：先用上次保存的状态渲染，后台再静默校验，避免进入时闪一下
  AuthStatus _auth = AuthStore.cached ?? AuthStatus.unknown;
  bool _authKnown = AuthStore.cached != null;
  bool _checkingAuth = false;
  Timer? _loginPoller;
  int _loginPollTicks = 0;
  bool _waitingLogin = false;

  // 请求序号：旧请求晚到时不覆盖新搜索/新列表
  int _searchSeq = 0;
  bool _userInteracted = false;
  bool _searchFocused = false;
  bool _filterBusy = false;
  Timer? _filterTimer;

  /// 最近一次联网失败且网络异常：有缓存时顶部提示，无缓存时自动切到离线库。
  bool _offlineMode = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _focus.addListener(_onSearchFocusChanged);
    AuthStore.changes.addListener(_onAuthChanged);
    FavoritesStore.changes.addListener(_onFavoritesChanged);
    OfflineManager.packs.addListener(_onOfflinePacksChanged);
    DetailCache.revision.addListener(_onCacheRevision);
    // 启动：先用本地缓存秒开，再后台刷新；登录态、城市定位都不阻塞首屏内容
    WidgetsBinding.instance.addPostFrameCallback((_) => _initCityAndLoadHot());
    // 首屏稳定后静默检查 GitHub 新版本（6 小时内最多一次，失败不打扰）
    WidgetsBinding.instance.addPostFrameCallback((_) {
      Future.delayed(const Duration(seconds: 2), () {
        if (mounted) unawaited(UpdateService.autoCheck(context));
      });
    });
  }

  @override
  void dispose() {
    AuthStore.changes.removeListener(_onAuthChanged);
    FavoritesStore.changes.removeListener(_onFavoritesChanged);
    OfflineManager.packs.removeListener(_onOfflinePacksChanged);
    DetailCache.revision.removeListener(_onCacheRevision);
    _loginPoller?.cancel();
    _filterTimer?.cancel();
    _scroll.removeListener(_onScroll);
    _focus.removeListener(_onSearchFocusChanged);
    _scroll.dispose();
    _showBackToTop.dispose();
    _loadMoreTick.dispose();
    _ctrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------- 登录态

  void _onSearchFocusChanged() {
    final focused = _focus.hasFocus;
    if (focused == _searchFocused || !mounted) return;
    setState(() => _searchFocused = focused);
  }

  void _onFavoritesChanged() {
    if (mounted) setState(() {});
  }

  void _onOfflinePacksChanged() {
    if (mounted && _offlineMode) setState(() {});
  }

  /// 后台缓存索引加载完成后刷新列表里的“已缓存”标记。
  void _onCacheRevision() {
    if (mounted) setState(() {});
  }

  void _onAuthChanged() {
    final s = AuthStore.changes.value;
    if (!mounted || s == null) return;
    if (_authKnown &&
        s.loggedIn == _auth.loggedIn &&
        s.username == _auth.username &&
        s.nickname == _auth.nickname &&
        s.avatarUrl == _auth.avatarUrl) {
      return;
    }
    setState(() {
      _auth = s;
      _authKnown = true;
    });
  }

  Future<void> _checkAuth({bool silent = false}) async {
    if (!mounted) return;
    final engine = EngineScope.of(context);
    if (!silent) {
      AppHaptics.selection();
      setState(() => _checkingAuth = true);
    }
    final status = await engine.checkLogin();
    if (!mounted) return;
    final explicit = status.error == null; // 网络异常等未知结果不覆盖已知登录态
    if (explicit) unawaited(AuthStore.save(status));
    setState(() {
      if (explicit) {
        _auth = status;
        _authKnown = true;
      }
      _checkingAuth = false;
    });
  }

  Future<void> _handleLogin() async {
    _focus.unfocus();
    if (!EngineScope.of(context).requiresLogin) return;
    // 已登录时点击只刷新状态，不重复打开登录页
    if (_auth.loggedIn && !_checkingAuth) {
      await _checkAuth();
      return;
    }

    final engine = EngineScope.of(context);
    final launch = await engine.openLogin();
    if (!mounted) return;

    if (launch.kind == LoginKind.inAppWebView) {
      final changed = await presentLogin(context);
      if (!mounted) return;
      if (changed == false) return; // 用户取消登录
      await _checkAuth();
      if (!mounted) return;
      // 登录成功后延续刚才的操作：自动重新加载当前内容，不需要再手动下拉
      if (_auth.loggedIn) await _refreshAfterLogin();
      return;
    }

    // Web 预览：登录页已在浏览器的新标签打开，这里自动轮询登录态。
    _startLoginPolling();
    if (!mounted) return;
    await showCupertinoDialog<bool>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: const Text('登录两步路'),
        content: Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            '${launch.message ?? ''}\n\n登录成功后自动刷新。',
            style: AppText.bodySmall,
          ),
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () {
              _stopLoginPolling();
              Navigator.pop(ctx, false);
            },
            child: const Text('停止检测'),
          ),
          CupertinoDialogAction(
            isDefaultAction: true,
            onPressed: () async {
              await _checkAuth();
              if (ctx.mounted) Navigator.pop(ctx, true);
            },
            child: const Text('刷新状态'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (_auth.loggedIn) await _refreshAfterLogin();
  }

  /// 登录成功后自动重载当前搜索/热门内容，避免停留在“未登录”状态。
  Future<void> _refreshAfterLogin() async {
    if (!mounted) return;
    final kw = _lastKeyword.isNotEmpty
        ? _lastKeyword
        : '$_city$_defaultKeyword';
    await _runSearch(keyword: kw);
  }

  void _startLoginPolling() {
    _loginPoller?.cancel();
    _loginPollTicks = 0;
    setState(() => _waitingLogin = true);
    _loginPoller = Timer.periodic(const Duration(seconds: 2), (_) async {
      if (!mounted) {
        _stopLoginPolling();
        return;
      }
      _loginPollTicks++;
      final engine = EngineScope.of(context);
      final status = await engine.checkLoginFast();
      if (!mounted) return;
      if (status.loggedIn) {
        _stopLoginPolling();
        AppHaptics.success();
        setState(() => _auth = status);
        showIosToast(context, '登录成功');
        unawaited(_refreshAfterLogin());
      } else if (_loginPollTicks >= 90) {
        // 最多检测 3 分钟
        _stopLoginPolling();
      }
    });
  }

  void _stopLoginPolling() {
    _loginPoller?.cancel();
    _loginPoller = null;
    if (mounted && _waitingLogin) setState(() => _waitingLogin = false);
  }

  // ---------------------------------------------------------------- 城市热门

  Future<void> _initCityAndLoadHot() async {
    final engine = EngineScope.of(context);

    // 1) 上次定位的城市 + 该城市热门缓存：同步/毫秒级填充首屏
    String startCity = _city;
    var showedCached = false;
    final saved = await SearchCache.lastCityInfo();
    if (!mounted) return;
    final savedCity = _normalizeCityName(saved?.city);
    if (saved != null && savedCity != null) {
      startCity = savedCity;
      _city = startCity;
      // 12 小时内的定位结果视为已确认；过期的先当临时兜底，等重新定位成功再确认
      _cityConfirmed =
          DateTime.now().difference(saved.at) < SearchCache.cityFreshAge;
      final key = '$startCity$_defaultKeyword';
      final cached = await SearchCache.get(key);
      if (!mounted) return;
      final usable = cached == null
          ? const <TrackSummary>[]
          : TrackFilter.filterSearch(cached.items);
      if (cached != null && usable.isNotEmpty) {
        setState(() {
          _lastKeyword = key;
          _items = _sortByPopularity(usable, key);
          _hasMore = cached.hasMore;
          _page = 1;
          _searched = true;
          _loading = false;
          _loadingCity = false;
        });
        showedCached = true;
      }
    }
    if (!mounted) return;

    // 2) 立即加载热门（不等城市定位）：30 分钟内的本地缓存直接使用，
    // 不额外发搜索请求，避免刚进 App 就消耗接口配额，导致马上打开详情更易触发限流
    final startKey = '$startCity$_defaultKeyword';
    await _runSearch(
      keyword: startKey,
      silent: showedCached,
      fromInit: true,
      maxFreshAge: const Duration(minutes: 30),
    );
    if (!mounted) return;

    // 3) 首屏结果出来后后台读取登录态：不阻塞首屏，也不再抢占搜索队列
    if (engine.requiresLogin) unawaited(_checkAuth(silent: true));

    // 4) 定位当前城市：优先设备定位 + 原生地理编码，失败再退回 IP 定位
    String? resolved;
    try {
      resolved = await _resolveCurrentCity(engine);
    } catch (_) {}
    if (!mounted) return;
    if (resolved == null || resolved.isEmpty) return;
    final oldCity = _city;
    if (resolved != _city) {
      setState(() {
        _city = resolved!;
        _cityConfirmed = true;
      });
      unawaited(SearchCache.saveCity(resolved));
      // 用户已经主动搜索/切换城市时不打断；只在仍停留在旧城市热门时切换
      if (!_userInteracted && _lastKeyword == '$oldCity$_defaultKeyword') {
        await _runSearch(
          keyword: '$resolved$_defaultKeyword',
          silent: _items.isNotEmpty,
        );
      }
    } else if (!_cityConfirmed) {
      setState(() => _cityConfirmed = true);
    }
  }

  /// 解析当前城市：已授权定位时用 GPS 坐标反查（高德 Geocoder，失败再试原生 Geocoder），
  /// 未授权或反查失败时退回引擎的高德 IP 城市定位。
  Future<String?> _resolveCurrentCity(BuluDataSource engine) async {
    try {
      final loc = await LocationService().currentIfGranted();
      if (loc != null) {
        try {
          final res = await engine.detectCity(lat: loc.lat, lng: loc.lng);
          if (!res.fromDefault) {
            final city = _normalizeCityName(res.city);
            if (city != null) return city;
          }
        } catch (_) {}
        try {
          final raw = await NativeBridge.reverseGeocodeCity(loc.lat, loc.lng);
          final city = _normalizeCityName(raw);
          if (city != null) return city;
        } catch (_) {}
      }
    } catch (_) {}
    try {
      final res = await engine.detectCity();
      if (!res.fromDefault) {
        final city = _normalizeCityName(res.city);
        if (city != null) return city;
      }
    } catch (_) {}
    return null;
  }

  /// 统一城市名：去掉行政后缀，只接受中文城市名（两步路内容以国内城市为主）。
  static String? _normalizeCityName(String? raw) {
    if (raw == null) return null;
    var c = raw.trim();
    if (c.isEmpty) return null;
    c = c.replaceFirst(RegExp(r'(特别行政区|自治州|地区|盟|市)$'), '');
    if (c.isEmpty) return null;
    if (!RegExp(r'^[\u4e00-\u9fa5]+$').hasMatch(c)) return null;
    return c;
  }

  /// 回到列表顶部；首帧布局尚未完成时忽略，避免滚动位置未就绪报错。
  void _jumpTop() {
    if (!_scroll.hasClients) return;
    try {
      _scroll.jumpTo(0);
    } catch (_) {}
  }

  // ---------------------------------------------------------------- 搜索

  Future<void> _runSearch({
    String? keyword,
    bool silent = false,
    bool fromInit = false,
    Duration? maxFreshAge,
  }) async {
    final kw = (keyword ?? _ctrl.text).trim();
    if (kw.isEmpty) {
      _focus.requestFocus();
      return;
    }
    // 直接粘贴两步路分享链接/文字到搜索框也能打开轨迹
    if (!fromInit && kw.toLowerCase().contains('2bulu.com')) {
      final shared = parseBuluTrackLink(kw);
      _focus.unfocus();
      _userInteracted = true;
      if (shared == null) {
        showIosToast(context, '无法识别该两步路轨迹链接');
        return;
      }
      _openDetail(shared.summary);
      return;
    }
    if (!fromInit) _userInteracted = true;
    final seq = ++_searchSeq;
    // 城市热门不是用户输入的关键词：清空输入框，展示占位提示
    if (kw == '$_city$_defaultKeyword') {
      _ctrl.clear();
    } else {
      _ctrl.value = TextEditingValue(
        text: kw,
        selection: TextSelection.collapsed(offset: kw.length),
      );
    }
    _focus.unfocus();

    final engine = EngineScope.of(context);
    final sameKeyword = kw == _lastKeyword;

    // 1) 缓存优先：同步读内存，未命中再读持久化（仅几十毫秒） → 秒出列表
    CachedSearch? cached = SearchCache.peek(kw);
    if (cached == null) {
      cached = await SearchCache.get(kw);
      if (!mounted || seq != _searchSeq) return;
    }
    final cachedItems = cached == null
        ? const <TrackSummary>[]
        : TrackFilter.filterSearch(cached.items);
    final cachedExists = cached != null && cachedItems.isNotEmpty;
    final cacheFresh =
        cachedExists &&
        cached.age >= Duration.zero &&
        cached.age < (maxFreshAge ?? SearchCache.freshAge);

    if (cachedExists) {
      final keepSilent = silent && sameKeyword && _items.isNotEmpty;
      if (!keepSilent) {
        setState(() {
          if (!sameKeyword) _filter = const TrackListFilter();
          _lastKeyword = kw;
          _items = _sortByPopularity(cachedItems, kw);
          _hasMore = cached!.hasMore;
          _page = 1;
          _error = null;
          _loadMoreError = null;
          _searched = true;
          _loading = false;
          _loadingCity = false;
        });
        if (!silent) _jumpTop();
      }
      // 45 秒内的内存缓存直接命中，不再发网络请求
      if (cacheFresh) return;
    } else if (!silent && sameKeyword && _items.isNotEmpty) {
      // 已有当前关键词内容（下拉刷新失败保留）时不闪空白
    }

    final hasContent = !cachedExists && _items.isNotEmpty && sameKeyword;
    final showLoading = !silent && !cachedExists && !hasContent;
    setState(() {
      if (!sameKeyword) _filter = const TrackListFilter();
      _loading = showLoading;
      _searched = true;
      _error = null;
      _lastKeyword = kw;
      _page = 1;
      _hasMore = false;
      _loadMoreError = null;
      if (!silent || !hasContent) _loadingCity = false;
    });
    if (!silent) _jumpTop();

    final outcome = await engine.search(kw, page: 1);
    if (!mounted || seq != _searchSeq) return; // 过期响应直接丢弃

    if (outcome.error != null) {
      final info = classifyApiError(
        outcome.error,
        needLogin: outcome.needLogin,
        fallback: '搜索失败，请稍后重试',
      );
      final networkDown = info.kind == ApiErrorKind.network;
      if (cachedExists || hasContent) {
        // 有缓存/旧内容：保留列表不打断；网络异常时提示已进入离线模式
        setState(() {
          _loading = false;
          _loadingCity = false;
          if (networkDown) _offlineMode = true;
        });
        if (!silent && mounted) {
          showIosToast(context, networkDown ? '山里没信号，继续看本地缓存' : info.message);
        }
        return;
      }
      setState(() {
        _loading = false;
        _loadingCity = false;
        _offlineMode = networkDown;
        _error = info;
        _items = const [];
        _hasMore = false;
      });
      return;
    }

    final sorted = _sortByPopularity(_dedupItems(outcome.items), kw);
    setState(() {
      _loading = false;
      _loadingCity = false;
      _error = null;
      _offlineMode = false;
      _lastKeyword = kw;
      _items = sorted;
      _hasMore = outcome.hasMore && sorted.isNotEmpty;
      _page = 1;
      _searched = true;
      _loadMoreError = null;
    });
  }

  void _onScroll() {
    if (_scroll.hasClients) {
      final showTop = _scroll.position.pixels > 480;
      if (_showBackToTop.value != showTop) _showBackToTop.value = showTop;
    }
    if (!_hasMore || _loadingMore || _loading || _loadMoreError != null) return;
    // 提前约 600px 预取下一页，滚到底时新卡片已就位，避免在底部等加载
    if (_scroll.position.extentAfter < 600) _loadMore();
  }

  /// 平滑回到列表顶部。
  Future<void> _scrollToTop() async {
    if (!_scroll.hasClients) return;
    await _scroll.animateTo(
      0,
      duration: const Duration(milliseconds: 520),
      curve: Curves.easeOutCubic,
    );
  }

  /// 上拉加载下一页并追加（去重）。
  Future<void> _loadMore() async {
    if (_loadingMore || !_hasMore || _lastKeyword.isEmpty) return;
    final keyword = _lastKeyword;
    final next = _page + 1;
    final seq = _searchSeq;
    _loadingMore = true;
    _loadMoreError = null;
    _loadMoreTick.value++;
    final engine = EngineScope.of(context);
    final outcome = await engine.search(keyword, page: next);
    if (!mounted) return;
    if (seq != _searchSeq || keyword != _lastKeyword) {
      // 请求已过期（用户切换了关键词/城市）：必须复位加载态，
      // 否则 _loadingMore 会永久卡在 true，导致后续再也无法翻页。
      _loadingMore = false;
      _loadMoreTick.value++;
      return;
    }
    if (outcome.error != null) {
      setState(() {
        _loadingMore = false;
        _loadMoreError = classifyApiError(
          outcome.error,
          needLogin: outcome.needLogin,
          fallback: '加载更多失败，请重试',
        );
      });
      return;
    }
    final existing = _items.map(_identityKey).toSet();
    final fresh = <TrackSummary>[];
    for (final e in outcome.items) {
      if (existing.add(_identityKey(e))) fresh.add(e);
    }
    final freshSorted = fresh.isEmpty
        ? const <TrackSummary>[]
        : _sortByPopularity(fresh, keyword, append: true);
    setState(() {
      _loadingMore = false;
      _loadMoreError = null;
      if (freshSorted.isNotEmpty) {
        _items = [..._items, ...freshSorted];
        _page = next;
        _hasMore = outcome.hasMore;
      } else {
        // 没有新内容：到底了
        _hasMore = false;
      }
    });
    // 追加后立刻在后台排队拉取新卡片缩略图，滚到新卡片时直接呈现路线预览
    for (final item in freshSorted) {
      final thumb = item.thumb;
      if (thumb == null || thumb.isEmpty) {
        unawaited(TrackPreviewCache.load(item: item, engine: engine));
      }
    }
  }

  /// 列表项唯一标识：优先 href；缺失时按标题+作者+日期+距离兜底，防止空 href 漏去重。
  String _identityKey(TrackSummary s) {
    final href = s.href.trim();
    if (href.isNotEmpty) return 'href:$href';
    return 'meta:${s.cleanTitle}|${s.author ?? ''}|${s.publishDate ?? ''}|${s.distanceKm ?? ''}';
  }

  List<TrackSummary> _dedupItems(Iterable<TrackSummary> items) {
    final seen = <String>{};
    return [
      for (final e in items)
        if (seen.add(_identityKey(e))) e,
    ];
  }

  /// 城市热门按下载数降序；普通关键词搜索保持站点原排序。
  List<TrackSummary> _sortByPopularity(
    List<TrackSummary> items,
    String keyword, {
    bool append = false,
  }) {
    final isCityHot =
        keyword.endsWith(_defaultKeyword) &&
        (_city.isEmpty || keyword.startsWith(_city));
    if (!isCityHot) return items;
    final sorted = List<TrackSummary>.from(items);
    sorted.sort((a, b) => (b.downloads ?? 0).compareTo(a.downloads ?? 0));
    return sorted;
  }

  // ---------------------------------------------------------------- 筛选与排序

  void _applyFilter(TrackListFilter next) {
    if (next == _filter) return;
    AppHaptics.selection();
    _filterTimer?.cancel();
    setState(() {
      _filter = next;
      _filterBusy = true;
    });
    _filterTimer = Timer(const Duration(milliseconds: 180), () {
      if (mounted) setState(() => _filterBusy = false);
    });
  }

  void _resetFilter() {
    AppHaptics.selection();
    if (_filter.isDefault) return;
    _filterTimer?.cancel();
    setState(() {
      _filter = const TrackListFilter();
      _filterBusy = true;
    });
    _filterTimer = Timer(const Duration(milliseconds: 180), () {
      if (mounted) setState(() => _filterBusy = false);
    });
  }

  Future<T?> _pickSheetOption<T>({
    required String title,
    required List<({T value, String label, String? hint})> options,
    required T selected,
  }) {
    return showModalBottomSheet<T>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        final bottom = MediaQuery.paddingOf(ctx).bottom;
        return Container(
          padding: EdgeInsets.fromLTRB(0, 10, 0, 10 + bottom),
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
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 6),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(title, style: AppText.headline),
                ),
              ),
              for (final o in options)
                AppPressable(
                  onTap: () => Navigator.of(ctx).pop(o.value),
                  borderRadius: BorderRadius.circular(AppRadius.control),
                  pressedScale: 0.99,
                  haptic: false,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 10,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                o.label,
                                style: AppText.body.copyWith(
                                  color: o.value == selected
                                      ? AppColors.forest
                                      : AppColors.ink,
                                  fontWeight: o.value == selected
                                      ? FontWeight.w600
                                      : FontWeight.w400,
                                ),
                              ),
                              if (o.hint != null) ...[
                                const SizedBox(height: 1),
                                Text(
                                  o.hint!,
                                  style: AppText.bodySmall.copyWith(
                                    color: AppColors.inkSub,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        if (o.value == selected)
                          const Icon(
                            AppIcons.check,
                            size: 19,
                            color: AppColors.forest,
                          ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _pickDistanceFilter() async {
    final v = await _pickSheetOption<TrackDistanceFilter>(
      title: '距离',
      options: [
        for (final v in TrackDistanceFilter.values)
          (value: v, label: v.label, hint: null),
      ],
      selected: _filter.distance,
    );
    if (v != null) _applyFilter(_filter.copyWith(distance: v));
  }

  Future<void> _pickDurationFilter() async {
    final v = await _pickSheetOption<TrackDurationFilter>(
      title: '用时',
      options: [
        for (final v in TrackDurationFilter.values)
          (value: v, label: v.label, hint: null),
      ],
      selected: _filter.duration,
    );
    if (v != null) _applyFilter(_filter.copyWith(duration: v));
  }

  Future<void> _pickIntensityFilter() async {
    final v = await _pickSheetOption<TrackIntensityFilter>(
      title: '强度',
      options: [
        for (final v in TrackIntensityFilter.values)
          (value: v, label: v.label, hint: null),
      ],
      selected: _filter.intensity,
    );
    if (v != null) _applyFilter(_filter.copyWith(intensity: v));
  }

  Future<void> _pickSort() async {
    final v = await _pickSheetOption<TrackSortOption>(
      title: '排序',
      options: [
        for (final v in TrackSortOption.values)
          (value: v, label: v.label, hint: v.hint),
      ],
      selected: _filter.sort,
    );
    if (v != null) _applyFilter(_filter.copyWith(sort: v));
  }

  Widget _buildCountBadge(TrackListFilter filter, int visibleCount, int total) {
    final label = !filter.isDefault
        ? '筛选后 $visibleCount 条'
        : (_hasMore ? '已加载 $total 条' : '共 $total 条');
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: AppColors.forest.withValues(alpha: 0.09),
        borderRadius: BorderRadius.circular(AppRadius.pill),
        border: Border.all(color: AppColors.forest.withValues(alpha: 0.16)),
      ),
      child: Text(
        label,
        style: AppText.label.copyWith(
          color: AppColors.forest,
          letterSpacing: 0.1,
        ),
      ),
    );
  }

  /// 改条件时不整页变白：保留旧列表，只显示一条 2px 顶部细进度条。
  Widget _buildTopProgress() {
    final busy = _loading || _filterBusy;
    return SizedBox(
      height: 2,
      child: busy
          ? const LinearProgressIndicator(
              minHeight: 2,
              backgroundColor: Colors.transparent,
              color: AppColors.forest,
            )
          : null,
    );
  }

  Widget _buildFilterBar() {
    final f = _filter;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: SizedBox(
        height: 40,
        child: ListView(
          scrollDirection: Axis.horizontal,
          physics: const BouncingScrollPhysics(),
          children: [
            _FilterChip(
              label: f.distance == TrackDistanceFilter.all
                  ? '距离'
                  : f.distance.label,
              active: f.distance != TrackDistanceFilter.all,
              onTap: _pickDistanceFilter,
            ),
            const SizedBox(width: 8),
            _FilterChip(
              label: f.duration == TrackDurationFilter.all
                  ? '用时'
                  : f.duration.label,
              active: f.duration != TrackDurationFilter.all,
              onTap: _pickDurationFilter,
            ),
            const SizedBox(width: 8),
            _FilterChip(
              label: f.intensity == TrackIntensityFilter.all
                  ? '强度'
                  : f.intensity.label,
              active: f.intensity != TrackIntensityFilter.all,
              onTap: _pickIntensityFilter,
            ),
            const SizedBox(width: 8),
            _FilterChip(
              label: f.sort.chipLabel,
              active: f.hasSort,
              onTap: _pickSort,
            ),
            if (!f.isDefault) ...[
              const SizedBox(width: 8),
              _FilterChip(
                label: '清空',
                action: true,
                onTap: _resetFilter,
              ),
            ],
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------- 导航

  void _openNearbyMap() {
    _focus.unfocus();
    Navigator.of(
      context,
    ).push(CupertinoPageRoute(builder: (_) => const NearbyMapPage()));
  }

  void _openFavorites() {
    _focus.unfocus();
    Navigator.of(
      context,
    ).push(CupertinoPageRoute(builder: (_) => const FavoritesPage()));
  }

  void _openCachePage() {
    AppHaptics.light();
    _focus.unfocus();
    Navigator.of(
      context,
    ).push(CupertinoPageRoute(builder: (_) => const CachePage()));
  }

  /// 导入本地 GPX / KML：系统文件选择器选一个文件，解析后直接打开详情。
  Future<void> _importLocalTrack() async {
    AppHaptics.light();
    _focus.unfocus();
    final file = await NativeBridge.pickTrackFile();
    if (!mounted || file == null) return;
    await _openLocalFile(file);
  }

  Future<void> _openLocalFile(LocalTrackFile file) async {
    final r = await importLocalTrackFile(
      name: file.name,
      content: file.content,
    );
    if (!mounted) return;
    if (!r.ok) {
      AppHaptics.error();
      showIosToast(context, r.error ?? '无法解析该文件');
      return;
    }
    AppHaptics.success();
    final summary = r.summary!;
    showIosToast(context, '已导入「${summary.cleanTitle}」');
    _openDetail(summary);
  }

  void _openDetail(TrackSummary item) {
    _focus.unfocus();
    // 记住当前正在看的详情，应用被系统回收后可恢复到这一页
    unawaited(SessionStore.saveDetail(item));
    Navigator.of(context)
        .push(
          CupertinoPageRoute<void>(
            builder: (_) => TrackDetailPage(summary: item),
          ),
        )
        .then((_) => SessionStore.clearDetail());
  }

  // ---------------------------------------------------------------- 构建

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.paper,
      body: Stack(
        children: [
          CustomScrollView(
            controller: _scroll,
            physics: const AlwaysScrollableScrollPhysics(
              parent: BouncingScrollPhysics(),
            ),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            slivers: [
              // 山野头图：深林渐变 + 山脊 + 日出，白字大标题
              SliverAppBar(
                pinned: true,
                stretch: true,
                expandedHeight: 176,
                backgroundColor: AppColors.forestDeep,
                surfaceTintColor: Colors.transparent,
                elevation: 0,
                scrolledUnderElevation: 0,
                centerTitle: false,
                automaticallyImplyLeading: false,
                // 深林头图上用浅色状态栏图标，保证状态栏清晰可读
                systemOverlayStyle: const SystemUiOverlayStyle(
                  statusBarColor: Colors.transparent,
                  statusBarIconBrightness: Brightness.light,
                  statusBarBrightness: Brightness.dark,
                  systemNavigationBarColor: AppColors.paper,
                  systemNavigationBarIconBrightness: Brightness.dark,
                ),
                leading: const SizedBox.shrink(),
                actions: [
                  _buildCacheButton(),
                  _buildLoginButton(),
                  const SizedBox(width: 4),
                ],
                flexibleSpace: FlexibleSpaceBar(
                  collapseMode: CollapseMode.parallax,
                  centerTitle: false,
                  expandedTitleScale: 1.45,
                  titlePadding: const EdgeInsetsDirectional.only(
                    start: 20,
                    bottom: 14,
                    end: 96,
                  ),
                  title: Text(
                    '找轨迹',
                    style: AppText.title.copyWith(
                      letterSpacing: 1.6,
                      color: AppColors.snow,
                      height: 1.1,
                    ),
                  ),
                  background: Stack(
                    fit: StackFit.expand,
                    children: [
                      const AlpineHeaderArt(),
                      SafeArea(
                        bottom: false,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(20, 44, 20, 0),
                          child: Align(
                            alignment: Alignment.topLeft,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                BreathingHalo(
                                  period: const Duration(milliseconds: 2800),
                                  minScale: 0.85,
                                  maxScale: 1.35,
                                  minOpacity: 0.55,
                                  maxOpacity: 1.0,
                                  child: Container(
                                    width: 5,
                                    height: 5,
                                    decoration: BoxDecoration(
                                      color: AppColors.sunrise,
                                      shape: BoxShape.circle,
                                      boxShadow: [
                                        BoxShadow(
                                          color: AppArt.sunGlow.withValues(
                                            alpha: 0.6,
                                          ),
                                          blurRadius: 6,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 7),
                                Text(
                                  '高山 · 森林 · 旷野',
                                  style: AppText.label.copyWith(
                                    letterSpacing: 2.4,
                                    color: AppColors.mossSoft,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              CupertinoSliverRefreshControl(
                onRefresh: () => _runSearch(keyword: _lastKeyword),
              ),
              SliverToBoxAdapter(child: _buildHeader()),
              ..._buildContentSlivers(),
            ],
          ),
          Positioned(
            right: 16,
            bottom: 16,
            child: SafeArea(
              top: false,
              child: ValueListenableBuilder<bool>(
                valueListenable: _showBackToTop,
                builder: (_, show, __) => IgnorePointer(
                  ignoring: !show,
                  child: AnimatedSlide(
                    offset: show ? Offset.zero : const Offset(0, 0.35),
                    duration: AppMotion.normal,
                    curve: AppMotion.easeOut,
                    child: AnimatedOpacity(
                      opacity: show ? 1 : 0,
                      duration: AppMotion.fast,
                      child: AppPressable(
                        onTap: _scrollToTop,
                        borderRadius: BorderRadius.circular(22),
                        pressedScale: 0.9,
                        semanticLabel: '返回顶部',
                        child: Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: AppColors.surface,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: AppColors.lineSoft,
                              width: 1,
                            ),
                            boxShadow: AppShadows.floating,
                          ),
                          child: const Icon(
                            AppIcons.up,
                            size: 26,
                            color: AppColors.forest,
                          ),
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

  Widget _buildHeader() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 三个核心入口：导入、收藏、附近轨迹，并排且带副标题
          Row(
            children: [
              Expanded(
                child: FadeSlideIn(
                  child: _QuickAction(
                    icon: AppIcons.importTrack,
                    color: AppColors.forest,
                    label: '导入',
                    subtitle: '支持 GPX / KML',
                    semanticLabel: '导入 GPX / KML',
                    onTap: _importLocalTrack,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FadeSlideIn(
                  delay: const Duration(milliseconds: 55),
                  child: _QuickAction(
                    icon: AppIcons.favorite,
                    color: AppColors.sunrise,
                    label: '收藏',
                    subtitle: '离线也能秒开',
                    semanticLabel: '收藏',
                    onTap: _openFavorites,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FadeSlideIn(
                  delay: const Duration(milliseconds: 110),
                  child: _QuickAction(
                    icon: AppIcons.route,
                    color: AppColors.forestDeep,
                    label: '路网',
                    subtitle: '加载附近轨迹',
                    semanticLabel: '路网：加载附近轨迹',
                    onTap: _openNearbyMap,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          // 搜索框（含搜索按钮）：默认搜索当前城市的热门轨迹
          FadeSlideIn(
            delay: const Duration(milliseconds: 165),
            child: _buildSearchBar(),
          ),
        ],
      ),
    );
  }

  Widget _buildCacheButton() {
    return Semantics(
      label: '设置',
      button: true,
      child: CupertinoButton(
        padding: EdgeInsets.zero,
        minimumSize: const Size(40, 44),
        onPressed: _openCachePage,
        child: const Icon(AppIcons.settings, size: 21, color: AppColors.snow),
      ),
    );
  }

  Widget _buildSearchBar() {
    // 纸张白胶囊搜索框 + 右侧独立搜索按钮；聚焦时边框染上林绿并浮起
    return AnimatedContainer(
      height: 46,
      duration: AppMotion.fast,
      curve: AppMotion.easeOut,
      padding: const EdgeInsets.only(left: 2, right: 5),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.control),
        border: Border.all(
          color: _searchFocused
              ? AppColors.forest.withValues(alpha: 0.45)
              : AppColors.lineSoft,
          width: 1,
        ),
        boxShadow: _searchFocused ? AppShadows.floating : null,
      ),
      child: Row(
        children: [
          Expanded(
            child: _HomeSearchField(
              controller: _ctrl,
              focusNode: _focus,
              hint: _cityConfirmed ? '搜索$_city热门轨迹，或输入关键词' : '搜索热门轨迹，或输入关键词',
              onSubmitted: (_) => _runSearch(),
              onClear: () {
                _ctrl.clear();
                _runSearch(keyword: '$_city$_defaultKeyword');
              },
            ),
          ),
          AppPressable(
            onTap: _runSearch,
            borderRadius: BorderRadius.circular(11),
            pressedScale: 0.95,
            semanticLabel: '搜索',
            child: Container(
              height: 34,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: AppColors.forest,
                borderRadius: BorderRadius.circular(AppRadius.control),
              ),
              child: Text(
                '搜索',
                style: AppText.label.copyWith(
                  letterSpacing: 0.3,
                  color: AppColors.snow,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLoginButton() {
    if (!EngineScope.of(context).requiresLogin) return const SizedBox.shrink();
    final logged = _auth.loggedIn;
    final name = _auth.displayName;
    final avatar = (_auth.avatarUrl ?? '').trim();

    if (_checkingAuth || _waitingLogin) {
      return const Padding(
        padding: EdgeInsets.symmetric(horizontal: 12),
        child: SizedBox(
          width: 20,
          height: 20,
          child: AlpineLoader(size: 20, onDark: true),
        ),
      );
    }

    if (!logged) {
      return CupertinoButton(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        minimumSize: const Size(44, 44),
        onPressed: _handleLogin,
        child: Text(
          _authKnown ? '未登录' : '登录',
          style: AppText.headline.copyWith(color: AppColors.snow),
        ),
      );
    }

    // iOS 导航栏账号按钮：圆形头像 + 纯文字昵称，不使用胶囊底色
    return Semantics(
      label: '账号状态',
      button: true,
      child: CupertinoButton(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        minimumSize: const Size(44, 44),
        onPressed: _handleLogin,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ClipOval(
              child: avatar.isNotEmpty
                  ? Image(
                      key: ValueKey(avatar),
                      image: ThumbImageProvider(
                        avatar,
                        decodeWidth: 84,
                        decodeHeight: 84,
                      ),
                      width: 28,
                      height: 28,
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                      errorBuilder: (_, __, ___) => const Icon(
                        AppIcons.account,
                        size: 28,
                        color: AppColors.snow,
                      ),
                    )
                  : Container(
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        color: AppColors.snow.withValues(alpha: 0.20),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: AppColors.snow.withValues(alpha: 0.7),
                        ),
                      ),
                      child: const Icon(
                        AppIcons.person,
                        size: 15,
                        color: AppColors.snow,
                      ),
                    ),
            ),
            if (name.isNotEmpty) ...[
              const SizedBox(width: 6),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 76),
                child: Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.headline.copyWith(
                    letterSpacing: -0.1,
                    color: AppColors.snow,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  List<Widget> _buildContentSlivers() {
    if ((_loading && _items.isEmpty) || (_loadingCity && !_searched)) {
      return [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 22, 16, 12),
            child: Align(
              alignment: Alignment.centerLeft,
              child: AlpineLoadingHint(
                text: _searched ? '正在翻山越岭找轨迹…' : '正在定位所在城市…',
              ),
            ),
          ),
        ),
        const SliverToBoxAdapter(child: TrackListSkeleton(count: 4)),
      ];
    }

    if (_error != null) {
      // 无网络且本地有可离线查看的轨迹：自动切换到离线库，不让用户卡在报错页
      if (_error!.kind == ApiErrorKind.network) {
        final offline = _offlineLibraryItems();
        if (offline.isNotEmpty) return _buildOfflineSlivers(offline);
      }
      return [
        SliverFillRemaining(
          hasScrollBody: false,
          child: ApiErrorView(
            key: ValueKey(_error),
            error: _error!,
            onRetry: () => _runSearch(keyword: _lastKeyword),
            onLogin: _handleLogin,
          ),
        ),
      ];
    }

    final list = _items;
    if (list.isEmpty) {
      final isHot = _lastKeyword == '$_city$_defaultKeyword';
      return [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 22, 16, 12),
            child: Row(
              children: [
                const AlpineRidgeGlyph(size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '搜索结果',
                    style: AppText.title.copyWith(
                      letterSpacing: 0.2,
                      color: AppColors.ink,
                    ),
                  ),
                ),
                if (!isHot)
                  AppPressable(
                    onTap: () => _runSearch(keyword: '$_city$_defaultKeyword'),
                    semanticLabel: '返回热门',
                    borderRadius: BorderRadius.circular(8),
                    child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                      child: Text(
                        '返回热门',
                        style: AppText.headline.copyWith(
                          color: AppColors.forest,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        // 没搜到轨迹也能先看目的地未来 7 天天气
        if (!isHot)
          SliverToBoxAdapter(
            child: DestinationWeatherCard(keyword: _lastKeyword),
          ),
        SliverFillRemaining(
          hasScrollBody: false,
          child: IosStateView(
            icon: AppIcons.explore,
            title: '这片山野还没找到轨迹',
            message: '换个山名、地名或关键词再试试\n也可以去路网按位置查找轨迹',
            actions: [
              _EmptyActionButton(
                label: '清空并返回热门',
                primary: true,
                onTap: () {
                  _ctrl.clear();
                  _runSearch(keyword: '$_city$_defaultKeyword');
                },
              ),
              _EmptyActionButton(label: '去路网看看', onTap: _openNearbyMap),
            ],
          ),
        ),
      ];
    }

    final isHot = _lastKeyword == '$_city$_defaultKeyword';
    final note = isHot ? (_cityConfirmed ? '$_city热门' : '热门轨迹') : '搜索结果';
    final filter = _filter;
    final visible = filter.apply(list, keepSiteOrder: !isHot);
    return [
      if (_offlineMode)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
            child: _OfflineBanner(onRetry: _retryAfterOffline),
          ),
        ),
      SliverToBoxAdapter(
        child: FadeSlideIn(
          key: ValueKey('note-$note'),
          offset: 8,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 22, 16, 12),
            child: Row(
              children: [
                const AlpineRidgeGlyph(size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    note,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.title.copyWith(
                      letterSpacing: 0.2,
                      color: AppColors.ink,
                    ),
                  ),
                ),
                if (!isHot) ...[
                  AppPressable(
                    onTap: () => _runSearch(keyword: '$_city$_defaultKeyword'),
                    semanticLabel: '返回热门',
                    borderRadius: BorderRadius.circular(8),
                    child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                      child: Text(
                        '返回热门',
                        style: AppText.headline.copyWith(
                          color: AppColors.forest,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                ],
                _buildCountBadge(filter, visible.length, list.length),
              ],
            ),
          ),
        ),
      ),
      SliverToBoxAdapter(child: _buildFilterBar()),
      SliverToBoxAdapter(child: _buildTopProgress()),
      if (!isHot)
        SliverToBoxAdapter(
          child: DestinationWeatherCard(keyword: _lastKeyword),
        ),
      if (visible.isEmpty)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 26, 24, 18),
            child: Column(
              children: [
                const Icon(
                  AppIcons.search,
                  size: 34,
                  color: AppColors.mossSoft,
                ),
                const SizedBox(height: 10),
                const Text('没有符合筛选条件的轨迹', style: AppText.headline),
                const SizedBox(height: 4),
                Text(
                  _hasMore ? '放宽条件，或加载更多结果再看看' : '放宽距离、用时或强度条件再试试',
                  textAlign: TextAlign.center,
                  style: AppText.bodySmall.copyWith(color: AppColors.inkSub),
                ),
                const SizedBox(height: 12),
                _EmptyActionButton(
                  label: '清空筛选',
                  primary: true,
                  onTap: _resetFilter,
                ),
              ],
            ),
          ),
        )
      else
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          sliver: SliverList.separated(
            itemCount: visible.length,
            separatorBuilder: (_, __) => const SizedBox(height: 10),
            itemBuilder: (_, i) {
              final item = visible[i];
              final card = RepaintBoundary(
                child: TrackCard(item: item, onTap: () => _openDetail(item)),
              );
              final key = ValueKey(
                'card-${item.href.isEmpty ? '${item.cleanTitle}-$i' : item.href}',
              );
              // 首屏卡片保留入场动画；分页追加的卡片直接渲染，避免滚动中集中起动画
              if (i < 10) {
                return FadeSlideIn(
                  key: key,
                  delay: i < 6 ? Duration(milliseconds: 45 * i) : Duration.zero,
                  offset: 12,
                  // 卡片独立成层，滚动时避免整列表重绘
                  child: card,
                );
              }
              return KeyedSubtree(key: key, child: card);
            },
          ),
        ),
      SliverToBoxAdapter(
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            16,
            12,
            16,
            24 + MediaQuery.paddingOf(context).bottom,
          ),
          child: ValueListenableBuilder<int>(
            valueListenable: _loadMoreTick,
            builder: (_, __, ___) => SizedBox(
              height: 40,
              child: Center(
                child: !_hasMore
                    ? (visible.isEmpty
                          ? const SizedBox.shrink()
                          : Text(
                              '没有更多了',
                              style: AppText.bodySmall.copyWith(
                                color: AppColors.inkTertiary,
                              ),
                            ))
                    : (_loadingMore
                          ? const AlpineLoader(size: 20)
                          : (_loadMoreError != null
                                ? Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Flexible(
                                        child: Text(
                                          _loadMoreError!.message,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: AppText.bodySmall.copyWith(
                                            color: AppColors.danger,
                                          ),
                                        ),
                                      ),
                                      if (_loadMoreError!.canRetry)
                                        TextButton(
                                          onPressed: _loadMore,
                                          style: TextButton.styleFrom(
                                            minimumSize: const Size(0, 36),
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 10,
                                            ),
                                            tapTargetSize:
                                                MaterialTapTargetSize.shrinkWrap,
                                          ),
                                          child: const Text(
                                            '重试',
                                            style: AppText.body,
                                          ),
                                        ),
                                    ],
                                  )
                                : TextButton(
                                    onPressed: _loadMore,
                                    child: const Text(
                                      '加载更多',
                                      style: AppText.body,
                                    ),
                                  ))),
              ),
            ),
          ),
        ),
      ),
    ];
  }

  /// 离线库条目：收藏/离线包中详情已落盘的轨迹（无网可直接秒开）。
  List<TrackSummary> _offlineLibraryItems() {
    final map = <String, TrackSummary>{};
    for (final s in FavoritesStore.items) {
      if (DetailCache.isCached(s.href)) map[s.href] = s;
    }
    for (final p in OfflineManager.packs.value) {
      if (DetailCache.isCached(p.href))
        map.putIfAbsent(p.href, () => p.summary);
    }
    return map.values.toList();
  }

  void _retryAfterOffline() {
    AppHaptics.light();
    final kw = _lastKeyword.isNotEmpty
        ? _lastKeyword
        : '$_city$_defaultKeyword';
    _runSearch(keyword: kw);
  }

  List<Widget> _buildOfflineSlivers(List<TrackSummary> items) {
    return [
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
          child: _OfflineBanner(onRetry: _retryAfterOffline),
        ),
      ),
      SliverToBoxAdapter(
        child: FadeSlideIn(
          key: const ValueKey('offline-note'),
          offset: 8,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 12),
            child: Row(
              children: [
                const AlpineRidgeGlyph(size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '离线可用 · ${items.length} 条',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.title.copyWith(
                      letterSpacing: 0.2,
                      color: AppColors.ink,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        sliver: SliverList.separated(
          itemCount: items.length,
          separatorBuilder: (_, __) => const SizedBox(height: 10),
          itemBuilder: (_, i) {
            final item = items[i];
            return FadeSlideIn(
              key: ValueKey('offline-card-${item.href}'),
              delay: i < 6 ? Duration(milliseconds: 45 * i) : Duration.zero,
              offset: 12,
              child: TrackCard(item: item, onTap: () => _openDetail(item)),
            );
          },
        ),
      ),
      SliverToBoxAdapter(
        child: SizedBox(height: 28 + MediaQuery.paddingOf(context).bottom),
      ),
    ];
  }
}

/// 无网络提示条：告知已使用本地缓存/离线库，并可一键重试联网。
/// 首页搜索输入框：统一使用面型搜索/清空图标，避免依赖 Cupertino 线型图标字体。
class _HomeSearchField extends StatelessWidget {
  const _HomeSearchField({
    required this.controller,
    required this.focusNode,
    required this.hint,
    required this.onSubmitted,
    required this.onClear,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final String hint;
  final ValueChanged<String> onSubmitted;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      focusNode: focusNode,
      textInputAction: TextInputAction.search,
      onSubmitted: onSubmitted,
      style: AppText.body.copyWith(color: AppColors.ink, letterSpacing: -0.2),
      cursorColor: AppColors.forest,
      cursorWidth: 1.6,
      decoration: InputDecoration(
        isDense: true,
        border: InputBorder.none,
        enabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
        contentPadding: const EdgeInsets.symmetric(vertical: 12),
        hintText: hint,
        hintStyle: AppText.bodySmall.copyWith(
          color: AppColors.inkTertiary,
          letterSpacing: -0.1,
        ),
        prefixIconConstraints: const BoxConstraints(
          minWidth: 38,
          minHeight: 38,
        ),
        prefixIcon: const Padding(
          padding: EdgeInsets.only(left: 10, right: 6),
          child: Icon(AppIcons.search, size: 19, color: AppColors.forest),
        ),
        suffixIconConstraints: const BoxConstraints(
          minWidth: 40,
          minHeight: 40,
        ),
        suffixIcon: ValueListenableBuilder<TextEditingValue>(
          valueListenable: controller,
          builder: (_, value, __) {
            if (value.text.isEmpty) return const SizedBox.shrink();
            // 固定宽高，避免 Center 在 InputDecoration 里横向撑满把输入文字挤没
            return SizedBox(
              width: 40,
              height: 40,
              child: Center(
                child: AppPressable(
                  onTap: onClear,
                  borderRadius: BorderRadius.circular(12),
                  semanticLabel: '清空搜索',
                  child: const Padding(
                    padding: EdgeInsets.all(10),
                    child: Icon(
                      AppIcons.close,
                      size: 17,
                      color: AppColors.inkTertiary,
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _OfflineBanner extends StatelessWidget {
  const _OfflineBanner({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 9, 8, 9),
      decoration: BoxDecoration(
        color: AppColors.forest.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: AppColors.forest.withValues(alpha: 0.16),
          width: 1,
        ),
      ),
      child: Row(
        children: [
          const Icon(AppIcons.wifiOff, size: 15, color: AppColors.forest),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '山里没信号，先看离线轨迹',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppText.label.copyWith(color: AppColors.forest),
            ),
          ),
          AppPressable(
            onTap: onRetry,
            borderRadius: BorderRadius.circular(8),
            pressedScale: 0.95,
            semanticLabel: '重试联网',
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(AppIcons.refresh, size: 13, color: AppColors.forest),
                  SizedBox(width: 3),
                  Text(
                    '重试',
                    style: AppText.label.copyWith(color: AppColors.forest),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 首页核心入口按钮：山野渐变图标 + 主标题 + 副标题，三个并排。
class _QuickAction extends StatelessWidget {
  const _QuickAction({
    required this.icon,
    required this.color,
    required this.label,
    required this.subtitle,
    required this.semanticLabel,
    required this.onTap,
  });

  final IconData icon;
  final Color color;
  final String label;
  final String subtitle;
  final String semanticLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return AppPressable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.card),
      pressedScale: 0.97,
      semanticLabel: semanticLabel,
      child: Container(
        height: 96,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(AppRadius.card),
          border: Border.all(color: AppColors.lineSoft, width: 0.5),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(AppRadius.control),
              ),
              child: Icon(icon, size: 18, color: AppColors.snow),
            ),
            const SizedBox(height: 7),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppText.headline.copyWith(
                color: AppColors.ink,
                letterSpacing: 0.1,
                height: 1.15,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: AppText.caption.copyWith(
                color: AppColors.inkSub,
                height: 1.15,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 空态里的可点按钮：主操作松林绿实色，次操作纸张描边，44 高触控区。
class _EmptyActionButton extends StatelessWidget {
  const _EmptyActionButton({
    required this.label,
    required this.onTap,
    this.primary = false,
  });

  final String label;
  final VoidCallback onTap;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    return AppPressable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.pill),
      pressedScale: 0.97,
      semanticLabel: label,
      child: Container(
        height: 44,
        padding: const EdgeInsets.symmetric(horizontal: 18),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: primary ? AppColors.forest : AppColors.surface,
          borderRadius: BorderRadius.circular(AppRadius.pill),
          border: Border.all(
            color: primary ? AppColors.forest : AppColors.lineSoft,
            width: 1,
          ),
        ),
        child: Text(
          label,
          style: AppText.label.copyWith(
            color: primary ? AppColors.snow : AppColors.forest,
            height: 1.2,
          ),
        ),
      ),
    );
  }
}

/// 首页筛选 / 排序胶囊按钮；[action] 用于「清空」这类操作入口，弱化为无边框浅底文字按钮。
class _FilterChip extends StatelessWidget {
  const _FilterChip({
    required this.label,
    this.active = false,
    this.action = false,
    required this.onTap,
  });

  final String label;
  final bool active;
  final bool action;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fg = active
        ? AppColors.snow
        : (action ? AppColors.forest : AppColors.inkSub);
    return AppPressable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.pill),
      pressedScale: 0.95,
      semanticLabel: label,
      child: Container(
        height: 40,
        padding: EdgeInsets.symmetric(horizontal: action ? 10 : 12),
        decoration: BoxDecoration(
          color: active
              ? AppColors.forest
              : (action
                    ? AppColors.forest.withValues(alpha: 0.08)
                    : AppColors.surface),
          borderRadius: BorderRadius.circular(AppRadius.pill),
          border: Border.all(
            color: active
                ? AppColors.forest
                : (action ? Colors.transparent : AppColors.lineSoft),
            width: 1,
          ),
        ),
        alignment: Alignment.center,
        child: Text(
          label,
          style: AppText.label.copyWith(
            color: fg,
            height: 1.2,
            fontWeight: action ? FontWeight.w600 : FontWeight.w500,
          ),
        ),
      ),
    );
  }
}
