import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/track_models.dart';
import 'file_json_store.dart';

/// 一条搜索结果页缓存。
class CachedSearch {
  const CachedSearch({
    required this.items,
    required this.hasMore,
    required this.savedAt,
  });

  final List<TrackSummary> items;
  final bool hasMore;
  final DateTime savedAt;

  Duration get age => DateTime.now().difference(savedAt);
  bool get isFresh => age >= Duration.zero && age < SearchCache.freshAge;
}

/// 搜索结果本地缓存（内存 LRU + 文件持久化）。
///
/// 内存层同步可读（`peek`），用于搜索时零等待展示上次结果；
/// 持久化层在冷启动时秒开首页城市热门。按“关键词 + 页码”分开缓存。
class SearchCache {
  // 旧版把结果 JSON 直接写进 SharedPreferences，冷启动会整包解析拖慢启动；
  // 现改为每页一个文件，前缀仅用于迁移旧数据。
  static const _prefix = 'rb.search.v2.';
  static const _maxEntries = 24;
  static const _maxAge = Duration(days: 3);
  static const _cityKey = 'rb.last_city';
  static const _cityTimeKey = 'rb.last_city.time';

  /// 内存层认为“足够新、无需再联网刷新”的时长。
  static const Duration freshAge = Duration(seconds: 45);

  /// 城市定位结果的有效时长；有效期内启动不再联网定位。
  static const Duration cityFreshAge = Duration(hours: 12);

  static final FileJsonStore _store = FileJsonStore(
    'search_cache',
    maxEntries: _maxEntries,
  );
  static final Map<String, CachedSearch> _mem = {};

  static String _cacheKey(String keyword, int page) =>
      page <= 1 ? keyword : '$keyword#$page';

  // ---------------------------------------------------------------- 内存层

  /// 同步读取内存缓存（可能为 null 或已过期，调用方按需判断）。
  static CachedSearch? peek(String keyword, {int page = 1}) =>
      _mem[_cacheKey(keyword, page)];

  /// 清空内存层（测试模拟冷启动用；不影响持久化缓存）。
  static void clearMemory() => _mem.clear();

  /// 清空搜索结果缓存（内存与磁盘）。
  static Future<void> clear() async {
    _mem.clear();
    await _store.clear();
  }

  /// 搜索缓存目录的绝对路径（设置页磁盘盘点用）。
  static Future<String?> statsDirPath() => _store.statsDirPath();

  @visibleForTesting
  static void resetForTest() {
    _mem.clear();
    _store.resetForTest();
  }

  static void _putMem(String keyword, int page, CachedSearch entry) {
    _mem[_cacheKey(keyword, page)] = entry;
    // 控制内存占用：只保留最近 24 页结果
    if (_mem.length > _maxEntries) {
      final oldest = _mem.entries.reduce(
        (a, b) => a.value.savedAt.isBefore(b.value.savedAt) ? a : b,
      );
      _mem.remove(oldest.key);
    }
  }

  // ---------------------------------------------------------------- 持久层

  /// 读取缓存（内存优先，其次持久化）。超过 [_maxAge] 返回 null。
  /// [allowExpired] 为 true 时忽略年龄限制（用于弱网兜底）。
  static Future<CachedSearch?> get(
    String keyword, {
    int page = 1,
    bool allowExpired = false,
  }) async {
    final mem = _mem[_cacheKey(keyword, page)];
    if (mem != null && (allowExpired || mem.age <= _maxAge)) return mem;
    try {
      final key = _cacheKey(keyword, page);
      String? raw;
      int? savedMs;
      final disk = await _store.read(key);
      if (disk != null) {
        raw = disk.value;
        savedMs = disk.at;
      } else {
        final legacy = await _readLegacy(key);
        if (legacy != null) {
          raw = legacy.$1;
          savedMs = legacy.$2;
          await _store.write(key, raw, at: savedMs);
        }
      }
      if (raw == null) return null;
      final savedAt = DateTime.fromMillisecondsSinceEpoch(
        savedMs ?? DateTime.now().millisecondsSinceEpoch,
      );
      final age = DateTime.now().difference(savedAt);
      if (!allowExpired && (age > _maxAge || age.inSeconds < -60)) return null;

      final decoded = jsonDecode(raw);
      List<dynamic> list;
      var hasMore = false;
      if (decoded is List) {
        // 旧版格式：纯 items 数组
        list = decoded;
      } else if (decoded is Map) {
        list = (decoded['items'] as List?) ?? const [];
        hasMore = decoded['hasMore'] == true;
      } else {
        return null;
      }
      final items = <TrackSummary>[];
      for (final item in list) {
        if (item is Map) {
          items.add(TrackSummary.fromJson(Map<String, dynamic>.from(item)));
        }
      }
      if (items.isEmpty) return null;
      final entry = CachedSearch(
        items: items,
        hasMore: hasMore,
        savedAt: age.inSeconds < -60 ? DateTime.now() : savedAt,
      );
      _putMem(keyword, page, entry);
      return entry;
    } catch (_) {
      return null;
    }
  }

  /// 写入缓存（仅缓存非空结果）。
  static Future<void> put(
    String keyword,
    List<TrackSummary> items, {
    int page = 1,
    bool hasMore = false,
  }) async {
    if (items.isEmpty) return;
    final now = DateTime.now();
    _putMem(
      keyword,
      page,
      CachedSearch(
        items: List.unmodifiable(items),
        hasMore: hasMore,
        savedAt: now,
      ),
    );
    try {
      final raw = jsonEncode({
        'hasMore': hasMore,
        'items': [for (final e in items) e.toJson()],
      });
      await _store.write(
        _cacheKey(keyword, page),
        raw,
        at: now.millisecondsSinceEpoch,
      );
    } catch (_) {}
  }

  /// 一次性把旧版 SharedPreferences 里的搜索缓存迁入文件并清理，缩小 prefs 体积。
  static Future<void> migrateLegacyPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final legacyKeys = prefs
          .getKeys()
          .where((k) => k.startsWith(_prefix) && !k.endsWith('.time'))
          .toList();
      for (final shareKey in legacyKeys) {
        final raw = prefs.getString(shareKey);
        final ts =
            prefs.getInt('$shareKey.time') ??
            DateTime.now().millisecondsSinceEpoch;
        final key = shareKey.substring(_prefix.length);
        if (raw != null && key.isNotEmpty) {
          await _store.write(key, raw, at: ts);
        }
        await prefs.remove(shareKey);
        await prefs.remove('$shareKey.time');
      }
    } catch (_) {}
  }

  /// 旧版存在 SharedPreferences 里的单页结果：读出后迁移并释放旧 key。
  static Future<(String, int)?> _readLegacy(String key) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final shareKey = '$_prefix$key';
      final raw = prefs.getString(shareKey);
      if (raw == null) return null;
      final ts =
          prefs.getInt('$shareKey.time') ??
          DateTime.now().millisecondsSinceEpoch;
      await prefs.remove(shareKey);
      await prefs.remove('$shareKey.time');
      return (raw, ts);
    } catch (_) {
      return null;
    }
  }

  // ---------------------------------------------------------------- 兼容旧 API

  /// 读取缓存（旧接口，返回 items）。
  static Future<List<TrackSummary>?> read(
    String keyword, {
    int page = 1,
  }) async {
    final entry = await get(keyword, page: page);
    return entry?.items;
  }

  /// 写入缓存（旧接口）。
  static Future<void> write(
    String keyword,
    List<TrackSummary> items, {
    int page = 1,
    bool hasMore = false,
  }) => put(keyword, items, page: page, hasMore: hasMore);

  // ---------------------------------------------------------------- 城市

  /// 上次定位到的城市与定位时间。
  static Future<({String city, DateTime at})?> lastCityInfo() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final city = prefs.getString(_cityKey);
      if (city == null || city.isEmpty) return null;
      final ts = prefs.getInt(_cityTimeKey) ?? 0;
      return (city: city, at: DateTime.fromMillisecondsSinceEpoch(ts));
    } catch (_) {
      return null;
    }
  }

  /// 上次定位到的城市（弱网下先用它秒开热门列表）。
  static Future<String?> lastCity() async => (await lastCityInfo())?.city;

  static Future<void> saveCity(String city) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_cityKey, city);
      await prefs.setInt(_cityTimeKey, DateTime.now().millisecondsSinceEpoch);
    } catch (_) {}
  }
}
