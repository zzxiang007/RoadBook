import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:roadbook/models/track_models.dart';
import 'package:roadbook/services/auth_store.dart';
import 'package:roadbook/services/bulu_data_source.dart';
import 'package:roadbook/services/cached_bulu_engine.dart';
import 'package:roadbook/services/detail_cache.dart';
import 'package:roadbook/services/file_json_store.dart';
import 'package:roadbook/services/nearby_cache.dart';
import 'package:roadbook/services/search_cache.dart';
import 'package:roadbook/utils/error_sanitizer.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeEngine implements BuluDataSource {
  int searchCalls = 0;
  int detailCalls = 0;
  int nearbyCalls = 0;
  int extrasCalls = 0;
  bool lastFetchMarkers = false;
  bool lastFetchImages = false;
  TrackDetail? nextDetail;
  TrackExtrasResult Function(bool fetchMarkers, bool fetchImages)?
  extrasBuilder;

  @override
  String get modeLabel => 'fake';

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
  }) async {
    extrasCalls++;
    lastFetchMarkers = fetchMarkers;
    lastFetchImages = fetchImages;
    return extrasBuilder?.call(fetchMarkers, fetchImages) ??
        const TrackExtrasResult();
  }

  @override
  Future<SearchOutcome> search(String keyword, {int page = 1}) async {
    searchCalls++;
    return SearchOutcome.ok([
      TrackSummary(
        href: '/track/t-$keyword-$page.htm',
        title: keyword,
        typeLabel: '步行',
        cleanTitle: '$keyword 轨迹',
      ),
    ], hasMore: true);
  }

  @override
  Future<TrackFetchResult> fetchTrack(
    TrackSummary summary, {
    bool forceRefresh = false,
  }) async {
    detailCalls++;
    return TrackFetchResult.ok(
      nextDetail ??
          TrackDetail(
            trackId: summary.href,
            title: summary.cleanTitle,
            segments: const [
              [
                TrackPoint(lat: 30.5, lng: 114.4, ele: 100),
                TrackPoint(lat: 30.5001, lng: 114.4001, ele: 120),
              ],
            ],
            markers: const [TrackMarker(lat: 30.5, lng: 114.4, name: '起点')],
          ),
    );
  }

  @override
  Future<NearbyOutcome> fetchNearby(
    double lat,
    double lng, {
    int page = 1,
  }) async {
    nearbyCalls++;
    return const NearbyOutcome.ok([], hasMore: false);
  }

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

  @override
  Future<NativeTrackMeta?> fetchTrackMeta(String id) async => null;

  @override
  Future<RouteCommentsOutcome> fetchRouteComments(
    String routeId, {
    int page = 1,
    int pageSize = 3,
  }) async => const RouteCommentsOutcome.ok([], hasMore: false);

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
      const LoginResult.error('不支持');

  @override
  Future<SmsCodeResult> sendSmsCode(String phone) async =>
      const SmsCodeResult.error('不支持');

  @override
  Future<LoginResult> loginWithSms(String phone, String code) async =>
      const LoginResult.error('不支持');

  @override
  Future<CityResult> detectCity({double? lat, double? lng}) async =>
      const CityResult('武汉');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    DetailCache.clearMemory();
    FileJsonStore.debugRootPath = Directory.systemTemp
        .createTempSync('rb_cache_test_')
        .path;
    DetailCache.debugRootPath = FileJsonStore.debugRootPath;
    SearchCache.resetForTest();
    NearbyCache.resetForTest();
    DetailCache.resetForTest();
  });

  test('错误清洗：加密空壳/HTML/乱码转成可读中文，正常中文保留', () {
    expect(sanitizeError("%>''"), '操作失败，请稍后重试');
    expect(
      sanitizeError('<html><body>502 Bad Gateway</body></html>'),
      '操作失败，请稍后重试',
    );
    expect(
      sanitizeError(
        'TypeError: Cannot read properties of undefined (reading "x")',
      ),
      '操作失败，请稍后重试',
    );
    expect(sanitizeError('该轨迹已设为私有'), '该轨迹已设为私有');
    expect(sanitizeError('status code 468'), '操作失败，请稍后重试');
    expect(sanitizeError('login required'), '操作失败，请稍后重试');
    expect(sanitizeError('登录状态已失效，请重新登录'), '操作失败，请稍后重试');
    expect(sanitizeError('操作超时', fallback: '默认'), '操作超时');
    expect(sanitizeError('', fallback: '默认'), '默认');
  });

  test('错误分类：登录类异常收敛为可重试的中性失败，其余类别互不混淆', () {
    final login = classifyApiError('登录后即可搜索和查看轨迹', needLogin: true);
    expect(login.kind, ApiErrorKind.needLogin);
    expect(login.canRetry, isTrue);
    expect(login.message, '当前内容暂时无法加载，请稍后重试');
    expect(login.message.contains('登录'), isFalse);

    final limited = classifyApiError('访问过于频繁，请稍后重试');
    expect(limited.kind, ApiErrorKind.rateLimited);
    expect(limited.waitSeconds, kRateLimitWaitSeconds);
    expect(limited.message, contains('$kRateLimitWaitSeconds 秒'));

    final net = classifyApiError('网络连接失败，请检查网络后重试');
    expect(net.kind, ApiErrorKind.network);
    expect(net.canRetry, isTrue);

    final other = classifyApiError('该轨迹没有可用的轨迹点');
    expect(other.kind, ApiErrorKind.other);
    expect(other.canRetry, isTrue);
  });

  test('AuthStore：登录态持久化，冷启动直接恢复；未知错误不覆盖', () async {
    SharedPreferences.setMockInitialValues({});
    AuthStore.resetForTest();
    await AuthStore.save(const AuthStatus(loggedIn: true, username: '山野行者'));
    AuthStore.resetForTest(); // 模拟进程重启
    final restored = await AuthStore.load();
    expect(restored?.loggedIn, isTrue);
    expect(restored?.username, '山野行者');
    // 带 error 的未知结果不覆盖已保存状态
    await AuthStore.save(const AuthStatus(loggedIn: false, error: '登录态检测超时'));
    expect(AuthStore.cached?.loggedIn, isTrue);
    // 明确未登录才覆盖
    await AuthStore.save(const AuthStatus(loggedIn: false));
    expect(AuthStore.cached?.loggedIn, isFalse);
  });

  test('TrackDetail 紧凑序列化往返：点/海拔/时间/标注/图片/统计保持一致', () {
    final base = DateTime(2026, 12, 6, 8).millisecondsSinceEpoch;
    final detail = TrackDetail(
      trackId: 't-1',
      title: '测试轨迹',
      segments: [
        [
          TrackPoint(
            lat: 30.5,
            lng: 114.4,
            ele: 100.4,
            timeMs: base,
            speed: 1.234,
          ),
          TrackPoint(
            lat: 30.501,
            lng: 114.401,
            ele: 110.6,
            timeMs: base + 60000,
          ),
        ],
      ],
      markers: const [
        TrackMarker(lat: 30.5, lng: 114.4, name: '起点', desc: '出发', ele: 100),
      ],
      images: const ['https://img.2bulu.com/a.jpg'],
    );
    final restored = TrackDetail.fromJson(detail.toJson());
    expect(restored.trackId, 't-1');
    expect(restored.segments.single.length, 2);
    expect(restored.segments.single.first.lat, closeTo(30.5, 1e-6));
    expect(restored.segments.single.first.ele, closeTo(100.4, 0.05));
    expect(restored.segments.single.first.timeMs, base);
    expect(restored.segments.single.first.speed, closeTo(1.23, 0.01));
    expect(restored.markers.single.name, '起点');
    expect(restored.markers.single.desc, '出发');
    expect(restored.images, ['https://img.2bulu.com/a.jpg']);
    expect(restored.distanceMeters, closeTo(detail.distanceMeters, 0.5));
  });

  test('SearchCache：按关键词+页码缓存并保留 hasMore', () async {
    final items = [
      const TrackSummary(
        href: '/track/t-a.htm',
        title: '东湖',
        typeLabel: '步行',
        cleanTitle: '东湖绿道',
        distanceKm: 10.5,
        downloads: 100,
      ),
    ];
    await SearchCache.put('东湖', items, page: 2, hasMore: true);
    final hit = SearchCache.peek('东湖', page: 2);
    expect(hit, isNotNull);
    expect(hit!.hasMore, isTrue);
    expect(hit.items.single.cleanTitle, '东湖绿道');
    final fromDisk = await SearchCache.get('东湖', page: 2);
    expect(fromDisk!.items.single.href, '/track/t-a.htm');
  });

  test('CachedBuluEngine：冷启动后翻页先命中持久化缓存，不重复联网', () async {
    SharedPreferences.setMockInitialValues({});
    final items = [
      const TrackSummary(
        href: '/track/t-p2.htm',
        title: '东湖',
        typeLabel: '步行',
        cleanTitle: '东湖绿道二期',
        distanceKm: 8.2,
        downloads: 50,
      ),
    ];
    await SearchCache.put('东湖', items, page: 2, hasMore: false);
    SearchCache.clearMemory(); // 模拟进程冷启动，内存为空
    final fake = _FakeEngine();
    final engine = CachedBuluEngine(fake);
    final out = await engine.search('东湖', page: 2);
    expect(out.error, isNull);
    expect(out.items.single.cleanTitle, '东湖绿道二期');
    expect(out.hasMore, isFalse);
    expect(fake.searchCalls, 0, reason: '持久化缓存新鲜时翻页不应联网');
  });

  test('CachedBuluEngine：重复搜索/详情/附近命中缓存，只请求底层一次', () async {
    final fake = _FakeEngine();
    final engine = CachedBuluEngine(fake);

    final r1 = await engine.search('东湖');
    final r2 = await engine.search('东湖');
    expect(r1.items.single.cleanTitle, '东湖 轨迹');
    expect(r2.items.length, 1);
    expect(fake.searchCalls, 1, reason: '45 秒内重复搜索不应再打底层');

    final detail1 = await engine.fetchTrack(r1.items.first);
    final detail2 = await engine.fetchTrack(r1.items.first);
    expect(detail1.detail!.segments.single.length, 2);
    expect(detail2.detail!.segments.single.length, 2);
    expect(fake.detailCalls, 1, reason: '同一轨迹第二次应直接命中缓存');

    await engine.fetchNearby(30.55, 114.42, page: 1);
    await engine.fetchNearby(30.55, 114.42, page: 1);
    expect(fake.nearbyCalls, 1);
  });

  test('CachedBuluEngine：并发相同详情请求合并为一次', () async {
    final fake = _FakeEngine();
    final engine = CachedBuluEngine(fake);
    final summary = const TrackSummary(
      href: '/track/t-concurrent.htm',
      title: '并发',
      typeLabel: '步行',
      cleanTitle: '并发轨迹',
    );
    final results = await Future.wait([
      engine.fetchTrack(summary),
      engine.fetchTrack(summary),
      engine.fetchTrack(summary),
    ]);
    expect(results.every((r) => r.detail != null), isTrue);
    expect(fake.detailCalls, 1);
  });

  test('CachedBuluEngine：附属模块失败单独记录，下次只补拉失败的模块；刷新保留旧数据并重拉', () async {
    final fake = _FakeEngine();
    final engine = CachedBuluEngine(fake);
    final summary = const TrackSummary(
      href: '/track/t-partial.htm',
      title: '分阶段',
      typeLabel: '步行',
      cleanTitle: '分阶段轨迹',
    );
    // 核心先返回（附属模块尚未加载）
    fake.nextDetail = TrackDetail(
      trackId: summary.href,
      title: summary.cleanTitle,
      segments: const [
        [
          TrackPoint(lat: 30.5, lng: 114.4, ele: 100),
          TrackPoint(lat: 30.5001, lng: 114.4001, ele: 120),
        ],
      ],
      markers: const [],
      images: const [],
      markersLoaded: false,
      imagesLoaded: false,
    );
    final core = await engine.fetchTrack(summary);
    expect(core.detail!.extrasComplete, isFalse);

    // 第一次补拉：标注点成功、相册失败
    fake.extrasBuilder = (m, i) => const TrackExtrasResult(
      markers: [TrackMarker(lat: 30.5, lng: 114.4, name: '观景台')],
      markersOk: true,
      imagesOk: false,
      requestedMarkers: true,
      requestedImages: true,
      error: '相册加载失败，下次进入会自动重试',
    );
    final step1 = await engine.fetchTrackExtras(summary);
    expect(fake.lastFetchMarkers, isTrue);
    expect(fake.lastFetchImages, isTrue);
    expect(step1.detail!.markersLoaded, isTrue);
    expect(step1.detail!.imagesLoaded, isFalse);
    expect(step1.detail!.markers.single.name, '观景台');

    // 第二次进入：只补拉失败的相册，不再请求已成功的标注点
    fake.extrasBuilder = (m, i) => const TrackExtrasResult(
      images: ['https://img/1.jpg'],
      imagesOk: true,
      requestedImages: true,
    );
    final step2 = await engine.fetchTrackExtras(summary);
    expect(fake.lastFetchMarkers, isFalse, reason: '已成功的标注点不应重复请求');
    expect(fake.lastFetchImages, isTrue);
    expect(step2.detail!.extrasComplete, isTrue);
    expect(step2.detail!.images, ['https://img/1.jpg']);

    // 模块都成功后不再请求底层
    final callsBefore = fake.extrasCalls;
    await engine.fetchTrackExtras(summary);
    expect(fake.extrasCalls, callsBefore);

    // 手动刷新：重新拉核心，保留旧的标注点/相册展示但标记为待刷新
    fake.nextDetail = TrackDetail(
      trackId: summary.href,
      title: summary.cleanTitle,
      segments: const [
        [
          TrackPoint(lat: 30.5, lng: 114.4, ele: 100),
          TrackPoint(lat: 30.5001, lng: 114.4001, ele: 120),
        ],
      ],
      markers: const [],
      images: const [],
      markersLoaded: false,
      imagesLoaded: false,
    );
    final refreshed = await engine.fetchTrack(summary, forceRefresh: true);
    expect(refreshed.detail!.markers.single.name, '观景台');
    expect(refreshed.detail!.images, ['https://img/1.jpg']);
    expect(refreshed.detail!.extrasComplete, isFalse);
    expect(fake.detailCalls, 2);
  });
}
