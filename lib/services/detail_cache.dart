import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/track_models.dart';

/// 解码本地缓存的详情 JSON（纯函数，可在后台 Isolate 运行）。
TrackDetail? decodeTrackDetailCache(String raw) {
  try {
    final map = jsonDecode(raw);
    if (map is Map) {
      final detail = TrackDetail.fromJson(Map<String, dynamic>.from(map));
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
String encodeTrackDetailCache(TrackDetail detail) => jsonEncode(detail.toJson());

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

  /// 已落盘的 href 集合（启动时从索引恢复），供列表同步判断“已缓存”。
  static final Set<String> _known = <String>{};

  /// 缓存内容变化通知（新增/清空），列表据此刷新“已缓存”标记。
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  /// 同步读取内存中的详情（已加载过的轨迹可直接秒开）。
  static TrackDetail? peek(String href) => _mem[href];

  /// 该轨迹是否已永久缓存在本地（打开时无需再请求接口）。
  static bool isCached(String href) => _mem.containsKey(href) || _known.contains(href);

  /// 启动时载入缓存索引（只读 href 列表，不解析轨迹内容）。
  static Future<void> warmIndex() async {
    try {
      final dir = await _cacheDir();
      final indexFile = File('${dir.path}${Platform.pathSeparator}index.json');
      if (!await indexFile.exists()) return;
      final decoded = jsonDecode(await indexFile.readAsString());
      if (decoded is List) {
        final before = _known.length;
        for (final e in decoded) {
          final href = e.toString();
          if (href.isNotEmpty) _known.add(href);
        }
        if (_known.length != before) revision.value++;
      }
    } catch (_) {}
  }

  /// 所有已缓存轨迹的 href（按最近使用从旧到新），用于离线加载全部本地轨迹。
  static Future<List<String>> allCachedHrefs() async {
    await warmIndex();
    try {
      final dir = await _cacheDir();
      final indexFile = File('${dir.path}${Platform.pathSeparator}index.json');
      if (await indexFile.exists()) {
        final decoded = jsonDecode(await indexFile.readAsString());
        if (decoded is List) {
          return [
            for (final e in decoded)
              if (e.toString().isNotEmpty) e.toString(),
          ];
        }
      }
    } catch (_) {}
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

  static Future<Directory> _cacheDir() async {
    final cached = _dir;
    if (cached != null) return cached;
    final base = await getApplicationSupportDirectory();
    final dir = Directory('${base.path}${Platform.pathSeparator}track_cache');
    if (!await dir.exists()) await dir.create(recursive: true);
    return _dir = dir;
  }

  static String _fileName(String href) => '${Uri.encodeComponent(href)}.json';

  static Future<TrackDetail?> _readDisk(String href) async {
    try {
      final dir = await _cacheDir();
      final file = File('${dir.path}${Platform.pathSeparator}${_fileName(href)}');
      if (await file.exists()) {
        final raw = await file.readAsString();
        final detail = raw.length >= _isolateThreshold
            ? await Isolate.run(() => decodeTrackDetailCache(raw))
            : decodeTrackDetailCache(raw);
        if (detail != null) {
          remember(href, detail);
          return detail;
        }
      }
      return await _migrateLegacy(href, dir, file);
    } catch (_) {
      return null;
    }
  }

  /// 旧版本把详情存在 SharedPreferences 里：读到后搬到文件缓存并释放旧数据。
  static Future<TrackDetail?> _migrateLegacy(String href, Directory dir, File file) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final key = '$_legacyPrefix$href';
      final raw = prefs.getString(key);
      if (raw == null) return null;
      final map = jsonDecode(raw);
      if (map is! Map) return null;
      final detail = TrackDetail.fromJson(Map<String, dynamic>.from(map));
      if (detail.segments.isEmpty) return null;
      await file.writeAsString(raw, flush: true);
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
      final dir = await _cacheDir();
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
      await _touchIndex(dir, href);
    } catch (_) {}
  }

  /// 维护最近使用顺序，超出上限时删除最旧文件。
  static Future<void> _touchIndex(Directory dir, String href) async {
    try {
      final indexFile = File('${dir.path}${Platform.pathSeparator}index.json');
      var list = <String>[];
      if (await indexFile.exists()) {
        final decoded = jsonDecode(await indexFile.readAsString());
        if (decoded is List) list = decoded.map((e) => e.toString()).toList();
      }
      list.remove(href);
      list.add(href);
      _known.add(href);
      while (list.length > _maxEntries) {
        final drop = list.removeAt(0);
        final f = File('${dir.path}${Platform.pathSeparator}${_fileName(drop)}');
        if (await f.exists()) await f.delete();
        _mem.remove(drop);
        _known.remove(drop);
      }
      await indexFile.writeAsString(jsonEncode(list), flush: true);
    } catch (_) {}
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

  /// 删除单条轨迹的本地详情缓存（离线包管理用，不影响收藏）。
  static Future<void> remove(String href) async {
    _mem.remove(href);
    _known.remove(href);
    revision.value++;
    try {
      final pending = _writeChains[href];
      if (pending != null) await pending.catchError((_) {});
      final dir = await _cacheDir();
      final f = File('${dir.path}${Platform.pathSeparator}${_fileName(href)}');
      if (await f.exists()) await f.delete();
      final indexFile = File('${dir.path}${Platform.pathSeparator}index.json');
      if (await indexFile.exists()) {
        final decoded = jsonDecode(await indexFile.readAsString());
        if (decoded is List) {
          final list = decoded.map((e) => e.toString()).toList()..remove(href);
          await indexFile.writeAsString(jsonEncode(list), flush: true);
        }
      }
    } catch (_) {}
  }

  /// 已缓存轨迹数量与占用字节数。
  static Future<({int count, int bytes})> stats() async {
    try {
      final dir = await _cacheDir();
      var count = 0;
      var bytes = 0;
      await for (final e in dir.list()) {
        if (e is! File || !e.path.endsWith('.json')) continue;
        if (e.path.endsWith('index.json')) continue;
        try {
          bytes += await e.length();
          count++;
        } catch (_) {}
      }
      return (count: count, bytes: bytes);
    } catch (_) {
      return (count: 0, bytes: 0);
    }
  }

  /// 清空已缓存轨迹（不影响收藏）。
  static Future<void> clear() async {
    _mem.clear();
    _known.clear();
    revision.value++;
    try {
      await Future.wait(
        _writeChains.values.map((f) => f.catchError((_) {})),
      );
      final dir = await _cacheDir();
      await for (final e in dir.list()) {
        if (e is File) {
          try {
            await e.delete();
          } catch (_) {}
        }
      }
    } catch (_) {}
  }
}
