import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:roadbook/models/track_models.dart';
import 'package:roadbook/services/bulu_engine_demo.dart';
import 'package:roadbook/services/cached_bulu_engine.dart';
import 'package:roadbook/services/engine_parsers.dart';
import 'package:roadbook/services/file_json_store.dart';
import 'package:roadbook/services/nearby_cache.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 支持两段式附近加载的假引擎：第一段返回列表，第二段按条回调折线。
class _StagedFakeEngine extends DemoBuluEngine {
  int listCalls = 0;
  final List<String> pathIds = [];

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
    listCalls++;
    return const NearbyOutcome.ok(
      [
        NearbyTrack(id: 'a', title: '磨山徒步线', distanceKm: 6.2, distanceFromPointKm: 0.4),
        NearbyTrack(id: 'b', title: '骑行 环湖一圈', distanceKm: 20),
      ],
      hasMore: true,
    );
  }

  @override
  Future<bool> fetchNearbyPaths(
    List<String> ids, {
    required void Function(Map<String, List<List<TrackPoint>>?> paths) onPaths,
    bool Function()? isStale,
  }) async {
    if (isStale?.call() == true) return true;
    pathIds.addAll(ids);
    onPaths({
      for (final id in ids) id: null,
      'a': const [
        [
          TrackPoint(lat: 30.5, lng: 114.4),
          TrackPoint(lat: 30.501, lng: 114.401),
        ],
      ],
    });
    return true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FileJsonStore.debugRootPath = Directory.systemTemp.createTempSync('rb_nearby_test_').path;
    NearbyCache.resetForTest();
  });

  test('parseNearbyPathsPayload：解析分段折线并丢弃无效点', () {
    final paths = parseNearbyPathsPayload([
      [
        [30.5, 114.4],
        [30.501, 114.401],
        ['bad', 114.4],
      ],
      [
        [30.6, 114.5],
      ],
    ]);
    expect(paths, isNotNull);
    expect(paths!.length, 1);
    expect(paths.first.length, 2);
    expect(paths.first.last.lat, 30.501);
    expect(parseNearbyPathsPayload(null), isNull);
    expect(parseNearbyPathsPayload('oops'), isNull);
  });

  test('NearbyCache.readLast：返回最近一次保存的点位与轨迹', () async {
    expect(await NearbyCache.readLast(), isNull);
    await NearbyCache.save(30.50, 114.40, const [
      NearbyTrack(
        id: 'a',
        title: '磨山徒步线',
        distanceKm: 6.2,
        distanceFromPointKm: 0.4,
      ),
    ], true);
    await NearbyCache.save(30.61, 114.51, const [
      NearbyTrack(
        id: 'b',
        title: '清凉寨环线',
        distanceKm: 9.1,
        distanceFromPointKm: 1.2,
      ),
    ], false);
    final last = await NearbyCache.readLast();
    expect(last, isNotNull);
    expect(last!.lat, 30.61);
    expect(last.lng, 114.51);
    expect(last.items.single.id, 'b');
    expect(last.items.single.distanceFromPointKm, 1.2);
    expect(last.hasMore, isFalse);
  });

  test('NearbyCache 分块编码：多段多点完整往返且摘要不丢', () async {
    final seg1 = [
      for (var i = 0; i < 1300; i++)
        TrackPoint(
          lat: 30.5 + i * 0.00001,
          lng: 114.4 + i * 0.00002,
          ele: i.isEven ? 100.5 + i : null,
          timeMs: i * 1000,
          speed: i.isEven ? 1.25 : null,
        ),
    ];
    final seg2 = const [
      TrackPoint(lat: 30.61, lng: 114.51),
      TrackPoint(lat: 30.62, lng: 114.52, ele: 88.0),
    ];
    final item = NearbyTrack(
      id: 'tricky',
      title: '含"引号"与\n换行的线路',
      distanceKm: 12.34,
      distanceFromPointKm: 0.56,
      ascentMeters: 789.0,
      maxEle: 1200.5,
      publishDate: '2026-12-01',
      downloads: 4321,
      paths: [seg1, seg2],
      summary: const TrackSummary(
        href: '/track/t-1.htm',
        title: '原始标题',
        typeLabel: '步行',
        cleanTitle: '线路',
        distanceKm: 12.34,
      ),
    );
    final raw = await encodeNearbyCachePayload(
      at: 123456,
      hasMore: true,
      items: [item],
    );
    final decoded = decodeNearbyCachePayload(raw);
    expect(decoded, isNotNull);
    expect(decoded!.hasMore, isTrue);
    final out = decoded.items.single;
    expect(out.id, 'tricky');
    expect(out.title, '含"引号"与\n换行的线路');
    expect(out.distanceFromPointKm, 0.56);
    expect(out.publishDate, '2026-12-01');
    expect(out.downloads, 4321);
    expect(out.summary?.href, '/track/t-1.htm');
    expect(out.paths.length, 2);
    expect(out.paths[0].length, 1300);
    expect(out.paths[0][601].lat, seg1[601].lat);
    expect(out.paths[0][601].ele, isNull);
    expect(out.paths[0][602].ele, 100.5 + 602);
    expect(out.paths[0][602].timeMs, 602000);
    expect(out.paths[0][602].speed, 1.25);
    expect(out.paths[1].length, 2);
    expect(out.paths[1].last.ele, 88.0);
  });

  test('NearbyCache 并发保存：后调用的快照最终落盘', () async {
    final first = [
      for (var i = 0; i < 900; i++)
        TrackPoint(lat: 30.0 + i * 0.0001, lng: 114.0 + i * 0.0001),
    ];
    final a = NearbyCache.save(30.5, 114.4, [
      NearbyTrack(id: 'old', title: '旧列表', paths: [first]),
    ], true);
    final b = NearbyCache.save(30.5, 114.4, const [
      NearbyTrack(id: 'new', title: '新列表'),
    ], false);
    await Future.wait([a, b]);
    final read = await NearbyCache.read(30.5, 114.4);
    expect(read, isNotNull);
    expect(read!.items.single.id, 'new');
    expect(read.hasMore, isFalse);
  });

  test('CachedBuluEngine：两段式附近加载透传并按条回调折线', () async {
    final inner = _StagedFakeEngine();
    final engine = CachedBuluEngine(inner);
    expect(engine.supportsStagedNearby, isTrue);

    final outcome = await engine.fetchNearbyList(30.5, 114.4);
    expect(outcome.error, isNull);
    // 非徒步的“骑行”被过滤
    expect(outcome.items.map((e) => e.id).toList(), ['a']);
    expect(outcome.hasMore, isTrue);
    expect(inner.listCalls, 1);

    // 过期的调用直接取消，不再打到底层
    final stale = await engine.fetchNearbyList(
      30.5,
      114.4,
      isStale: () => true,
    );
    expect(stale.error, '已取消');
    expect(inner.listCalls, 1);

    final got = <String, List<List<TrackPoint>>?>{};
    final ok = await engine.fetchNearbyPaths(['a'], onPaths: got.addAll);
    expect(ok, isTrue);
    expect(inner.pathIds, ['a']);
    expect(got['a']!.first.length, 2);
  });

  test('CachedBuluEngine：底层不支持两段式时第二段返回 false', () async {
    final engine = CachedBuluEngine(DemoBuluEngine());
    expect(engine.supportsStagedNearby, isFalse);
    final ok = await engine.fetchNearbyPaths(['a'], onPaths: (_) {});
    expect(ok, isFalse);
  });
}