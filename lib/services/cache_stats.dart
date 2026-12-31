import 'dart:io';
import 'dart:isolate';

/// 设置页缓存盘点需要扫描的全部目录（null 表示对应缓存不可用）。
class CacheDirs {
  const CacheDirs({
    this.detail,
    this.photos,
    this.thumbs,
    this.previews,
    this.tiles,
    this.contours,
    this.search,
    this.nearby,
  });

  final String? detail;
  final String? photos;
  final String? thumbs;
  final String? previews;
  final String? tiles;
  final String? contours;
  final String? search;
  final String? nearby;
}

/// 磁盘缓存盘点结果：每项一义，字节为对应目录内实际文件大小之和。
class CacheUsage {
  const CacheUsage({
    required this.trackFiles,
    required this.trackBytes,
    required this.photoFiles,
    required this.photoBytes,
    required this.thumbFiles,
    required this.thumbBytes,
    required this.previewFiles,
    required this.previewBytes,
    required this.mapFiles,
    required this.mapBytes,
    required this.contourFiles,
    required this.contourBytes,
    required this.searchFiles,
    required this.searchBytes,
    required this.nearbyFiles,
    required this.nearbyBytes,
  });

  final int trackFiles;
  final int trackBytes;
  final int photoFiles;
  final int photoBytes;
  final int thumbFiles;
  final int thumbBytes;
  final int previewFiles;
  final int previewBytes;
  final int mapFiles;
  final int mapBytes;
  final int contourFiles;
  final int contourBytes;
  final int searchFiles;
  final int searchBytes;
  final int nearbyFiles;
  final int nearbyBytes;

  /// 底图与等高线合计（张数、字节）。
  int get tileFiles => mapFiles + contourFiles;
  int get tileBytes => mapBytes + contourBytes;

  /// 附近、搜索与路线预览合计（项数、字节）。
  int get miscFiles => searchFiles + nearbyFiles + previewFiles;
  int get miscBytes => searchBytes + nearbyBytes + previewBytes;

  int get totalFiles =>
      trackFiles +
      photoFiles +
      thumbFiles +
      previewFiles +
      mapFiles +
      contourFiles +
      searchFiles +
      nearbyFiles;

  int get totalBytes =>
      trackBytes +
      photoBytes +
      thumbBytes +
      previewBytes +
      mapBytes +
      contourBytes +
      searchBytes +
      nearbyBytes;
}

/// 在后台 Isolate 中一次扫完全部缓存目录。
Future<CacheUsage> measureCacheUsage(CacheDirs dirs) {
  return Isolate.run(() => _measure(dirs));
}

/// 同步盘点（测试与启动预热用）。
CacheUsage measureCacheUsageSync(CacheDirs dirs) => _measure(dirs);

CacheUsage _measure(CacheDirs dirs) {
  final detail = _scan(dirs.detail, suffix: '.json', skipName: 'index.json');
  final photos = _scan(dirs.photos, recursive: true);
  final thumbs = _scan(dirs.thumbs, recursive: true);
  final previews = _scan(
    dirs.previews,
    suffix: '.json',
    skipName: 'index.json',
  );
  final maps = _scan(dirs.tiles, excludeSuffix: '.bin');
  final contours = _scan(dirs.contours, recursive: true);
  final search = _scan(dirs.search, suffix: '.json', skipName: 'index.json');
  final nearby = _scan(dirs.nearby, suffix: '.json', skipName: 'index.json');
  return CacheUsage(
    trackFiles: detail.files,
    trackBytes: detail.bytes,
    photoFiles: photos.files,
    photoBytes: photos.bytes,
    thumbFiles: thumbs.files,
    thumbBytes: thumbs.bytes,
    previewFiles: previews.files,
    previewBytes: previews.bytes,
    mapFiles: maps.files,
    mapBytes: maps.bytes,
    contourFiles: contours.files,
    contourBytes: contours.bytes,
    searchFiles: search.files,
    searchBytes: search.bytes,
    nearbyFiles: nearby.files,
    nearbyBytes: nearby.bytes,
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
      if (skipName != null &&
          (p.endsWith('/$skipName') || p.endsWith('\\$skipName'))) {
        continue;
      }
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
