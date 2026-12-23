import 'dart:async';
import 'dart:isolate';

import 'package:flutter/widgets.dart';

import '../models/track_models.dart';
import 'bulu_data_source.dart';
import 'bulu_native_api.dart';

/// 两步路 App 原生接口数据引擎：HTTP 直连，不依赖 WebView / 网页接口。
class NativeBuluEngine implements BuluDataSource {
  NativeBuluEngine({BuluNativeApi? api}) : _api = api ?? BuluNativeApi();

  final BuluNativeApi _api;

  // 刷新后补拉附属模块时复用刚下载的详情，避免同一轨迹短时间重复下载
  final Map<String, _RecentDetail> _recentDetails = {};
  // 附近轨迹折线内存缓存，避免同一片区域反复下载轨迹文件
  final Map<String, List<List<TrackPoint>>> _pathCache = {};

  static const int _nearbyWorkers = 3;

  @override
  String get modeLabel => '两步路原生接口';

  @override
  bool get requiresLogin => false;

  @override
  Widget? buildOffscreenHost() => null;

  @override
  Future<void> warmUp() async {}

  // ---------------------------------------------------------------- 搜索

  @override
  Future<SearchOutcome> search(String keyword, {int page = 1}) async {
    final kw = keyword.trim();
    if (kw.isEmpty) return const SearchOutcome.ok([], hasMore: false);
    try {
      final items = await _api.searchTracks(kw, page: page);
      return SearchOutcome.ok(
        items,
        hasMore: items.length >= BuluNativeApi.searchPageSize,
      );
    } on BuluApiException catch (e) {
      if (_isLoginLimited(e.message)) {
        // 匿名接口翻到上限后站点才提示登录：后续页当作已到底，不再向界面抛登录引导。
        if (page > 1) return const SearchOutcome.ok([], hasMore: false);
        return const SearchOutcome.error('暂时无法搜索该关键词，请换个关键词试试');
      }
      return SearchOutcome.error(e.message);
    } catch (_) {
      return const SearchOutcome.error('搜索失败，请检查网络后重试');
    }
  }

  static bool _isLoginLimited(String message) =>
      message.contains('登录') || message.contains('登陆');

  // ---------------------------------------------------------------- 详情

  static String _trackIdOf(Uri uri) {
    String id = '';
    final m = RegExp(
      r'^/track/t-(.+)\.htm$',
      caseSensitive: false,
    ).firstMatch(uri.path);
    if (m != null) id = m.group(1) ?? '';
    if (id.isEmpty) id = uri.queryParameters['trackId'] ?? '';
    for (var i = 0; i < 3 && id.contains('%'); i++) {
      try {
        final next = Uri.decodeComponent(id);
        if (next == id) break;
        id = next;
      } catch (_) {
        break;
      }
    }
    return id.trim();
  }

  Future<({String? id, String? title, String? error, NativeTrackMeta? meta})>
  _resolveTrackId(TrackSummary summary) async {
    final href = summary.href;
    final url = href.startsWith('http') ? href : 'https://www.2bulu.com$href';
    final uri = Uri.tryParse(url);
    if (uri == null)
      return (id: null, title: null, error: '轨迹编号无效，请返回重试', meta: null);
    if (RegExp(
      r'^/(?:mc/)?route/detail/?$',
      caseSensitive: false,
    ).hasMatch(uri.path)) {
      final rid =
          (uri.queryParameters['id'] ?? uri.queryParameters['routeId'] ?? '')
              .trim();
      if (rid.isEmpty)
        return (id: null, title: null, error: '线路编号无效，请返回重试', meta: null);
      try {
        final r = await _api.routeTrack(rid);
        if (r == null)
          return (id: null, title: null, error: '线路解析失败，请检查网络后重试', meta: null);
        return (id: r.trackId, title: r.title, error: null, meta: r.meta);
      } on BuluApiException catch (e) {
        return (id: null, title: null, error: e.message, meta: null);
      } catch (_) {
        return (id: null, title: null, error: '线路解析失败，请检查网络后重试', meta: null);
      }
    }
    final id = _trackIdOf(uri);
    if (id.isEmpty)
      return (id: null, title: null, error: '轨迹编号无效，请返回重试', meta: null);
    // 网页分享链接里的编号是加密串，原生接口只认真实数字编号：用分享文本自带的标题反查。
    if (!RegExp(r'^\d+$').hasMatch(id)) {
      final title = _preferredTitle(summary);
      if (title.isNotEmpty) {
        try {
          final candidates = await _api.searchTracks(title);
          final picked = pickTrackIdByTitle(candidates, title);
          if (picked != null)
            return (id: picked, title: null, error: null, meta: null);
        } catch (_) {}
      }
      return (
        id: null,
        title: null,
        error: '这条分享链接无法直接解析，请把轨迹标题和链接一起粘贴后重试',
        meta: null,
      );
    }
    return (id: id, title: null, error: null, meta: null);
  }

  Future<TrackDetail> _loadDetail(
    String id, {
    String fallbackTitle = '',
  }) async {
    final kml = await _api.downloadTrackKml(id);
    return Isolate.run(
      () => parseTrackKml(kml, trackId: id, fallbackTitle: fallbackTitle),
    );
  }

  Future<NativeTrackMeta?> _safeSimpleMeta(String id) async {
    try {
      return await _api.fetchTrackSimpleInfo(id);
    } catch (_) {
      return null;
    }
  }

  /// 轨迹文件与原生基础信息并发拉取；原生信息失败不影响轨迹加载。
  Future<TrackDetail> _buildDetail(
    String id, {
    String fallbackTitle = '',
    NativeTrackMeta? routeMeta,
    NativeTrackMeta? summaryMeta,
  }) async {
    final results = await Future.wait<Object?>([
      _loadDetail(id, fallbackTitle: fallbackTitle),
      _safeSimpleMeta(id),
    ]);
    var detail = results[0] as TrackDetail;
    final meta = NativeTrackMeta.merge([
      summaryMeta,
      routeMeta,
      results[1] as NativeTrackMeta?,
    ]);
    detail = detail.copyWithMeta(meta);
    return detail;
  }

  /// 优先使用列表/分享带来的轨迹名；通用占位标题时回退到轨迹文件里的名称。
  static String _preferredTitle(TrackSummary summary, {String? resolvedTitle}) {
    final route = (resolvedTitle ?? '').trim();
    if (route.isNotEmpty) return route;
    final clean = summary.cleanTitle.trim().isNotEmpty
        ? summary.cleanTitle.trim()
        : summary.title.trim();
    if (clean.isEmpty) return '';
    const generic = {'分享的轨迹', '未命名轨迹', '两步路', '轨迹'};
    if (generic.contains(clean)) return '';
    return clean;
  }

  @override
  Future<TrackFetchResult> fetchTrack(
    TrackSummary summary, {
    bool forceRefresh = false,
  }) async {
    final resolved = await _resolveTrackId(summary);
    if (resolved.id == null) {
      return TrackFetchResult.error(resolved.error ?? '轨迹编号无效，请返回重试');
    }
    final id = resolved.id!;
    try {
      final fallback = summary.cleanTitle.isNotEmpty
          ? summary.cleanTitle
          : summary.title;
      var detail = await _buildDetail(
        id,
        fallbackTitle: fallback,
        routeMeta: resolved.meta,
        summaryMeta: summary.meta,
      );
      final preferred = _preferredTitle(summary, resolvedTitle: resolved.title);
      if (preferred.isNotEmpty && preferred != detail.title) {
        detail = detail.copyWithTitle(preferred);
      }
      _recentDetails[id] = _RecentDetail(detail, DateTime.now());
      return TrackFetchResult.ok(detail);
    } on BuluApiException catch (e) {
      return TrackFetchResult.error(e.message);
    } catch (_) {
      return const TrackFetchResult.error('轨迹加载失败，请稍后重试');
    }
  }

  @override
  Future<TrackExtrasResult> fetchTrackExtras(
    TrackSummary summary, {
    bool fetchMarkers = true,
    bool fetchImages = true,
  }) async {
    if (!fetchMarkers && !fetchImages) return const TrackExtrasResult();
    final resolved = await _resolveTrackId(summary);
    if (resolved.id == null) {
      return TrackExtrasResult(
        requestedMarkers: fetchMarkers,
        requestedImages: fetchImages,
        error: resolved.error ?? '轨迹编号无效',
      );
    }
    final id = resolved.id!;
    TrackDetail? detail;
    final recent = _recentDetails[id];
    if (recent != null &&
        DateTime.now().difference(recent.at) < const Duration(seconds: 90)) {
      detail = recent.detail;
    } else {
      try {
        final fallback = summary.cleanTitle.isNotEmpty
            ? summary.cleanTitle
            : summary.title;
        detail = await _buildDetail(
          id,
          fallbackTitle: fallback,
          routeMeta: resolved.meta,
          summaryMeta: summary.meta,
        );
        final preferred = _preferredTitle(
          summary,
          resolvedTitle: resolved.title,
        );
        if (preferred.isNotEmpty && preferred != detail.title) {
          detail = detail.copyWithTitle(preferred);
        }
        _recentDetails[id] = _RecentDetail(detail, DateTime.now());
      } on BuluApiException catch (e) {
        return TrackExtrasResult(
          requestedMarkers: fetchMarkers,
          requestedImages: fetchImages,
          error: e.message,
        );
      } catch (_) {
        return TrackExtrasResult(
          requestedMarkers: fetchMarkers,
          requestedImages: fetchImages,
          error: '附属内容加载失败，下次进入会自动重试',
        );
      }
    }
    return TrackExtrasResult(
      markers: fetchMarkers ? detail.markers : null,
      markersOk: fetchMarkers,
      images: fetchImages ? detail.images : null,
      imagesOk: fetchImages,
      requestedMarkers: fetchMarkers,
      requestedImages: fetchImages,
      detail: detail,
    );
  }

  // ---------------------------------------------------------------- 路评

  @override
  Future<RouteCommentsOutcome> fetchRouteComments(
    String routeId, {
    int page = 1,
    int pageSize = 3,
  }) async {
    final id = routeId.trim();
    if (id.isEmpty) return const RouteCommentsOutcome.ok([], hasMore: false);
    try {
      return await _api.fetchRouteComments(id, page: page, pageSize: pageSize);
    } on BuluApiException catch (e) {
      return RouteCommentsOutcome.error(e.message);
    } catch (_) {
      return const RouteCommentsOutcome.error('路评加载失败');
    }
  }

  // ---------------------------------------------------------------- 附近线路

  @override
  bool get supportsStagedNearby => true;

  @override
  Future<NearbyOutcome> fetchNearbyList(
    double lat,
    double lng, {
    int page = 1,
    bool Function()? isStale,
  }) async {
    if (isStale?.call() == true) return const NearbyOutcome.error('已取消');
    try {
      return await _api.fetchRouteList(lat, lng, page: page);
    } on BuluApiException catch (e) {
      return NearbyOutcome.error(e.message);
    } catch (_) {
      return const NearbyOutcome.error('附近轨迹加载失败，请稍后重试');
    }
  }

  @override
  Future<NearbyOutcome> fetchNearby(
    double lat,
    double lng, {
    int page = 1,
  }) async {
    final list = await fetchNearbyList(lat, lng, page: page);
    if (list.error != null || list.items.isEmpty) return list;
    final loaded = <String, List<List<TrackPoint>>?>{};
    await fetchNearbyPaths([
      for (final t in list.items) t.id,
    ], onPaths: (batch) => loaded.addAll(batch));
    final merged = <NearbyTrack>[];
    for (final t in list.items) {
      final paths = loaded[t.id];
      merged.add(
        NearbyTrack(
          id: t.id,
          title: t.title,
          distanceKm: t.distanceKm,
          distanceFromPointKm: t.distanceFromPointKm,
          ascentMeters: t.ascentMeters,
          maxEle: t.maxEle,
          paths: paths ?? const [],
          publishDate: t.publishDate,
          downloads: t.downloads,
          summary: t.summary,
        ),
      );
    }
    return NearbyOutcome.ok(merged, hasMore: list.hasMore);
  }

  Future<List<List<TrackPoint>>> _pathsOf(String id) async {
    final cached = _pathCache[id];
    if (cached != null) return cached;
    final detail = await _loadDetail(id);
    final paths = [
      for (final seg in detail.segments)
        if (seg.length > 1) seg,
    ];
    if (paths.isNotEmpty) {
      _pathCache[id] = paths;
      if (_pathCache.length > 120) _pathCache.remove(_pathCache.keys.first);
    }
    return paths;
  }

  @override
  Future<bool> fetchNearbyPaths(
    List<String> ids, {
    required void Function(Map<String, List<List<TrackPoint>>?> paths) onPaths,
    bool Function()? isStale,
  }) async {
    if (ids.isEmpty) return true;
    final queue = List<String>.from(ids);
    var cancelled = false;

    Future<void> worker() async {
      while (queue.isNotEmpty && !cancelled) {
        if (isStale?.call() == true) {
          cancelled = true;
          return;
        }
        final id = queue.removeAt(0);
        try {
          final paths = await _pathsOf(id);
          if (paths.isNotEmpty) {
            if (isStale?.call() != true) onPaths({id: paths});
          } else if (isStale?.call() != true) {
            onPaths({id: null});
          }
        } catch (_) {
          if (isStale?.call() != true) onPaths({id: null});
        }
      }
    }

    final workers = <Future<void>>[];
    for (var i = 0; i < _nearbyWorkers && i < queue.length; i++) {
      workers.add(worker());
    }
    await Future.wait(workers);
    return true;
  }

  @override
  Future<NativeTrackMeta?> fetchTrackMeta(String id) async {
    final clean = id.trim();
    if (clean.isEmpty) return null;
    return _safeSimpleMeta(clean);
  }

  // ---------------------------------------------------------------- 登录态 / 城市

  @override
  Future<AuthStatus> checkLogin() async => const AuthStatus(loggedIn: false);

  @override
  Future<AuthStatus> checkLoginFast() async =>
      const AuthStatus(loggedIn: false);

  @override
  Future<LoginLaunch> openLogin() async =>
      const LoginLaunch(LoginKind.inAppWebView);

  @override
  Future<LoginResult> login(String username, String password) async =>
      const LoginResult.error('原生接口免登录，无需账号登录');

  @override
  Future<SmsCodeResult> sendSmsCode(String phone) async =>
      const SmsCodeResult.error('原生接口免登录，无需短信验证码');

  @override
  Future<LoginResult> loginWithSms(String phone, String code) async =>
      const LoginResult.error('原生接口免登录，无需账号登录');

  static String _normalizeCity(String city) {
    var c = city.trim();
    c = c.replaceFirst(RegExp(r'(市|地区|自治州|盟)$'), '');
    const municipalities = ['北京', '上海', '天津', '重庆'];
    for (final p in municipalities) {
      if (c == p || c == '$p市') return p;
    }
    return c.isEmpty ? '武汉' : c;
  }

  @override
  Future<CityResult> detectCity({double? lat, double? lng}) async {
    if (lat == null || lng == null) {
      try {
        final ip = await _api.ipCity();
        if (ip != null && ip.isNotEmpty) {
          return CityResult(_normalizeCity(ip), raw: ip);
        }
      } catch (_) {}
      return const CityResult('武汉', fromDefault: true);
    }
    try {
      final raw = await _api.cityFromCoords(lat, lng);
      if (raw != null && raw.isNotEmpty) {
        return CityResult(_normalizeCity(raw), raw: raw);
      }
    } catch (_) {}
    return const CityResult('武汉', fromDefault: true);
  }
}

class _RecentDetail {
  const _RecentDetail(this.detail, this.at);

  final TrackDetail detail;
  final DateTime at;
}
