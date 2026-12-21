import 'dart:io';
import 'dart:isolate';

/// 设置页缓存统计需要扫描的目录（null 表示对应缓存不可用）。
class CacheDirs {
  const CacheDirs({
    this.detail,
    this.tiles,
    this.contours,
  });

  final String? detail;
  final String? tiles;
  final String? contours;
}

/// 三类大目录的扫描结果。
class CacheUsage {
  const CacheUsage({
    required this.trackBytes,
    required this.tileFiles,
    required this.tileBytes,
  });

  final int trackBytes;
  final int tileFiles;
  final int tileBytes;
}

/// 在后台 Isolate 中一次扫完三类缓存目录。
/// 同步列目录 + stat，避免大目录里逐文件 await 在低端机上耗时数秒。
Future<CacheUsage> measureCacheUsage(CacheDirs dirs) {
  return Isolate.run(() => _measure(dirs));
}

CacheUsage _measure(CacheDirs dirs) {
  final detail = _scan(dirs.detail, suffix: '.json', skipName: 'index.json');
  final tiles = _scan(dirs.tiles, excludeSuffix: '.bin');
  final contours = _scan(dirs.contours, recursive: true);
  return CacheUsage(
    trackBytes: detail.bytes,
    tileFiles: tiles.files + contours.files,
    tileBytes: tiles.bytes + contours.bytes,
  );
}

({int files, int bytes}) _scan(
  String? path, {
  bool recursive = false,
  String? suffix,
  String? excludeSuffix,
  String? skipName,
}) {
  if (path == null) return (files: 0, bytes: 0);
  try {
    final dir = Directory(path);
    if (!dir.existsSync()) return (files: 0, bytes: 0);
    var files = 0;
    var bytes = 0;
    for (final e in dir.listSync(recursive: recursive, followLinks: false)) {
      if (e is! File) continue;
      final p = e.path;
      if (suffix != null && !p.endsWith(suffix)) continue;
      if (excludeSuffix != null && p.endsWith(excludeSuffix)) continue;
      if (skipName != null && p.endsWith('/$skipName')) continue;
      try {
        bytes += e.statSync().size;
        files++;
      } catch (_) {}
    }
    return (files: files, bytes: bytes);
  } catch (_) {
    return (files: 0, bytes: 0);
  }
}