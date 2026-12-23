import 'dart:async';

import 'package:flutter/widgets.dart';

import '../models/track_models.dart';
import '../utils/track_filter.dart';
import 'auth_store.dart';
import 'bulu_data_source.dart';
import 'detail_cache.dart';
import 'search_cache.dart';

/// 数据源缓存装饰器：为搜索、详情、附近轨迹加“内存 + 本地持久化”缓存，
/// 并合并同一时刻的重复请求，让重复操作零等待、网络只打一次。
class CachedBuluEngine implements BuluDataSource {
  CachedBuluEngine(this._inner);

  final BuluDataSource _inner;

  // 搜索：内存新鲜期内直接返回（TTL 45s），持久化由 SearchCache 负责。
  final Map<String, Future<SearchOutcome>> _searchInflight = {};

  // 详情：由 DetailCache 负责内存 + 持久化。
  final Map<String, Future<TrackFetchResult>> _detailInflight = {};
  final Map<String, Future<TrackExtrasResult>> _extrasInflight = {};

  // 附近：内存缓存 10 分钟（含轨迹线，体积较大，不做持久化）。
  final Map<String, _NearbyEntry> _nearbyMem = {};
  final Map<String, Future<NearbyOutcome>> _nearbyInflight = {};
  final Map<String, Future<NearbyOutcome>> _nearbyListInflight = {};

  // 登录态：全量检查缓存 20 秒，轮询（fast）不缓存。
  AuthStatus? _authCache;
  DateTime? _authAt;

  // 城市：内存缓存，避免每次启动都联网定位。
  CityResult? _cityCache;
  DateTime? _cityAt;

  static const Duration _nearbyTtl = Duration(minutes: 10);
  static const Duration _authTtl = Duration(seconds: 20);
  static const Duration _cityTtl = SearchCache.cityFreshAge;

  @override
  String get modeLabel => _inner.modeLabel;

  @override
  bool get requiresLogin => _inner.requiresLogin;

  @override
  Widget? buildOffscreenHost() => _inner.buildOffscreenHost();

  @override
  Future<void> warmUp() => _inner.warmUp();

  // ---------------------------------------------------------------- 搜索

  static String _pageKey(String keyword, int page) => '$keyword#$page';

  @override
  Future<SearchOutcome> search(String keyword, {int page = 1}) {
    final kw = keyword.trim();
    final mem = SearchCache.peek(kw, page: page);
    if (mem != null && mem.isFresh) {
      final items = TrackFilter.filterSearch(mem.items);
      if (items.isNotEmpty) {
        return Future.value(SearchOutcome.ok(items, hasMore: mem.hasMore));
      }
    }
    final key = _pageKey(kw, page);
    final running = _searchInflight[key];
    if (running != null) return running;

    final fut = _searchCachedOrRemote(kw, page: page);
    _searchInflight[key] = fut;
    return fut.whenComplete(() => _searchInflight.remove(key));
  }

  Future<SearchOutcome> _searchCachedOrRemote(
    String kw, {
    required int page,
  }) async {
    // 内存未命中（如冷启动后的“加载更多”翻到已看过的页）：先读持久化缓存，新鲜期内零网络
    final disk = await SearchCache.get(kw, page: page);
    if (disk != null && disk.isFresh) {
      final items = TrackFilter.filterSearch(disk.items);
      if (items.isNotEmpty) {
        return SearchOutcome.ok(items, hasMore: disk.hasMore);
      }
    }
    return _doSearch(kw, page: page);
  }

  Future<SearchOutcome> _doSearch(String kw, {required int page}) async {
    final outcome = await _inner.search(kw, page: page);
    if (outcome.error == null) {
      // 只保留徒步/爬山且数据正常的轨迹，再写缓存与返回
      final items = TrackFilter.filterSearch(outcome.items);
      if (items.isNotEmpty) {
        unawaited(
          SearchCache.put(kw, items, page: page, hasMore: outcome.hasMore),
        );
      }
      return SearchOutcome.ok(items, hasMore: outcome.hasMore);
    }
    if (outcome.needLogin) {
      unawaited(AuthStore.save(const AuthStatus(loggedIn: false)));
    }
    return outcome;
  }

  // ---------------------------------------------------------------- 详情

  @override
  Future<TrackFetchResult> fetchTrack(
    TrackSummary summary, {
    bool forceRefresh = false,
  }) {
    final href = summary.href;
    // 本地导入轨迹没有远端接口，刷新也直接返回本地数据
    if (href.startsWith('local://')) {
      final cached = DetailCache.peek(href);
      if (cached != null) return Future.value(TrackFetchResult.ok(cached));
      return DetailCache.read(href).then(
        (d) => d != null
            ? TrackFetchResult.ok(d)
            : const TrackFetchResult.error('本地轨迹数据已丢失，请重新导入'),
      );
    }
    if (!forceRefresh) {
      final cached = DetailCache.peek(href);
      if (cached != null) return Future.value(TrackFetchResult.ok(cached));

      final running = _detailInflight[href];
      if (running != null) return running;
    }

    final fut = _doFetchTrack(summary, forceRefresh: forceRefresh);
    _detailInflight[href] = fut;
    return fut.whenComplete(() {
      if (identical(_detailInflight[href], fut)) _detailInflight.remove(href);
    });
  }

  Future<TrackFetchResult> _doFetchTrack(
    TrackSummary summary, {
    bool forceRefresh = false,
  }) async {
    final href = summary.href;
    if (!forceRefresh) {
      // 先查本地持久化缓存（命中即返回，不发任何网络/WebView 请求）
      final disk = await DetailCache.read(href);
      if (disk != null) return TrackFetchResult.ok(disk);
    }

    final result = await _inner.fetchTrack(summary, forceRefresh: forceRefresh);
    if (result.detail != null) {
      var detail = result.detail!;
      if (forceRefresh) {
        // 手动刷新：保留旧的标注点/相册先展示，但标记为待更新，由页面随后补拉
        final old = DetailCache.peek(href) ?? await DetailCache.read(href);
        if (old != null) {
          detail = detail.copyWithExtras(
            markers: old.markers,
            images: old.images,
            markersLoaded: false,
            imagesLoaded: false,
          );
        }
      }
      DetailCache.save(href, detail);
      return TrackFetchResult.ok(detail);
    }
    if (result.needLogin) {
      // 记录未登录态，首页按钮状态同步
      _authCache = const AuthStatus(loggedIn: false);
      _authAt = DateTime.now();
      unawaited(AuthStore.save(const AuthStatus(loggedIn: false)));
    }
    return result;
  }

  @override
  Future<TrackExtrasResult> fetchTrackExtras(
    TrackSummary summary, {
    bool fetchMarkers = true,
    bool fetchImages = true,
  }) {
    final href = summary.href;
    final running = _extrasInflight[href];
    if (running != null) return running;
    final fut = _doFetchTrackExtras(
      summary,
      fetchMarkers: fetchMarkers,
      fetchImages: fetchImages,
    );
    _extrasInflight[href] = fut;
    return fut.whenComplete(() {
      if (identical(_extrasInflight[href], fut)) _extrasInflight.remove(href);
    });
  }

  Future<TrackExtrasResult> _doFetchTrackExtras(
    TrackSummary summary, {
    required bool fetchMarkers,
    required bool fetchImages,
  }) async {
    final href = summary.href;
    final base = DetailCache.peek(href) ?? await DetailCache.read(href);
    // 只补拉缺失或上次失败的模块；已成功的模块不再重复请求
    final needMarkers = fetchMarkers && (base == null || !base.markersLoaded);
    final needImages = fetchImages && (base == null || !base.imagesLoaded);
    if (!needMarkers && !needImages) {
      return TrackExtrasResult(detail: base);
    }

    final raw = await _inner.fetchTrackExtras(
      summary,
      fetchMarkers: needMarkers,
      fetchImages: needImages,
    );
    final latest = DetailCache.peek(href) ?? base;
    if (latest == null) {
      return raw; // 没有基准详情（正常流程不会发生）
    }

    var next = latest;
    var changed = false;
    if (needMarkers) {
      if (raw.markersOk) {
        next = next.copyWithExtras(
          markers: raw.markers ?? const [],
          markersLoaded: true,
        );
        changed = true;
      } else if (next.markersLoaded) {
        // 刷新失败的模块：保留旧数据展示，但标记为待重试，下次进入自动补拉
        next = next.copyWithExtras(markersLoaded: false);
        changed = true;
      }
    }
    if (needImages) {
      if (raw.imagesOk) {
        next = next.copyWithExtras(
          images: raw.images ?? const [],
          imagesLoaded: true,
        );
        changed = true;
      } else if (next.imagesLoaded) {
        next = next.copyWithExtras(imagesLoaded: false);
        changed = true;
      }
    }
    if (changed) DetailCache.save(href, next);
    if (raw.needLogin) {
      _authCache = const AuthStatus(loggedIn: false);
      _authAt = DateTime.now();
      unawaited(AuthStore.save(const AuthStatus(loggedIn: false)));
    }

    String? err = raw.error;
    if (err == null) {
      if (needMarkers && !raw.markersOk && needImages && !raw.imagesOk) {
        err = '标注点与相册加载失败，下次进入会自动重试';
      } else if (needMarkers && !raw.markersOk) {
        err = '标注点加载失败，下次进入会自动重试';
      } else if (needImages && !raw.imagesOk) {
        err = '相册加载失败，下次进入会自动重试';
      }
    }
    return TrackExtrasResult(
      markers: raw.markers,
      markersOk: raw.markersOk,
      images: raw.images,
      imagesOk: raw.imagesOk,
      requestedMarkers: needMarkers,
      requestedImages: needImages,
      needLogin: raw.needLogin,
      error: err,
      detail: next,
    );
  }

  // ---------------------------------------------------------------- 附近

  static String _nearbyKey(double lat, double lng, int page) =>
      '${lat.toStringAsFixed(4)}|${lng.toStringAsFixed(4)}|$page';

  @override
  Future<NearbyOutcome> fetchNearby(double lat, double lng, {int page = 1}) {
    final key = _nearbyKey(lat, lng, page);
    final entry = _nearbyMem[key];
    if (entry != null && DateTime.now().difference(entry.at) < _nearbyTtl) {
      return Future.value(
        NearbyOutcome.ok(entry.outcome.items, hasMore: entry.outcome.hasMore),
      );
    }
    final running = _nearbyInflight[key];
    if (running != null) return running;

    final fut = _doFetchNearby(lat, lng, page: page, key: key);
    _nearbyInflight[key] = fut;
    return fut.whenComplete(() => _nearbyInflight.remove(key));
  }

  Future<NearbyOutcome> _doFetchNearby(
    double lat,
    double lng, {
    required int page,
    required String key,
  }) async {
    var outcome = await _inner.fetchNearby(lat, lng, page: page);
    if (outcome.error == null) {
      final items = TrackFilter.filterNearby(outcome.items);
      outcome = NearbyOutcome.ok(items, hasMore: outcome.hasMore);
      _nearbyMem[key] = _NearbyEntry(outcome, DateTime.now());
      if (_nearbyMem.length > 16) _nearbyMem.remove(_nearbyMem.keys.first);
    }
    return outcome;
  }

  @override
  bool get supportsStagedNearby => _inner.supportsStagedNearby;

  @override
  Future<NearbyOutcome> fetchNearbyList(
    double lat,
    double lng, {
    int page = 1,
    bool Function()? isStale,
  }) {
    if (isStale?.call() == true) {
      return Future.value(const NearbyOutcome.error('已取消'));
    }
    final key = _nearbyKey(lat, lng, page);
    final entry = _nearbyMem[key];
    if (entry != null && DateTime.now().difference(entry.at) < _nearbyTtl) {
      // 已有完整结果（含轨迹线）：直接当列表用，页面会发现折线齐全而跳过第二段
      return Future.value(
        NearbyOutcome.ok(entry.outcome.items, hasMore: entry.outcome.hasMore),
      );
    }
    final running = _nearbyListInflight[key];
    if (running != null) return running;
    final fut = () async {
      final outcome = await _inner.fetchNearbyList(
        lat,
        lng,
        page: page,
        isStale: isStale,
      );
      if (outcome.error != null) return outcome;
      return NearbyOutcome.ok(
        TrackFilter.filterNearby(outcome.items),
        hasMore: outcome.hasMore,
      );
    }();
    _nearbyListInflight[key] = fut;
    return fut.whenComplete(() => _nearbyListInflight.remove(key));
  }

  @override
  Future<bool> fetchNearbyPaths(
    List<String> ids, {
    required void Function(Map<String, List<List<TrackPoint>>?> paths) onPaths,
    bool Function()? isStale,
  }) {
    if (!_inner.supportsStagedNearby) return Future.value(false);
    return _inner.fetchNearbyPaths(ids, onPaths: onPaths, isStale: isStale);
  }

  @override
  Future<NativeTrackMeta?> fetchTrackMeta(String id) => _inner.fetchTrackMeta(id);

  @override
  Future<RouteCommentsOutcome> fetchRouteComments(
    String routeId, {
    int page = 1,
    int pageSize = 3,
  }) => _inner.fetchRouteComments(routeId, page: page, pageSize: pageSize);

  // ---------------------------------------------------------------- 登录态

  @override
  Future<AuthStatus> checkLogin() async {
    final cached = _authCache;
    final at = _authAt;
    if (cached != null &&
        at != null &&
        DateTime.now().difference(at) < _authTtl) {
      return cached;
    }
    final status = _keepProfile(await _inner.checkLogin());
    // 仅在拿到明确结果时缓存，网络错误不缓存（避免把失败当未登录固化）
    if (status.error == null) {
      _authCache = status;
      _authAt = DateTime.now();
      unawaited(AuthStore.save(status));
    }
    return status;
  }

  @override
  Future<AuthStatus> checkLoginFast() async {
    final status = _keepProfile(await _inner.checkLoginFast());
    if (status.error == null) {
      _authCache = status;
      _authAt = DateTime.now();
      unawaited(AuthStore.save(status));
    }
    return status;
  }

  /// 本次未取到昵称/头像（如弱网或页面未就绪）时，沿用上次已知资料，避免头像闪回默认图。
  AuthStatus _keepProfile(AuthStatus status) {
    if (!status.loggedIn || status.error != null) return status;
    if (status.nickname != null && status.avatarUrl != null) return status;
    final prev = AuthStore.cached ?? _authCache;
    if (prev == null || !prev.loggedIn) return status;
    return AuthStatus(
      loggedIn: true,
      username: status.username ?? prev.username,
      nickname: status.nickname ?? prev.nickname,
      avatarUrl: status.avatarUrl ?? prev.avatarUrl,
    );
  }

  @override
  Future<LoginLaunch> openLogin() async {
    // 打开登录入口后登录态可能变化，清掉旧缓存
    _authCache = null;
    _authAt = null;
    return _inner.openLogin();
  }

  @override
  Future<LoginResult> login(String username, String password) async {
    _authCache = null;
    _authAt = null;
    final result = await _inner.login(username, password);
    final status = result.status;
    if (result.ok && status != null) {
      _authCache = status;
      _authAt = DateTime.now();
      unawaited(AuthStore.save(status));
    }
    return result;
  }

  @override
  Future<SmsCodeResult> sendSmsCode(String phone) => _inner.sendSmsCode(phone);

  @override
  Future<LoginResult> loginWithSms(String phone, String code) async {
    _authCache = null;
    _authAt = null;
    final result = await _inner.loginWithSms(phone, code);
    final status = result.status;
    if (result.ok && status != null) {
      _authCache = status;
      _authAt = DateTime.now();
      unawaited(AuthStore.save(status));
    }
    return result;
  }

  // ---------------------------------------------------------------- 城市

  @override
  Future<CityResult> detectCity({double? lat, double? lng}) async {
    final withCoords = lat != null && lng != null;
    if (!withCoords) {
      final cached = _cityCache;
      final at = _cityAt;
      if (cached != null &&
          at != null &&
          DateTime.now().difference(at) < _cityTtl) {
        return cached;
      }
      // 启动时先用上次持久化的城市秒开，同时后台刷新
      final saved = await SearchCache.lastCityInfo();
      if (cached == null && saved != null && saved.city.isNotEmpty) {
        final age = DateTime.now().difference(saved.at);
        final fallback = CityResult(saved.city, raw: saved.city);
        if (age >= Duration.zero && age < _cityTtl) {
          _cityCache = fallback;
          _cityAt = saved.at;
          return fallback;
        }
      }
    }
    final result = await _inner.detectCity(lat: lat, lng: lng);
    if (!result.fromDefault) {
      _cityCache = result;
      _cityAt = DateTime.now();
      unawaited(SearchCache.saveCity(result.city));
      return result;
    }
    if (withCoords) {
      // 坐标反查失败时退回 IP/缓存定位
      return detectCity();
    }
    // 联网定位失败：沿用上次缓存的城市，避免老用户被重置回默认城市。
    // 必须同时写入时间戳，否则下次调用因 _cityAt == null 判定缓存失效，
    // 每次都会重新联网定位，弱网下反复产生高延迟请求。
    final saved = await SearchCache.lastCityInfo();
    if (saved != null && saved.city.isNotEmpty) {
      final fallback = CityResult(saved.city, raw: saved.city);
      _cityCache = fallback;
      _cityAt = DateTime.now();
      return fallback;
    }
    return result;
  }
}

class _NearbyEntry {
  const _NearbyEntry(this.outcome, this.at);

  final NearbyOutcome outcome;
  final DateTime at;
}
