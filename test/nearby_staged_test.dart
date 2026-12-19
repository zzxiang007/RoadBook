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