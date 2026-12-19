import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:roadbook/models/track_models.dart';
import 'package:roadbook/services/detail_cache.dart';

TrackDetail _detail(String id) => TrackDetail(
      trackId: id,
      title: '轨迹$id',
      segments: const [
        [
          TrackPoint(lat: 30.5, lng: 114.4, ele: 100),
          TrackPoint(lat: 30.5005, lng: 114.4005, ele: 110),
        ],
      ],
      markers: const [],
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;

  setUp(() {
    root = Directory.systemTemp.createTempSync('rb_detail_index_test_');
    DetailCache.debugRootPath = root.path;
    DetailCache.resetForTest();
  });

  tearDown(() {
    try {
      root.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('DetailCache：并发保存 24 条轨迹，索引不丢条目并可跨重启恢复', () async {
    await Future.wait([
      for (var i = 0; i < 24; i++)
        DetailCache.saveAndWait('/track/t-$i.htm', _detail('$i')),
    ]);

    // 模拟进程重启：清掉内存后只从磁盘索引恢复
    DetailCache.resetForTest();
    final hrefs = await DetailCache.allCachedHrefs();
    expect(hrefs.toSet(), {for (var i = 0; i < 24; i++) '/track/t-$i.htm'});
    expect(DetailCache.isCached('/track/t-7.htm'), isTrue);
  });

  test('DetailCache：重启后 read 命中磁盘缓存', () async {
    await DetailCache.saveAndWait('/track/t-a.htm', _detail('a'));
    DetailCache.resetForTest();
    final got = await DetailCache.read('/track/t-a.htm');
    expect(got, isNotNull);
    expect(got!.title, '轨迹a');
  });

  test('DetailCache：remove 后索引与文件同步移除', () async {
    await DetailCache.saveAndWait('/track/t-r.htm', _detail('r'));
    expect(DetailCache.isCached('/track/t-r.htm'), isTrue);
    await DetailCache.remove('/track/t-r.htm');
    expect(DetailCache.isCached('/track/t-r.htm'), isFalse);
    DetailCache.resetForTest();
    expect(await DetailCache.allCachedHrefs(), isEmpty);
    expect(await DetailCache.read('/track/t-r.htm'), isNull);
  });

  test('DetailCache：同一轨迹连续保存按顺序落盘，最后写入的内容生效', () async {
    // 同一 href 的写入串行，避免慢写入把后补的数据覆盖回旧版本
    for (var i = 0; i < 5; i++) {
      DetailCache.save('/track/t-seq.htm', _detail('seq$i'));
    }
    await DetailCache.saveAndWait('/track/t-seq.htm', _detail('seqLast'));
    DetailCache.resetForTest();
    final got = await DetailCache.read('/track/t-seq.htm');
    expect(got!.title, '轨迹seqLast');
  });
}