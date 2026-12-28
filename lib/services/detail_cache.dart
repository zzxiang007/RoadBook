import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/track_models.dart';
import '../utils/app_log.dart';
import '../utils/geo.dart';

/// 解码本地缓存的详情 JSON（纯函数，可在后台 Isolate 运行）。
/// [fromWgs84] 为 true 时把旧版两步路缓存的 WGS-84 坐标迁到 GCJ-02。
TrackDetail? decodeTrackDetailCache(String raw, {bool fromWgs84 = false}) {
  try {
    final map = jsonDecode(raw);
    if (map is Map) {
      var detail = TrackDetail.fromJson(Map<String, dynamic>.from(map));
      if (fromWgs84) detail = trackDetailWgs84ToGcj02(detail);
      if (detail.segments.isNotEmpty) {
        // 提前初始化懒加载字段，确保跨 Isolate 传递时状态完整
        detail.flatPoints;
        return detail;
      }
    }
  } catch (_) {}
  return null;
}

/// 编码详情为本地缓存 JSON（纯函数，可在后台 Isolate 运行）。
String encodeTrackDetailCache(TrackDetail detail) =>
    jsonEncode({...detail.toJson(), 'coordSystem': 'gcj02'});

/// 大 JSON 超过该长度时放到后台 Isolate 解析/编码，避免阻塞 UI 线程掉帧。
const int _isolateThreshold = 8192;

/// 轨迹详情本地缓存（内存 LRU + 文件持久化）。
///
/// 轨迹数据不会变化：只要成功读取过一次，就永久保存在本地，
/// 以后再次打开都直接走缓存，不再调用两步路接口（离线也能看）。
/// 文件形式存储，避免大 JSON 撑爆 SharedPreferences。
class DetailCache {
  static const String _legacyPrefix = 'rb.detail.';
  static const String _legacyIndexKey = 'rb.detail.index';
  static const int _maxEntries = 1000; // 最多保留 1000 条轨迹，超出淘汰最旧的
  static const int _maxMemEntries = 8;

  static final Map<String, TrackDetail> _mem = <String, TrackDetail>{};
  static final Map<String, Future<TrackDetail?>> _inflight = <String, Future<TrackDetail?>>{};
  static final Map<String, Future<void>> _writeChains = <String, Future<void>>{};
  static Directory? _dir;
  static Directory? _localDirCache;
  static Future<void>? _indexLoad;
  static Future<void> _indexChain = Future<void>.value();
  static bool _flushQueued = false;
  static final Set<String> _pendingDrop = <String>{};
  static bool _indexLoaded = false;

  /// 测试用缓存根目录覆盖；为空时使用应用支持目录。
  @visibleForTesting
  static String? debugRootPath;

  /// 已落盘的 href 集合（启动时从索引恢复），供列表同步判断“已缓存”。
  static final Set<String> _known = <String>{};

  /// 缓存内容变化通知（新增/清空），列表据此刷新“已缓存”标记。
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  /// 本地导入轨迹与在线缓存物理隔离，任何缓存清理都不能删除。
  static bool isLocalHref(String href) => href.startsWith('local://');

  /// 同步读取内存中的详情（已加载过的轨迹可直接秒开）。
  static TrackDetail? peek(String href) => _mem[href];

  /// 该轨迹是否已永久缓存在本地（打开时无需再请求接口）。
  static bool isCached(String href) => _mem.containsKey(href) || _known.contains(href);

  /// 启动时载入缓存索引（只读 href 列表，不解析轨迹内容）。
  static Future<void> warmIndex() => _ensureIndexLoaded();

  static Future<void> _ensureIndexLoaded() async {
    if (_indexLoaded) return;
    final running = _indexLoad;
    if (running != null) return running;
    final fut = _loadIndex();
    _indexLoad = fut;
    try {
      await fut;
    } finally {
      _indexLoad = null;
    }
  }

  static Future<void> _loadIndex() async {
    try {
      final dir = await _cacheDir();
      final localDir = await _localDir();
      await _migrateLegacyLocalFiles(dir, localDir);
      final indexFile = File('${dir.path}${Platform.pathSeparator}index.json');
      if (await indexFile.exists()) {
        final decoded = jsonDecode(await indexFile.readAsString());
        if (decoded is List) {
          final before = _known.length;
          for (final e in decoded) {
            final href = e.toString();
            if (href.isNotEmpty) _known.add(href);
          }
          if (_known.length != before) revision.value++;
        }
      }
      final localHrefs = await _scanLocalHrefs(localDir);
      if (localHrefs.isNotEmpty) _known.addAll(localHrefs);
      _indexLoaded = true;
    } catch (_) {}
  }

  static String _baseName(FileSystemEntity e) =>
      e.path.split(Platform.pathSeparator).last;

  /// 旧版本把本地导入轨迹也存在 track_cache，首次启动迁移到独立目录。
  static Future<void> _migrateLegacyLocalFiles(
    Directory onlineDir,
    Directory localDir,
  ) async {
    try {
      await for (final e in onlineDir.list()) {
        if (e is! File) continue;
        final name = _baseName(e);
        final href = _hrefFromFileName(name);
        if (href == null || !isLocalHref(href)) continue;
        final target = File('${localDir.path}${Platform.pathSeparator}$name');
        try {
          if (await target.exists()) {
            await e.delete();
          } else {
            await e.rename(target.path);
          }
        } catch (_) {}
      }
    } catch (_) {}
  }

  static String? _hrefFromFileName(String name) {
    if (!name.endsWith('.json')) return null;
    try {
      return Uri.decodeComponent(name.substring(0, name.length - 5));
    } catch (_) {
      return null;
    }
  }

  static Future<Set<String>> _scanLocalHrefs(Directory dir) async {
    final out = <String>{};
    try {
      await for (final e in dir.list()) {
        if (e is! File) continue;
        final href = _hrefFromFileName(_baseName(e));
        if (href != null && isLocalHref(href)) out.add(href);
      }
    } catch (_) {}
    return out;
  }

  /// 所有已缓存轨迹的 href（按最近使用从旧到新），用于离线加载全部本地轨迹。
  static Future<List<String>> allCachedHrefs() async {
    await _ensureIndexLoaded();
    return _known.toList();
  }

  static void remember(String href, TrackDetail detail) {
    _mem.remove(href);
    _mem[href] = detail;
    _known.add(href);
    while (_mem.length > _maxMemEntries) {
      _mem.remove(_mem.keys.first);
    }
  }

  /// 读取本地缓存：内存 → 文件（兼容迁移旧版 SharedPreferences 缓存）。
  /// 命中后永不过期；同一 href 的并发读取会合并。
  static Future<TrackDetail?> read(String href) async {
    final mem = _mem[href];
    if (mem != null) return mem;
    final running = _inflight[href];
    if (running != null) return running;
    final fut = _readDisk(href);
    _inflight[href] = fut;
    try {
      return await fut;
    } finally {
      _inflight.remove(href);
    }
  }

  static Future<Directory> _subDir(String name) async {
    final root = debugRootPath;
    final base = root != null ? Directory(root) : await getApplicationSupportDirectory();
    final dir = Directory('${base.path}${Platform.pathSeparator}$name');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  static Future<Directory> _cacheDir() async => _dir ??= await _subDir('track_cache');

  static Future<Directory> _localDir() async =>
      _localDirCache ??= await _subDir('local_tracks');

  static Future<Directory> _dirFor(String href) =>
      isLocalHref(href) ? _localDir() : _cacheDir();

  static String _fileName(String href) => '${Uri.encodeComponent(href)}.json';

  static Future<TrackDetail?> _readDisk(String href) async {
    try {
      if (isLocalHref(href)) await _ensureIndexLoaded();
      final dir = await _dirFor(href);
      final file = File('${dir.path}${Platform.pathSeparator}${_fileName(href)}');
      if (await file.exists()) {
        final raw = await file.readAsString();
        // 旧版缓存没有坐标系标记，两步路轨迹存的是 WGS-84，需要迁移成 GCJ-02。
        final migrate = !raw.contains('"coordSystem":"gcj02"') &&
            !href.startsWith('local://');
        final detail = raw.length >= _isolateThreshold
            ? await Isolate.run(
                () => decodeTrackDetailCache(raw, fromWgs84: migrate),
              )
            : decodeTrackDetailCache(raw, fromWgs84: migrate);
        if (detail != null) {
          remember(href, detail);
          if (migrate) await _rewriteMigrated(file, detail);
          return detail;
        }
      }
      return await _migrateLegacy(href, dir, file);
    } catch (_) {
      return null;
    }
  }

  static Future<void> _rewriteMigrated(File file, TrackDetail detail) async {
    try {
      await file.writeAsString(encodeTrackDetailCache(detail), flush: true);
    } catch (e) {
      AppLog.w('DetailCache', 'rewrite migrated ${file.path} failed', e);
    }
  }

  /// 旧版本把详情存在 SharedPreferences 里：读到后搬到文件缓存并释放旧数据。
  static Future<TrackDetail?> _migrateLegacy(String href, Directory dir, File file) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final key = '$_legacyPrefix$href';
      final raw = prefs.getString(key);
      if (raw == null) return null;
      final detail = decodeTrackDetailCache(
        raw,
        fromWgs84: !href.startsWith('local://'),
      );
      if (detail == null || detail.segments.isEmpty) return null;
      await file.writeAsString(encodeTrackDetailCache(detail), flush: true);
      remember(href, detail);
      await prefs.remove(key);
      await prefs.remove('$key.time');
      final index = prefs.getStringList(_legacyIndexKey) ?? <String>[];
      index.remove(href);
      await prefs.setStringList(_legacyIndexKey, index);
      return detail;
    } catch (_) {
      return null;
    }
  }

  /// 写入内存并异步持久化（不阻塞调用方）。
  /// 同一轨迹的多次保存按顺序写入，避免慢写入把新数据（如刚补拉的标注/相册）覆盖回旧版本。
  static void save(String href, TrackDetail detail) {
    remember(href, detail);
    revision.value++;
    late final Future<void> chained;
    final prev = _writeChains[href] ?? Future<void>.value();
    chained = prev.then((_) => _persist(href, detail)).catchError((_) {});
    _writeChains[href] = chained;
    chained.whenComplete(() {
      if (identical(_writeChains[href], chained)) _writeChains.remove(href);
    });
  }

  /// 写入并等待落盘（本地导入后立即被杀进程也不丢数据）。
  static Future<void> saveAndWait(String href, TrackDetail detail) {
    remember(href, detail);
    revision.value++;
    late final Future<void> chained;
    final prev = _writeChains[href] ?? Future<void>.value();
    chained = prev.then((_) => _persist(href, detail)).catchError((_) {});
    _writeChains[href] = chained;
    chained.whenComplete(() {
      if (identical(_writeChains[href], chained)) _writeChains.remove(href);
    });
    return chained;
  }

  static Future<void> _persist(String href, TrackDetail detail) async {
    try {
      final dir = await _dirFor(href);
      final file = File('${dir.path}${Platform.pathSeparator}${_fileName(href)}');
      // 轨迹点较多时把序列化/JSON 编码放到后台 Isolate，避免落盘时卡住界面
      final String raw;
      if (detail.pointCount >= 500) {
        detail.flatPoints; // 先初始化懒加载字段，保证跨 Isolate 传递完整
        raw = await Isolate.run(() => encodeTrackDetailCache(detail));
      } else {
        raw = encodeTrackDetailCache(detail);
      }
      await file.writeAsString(raw, flush: true);
      final indexDir = await _cacheDir();
      await _touchIndex(indexDir, href);
    } catch (e) {
      AppLog.w('DetailCache', 'persist $href failed', e);
    }
  }

  /// 维护最近使用顺序（内存索引），超出上限时只淘汰在线缓存，不动本地导入轨迹。
  static Future<void> _touchIndex(Directory dir, String href) async {
    await _ensureIndexLoaded();
    _known.remove(href);
    _known.add(href);
    if (isLocalHref(href)) return;
    final drop = <String>[];
    final online = _known.where((h) => !isLocalHref(h)).toList();
    for (var i = 0; i < online.length - _maxEntries; i++) {
      final oldest = online[i];
      _known.remove(oldest);
      drop.add(oldest);
    }
    await _scheduleIndexFlush(dir, drop);
  }

  /// 索引写盘队列：并发保存各自只改内存索引，落盘永远是完整快照、不会互相覆盖丢条目；
  /// 连续多次保存只保留一条排队中的 flush，开始写入时再拍当前快照，批量缓存时写盘次数大幅减少。
  static Future<void> _scheduleIndexFlush(Directory dir, List<String> drop) {
    _pendingDrop.addAll(drop);
    if (_flushQueued) return _indexChain;
    _flushQueued = true;
    final next = _indexChain.then((_) async {
      _flushQueued = false;
      final drops = _pendingDrop.toList();
      _pendingDrop.clear();
      try {
        final indexFile = File('${dir.path}${Platform.pathSeparator}index.json');
        await _atomicWrite(indexFile, jsonEncode(_known.toList()));
        for (final d in drops) {
          _mem.remove(d);
          if (_known.contains(d)) continue;
          final f = File('${dir.path}${Platform.pathSeparator}${_fileName(d)}');
          try {
            if (await f.exists()) await f.delete();
          } catch (_) {}
        }
      } catch (e) {
        AppLog.w('DetailCache', 'flush index failed', e);
      }
    });
    _indexChain = next;
    return next;
  }

  static Future<void> _atomicWrite(File target, String content) async {
    final tmp = File('${target.path}.tmp');
    await tmp.writeAsString(content, flush: true);
    await tmp.rename(target.path);
  }

  static void clearMemory() => _mem.clear();

  /// 单条详情文件占用字节数（离线包统计用）。
  static Future<int> bytesOf(String href) async {
    try {
      final dir = await _cacheDir();
      final f = File('${dir.path}${Platform.pathSeparator}${_fileName(href)}');
      if (await f.exists()) return await f.length();
    } catch (_) {}
    return 0;
  }

  /// 删除单条在线轨迹的详情缓存（不影响收藏和本地导入轨迹）。
  static Future<void> remove(String href) async {
    if (isLocalHref(href)) return;
    _mem.remove(href);
    _known.remove(href);
    revision.value++;
    try {
      final pending = _writeChains[href];
      if (pending != null) await pending.catchError((_) {});
      final dir = await _cacheDir();
      await _ensureIndexLoaded();
      _known.remove(href);
      final f = File('${dir.path}${Platform.pathSeparator}${_fileName(href)}');
      if (await f.exists()) await f.delete();
      await _scheduleIndexFlush(dir, const []);
    } catch (e) {
      AppLog.w('DetailCache', 'remove $href failed', e);
    }
  }

  /// 已缓存轨迹数量与占用字节数。
  static Future<({int count, int bytes})> stats() async {
    try {
      final dir = await _cacheDir();
      var count = 0;
      var bytes = 0;
      for (final e in dir.listSync()) {
        if (e is! File || !e.path.endsWith('.json')) continue;
        if (e.path.endsWith('index.json')) continue;
        try {
          bytes += e.statSync().size;
          count++;
        } catch (_) {}
      }
      return (count: count, bytes: bytes);
    } catch (_) {
      return (count: 0, bytes: 0);
    }
  }

  /// 统计扫描用目录路径（设置页在后台 Isolate 中统一扫描）。
  static Future<String?> statsDirPath() async {
    try {
      return (await _cacheDir()).path;
    } catch (_) {
      return null;
    }
  }

  /// 清空在线轨迹缓存；收藏与本地导入轨迹保留。
  static Future<void> clear() async {
    try {
      await _ensureIndexLoaded();
      await Future.wait(
        _writeChains.values.map((f) => f.catchError((_) {})),
      );
      await _indexChain.catchError((_) {});
      final dir = await _cacheDir();
      final localDir = await _localDir();
      await _migrateLegacyLocalFiles(dir, localDir);
      final localHrefs = await _scanLocalHrefs(localDir);
      _mem.removeWhere((href, _) => !isLocalHref(href));
      _known
        ..clear()
        ..addAll(localHrefs);
      revision.value++;
      await for (final e in dir.list()) {
        if (e is! File) continue;
        final name = _baseName(e);
        if (name == 'index.json') continue;
        final href = _hrefFromFileName(name);
        if (href != null && isLocalHref(href)) continue;
        try {
          await e.delete();
        } catch (_) {}
      }
      _indexLoaded = true;
      await _scheduleIndexFlush(dir, const []);
    } catch (e) {
      AppLog.w('DetailCache', 'clear failed', e);
    }
  }

  @visibleForTesting
  static void resetForTest() {
    _mem.clear();
    _known.clear();
    _inflight.clear();
    _writeChains.clear();
    _indexChain = Future<void>.value();
    _flushQueued = false;
    _pendingDrop.clear();
    _indexLoad = null;
    _indexLoaded = false;
    _dir = null;
    _localDirCache = null;
    revision.value++;
  }
}
