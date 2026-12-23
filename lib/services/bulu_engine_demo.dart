import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../models/track_models.dart';
import 'bulu_data_source.dart';

/// 演示数据源：仅在 Web 预览（没有 WebView 插件）时使用，方便在电脑上检查界面。
class DemoBuluEngine implements BuluDataSource {
  @override
  String get modeLabel => '演示数据（Web 预览）';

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

  static const _samples = <String, List<String>>{
    '东湖': ['东湖绿道环湖经典线（示例）', '磨山楚天台登山环线（示例）', '东湖七山连纵（示例）'],
    '八分山': ['江夏八分山环线（示例）'],
  };

  @override
  Future<SearchOutcome> search(String keyword, {int page = 1}) async {
    await Future<void>.delayed(const Duration(milliseconds: 600));
    final key = keyword.trim();
    final titles =
        _samples[key] ?? ['$key 徒步环线（示例）', '$key 亲子轻量线（示例）', '$key 全程穿越线（示例）'];
    final items = <TrackSummary>[];
    for (var i = 0; i < titles.length; i++) {
      items.add(
        TrackSummary(
          href: '/track/demo-$i.htm',
          title:
              '【${i == 2 ? '骑行' : '步行'}】${i == 0 ? ' 官方 ' : ' '}${titles[i]}',
          typeLabel: i == 2 ? '骑行' : '步行',
          cleanTitle: titles[i],
          official: i == 0,
          author: ['山野行者', '江城徒步客', '东湖骑行队'][i % 3],
          region: '武汉 - ${['武昌', '洪山', '江夏'][i % 3]}',
          distanceKm: [12.6, 5.8, 32.4][i % 3],
          likes: 120 + i * 37,
          downloads: 860 + i * 210,
          collects: 90 + i * 25,
        ),
      );
    }
    return SearchOutcome.ok(items);
  }

  @override
  Future<TrackFetchResult> fetchTrack(
    TrackSummary summary, {
    bool forceRefresh = false,
  }) async {
    await Future<void>.delayed(const Duration(milliseconds: 500));
    final seed = summary.href.hashCode;
    // 以武汉东湖磨山附近为中心，生成一条闭环轨迹
    const centerLat = 30.5515;
    const centerLng = 114.4235;
    final points = <TrackPoint>[];
    const total = 420;
    final baseTime = DateTime(2026, 12, 6, 8, 30).millisecondsSinceEpoch;
    for (var i = 0; i <= total; i++) {
      final t = i / total * 2 * math.pi;
      final wobble = math.sin(t * 3 + seed % 7) * 0.35 + math.sin(t * 7) * 0.12;
      final rLat = 0.012 + 0.003 * math.sin(t * 2 + 1.2 + wobble * 0.2);
      final rLng = 0.020 + 0.004 * math.cos(t + 0.4) + wobble * 0.004;
      final lat = centerLat + rLat * math.cos(t) * (1 + 0.08 * wobble);
      final lng = centerLng + rLng * math.sin(t);
      final ele =
          28 +
          96 * math.pow((math.sin(t * 2.5) + 1) / 2, 1.6) +
          6 * math.sin(t * 13) +
          3 * math.sin(t * 31 + 1.0);
      points.add(
        TrackPoint(
          lat: lat,
          lng: lng,
          ele: ele.toDouble(),
          timeMs: baseTime + (i * 156000 / 2).round(),
          speed: 1.2 + 0.5 * math.sin(t * 5),
        ),
      );
    }
    final detail = TrackDetail(
      trackId: 'demo',
      title: summary.cleanTitle,
      segments: [points],
      markers: [
        TrackMarker(
          lat: points.first.lat,
          lng: points.first.lng,
          name: '起点 · 湖光序曲',
          desc: '停车场与补给点',
        ),
        TrackMarker(
          lat: centerLat + 0.011,
          lng: centerLng + 0.004,
          name: '磨山楚天台',
          desc: '登高望远，可俯瞰东湖',
        ),
        TrackMarker(
          lat: centerLat - 0.006,
          lng: centerLng + 0.016,
          name: '落雁岛观鸟点',
          desc: '秋冬有候鸟',
        ),
        TrackMarker(
          lat: points.last.lat,
          lng: points.last.lng,
          name: '终点 · 湖光序曲',
          desc: '回到起点',
        ),
      ],
      images: const [
        'https://images.unsplash.com/photo-1506905925346-21bda4d32df4?w=800&q=70',
        'https://images.unsplash.com/photo-1464822759023-fed622ff2c3b?w=800&q=70',
        'https://images.unsplash.com/photo-1551632811-561732d1e306?w=800&q=70',
      ],
    );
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
    await Future<void>.delayed(const Duration(milliseconds: 200));
    return const AuthStatus(loggedIn: true, username: '演示用户');
  }

  @override
  Future<AuthStatus> checkLoginFast() => checkLogin();

  @override
  Future<LoginResult> login(String username, String password) async =>
      const LoginResult.error('演示模式无需登录');

  @override
  Future<SmsCodeResult> sendSmsCode(String phone) async =>
      const SmsCodeResult.error('演示模式无需登录');

  @override
  Future<LoginResult> loginWithSms(String phone, String code) async =>
      const LoginResult.error('演示模式无需登录');

  @override
  Future<LoginLaunch> openLogin() async {
    return const LoginLaunch(LoginKind.inAppWebView, message: '演示模式无需登录');
  }

  @override
  Future<CityResult> detectCity({double? lat, double? lng}) async {
    await Future<void>.delayed(const Duration(milliseconds: 300));
    return const CityResult('武汉', raw: '武汉市');
  }

  @override
  Future<NearbyOutcome> fetchNearby(
    double lat,
    double lng, {
    int page = 1,
  }) async {
    await Future<void>.delayed(const Duration(milliseconds: 500));
    const titles = ['东湖绿道环线（示例）', '磨山登山线（示例）', '七山连纵（示例）', '湖边轻松走（示例）'];
    final items = <NearbyTrack>[];
    for (var k = 0; k < titles.length; k++) {
      final points = <TrackPoint>[];
      final radius = 0.008 + k * 0.004;
      for (var i = 0; i <= 160; i++) {
        final t = i / 160 * 2 * math.pi;
        points.add(
          TrackPoint(
            lat: lat + radius * math.cos(t) * (1 + 0.12 * math.sin(3 * t)),
            lng: lng + radius * 1.4 * math.sin(t),
          ),
        );
      }
      items.add(
        NearbyTrack(
          id: 'demo-$k',
          title: titles[k],
          distanceKm: 5.2 + k * 3.1,
          distanceFromPointKm: 0.3 + k * 0.7,
          ascentMeters: 180.0 + k * 90,
          maxEle: 240.0 + k * 60,
          publishDate: '2025-11-0${k + 1}',
          downloads: 128 + k * 36,
          paths: [points],
        ),
      );
    }
    return NearbyOutcome.ok(items);
  }

  // 演示数据源不支持分阶段加载：页面改用一次性 fetchNearby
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
}
