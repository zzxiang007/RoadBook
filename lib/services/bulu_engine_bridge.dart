import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;

import '../models/track_models.dart';
import '../utils/error_sanitizer.dart';
import 'bulu_data_source.dart';

/// Web 预览专用：通过本机桥接服务读取两步路真实数据。
///
/// 桥接服务在已登录的浏览器会话里执行与 Android WebView 相同的取数脚本，
/// 因此这里展示的数据与真机拿到的一致，而非内置演示数据。
class BridgeBuluEngine implements BuluDataSource {
  BridgeBuluEngine({this.baseUrl = 'http://127.0.0.1:8097'});

  final String baseUrl;

  // 复用连接，避免每次请求重新握手
  final http.Client _client = http.Client();

  @override
  String get modeLabel => '真实数据（本机 · 两步路实时）';

  @override
  bool get requiresLogin => true;

  @override
  Widget? buildOffscreenHost() => null;

  @override
  Future<void> warmUp() async {}

  @override
  Future<TrackExtrasResult> fetchTrackExtras(
    TrackSummary summary, {
    bool fetchMarkers = true,
    bool fetchImages = true,
  }) async => const TrackExtrasResult();

  Future<Map<String, dynamic>?> _get(
    String path,
    Map<String, String> query, {
    Duration timeout = const Duration(seconds: 15),
  }) async {
    final uri = Uri.parse('$baseUrl$path').replace(queryParameters: query);
    try {
      final resp = await _client.get(uri).timeout(timeout);
      if (resp.statusCode != 200) {
        return {'error': '取数服务返回异常（${resp.statusCode}）'};
      }
      final data = jsonDecode(utf8.decode(resp.bodyBytes));
      if (data is Map<String, dynamic>) return data;
      return {'error': '取数服务返回格式异常'};
    } catch (e) {
      return {'error': sanitizeError(e, fallback: '无法连接本机取数服务，请确认桥接服务已启动')};
    }
  }

  /// 统一解析服务端错误：优先用清洗后的中文提示，绝不把原始报文抛给界面。
  static String _errorOf(Map<String, dynamic>? data, String fallback) {
    if (data == null) return fallback;
    final raw = data['message'] ?? data['error'];
    return sanitizeError(raw, fallback: fallback);
  }

  @override
  Future<SearchOutcome> search(String keyword, {int page = 1}) async {
    final data = await _get('/api/search', {
      'keyword': keyword.trim(),
      'page': '$page',
    }, timeout: const Duration(seconds: 18));
    if (data == null) return SearchOutcome.error(sanitizeError('取数服务无响应'));
    if (data['error'] != null) {
      return SearchOutcome.error(_errorOf(data, '搜索失败，请稍后重试'));
    }
    final rawItems = (data['items'] as List?) ?? const [];
    final items = <TrackSummary>[];
    for (final raw in rawItems) {
      if (raw is Map) {
        items.add(TrackSummary.fromRaw(Map<String, dynamic>.from(raw)));
      }
    }
    if (items.isEmpty && data['empty'] == true) {
      return const SearchOutcome.ok([]);
    }
    return SearchOutcome.ok(items, hasMore: data['hasMore'] == true);
  }

  @override
  Future<TrackFetchResult> fetchTrack(
    TrackSummary summary, {
    bool forceRefresh = false,
  }) async {
    final data = await _get('/api/detail', {
      'href': summary.href,
    }, timeout: const Duration(seconds: 26));
    if (data == null) return TrackFetchResult.error(sanitizeError('取数服务无响应'));
    if (data['needLogin'] == true) return const TrackFetchResult.needLogin();
    if (data['error'] != null) {
      return TrackFetchResult.error(_errorOf(data, '轨迹加载失败，请稍后重试'));
    }
    final detailRaw = data['detail'];
    if (detailRaw is! Map) return TrackFetchResult.error('轨迹数据格式异常');
    final detail = _parseDetail(detailRaw);
    if (detail == null) {
      return TrackFetchResult.error('该轨迹没有可用的轨迹点（可能已删除或设为私有）。');
    }
    return TrackFetchResult.ok(detail);
  }

  @override
  Future<NativeTrackMeta?> fetchTrackMeta(String id) async => null;

  @override
  Future<RouteCommentsOutcome> fetchRouteComments(
    String routeId, {
    int page = 1,
    int pageSize = 3,
  }) async => const RouteCommentsOutcome.ok([], hasMore: false);

  @override
  Future<AuthStatus> checkLogin() async {
    final data = await _get(
      '/api/status',
      const {},
      timeout: const Duration(seconds: 4),
    );
    if (data == null) return const AuthStatus(loggedIn: false);
    if (data['error'] != null) {
      return AuthStatus(loggedIn: false, error: _errorOf(data, '登录态检测失败'));
    }
    final username = data['username']?.toString();
    return AuthStatus(
      loggedIn: data['logged'] == true,
      username: (username == null || username.isEmpty) ? null : username,
    );
  }

  @override
  Future<AuthStatus> checkLoginFast() async {
    final data = await _get('/api/status', const {
      'fast': '1',
    }, timeout: const Duration(seconds: 3));
    if (data == null) return const AuthStatus(loggedIn: false);
    final username = data['username']?.toString();
    return AuthStatus(
      loggedIn: data['logged'] == true,
      username: (username == null || username.isEmpty) ? null : username,
      error: data['error'] == null ? null : _errorOf(data, '登录态检测失败'),
    );
  }

  @override
  Future<LoginResult> login(String username, String password) async =>
      const LoginResult.error('网页预览不支持账号密码直接登录，请使用 APK 版本');

  @override
  Future<SmsCodeResult> sendSmsCode(String phone) async =>
      const SmsCodeResult.error('网页预览不支持短信验证码登录，请使用 APK 版本');

  @override
  Future<LoginResult> loginWithSms(String phone, String code) async =>
      const LoginResult.error('网页预览不支持短信验证码登录，请使用 APK 版本');

  @override
  Future<LoginLaunch> openLogin() async {
    final data = await _get(
      '/api/login',
      const {},
      timeout: const Duration(seconds: 6),
    );
    final error = data?['error'];
    if (error != null) {
      return LoginLaunch(
        LoginKind.externalBrowser,
        message:
            '自动打开登录页失败：${sanitizeError(error, fallback: '请手动打开 Edge 窗口登录')}',
      );
    }
    return const LoginLaunch(
      LoginKind.externalBrowser,
      message: '已在 Edge 窗口打开两步路登录页，登录完成后回到这里会自动检测。',
    );
  }

  @override
  Future<CityResult> detectCity({double? lat, double? lng}) async {
    final data = await _get(
      '/api/city',
      const {},
      timeout: const Duration(seconds: 9),
    );
    final raw = data?['city']?.toString().trim();
    if (raw != null && raw.isNotEmpty) {
      return CityResult(_normalizeCity(raw), raw: raw);
    }
    return const CityResult('武汉', raw: '武汉市', fromDefault: true);
  }

  /// 去掉行政后缀，得到用于搜索的短城市名。
  static String _normalizeCity(String city) {
    var c = city.trim();
    c = c.replaceFirst(RegExp(r'(市|地区|自治州|盟)$'), '');
    const provinces = [
      '内蒙古自治区',
      '广西壮族自治区',
      '西藏自治区',
      '宁夏回族自治区',
      '新疆维吾尔自治区',
      '北京',
      '上海',
      '天津',
      '重庆',
    ];
    for (final p in provinces) {
      if (c == p || c == '$p市') return c.replaceFirst(RegExp(r'市$'), '');
    }
    return c;
  }

  @override
  Future<NearbyOutcome> fetchNearby(
    double lat,
    double lng, {
    int page = 1,
  }) async {
    final data = await _get('/api/nearby', {
      'lat': lat.toString(),
      'lng': lng.toString(),
      'page': '$page',
    }, timeout: const Duration(seconds: 30));
    if (data == null) return NearbyOutcome.error(sanitizeError('取数服务无响应'));
    if (data['needLogin'] == true) {
      return const NearbyOutcome.error('未登录两步路，请先登录', needLogin: true);
    }
    if (data['error'] != null) {
      return NearbyOutcome.error(_errorOf(data, '附近轨迹加载失败，请稍后重试'));
    }
    final rawItems = (data['items'] as List?) ?? const [];
    final items = <NearbyTrack>[];
    for (final raw in rawItems) {
      if (raw is! Map) continue;
      final paths = <List<TrackPoint>>[];
      final rawPaths = (raw['paths'] as List?) ?? const [];
      for (final rp in rawPaths) {
        if (rp is! List) continue;
        final pts = <TrackPoint>[];
        for (final pair in rp) {
          if (pair is! List || pair.length < 2) continue;
          final la = (pair[0] as num?)?.toDouble();
          final ln = (pair[1] as num?)?.toDouble();
          if (la == null || ln == null) continue;
          pts.add(TrackPoint(lat: la, lng: ln));
        }
        if (pts.isNotEmpty) paths.add(pts);
      }
      items.add(
        NearbyTrack(
          id: (raw['id'] ?? '').toString(),
          title: (raw['title'] ?? '未命名轨迹').toString(),
          distanceKm: (raw['distanceKm'] as num?)?.toDouble(),
          distanceFromPointKm: (raw['distanceFromPointKm'] as num?)?.toDouble(),
          ascentMeters: (raw['ascentMeters'] as num?)?.toDouble(),
          maxEle: (raw['maxEle'] as num?)?.toDouble(),
          paths: paths,
          publishDate: (raw['publishDate']?.toString() ?? '').isEmpty
              ? null
              : raw['publishDate'].toString(),
          downloads: (raw['downloads'] as num?)?.toInt(),
        ),
      );
    }
    return NearbyOutcome.ok(items, hasMore: data['hasMore'] == true);
  }

  // 桥接数据源不支持分阶段加载：页面改用一次性 fetchNearby
  @override
  bool get supportsStagedNearby => false;

  @override
  Future<NearbyOutcome> fetchNearbyList(
    double lat,
    double lng, {
    int page = 1,
    bool Function()? isStale,
  }) => fetchNearby(lat, lng, page: page);

  @override
  Future<bool> fetchNearbyPaths(
    List<String> ids, {
    required void Function(Map<String, List<List<TrackPoint>>?> paths) onPaths,
    bool Function()? isStale,
  }) async => false;

  TrackDetail? _parseDetail(Map raw) {
    final segments = <List<TrackPoint>>[];
    final rawSegs = (raw['segments'] as List?) ?? const [];
    for (final rawSeg in rawSegs) {
      if (rawSeg is! List) continue;
      final seg = <TrackPoint>[];
      for (final rp in rawSeg) {
        if (rp is! List || rp.length < 2) continue;
        final lat = (rp[0] as num?)?.toDouble();
        final lng = (rp[1] as num?)?.toDouble();
        if (lat == null || lng == null) continue;
        seg.add(
          TrackPoint(
            lat: lat,
            lng: lng,
            ele: rp.length > 2 ? (rp[2] as num?)?.toDouble() : null,
            timeMs: rp.length > 3 ? (rp[3] as num?)?.toInt() : null,
            speed: rp.length > 4 ? (rp[4] as num?)?.toDouble() : null,
          ),
        );
      }
      if (seg.isNotEmpty) segments.add(seg);
    }
    if (segments.isEmpty) return null;
    final markers = <TrackMarker>[];
    final rawMarkers = (raw['markers'] as List?) ?? const [];
    for (final rm in rawMarkers) {
      if (rm is! Map) continue;
      final lat = (rm['lat'] as num?)?.toDouble();
      final lng = (rm['lng'] as num?)?.toDouble();
      if (lat == null || lng == null) continue;
      markers.add(
        TrackMarker(
          lat: lat,
          lng: lng,
          name: (rm['name'] ?? '标注点').toString(),
          desc: rm['desc']?.toString(),
          ele: (rm['ele'] as num?)?.toDouble(),
        ),
      );
    }
    final images = <String>[];
    final rawImages = (raw['images'] as List?) ?? const [];
    for (final v in rawImages) {
      final u = v.toString().trim();
      if (u.isNotEmpty && !images.contains(u)) images.add(u);
    }

    return TrackDetail(
      trackId: (raw['trackId'] ?? '').toString(),
      title: (raw['title'] ?? '').toString(),
      segments: segments,
      markers: markers,
      images: images,
    );
  }
}
