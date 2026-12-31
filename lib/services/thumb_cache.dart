import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

/// 轨迹列表缩略图磁盘缓存。
///
/// 上限 30MB / 800 张，按最近使用时间（文件修改时间）淘汰；
/// 写入磁盘后离线也能直接显示看过的缩略图。
class ThumbCache {
  ThumbCache._();

  static const int maxBytes = 30 * 1024 * 1024;
  static const int maxFiles = 800;
  static const Duration _timeout = Duration(seconds: 12);

  static const Map<String, String> _headers = {
    'Referer': 'https://www.2bulu.com/',
    'User-Agent':
        'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Mobile Safari/537.36',
  };

  static final http.Client _client = http.Client();
  static final Map<String, Future<Uint8List?>> _inflight = {};
  static Future<void> _writeQueue = Future<void>.value();

  static Directory? _dir;
  static Future<Directory?>? _dirFuture;
  static bool _statsLoaded = false;
  static int _approxBytes = 0;
  static int _approxFiles = 0;

  static String _sep() => Platform.pathSeparator;

  /// URL -> 稳定文件名（64 位双哈希，避免路径非法字符）。
  static String keyOf(String url) {
    var h1 = 0x811c9dc5;
    var h2 = 0x01000193;
    for (final code in url.codeUnits) {
      h1 = ((h1 ^ code) * 0x01000193) & 0xFFFFFFFF;
      h2 = (((h2 << 5) & 0xFFFFFFFF) + h2 + code) & 0xFFFFFFFF;
    }
    return '${h1.toRadixString(16)}_${h2.toRadixString(16)}';
  }

  static Future<Directory?> _ensureDir() {
    final ready = _dir;
    if (ready != null) return Future<Directory?>.value(ready);
    return _dirFuture ??= _initDir();
  }

  static Future<Directory?> _initDir() async {
    try {
      final base = await getApplicationSupportDirectory();
      final d = Directory('${base.path}${_sep()}thumb_cache');
      if (!await d.exists()) await d.create(recursive: true);
      _dir = d;
      await _loadStats(d);
      if (_approxBytes > maxBytes || _approxFiles > maxFiles) {
        unawaited(_prune(d));
      }
      return d;
    } catch (_) {
      return null;
    }
  }

  static Future<void> _loadStats(Directory dir) async {
    if (_statsLoaded) return;
    _statsLoaded = true;
    var bytes = 0;
    var files = 0;
    try {
      await for (final e in dir.list()) {
        if (e is! File || !e.path.endsWith('.img')) continue;
        try {
          bytes += await e.length();
          files++;
        } catch (_) {}
      }
    } catch (_) {}
    _approxBytes = bytes;
    _approxFiles = files;
  }

  /// 读取缩略图字节：优先磁盘缓存，未命中再联网并写入缓存。
  static Future<Uint8List?> load(String url) async {
    final dir = await _ensureDir();
    File? file;
    if (dir != null) {
      file = File('${dir.path}${_sep()}${keyOf(url)}.img');
      try {
        if (await file.exists()) {
          final bytes = await file.readAsBytes();
          if (bytes.isNotEmpty) {
            // 命中缓存即刷新最近使用时间（LRU）
            unawaited(_touch(file));
            return bytes;
          }
        }
      } catch (_) {}
    }

    final running = _inflight[url];
    if (running != null) return running;

    final fut = _download(url, file);
    _inflight[url] = fut;
    try {
      return await fut;
    } finally {
      if (identical(_inflight[url], fut)) _inflight.remove(url);
    }
  }

  static Future<void> _touch(File file) async {
    try {
      await file.setLastModified(DateTime.now());
    } catch (_) {}
  }

  static Future<Uint8List?> _download(String url, File? file) async {
    try {
      final resp = await _client
          .get(Uri.parse(url), headers: _headers)
          .timeout(_timeout);
      if (resp.statusCode != 200 || resp.bodyBytes.isEmpty) return null;
      final bytes = resp.bodyBytes;
      if (file != null) {
        // 磁盘写入排队异步执行，不阻塞当前图片解码与首屏展示
        final target = file;
        _writeQueue = _writeQueue
            .then((_) => _write(target, bytes))
            .catchError((_) {});
      }
      return bytes;
    } catch (_) {
      return null;
    }
  }

  static Future<void> _write(File file, Uint8List bytes) async {
    try {
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsBytes(bytes, flush: true);
      await tmp.rename(file.path);
      _approxBytes += bytes.length;
      _approxFiles += 1;
      if (_approxBytes > maxBytes || _approxFiles > maxFiles) {
        await _prune(file.parent);
      }
    } catch (_) {}
  }

  /// 删除损坏/无法解码的缓存文件，下次重新下载。
  static Future<void> evict(String url) async {
    final dir = _dir ?? await _ensureDir();
    if (dir == null) return;
    final file = File('${dir.path}${_sep()}${keyOf(url)}.img');
    try {
      if (await file.exists()) {
        final len = await file.length();
        await file.delete();
        _approxBytes = _approxBytes > len ? _approxBytes - len : 0;
        _approxFiles = _approxFiles > 0 ? _approxFiles - 1 : 0;
      }
    } catch (_) {}
  }

  static Future<void> _prune(Directory dir) async {
    try {
      final entries = <(File, FileStat)>[];
      var totalBytes = 0;
      await for (final e in dir.list()) {
        if (e is! File) continue;
        if (e.path.endsWith('.tmp')) {
          try {
            await e.delete();
          } catch (_) {}
          continue;
        }
        if (!e.path.endsWith('.img')) continue;
        try {
          final st = await e.stat();
          entries.add((e, st));
          totalBytes += st.size;
        } catch (_) {}
      }
      var count = entries.length;
      if (totalBytes <= maxBytes && count <= maxFiles) {
        _approxBytes = totalBytes;
        _approxFiles = count;
        return;
      }
      // 淘汰到上限的 80%，避免每次写入都触发大范围扫描
      final targetBytes = (maxBytes * 0.8).round();
      final targetFiles = (maxFiles * 0.8).round();
      entries.sort((a, b) => a.$2.modified.compareTo(b.$2.modified));
      for (final entry in entries) {
        if (totalBytes <= targetBytes && count <= targetFiles) break;
        try {
          await entry.$1.delete();
          totalBytes -= entry.$2.size;
          count--;
        } catch (_) {}
      }
      _approxBytes = totalBytes;
      _approxFiles = count;
    } catch (_) {}
  }

  /// 缩略图缓存目录的绝对路径（设置页磁盘盘点用）。
  static Future<String?> statsDirPath() async {
    try {
      final base = await getApplicationSupportDirectory();
      return '${base.path}${_sep()}thumb_cache';
    } catch (_) {
      return null;
    }
  }

  /// 缩略图缓存数量与占用字节数（读取维护中的近似计数，不再逐文件扫目录）。
  static Future<({int files, int bytes})> stats() async {
    try {
      final dir = await _ensureDir();
      if (dir == null) return (files: 0, bytes: 0);
      return (files: _approxFiles, bytes: _approxBytes);
    } catch (_) {
      return (files: 0, bytes: 0);
    }
  }

  /// 清空缩略图磁盘缓存（不影响已缓存轨迹与地图瓦片）。
  static Future<void> clear() async {
    try {
      final dir = _dir ?? await _ensureDir();
      if (dir == null) return;
      await _writeQueue;
      await for (final e in dir.list()) {
        if (e is File) {
          try {
            await e.delete();
          } catch (_) {}
        }
      }
      _approxBytes = 0;
      _approxFiles = 0;
    } catch (_) {}
  }

  /// 仅测试用：重置内部状态。
  @visibleForTesting
  static void resetForTest() {
    _dir = null;
    _dirFuture = null;
    _statsLoaded = false;
    _approxBytes = 0;
    _approxFiles = 0;
    _inflight.clear();
    _writeQueue = Future<void>.value();
  }
}

/// 带磁盘缓存 + 内存图片缓存的缩略图 Provider（行为对齐 Image.network）。
class ThumbImageProvider extends ImageProvider<ThumbImageProvider> {
  const ThumbImageProvider(this.url, {this.decodeWidth, this.decodeHeight});

  final String url;
  final int? decodeWidth;
  final int? decodeHeight;

  @override
  Future<ThumbImageProvider> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<ThumbImageProvider>(this);

  @override
  ImageStreamCompleter loadImage(
    ThumbImageProvider key,
    ImageDecoderCallback decode,
  ) {
    return MultiFrameImageStreamCompleter(
      codec: _loadAsync(key),
      scale: 1.0,
      debugLabel: key.url,
    );
  }

  Future<ui.Codec> _loadAsync(ThumbImageProvider key) async {
    final bytes = await ThumbCache.load(key.url);
    if (bytes == null || bytes.isEmpty) {
      throw StateError('thumbnail unavailable');
    }
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    try {
      return await ui.instantiateImageCodecFromBuffer(
        buffer,
        targetWidth: key.decodeWidth,
        targetHeight: key.decodeHeight,
      );
    } catch (_) {
      unawaited(ThumbCache.evict(key.url));
      rethrow;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is ThumbImageProvider &&
      other.url == url &&
      other.decodeWidth == decodeWidth &&
      other.decodeHeight == decodeHeight;

  @override
  int get hashCode => Object.hash(url, decodeWidth, decodeHeight);

  @override
  String toString() => 'ThumbImageProvider($url, ${decodeWidth}x$decodeHeight)';
}
