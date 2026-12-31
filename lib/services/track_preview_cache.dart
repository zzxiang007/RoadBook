import 'dart:async';
import 'dart:convert';

import '../models/track_models.dart';
import '../utils/track_preview.dart';
import 'bulu_data_source.dart';
import 'detail_cache.dart';
import 'file_json_store.dart';

class _PreviewJob {
  const _PreviewJob(this.key, this.item, this.engine, this.completer);

  final String key;
  final TrackSummary item;
  final BuluDataSource engine;
  final Completer<TrackPreview?> completer;
}

/// 列表轨迹缩略图缓存：轻量路线预览落盘，避免列表滚动时反复解析整份详情缓存。
class TrackPreviewCache {
  static const int _maxEntries = 120;
  static const int _maxActive = 3;

  static final Map<String, TrackPreview?> _mem = <String, TrackPreview?>{};
  static final Map<String, Completer<TrackPreview?>> _inflight = {};
  static final List<_PreviewJob> _queue = <_PreviewJob>[];
  static final FileJsonStore _store = FileJsonStore(
    'track_preview',
    maxEntries: 300,
  );
  static int _active = 0;

  static TrackPreview? peek(String href) => _mem[href];

  /// 路线预览缓存目录的绝对路径（设置页磁盘盘点用）。
  static Future<String?> statsDirPath() => _store.statsDirPath();

  static Future<void> clear() async {
    _mem.clear();
    await _store.clear();
  }

  static Future<TrackPreview?> load({
    required TrackSummary item,
    required BuluDataSource engine,
  }) {
    final key = item.href;
    if (_mem.containsKey(key)) return Future.value(_mem[key]);
    final running = _inflight[key];
    if (running != null) return running.future;

    final completer = Completer<TrackPreview?>();
    _inflight[key] = completer;
    unawaited(_resolve(key, item, engine, completer));
    return completer.future;
  }

  static Future<void> _resolve(
    String key,
    TrackSummary item,
    BuluDataSource engine,
    Completer<TrackPreview?> completer,
  ) async {
    final memDetail = DetailCache.peek(key);
    if (memDetail != null) {
      final preview = buildTrackPreview(memDetail.segments);
      _put(key, preview, persist: true);
      _complete(key, completer, preview);
      return;
    }
    try {
      final saved = await _store.read(key);
      if (saved != null) {
        TrackPreview? preview;
        try {
          preview = trackPreviewFromJson(jsonDecode(saved.value));
        } catch (_) {}
        _put(key, preview);
        _complete(key, completer, preview);
        return;
      }
    } catch (_) {}
    _queue.add(_PreviewJob(key, item, engine, completer));
    _pump();
  }

  static void _put(String key, TrackPreview? preview, {bool persist = false}) {
    _mem.remove(key);
    _mem[key] = preview;
    while (_mem.length > _maxEntries) {
      _mem.remove(_mem.keys.first);
    }
    if (persist) {
      unawaited(_store.write(key, jsonEncode(trackPreviewToJson(preview))));
    }
  }

  static void _complete(
    String key,
    Completer<TrackPreview?> completer,
    TrackPreview? preview,
  ) {
    _inflight.remove(key);
    if (!completer.isCompleted) completer.complete(preview);
  }

  static void _pump() {
    while (_active < _maxActive && _queue.isNotEmpty) {
      final job = _queue.removeAt(0);
      _active++;
      unawaited(_run(job));
    }
  }

  static Future<void> _run(_PreviewJob job) async {
    TrackPreview? preview;
    var loaded = false;
    try {
      final result = await job.engine.fetchTrack(job.item);
      final detail = result.detail;
      if (detail != null) {
        loaded = true;
        preview = buildTrackPreview(detail.segments);
      }
    } catch (_) {}
    _active--;
    if (loaded) _put(job.key, preview, persist: true);
    _complete(job.key, job.completer, preview);
    _pump();
  }
}
