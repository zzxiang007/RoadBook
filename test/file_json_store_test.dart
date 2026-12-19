import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:roadbook/services/file_json_store.dart';

void main() {
  late Directory root;

  setUp(() {
    root = Directory.systemTemp.createTempSync('rb_store_test_');
    FileJsonStore.debugRootPath = root.path;
  });

  tearDown(() {
    try {
      root.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('FileJsonStore：写入后可读回值和时间戳', () async {
    final store = FileJsonStore('t1', maxEntries: 4);
    await store.write('东湖', '{"a":1}', at: 123);
    final hit = await store.read('东湖');
    expect(hit, isNotNull);
    expect(hit!.value, '{"a":1}');
    expect(hit.at, 123);
    expect(store.containsKey('东湖'), isTrue);
  });

  test('FileJsonStore：并发写 32 个 key 全部落盘，索引重启后完整恢复', () async {
    final store = FileJsonStore('t2', maxEntries: 64);
    await Future.wait([
      for (var i = 0; i < 32; i++) store.write('k$i', 'v$i', at: i),
    ]);
    expect((await store.keys()).length, 32);

    // 模拟进程重启：新实例只从磁盘索引恢复
    final reopened = FileJsonStore('t2', maxEntries: 64);
    for (var i = 0; i < 32; i++) {
      final hit = await reopened.read('k$i');
      expect(hit?.value, 'v$i', reason: 'k$i 应在重启后仍可读');
    }
  });

  test('FileJsonStore：超出 maxEntries 淘汰最久未用的条目并删除数据文件', () async {
    final store = FileJsonStore('t3', maxEntries: 3);
    for (var i = 0; i < 3; i++) {
      await store.write('k$i', 'v$i', at: i);
    }
    await store.read('k0'); // 访问后 k0 变为最新，应淘汰 k1
    await store.write('k3', 'v3', at: 3);
    expect(await store.keys(), ['k2', 'k0', 'k3']);
    expect(await store.read('k1'), isNull);
    final reopened = FileJsonStore('t3', maxEntries: 3);
    expect((await reopened.read('k3'))?.value, 'v3');
    expect(await reopened.read('k1'), isNull);
  });

  test('FileJsonStore：remove 与 clear 同步内存索引与磁盘', () async {
    final store = FileJsonStore('t4', maxEntries: 4);
    await store.write('a', '1');
    await store.write('b', '2');
    await store.remove('a');
    expect(await store.keys(), ['b']);
    expect(await store.read('a'), isNull);
    await store.clear();
    expect(await store.keys(), isEmpty);
    expect(await store.read('b'), isNull);
  });
}