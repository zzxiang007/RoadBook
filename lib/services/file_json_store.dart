import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../utils/app_log.dart';

/// 一条索引记录：数据文件名与写入时间（毫秒时间戳）。
class _StoreEntry {
  const _StoreEntry({required this.file, required this.at});

  final String file;
  final int at;
}

/// 通用文件键值缓存：每条记录一个文件，内存索引维护 LRU 顺序与时间戳。
///
/// - 写入走「临时文件 + rename」原子替换，进程被杀不会留下半截 JSON；
/// - 索引常驻内存，同一 key 的写入按序串行，索引落盘合并到单条写链；
/// - 任何磁盘异常都吞掉并记日志，缓存失败不影响主流程。
class FileJsonStore {
  FileJsonStore(this.name, {this.maxEntries = 32});

  final String name;
  final int maxEntries;

  /// 测试用根目录覆盖；为空时使用应用支持目录。
  @visibleForTesting
  static String? debugRootPath;

  final LinkedHashMap<String, _StoreEntry> _index =
      LinkedHashMap<String, _StoreEntry>();
  final Map<String, Future<void>> _keyChains = <String, Future<void>>{};
  final Set<String> _pendingDeletes = <String>{};
  Directory? _dir;
  Future<void>? _loading;
  Future<void> _indexChain = Future<void>.value();
  bool _flushQueued = false;
  bool _loaded = false;

  /// 内存索引中是否已记录该 key（不读盘）。
  bool containsKey(String key) => _index.containsKey(key);

  /// 读取一条记录；不存在或读盘失败返回 null。
  Future<({String value, int at})?> read(String key) async {
    try {
      await _ensureLoaded();
      final entry = _index.remove(key);
      if (entry == null) return null;
      _index[key] = entry;
      final dir = await _resolveDir();
      final file = File('${dir.path}${Platform.pathSeparator}${entry.file}');
      if (!await file.exists()) {
        _index.remove(key);
        return null;
      }
      return (value: await file.readAsString(), at: entry.at);
    } catch (e) {
      AppLog.w('FileJsonStore', 'read $name/$key failed', e);
      return null;
    }
  }

  /// 写入一条记录并返回写入+索引落盘完成后的 Future。
  Future<void> write(String key, String value, {int? at}) {
    final entryAt = at ?? DateTime.now().millisecondsSinceEpoch;
    late final Future<void> chained;
    final prev = _keyChains[key] ?? Future<void>.value();
    chained = prev.then((_) => _writeOne(key, value, entryAt)).catchError((
      Object e,
    ) {
      AppLog.w('FileJsonStore', 'write $name/$key failed', e);
    });
    _keyChains[key] = chained;
    chained.whenComplete(() {
      if (identical(_keyChains[key], chained)) _keyChains.remove(key);
    });
    return chained;
  }

  Future<void> remove(String key) async {
    try {
      await _ensureLoaded();
      final entry = _index.remove(key);
      if (entry != null) _pendingDeletes.add(entry.file);
      await _scheduleIndexFlush();
    } catch (e) {
      AppLog.w('FileJsonStore', 'remove $name/$key failed', e);
    }
  }

  Future<void> clear() async {
    try {
      await _ensureLoaded();
      final dir = await _resolveDir();
      _index.clear();
      _pendingDeletes.clear();
      await for (final e in dir.list()) {
        if (e is File) {
          try {
            await e.delete();
          } catch (_) {}
        }
      }
      await _scheduleIndexFlush();
    } catch (e) {
      AppLog.w('FileJsonStore', 'clear $name failed', e);
    }
  }

  /// 当前索引中的 key（从旧到新）。
  Future<List<String>> keys() async {
    await _ensureLoaded();
    return _index.keys.toList();
  }

  /// 存储目录的绝对路径（设置页磁盘盘点用）。
  Future<String?> statsDirPath() async {
    try {
      final dir = await _resolveDir();
      return dir.path;
    } catch (_) {
      return null;
    }
  }

  /// 清空进程内状态（测试模拟重启用）。
  void resetForTest() {
    _index.clear();
    _pendingDeletes.clear();
    _keyChains.clear();
    _indexChain = Future<void>.value();
    _flushQueued = false;
    _loading = null;
    _loaded = false;
    _dir = null;
  }

  // ---------------------------------------------------------------- 内部实现

  Future<void> _writeOne(String key, String value, int at) async {
    await _ensureLoaded();
    final dir = await _resolveDir();
    final file = _fileFor(key);
    await _atomicWrite(
      File('${dir.path}${Platform.pathSeparator}$file'),
      value,
    );
    _index.remove(key);
    _index[key] = _StoreEntry(file: file, at: at);
    while (_index.length > maxEntries) {
      final oldest = _index.keys.first;
      _pendingDeletes.add(_index.remove(oldest)!.file);
    }
    await _scheduleIndexFlush();
  }

  Future<void> _ensureLoaded() async {
    if (_loaded) return;
    final running = _loading;
    if (running != null) return running;
    final fut = _loadIndex();
    _loading = fut;
    try {
      await fut;
    } finally {
      _loading = null;
    }
  }

  Future<void> _loadIndex() async {
    try {
      final dir = await _resolveDir();
      final indexFile = File('${dir.path}${Platform.pathSeparator}index.json');
      if (await indexFile.exists()) {
        final decoded = jsonDecode(await indexFile.readAsString());
        if (decoded is List) {
          _index.clear();
          for (final e in decoded) {
            if (e is! Map) continue;
            final k = e['k']?.toString();
            final f = e['f']?.toString();
            final at = (e['at'] as num?)?.toInt() ?? 0;
            if (k == null || k.isEmpty || f == null) continue;
            _index[k] = _StoreEntry(file: f, at: at);
          }
        }
      }
      _loaded = true;
    } catch (e) {
      AppLog.w('FileJsonStore', 'load index $name failed', e);
    }
  }

  /// 索引落盘合并：写突发期间只保留一条排队中的 flush，开始时拍当前快照。
  Future<void> _scheduleIndexFlush() {
    if (_flushQueued) return _indexChain;
    _flushQueued = true;
    final next = _indexChain.then((_) {
      _flushQueued = false;
      return _flushIndex();
    });
    _indexChain = next.catchError((Object e) {
      AppLog.w('FileJsonStore', 'flush index $name failed', e);
    });
    return _indexChain;
  }

  Future<void> _flushIndex() async {
    final dir = await _resolveDir();
    final snapshot = [
      for (final e in _index.entries)
        {'k': e.key, 'f': e.value.file, 'at': e.value.at},
    ];
    final indexFile = File('${dir.path}${Platform.pathSeparator}index.json');
    await _atomicWrite(indexFile, jsonEncode(snapshot));
    if (_pendingDeletes.isEmpty) return;
    final drop = _pendingDeletes.toList();
    _pendingDeletes.clear();
    for (final name in drop) {
      if (_index.values.any((e) => e.file == name)) continue;
      try {
        final f = File('${dir.path}${Platform.pathSeparator}$name');
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
  }

  Future<void> _atomicWrite(File target, String content) async {
    final tmp = File('${target.path}.tmp');
    await tmp.writeAsString(content, flush: true);
    await tmp.rename(target.path);
  }

  Future<Directory> _resolveDir() async {
    final cached = _dir;
    if (cached != null) return cached;
    final root = debugRootPath;
    final Directory base = root != null
        ? Directory(root)
        : await getApplicationSupportDirectory();
    final dir = Directory('${base.path}${Platform.pathSeparator}$name');
    if (!await dir.exists()) await dir.create(recursive: true);
    return _dir = dir;
  }

  static String _fileFor(String key) {
    // 双 32 位 FNV-1a（不同初值）拼成 64 位十六进制文件名，规避中文/符号文件名问题
    var h1 = 0x811c9dc5;
    var h2 = 0x050c5d1f;
    for (final b in utf8.encode(key)) {
      h1 = ((h1 ^ b) * 0x01000193) & 0xFFFFFFFF;
      h2 = ((h2 ^ b) * 0x01000193) & 0xFFFFFFFF;
    }
    return '${h1.toRadixString(16).padLeft(8, '0')}${h2.toRadixString(16).padLeft(8, '0')}.json';
  }
}
