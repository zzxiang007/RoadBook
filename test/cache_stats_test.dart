import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:roadbook/services/cache_stats.dart';

void main() {
  test('缓存盘点按目录分清条目并排除索引与监听文件', () {
    final root = Directory.systemTemp.createTempSync('rb_cache_stats_');
    addTearDown(() => root.deleteSync(recursive: true));
    String dir(String name) {
      final d = Directory('${root.path}${Platform.pathSeparator}$name');
      d.createSync(recursive: true);
      return d.path;
    }

    void write(String path, String content) {
      File(path).writeAsStringSync(content);
    }

    String sep = Platform.pathSeparator;
    final detail = dir('track_cache');
    write('$detail${sep}a.json', '12345');
    write('$detail${sep}b.json', '123');
    write('$detail${sep}index.json', 'ignored-index');
    write('$detail${sep}note.txt', 'ignored-txt');

    final photos = dir('photo_cache');
    write('$photos${sep}p1.img', '1234567');
    Directory('$photos${sep}sub').createSync();
    write('$photos${sep}sub${sep}p2.img', '123');

    final thumbs = dir('thumb_cache');
    write('$thumbs${sep}t1.img', '12');

    final previews = dir('track_preview');
    write('$previews${sep}pv1.json', '1234');
    write('$previews${sep}index.json', 'ignored');

    final tiles = dir('map_tiles${sep}fm_cache');
    write('$tiles${sep}t1.png', '123456');
    write('$tiles${sep}sizeMonitor.bin', 'ignored-bin');

    final contours = dir('contour_tiles');
    write('$contours${sep}c1.png', '12345');
    Directory('$contours${sep}hillshade').createSync();
    write('$contours${sep}hillshade${sep}h1.png', '123');

    final search = dir('search_cache');
    write('$search${sep}s1.json', '12345678');
    write('$search${sep}index.json', 'ignored');

    final nearby = dir('nearby_cache');
    write('$nearby${sep}n1.json', '1234567890');

    final u = measureCacheUsageSync(
      CacheDirs(
        detail: detail,
        photos: photos,
        thumbs: thumbs,
        previews: previews,
        tiles: tiles,
        contours: contours,
        search: search,
        nearby: nearby,
      ),
    );

    expect(u.trackFiles, 2);
    expect(u.trackBytes, 8);
    expect(u.photoFiles, 2);
    expect(u.photoBytes, 10);
    expect(u.thumbFiles, 1);
    expect(u.thumbBytes, 2);
    expect(u.previewFiles, 1);
    expect(u.previewBytes, 4);
    expect(u.mapFiles, 1);
    expect(u.mapBytes, 6);
    expect(u.contourFiles, 2);
    expect(u.contourBytes, 8);
    expect(u.tileFiles, 3);
    expect(u.tileBytes, 14);
    expect(u.searchFiles, 1);
    expect(u.searchBytes, 8);
    expect(u.nearbyFiles, 1);
    expect(u.nearbyBytes, 10);
    expect(u.miscFiles, 3);
    expect(u.miscBytes, 22);
    expect(u.totalFiles, 11);
    expect(u.totalBytes, 56);
  });

  test('目录不存在时各项为零', () {
    final u = measureCacheUsageSync(
      const CacheDirs(
        detail: '/no/such/path/rb_detail',
        photos: '/no/such/path/rb_photo',
      ),
    );
    expect(u.totalFiles, 0);
    expect(u.totalBytes, 0);
  });
}
