import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:roadbook/models/track_models.dart';
import 'package:roadbook/services/file_json_store.dart';
import 'package:roadbook/services/nearby_cache.dart';
import 'package:roadbook/services/search_cache.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;

  setUp(() {
    root = Directory.systemTemp.createTempSync('rb_migrate_test_');
    FileJsonStore.debugRootPath = root.path;
    SearchCache.resetForTest();
    NearbyCache.resetForTest();
  });

  tearDown(() {
    try {
      root.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('SearchCache：读取旧版 prefs 缓存后迁入文件并清理旧 key，二次读取走文件缓存', () async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final summary = const TrackSummary(
      href: '/track/t-legacy.htm',
      title: '东湖',
      typeLabel: '步行',
      cleanTitle: '东湖绿道',
      distanceKm: 10.5,
      downloads: 100,
    );
    SharedPreferences.setMockInitialValues({
      'rb.search.v2.东湖': jsonEncode({
        'hasMore': true,
        'items': [summary.toJson()],
      }),
      'rb.search.v2.东湖.time': now,
    });

    final hit = await SearchCache.get('东湖');
    expect(hit, isNotNull);
    expect(hit!.items.single.href, '/track/t-legacy.htm');
    expect(hit.hasMore, isTrue);
    expect(hit.savedAt.millisecondsSinceEpoch, now);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('rb.search.v2.东湖'), isNull, reason: '迁移后旧 prefs key 应删除');

    SearchCache.clearMemory();
    final again = await SearchCache.get('东湖');
    expect(again!.items.single.cleanTitle, '东湖绿道', reason: '第二次应命中文件缓存');
  });

  test('SearchCache.migrateLegacyPrefs：批量迁移并清空 prefs 里的旧搜索缓存', () async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final summary = const TrackSummary(
      href: '/track/t-ms.htm',
      title: '磨山',
      typeLabel: '步行',
      cleanTitle: '磨山环线',
    );
    SharedPreferences.setMockInitialValues({
      'rb.search.v2.磨山': jsonEncode({
        'hasMore': false,
        'items': [summary.toJson()],
      }),
      'rb.search.v2.磨山.time': now,
      'rb.search.v2.#2': jsonEncode({'hasMore': false, 'items': [summary.toJson()]}),
      'rb.search.v2.#2.time': now,
    });

    await SearchCache.migrateLegacyPrefs();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getKeys().where((k) => k.startsWith('rb.search.v2.')), isEmpty);

    final hit = await SearchCache.get('磨山');
    expect(hit!.items.single.cleanTitle, '磨山环线');
  });

  test('NearbyCache：旧版 prefs 载荷读取时迁入文件并清理', () async {
    final payload = jsonEncode({
      'at': DateTime.now().millisecondsSinceEpoch,
      'hasMore': false,
      'items': [
        {
          'id': 'legacy-a',
          'title': '旧缓存轨迹',
          'distanceKm': 6.2,
          'paths': [
            [
              [30.5, 114.4, 50.0, null, null],
              [30.501, 114.401, 60.0, null, null],
            ],
          ],
        },
      ],
    });
    SharedPreferences.setMockInitialValues({
      'rb.nearby.v1.30.50_114.40': payload,
      'rb.nearby.v1.keys': ['30.50_114.40'],
      'rb.nearby.v1.last': jsonEncode({'lat': 30.50, 'lng': 114.40, 'key': '30.50_114.40'}),
    });

    final last = await NearbyCache.readLast();
    expect(last, isNotNull);
    expect(last!.items.single.id, 'legacy-a');
    expect(last.items.single.paths.single.length, 2);
    expect(last.hasMore, isFalse);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('rb.nearby.v1.30.50_114.40'), isNull, reason: '迁移后旧载荷 key 应删除');

    NearbyCache.resetForTest();
    final direct = await NearbyCache.read(30.50, 114.40);
    expect(direct!.items.single.id, 'legacy-a', reason: '重启后应命中文件缓存');
  });

  test('NearbyCache：新写入不再写大载荷进 prefs', () async {
    SharedPreferences.setMockInitialValues({});
    await NearbyCache.save(30.50, 114.40, const [
      NearbyTrack(id: 'a', title: '磨山徒步线', distanceKm: 6.2),
    ], true);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('rb.nearby.v1.30.50_114.40'), isNull);
    expect(prefs.getString('rb.nearby.v1.last'), isNotNull);

    final read = await NearbyCache.read(30.50, 114.40);
    expect(read!.items.single.title, '磨山徒步线');
  });
}