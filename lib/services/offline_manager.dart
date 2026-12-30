import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../models/track_models.dart';
import '../utils/app_log.dart';
import '../utils/route_weather.dart';
import 'bulu_data_source.dart';
import 'contour_service.dart';
import 'detail_cache.dart';
import 'map_tile_cache.dart';
import 'photo_cache.dart';
import 'weather_service.dart';

/// 单条轨迹的离线包元数据：详情、相册照片、离线底图是否已就绪。
class OfflinePack {
  const OfflinePack({
    required this.href,
    required this.summary,
    required this.updatedAt,
    this.photosKnown = true,
    this.photosTotal = 0,
    this.photosCached = 0,
    this.tilesTotal = 0,
    this.tilesOk = 0,
    this.contoursTotal = 0,
    this.contoursOk = 0,
    this.detailBytes = 0,
    this.photoBytes = 0,
  });

  final String href;
  final TrackSummary summary;
  final DateTime updatedAt;

  /// 相册列表是否已成功拿到（未拿到时无法判断照片是否齐全）。
  final bool photosKnown;
  final int photosTotal;
  final int photosCached;
  final int tilesTotal;
  final int tilesOk;
  final int contoursTotal;
  final int contoursOk;
  final int detailBytes;
  final int photoBytes;

  bool get detailReady => true;
  bool get photosReady => photosKnown && photosCached >= photosTotal;
  bool get tilesReady => tilesTotal > 0 && tilesOk >= tilesTotal;
  bool get hasTiles => tilesTotal > 0;
  bool get contoursReady => contoursTotal > 0 && contoursOk >= contoursTotal;
  bool get hasContours => contoursTotal > 0;
  bool get complete => photosReady && tilesReady && contoursReady;

  /// 详情 + 照片占用（底图瓦片为全局共享缓存，不重复计入）。
  int get bytes => detailBytes + photoBytes;

  OfflinePack copyWith({
    TrackSummary? summary,
    DateTime? updatedAt,
    bool? photosKnown,
    int? photosTotal,
    int? photosCached,
    int? tilesTotal,
    int? tilesOk,
    int? contoursTotal,
    int? contoursOk,
    int? detailBytes,
    int? photoBytes,
  }) {
    return OfflinePack(
      href: href,
      summary: summary ?? this.summary,
      updatedAt: updatedAt ?? this.updatedAt,
      photosKnown: photosKnown ?? this.photosKnown,
      photosTotal: photosTotal ?? this.photosTotal,
      photosCached: photosCached ?? this.photosCached,
      tilesTotal: tilesTotal ?? this.tilesTotal,
      tilesOk: tilesOk ?? this.tilesOk,
      contoursTotal: contoursTotal ?? this.contoursTotal,
      contoursOk: contoursOk ?? this.contoursOk,
      detailBytes: detailBytes ?? this.detailBytes,
      photoBytes: photoBytes ?? this.photoBytes,
    );
  }

  Map<String, dynamic> toJson() => {
        'href': href,
        'summary': summary.toJson(),
        'updatedAt': updatedAt.millisecondsSinceEpoch,
        'photosKnown': photosKnown,
        'photosTotal': photosTotal,
        'photosCached': photosCached,
        'tilesTotal': tilesTotal,
        'tilesOk': tilesOk,
        'contoursTotal': contoursTotal,
        'contoursOk': contoursOk,
        'detailBytes': detailBytes,
        'photoBytes': photoBytes,
      };

  static OfflinePack? fromJson(Map<String, dynamic> m) {
    try {
      final href = (m['href'] ?? '').toString();
      if (href.isEmpty) return null;
      final rawSummary = m['summary'];
      if (rawSummary is! Map) return null;
      final summary = TrackSummary.fromJson(Map<String, dynamic>.from(rawSummary));
      return OfflinePack(
        href: href,
        summary: summary,
        updatedAt: DateTime.fromMillisecondsSinceEpoch(
          (m['updatedAt'] as num?)?.toInt() ?? 0,
        ),
        photosKnown: m['photosKnown'] != false,
        photosTotal: (m['photosTotal'] as num?)?.toInt() ?? 0,
        photosCached: (m['photosCached'] as num?)?.toInt() ?? 0,
        tilesTotal: (m['tilesTotal'] as num?)?.toInt() ?? 0,
        tilesOk: (m['tilesOk'] as num?)?.toInt() ?? 0,
        contoursTotal: (m['contoursTotal'] as num?)?.toInt() ?? 0,
        contoursOk: (m['contoursOk'] as num?)?.toInt() ?? 0,
        detailBytes: (m['detailBytes'] as num?)?.toInt() ?? 0,
        photoBytes: (m['photoBytes'] as num?)?.toInt() ?? 0,
      );
    } catch (_) {
      return null;
    }
  }
}

/// 后台离线任务的实时进度。
class OfflineProgress {
  const OfflineProgress(this.stage, {this.done = 0, this.total = 0, this.error});

  /// detail / extras / photos / tiles / done
  final String stage;
  final int done;
  final int total;
  final String? error;

  bool get isError => error != null;

  /// 0..1，未知总量时为 null。
  double? get fraction => total > 0 ? (done / total).clamp(0.0, 1.0) : null;

  String get label {
    switch (stage) {
      case 'detail':
        return '缓存详情';
      case 'extras':
        return '获取相册';
      case 'photos':
        return total > 0 ? '照片 $done/$total' : '缓存照片';
      case 'tiles':
        return total > 0 ? '底图 $done/$total' : '缓存底图';
      case 'contours':
        return total > 0 ? '等高线 $done/$total' : '缓存等高线';
      case 'done':
        return '已完成';
      default:
        return '离线中';
    }
  }
}

class OfflineRunResult {
  const OfflineRunResult({this.pack, this.error});
  final OfflinePack? pack;
  final String? error;
  bool get ok => error == null;
}

class _OfflineJob {
  _OfflineJob(this.summary, this.engine, this.includeTiles);

  final TrackSummary summary;
  final BuluDataSource engine;
  final bool includeTiles;
  final List<void Function(OfflineProgress)> listeners = [];
  final Completer<OfflineRunResult> completer = Completer<OfflineRunResult>();

  String get href => summary.href;
}

/// 离线包管理器：收藏/手动触发的后台预缓存队列 + 离线包索引与清理。
///
/// 预缓存一条轨迹的完整离线包：详情 JSON → 标注/相册列表 → 相册照片 → 高精度底图瓦片。
/// 任务串行执行，避免同时占满 WebView 与网络；全程可观察进度。
class OfflineManager {
  OfflineManager._();

  static const String _fileName = 'offline_packs.json';

  /// 自动缓存保留的离线轨迹上限（超出后淘汰最久未更新的）。
  static const int maxPacks = 300;

  /// 离线包索引（按更新时间倒序）。
  static final ValueNotifier<List<OfflinePack>> packs =
      ValueNotifier<List<OfflinePack>>(const []);

  /// 正在执行的离线任务进度（key 为 href）。
  static final ValueNotifier<Map<String, OfflineProgress>> progress =
      ValueNotifier<Map<String, OfflineProgress>>(const {});

  static final Map<String, OfflinePack> _map = {};
  static final Queue<_OfflineJob> _queue = Queue<_OfflineJob>();
  static final Map<String, _OfflineJob> _jobs = {};
  static bool _working = false;
  static Future<void>? _initFuture;
  static Directory? _dir;
  static Future<void> _writeChain = Future<void>.value();

  static String _sep() => Platform.pathSeparator;

  static Future<void> init() => _initFuture ??= _load();

  static Future<void> _load() async {
    try {
      final base = await getApplicationSupportDirectory();
      _dir = base;
      final file = File('${base.path}${_sep()}$_fileName');
      if (!await file.exists()) return;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! List) return;
      for (final e in decoded) {
        if (e is! Map) continue;
        final pack = OfflinePack.fromJson(Map<String, dynamic>.from(e));
        if (pack == null) continue;
        // 详情已被清理（或旧数据损坏）时丢弃该包记录
        if (!DetailCache.isCached(pack.href)) continue;
        _map[pack.href] = pack;
      }
      if (_map.length > maxPacks) await _trimToLimit();
      _publish();
    } catch (_) {}
  }

  static OfflinePack? packFor(String href) => _map[href];

  /// 该轨迹是否已完成完整离线（详情 + 照片 + 底图），可离线直接打开。
  static bool isComplete(String href) {
    final p = _map[href];
    return p != null && p.complete && DetailCache.isCached(href);
  }

  static bool isBusy(String href) => _jobs.containsKey(href);

  static final Map<String, DateTime> _autoAttemptAt = {};
  static const Duration _autoRetryCooldown = Duration(minutes: 30);

  /// 收藏轨迹的离线包自动补齐：跳过完整、进行中和本地轨迹；
  /// 同一轨迹 30 分钟内最多自动重试一次，避免失败项反复触发下载。
  static Future<void> autoCacheFavorites(
    List<TrackSummary> favorites,
    BuluDataSource engine, {
    DateTime? now,
  }) async {
    if (favorites.isEmpty) return;
    await init();
    // 超过 300 条收藏时只保留最新收藏的离线包，并先释放范围外的旧包名额。
    final allowed = favorites.take(maxPacks).toList();
    final allowedHrefs = {for (final s in allowed) s.href};
    await _dropPacksOutside(allowedHrefs);
    for (final s in allowed) {
      final href = s.href;
      if (href.startsWith('local://') || isComplete(href) || isBusy(href)) {
        continue;
      }
      // 已有未完成包时原地重试；没有包且名额已满则不再新增。
      if (!_map.containsKey(href) &&
          _map.length + _jobs.length >= maxPacks) {
        break;
      }
      final t = now ?? DateTime.now();
      final last = _autoAttemptAt[href];
      if (last != null && t.difference(last) < _autoRetryCooldown) continue;
      _autoAttemptAt[href] = t;
      unawaited(enqueue(s, engine));
    }
  }

  static Future<void> _dropPacksOutside(Set<String> allowedHrefs) async {
    final stale = [
      for (final p in _map.values)
        if (!allowedHrefs.contains(p.href) && !_jobs.containsKey(p.href)) p.href,
    ];
    if (stale.isEmpty) return;
    for (final href in stale) {
      await _removeAssets(href);
    }
    _publish();
    await _persist();
  }

  static OfflineProgress? progressFor(String href) => progress.value[href];

  static Future<void> _persist() {
    _writeChain = _writeChain.then((_) async {
      try {
        final dir = _dir ?? await getApplicationSupportDirectory();
        _dir = dir;
        final file = File('${dir.path}${_sep()}$_fileName');
        final list = [for (final p in _map.values) p.toJson()];
        await file.writeAsString(jsonEncode(list), flush: true);
      } catch (_) {}
    }).catchError((_) {});
    return _writeChain;
  }

  static void _publish() {
    final list = _map.values.toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    packs.value = List<OfflinePack>.unmodifiable(list);
  }

  static void _setProgress(String href, OfflineProgress? p) {
    final next = Map<String, OfflineProgress>.from(progress.value);
    if (p == null) {
      next.remove(href);
    } else {
      next[href] = p;
    }
    progress.value = Map<String, OfflineProgress>.unmodifiable(next);
  }

  /// 入队一条离线缓存任务；同一轨迹已有任务时复用并追加进度监听。
  static Future<OfflineRunResult> enqueue(
    TrackSummary summary,
    BuluDataSource engine, {
    bool includeTiles = true,
    void Function(OfflineProgress)? onProgress,
  }) async {
    await init();
    final href = summary.href;
    final existing = _jobs[href];
    if (existing != null) {
      if (onProgress != null) {
        existing.listeners.add(onProgress);
        final p = progress.value[href];
        if (p != null) onProgress(p);
      }
      return existing.completer.future;
    }
    if (isComplete(href) && includeTiles) {
      onProgress?.call(const OfflineProgress('done'));
      return OfflineRunResult(pack: _map[href]);
    }
    final job = _OfflineJob(summary, engine, includeTiles);
    if (onProgress != null) job.listeners.add(onProgress);
    _jobs[href] = job;
    _queue.add(job);
    _setProgress(href, const OfflineProgress('detail'));
    _notify(job, const OfflineProgress('detail'));
    unawaited(_drain());
    return job.completer.future;
  }

  static void _notify(_OfflineJob job, OfflineProgress p) {
    _setProgress(job.href, p.isError ? null : p);
    for (final l in List.of(job.listeners)) {
      try {
        l(p);
      } catch (_) {}
    }
  }

  static Future<void> _drain() async {
    if (_working) return;
    _working = true;
    try {
      while (_queue.isNotEmpty) {
        final job = _queue.removeFirst();
        OfflineRunResult result;
        try {
          result = await _run(job);
        } catch (e) {
          AppLog.e('OfflineManager', 'job ${job.href} failed', e);
          result = const OfflineRunResult(error: '离线缓存失败，请稍后重试');
        }
        _jobs.remove(job.href);
        _setProgress(job.href, null);
        if (!job.completer.isCompleted) job.completer.complete(result);
      }
    } finally {
      _working = false;
    }
  }

  static Future<OfflineRunResult> _run(_OfflineJob job) async {
    final href = job.href;
    final summary = job.summary;

    // 1) 详情
    _notify(job, const OfflineProgress('detail'));
    final fetched = await job.engine.fetchTrack(summary);
    TrackDetail? detail = fetched.detail;
    if (detail == null) {
      detail = DetailCache.peek(href) ?? await DetailCache.read(href);
    }
    if (detail == null) {
      final msg = fetched.needLogin
          ? '当前内容暂时无法加载，请稍后重试'
          : '详情缓存失败，请检查网络后重试';
      _notify(job, OfflineProgress('detail', error: msg));
      return OfflineRunResult(error: msg);
    }
    var doc = detail;

    // 2) 标注点与相册列表（本地轨迹已完整，跳过）
    if (!doc.extrasComplete && !href.startsWith('local://')) {
      _notify(job, const OfflineProgress('extras'));
      try {
        final extras = await job.engine.fetchTrackExtras(summary);
        if (extras.detail != null) doc = extras.detail!;
      } catch (_) {}
    }

    // 3) 相册照片：并发 3 张，逐张落盘，离线可看大图
    final images = doc.images.where((e) => e.trim().isNotEmpty).toList();
    var photosCached = 0;
    if (images.isNotEmpty) {
      _notify(job, OfflineProgress('photos', done: 0, total: images.length));
      var next = 0;
      var done = 0;
      Future<void> worker() async {
        while (true) {
          final i = next++;
          if (i >= images.length) return;
          final ok = await PhotoCache.prefetch(images[i]);
          if (ok) photosCached++;
          done++;
          _notify(job, OfflineProgress('photos', done: done, total: images.length));
        }
      }

      await Future.wait([
        for (var i = 0; i < 3 && i < images.length; i++) worker(),
      ]);
    }

    // 4) 高精度底图瓦片（离线放大到岔路级）
    final points = doc.flatPoints;
    var tilesTotal = _map[href]?.tilesTotal ?? 0;
    var tilesOk = _map[href]?.tilesOk ?? 0;
    if (job.includeTiles && points.isNotEmpty) {
      _notify(job, OfflineProgress('tiles', done: 0, total: 0));
      final r = await MapTileCache.prefetchAlongTrack(
        points,
        onProgress: (done, total) {
          _notify(job, OfflineProgress('tiles', done: done, total: total));
        },
      );
      if (r.total > 0) {
        tilesTotal = r.total;
        // 同一次任务内若部分失败，保留历史更好的结果，避免重试时数字回退
        tilesOk = r.ok >= r.total ? r.ok : (r.ok > tilesOk ? r.ok : tilesOk);
      }
    }

    // 5) 等高线高程瓦片（离线也能显示等高线）
    var contoursTotal = _map[href]?.contoursTotal ?? 0;
    var contoursOk = _map[href]?.contoursOk ?? 0;
    if (points.isNotEmpty) {
      _notify(job, const OfflineProgress('contours', done: 0, total: 0));
      final r = await ContourService.prefetchForPoints(
        points,
        onProgress: (done, total) {
          _notify(job, OfflineProgress('contours', done: done, total: total));
        },
      );
      if (r.total > 0) {
        contoursTotal = r.total;
        contoursOk = r.ok >= r.total ? r.ok : (r.ok > contoursOk ? r.ok : contoursOk);
      }
    }

    // 6) 天气快照：起点 + 沿线采样点（离线时也能显示已缓存天气；失败不影响离线包）
    if (points.isNotEmpty) {
      try {
        await WeatherService.instance.refresh(points.first.lat, points.first.lng);
      } catch (_) {}
      for (final s in routeWeatherSamples(points)) {
        try {
          await WeatherService.instance.refresh(s.lat, s.lng);
        } catch (_) {}
      }
    }

    final detailBytes = await DetailCache.bytesOf(href);
    final photoBytes = await PhotoCache.bytesOf(images);
    final pack = OfflinePack(
      href: href,
      summary: summary,
      updatedAt: DateTime.now(),
      photosKnown: doc.imagesLoaded || images.isNotEmpty,
      photosTotal: images.length,
      photosCached: photosCached > images.length ? images.length : photosCached,
      tilesTotal: tilesTotal,
      tilesOk: tilesOk > tilesTotal ? tilesTotal : tilesOk,
      contoursTotal: contoursTotal,
      contoursOk: contoursOk > contoursTotal ? contoursTotal : contoursOk,
      detailBytes: detailBytes,
      photoBytes: photoBytes,
    );
    _map[href] = pack;
    await _trimToLimit();
    _publish();
    unawaited(_persist());
    _notify(job, const OfflineProgress('done'));
    return OfflineRunResult(pack: pack);
  }

  /// 超过 [maxPacks] 时删除最旧离线包的详情与照片；底图、等高线由全局缓存管理。
  static Future<void> _trimToLimit() async {
    if (_map.length <= maxPacks) return;
    final sorted = _map.values.toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    for (final p in sorted.skip(maxPacks)) {
      if (_jobs.containsKey(p.href)) continue;
      await _removeAssets(p.href);
    }
  }

  static Future<void> _removeAssets(String href) async {
    final detail = DetailCache.peek(href) ?? await DetailCache.read(href);
    if (detail != null && detail.images.isNotEmpty) {
      await PhotoCache.removeUrls(detail.images);
    }
    await DetailCache.remove(href);
    _map.remove(href);
  }

  /// 删除单条离线包：移除详情缓存与相册照片（底图瓦片为全局缓存）。
  /// 收藏记录本身不会被删除。
  static Future<void> removePack(String href) async {
    await init();
    if (_jobs.containsKey(href)) return;
    await _removeAssets(href);
    _publish();
    await _persist();
  }

  /// 清空离线包索引（配合清空全部缓存使用）。
  static Future<void> clearIndex() async {
    await init();
    _map.clear();
    _publish();
    await _persist();
  }

  /// 照片缓存被清空后同步修正索引里的照片计数。
  static Future<void> markPhotosCleared() async {
    await init();
    if (_map.isEmpty) return;
    var changed = false;
    for (final e in _map.entries.toList()) {
      if (e.value.photosCached != 0 || e.value.photoBytes != 0) {
        _map[e.key] = e.value.copyWith(photosCached: 0, photoBytes: 0);
        changed = true;
      }
    }
    if (changed) {
      _publish();
      await _persist();
    }
  }

  /// 底图瓦片被清空后同步修正索引里的底图计数。
  static Future<void> markTilesCleared() async {
    await init();
    if (_map.isEmpty) return;
    var changed = false;
    for (final e in _map.entries.toList()) {
      if (e.value.tilesOk != 0) {
        _map[e.key] = e.value.copyWith(tilesOk: 0);
        changed = true;
      }
    }
    if (changed) {
      _publish();
      await _persist();
    }
  }

  /// 等高线瓦片被清空后同步修正索引里的等高线计数。
  static Future<void> markContoursCleared() async {
    await init();
    if (_map.isEmpty) return;
    var changed = false;
    for (final e in _map.entries.toList()) {
      if (e.value.contoursOk != 0) {
        _map[e.key] = e.value.copyWith(contoursOk: 0);
        changed = true;
      }
    }
    if (changed) {
      _publish();
      await _persist();
    }
  }

  @visibleForTesting
  static void resetForTest() {
    _initFuture = null;
    _map.clear();
    _queue.clear();
    _jobs.clear();
    _working = false;
    _dir = null;
    _writeChain = Future<void>.value();
    _autoAttemptAt.clear();
    packs.value = const [];
    progress.value = const {};
  }
}
