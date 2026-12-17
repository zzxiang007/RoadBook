import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../models/track_models.dart';
import '../services/detail_cache.dart';
import '../services/engine_scope.dart';
import '../services/favorites_store.dart';
import '../services/map_tile_cache.dart';
import '../services/native_bridge.dart';
import '../services/offline_manager.dart';
import '../services/photo_cache.dart';
import '../services/session_store.dart';
import '../services/thumb_cache.dart';
import '../services/update_service.dart';
import '../theme.dart';
import '../widgets/alpine_decor.dart';
import '../widgets/outdoor_icons.dart';
import '../widgets/outdoor_states.dart';
import '../widgets/ui_kit.dart';
import 'track_detail_page.dart';

/// 离线缓存管理：离线包（详情/照片/底图）状态、逐条下载与删除、全局占用统计。
class CachePage extends StatefulWidget {
  const CachePage({super.key});

  @override
  State<CachePage> createState() => _CachePageState();
}

class _CachePageState extends State<CachePage> {
  bool _loading = true;
  bool _busy = false;
  String _busyLabel = '';
  int _trackCount = 0, _trackBytes = 0;
  int _tileFiles = 0, _tileBytes = 0;
  int _thumbFiles = 0, _thumbBytes = 0;
  int _photoFiles = 0, _photoBytes = 0;
  bool _checkingUpdate = false;
  String _version = '';

  @override
  void initState() {
    super.initState();
    OfflineManager.packs.addListener(_onPacksChanged);
    OfflineManager.progress.addListener(_onProgressChanged);
    FavoritesStore.changes.addListener(_onFavoritesChanged);
    _load();
    NativeBridge.appVersion().then((v) {
      if (mounted && v != null) setState(() => _version = v);
    });
  }

  Future<void> _checkUpdate() async {
    if (_checkingUpdate) return;
    setState(() => _checkingUpdate = true);
    try {
      await UpdateService.checkManual(context);
    } finally {
      if (mounted) setState(() => _checkingUpdate = false);
    }
  }

  @override
  void dispose() {
    OfflineManager.packs.removeListener(_onPacksChanged);
    OfflineManager.progress.removeListener(_onProgressChanged);
    FavoritesStore.changes.removeListener(_onFavoritesChanged);
    super.dispose();
  }

  void _onPacksChanged() => _load();
  void _onProgressChanged() {
    if (mounted) setState(() {});
  }

  void _onFavoritesChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _load() async {
    // 四类缓存并行统计，避免目录较大时串行等待
    final df = DetailCache.stats();
    final mf = MapTileCache.stats();
    final tf = ThumbCache.stats();
    final pf = PhotoCache.stats();
    final d = await df;
    final m = await mf;
    final t = await tf;
    final p = await pf;
    if (!mounted) return;
    setState(() {
      _trackCount = d.count;
      _trackBytes = d.bytes;
      _tileFiles = m.files;
      _tileBytes = m.bytes;
      _thumbFiles = t.files;
      _thumbBytes = t.bytes;
      _photoFiles = p.files;
      _photoBytes = p.bytes;
      _loading = false;
    });
  }

  static String _fmt(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  }

  Future<bool> _confirm(String title, String message) async {
    final ok = await showCupertinoDialog<bool>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: Text(title),
        content: Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(message, style: const TextStyle(fontSize: 13)),
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          CupertinoDialogAction(
            isDestructiveAction: true,
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    return ok == true;
  }

  /// 收藏与离线包合并成离线轨迹列表（收藏在前，其余离线包在后）。
  List<_OfflineEntry> _entries() {
    final map = <String, _OfflineEntry>{};
    for (final fav in FavoritesStore.items) {
      map[fav.href] = _OfflineEntry(fav, OfflineManager.packFor(fav.href));
    }
    for (final pack in OfflineManager.packs.value) {
      map.putIfAbsent(pack.href, () => _OfflineEntry(pack.summary, pack));
    }
    return map.values.toList();
  }

  Future<void> _download(_OfflineEntry entry) async {
    final href = entry.summary.href;
    if (OfflineManager.isBusy(href)) return;
    AppHaptics.light();
    final engine = EngineScope.of(context);
    final r = await OfflineManager.enqueue(
      entry.summary,
      engine,
      includeTiles: true,
    );
    if (!mounted) return;
    final pack = r.pack ?? OfflineManager.packFor(href);
    if (!r.ok || pack == null) {
      showIosToast(context, r.error ?? '离线没备好，检查网络后再试');
      return;
    }
    if (pack.complete) {
      AppHaptics.success();
      showIosToast(context, '已离线：进山没信号也能看');
    } else if (!pack.photosReady) {
      showIosToast(context, '照片 ${pack.photosCached}/${pack.photosTotal} 张，可稍后重试');
    } else {
      showIosToast(context, '底图 ${pack.tilesOk}/${pack.tilesTotal} 张，其余待联网重试');
    }
  }

  Future<void> _removePack(_OfflineEntry entry) async {
    final href = entry.summary.href;
    if (OfflineManager.isBusy(href)) return;
    if (href.startsWith('local://')) {
      showIosToast(context, '本地导入的轨迹没有远端备份，不能删除离线数据');
      return;
    }
    final ok = await _confirm(
      '删除离线包',
      '将删除该轨迹的本地详情与照片缓存，底图瓦片为全局缓存不受影响；收藏仍保留。',
    );
    if (ok != true || !mounted) return;
    AppHaptics.light();
    await OfflineManager.removePack(href);
    if (!mounted) return;
    await _load();
    if (!mounted) return;
    showIosToast(context, '已删除离线包');
  }

  void _openDetail(_OfflineEntry entry) {
    unawaited(SessionStore.saveDetail(entry.summary));
    Navigator.of(context)
        .push(
          CupertinoPageRoute<void>(
            builder: (_) => TrackDetailPage(summary: entry.summary),
          ),
        )
        .then((_) => SessionStore.clearDetail());
  }

  Future<void> _clearMapsAndThumbs() async {
    if (_busy) return;
    AppHaptics.light();
    setState(() {
      _busy = true;
      _busyLabel = '清理中…';
    });
    await ThumbCache.clear();
    await PhotoCache.clear();
    await MapTileCache.clear();
    await OfflineManager.markPhotosCleared();
    await OfflineManager.markTilesCleared();
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
    await _load();
    if (!mounted) return;
    setState(() => _busy = false);
    showIosToast(context, '已清理地图、照片与缩略图缓存');
  }

  Future<void> _clearAll() async {
    if (_busy) return;
    final ok = await _confirm(
      '清空全部离线缓存',
      '将删除已缓存的轨迹详情、照片、地图瓦片和列表缩略图。收藏不会被删除。',
    );
    if (ok != true || !mounted) return;
    AppHaptics.medium();
    setState(() {
      _busy = true;
      _busyLabel = '正在清空…';
    });
    await DetailCache.clear();
    await ThumbCache.clear();
    await PhotoCache.clear();
    await MapTileCache.clear();
    await OfflineManager.clearIndex();
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
    await _load();
    if (!mounted) return;
    setState(() => _busy = false);
    showIosToast(context, '已清空离线缓存');
  }

  @override
  Widget build(BuildContext context) {
    final entries = _entries();
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        leading: const IosBackButton(),
        title: const Text('离线缓存'),
      ),
      body: _loading
          ? const IosStateView(loading: true, title: '正在整理离线包…')
          : ListView(
              padding: EdgeInsets.fromLTRB(
                16,
                8,
                16,
                28 + MediaQuery.paddingOf(context).bottom,
              ),
              physics: const BouncingScrollPhysics(),
              children: [
                const SectionHeader(title: '已缓存内容'),
                SectionCard(
                  padding: EdgeInsets.zero,
                  child: Column(
                    children: [
                      _StatRow(
                        icon: AppIcons.route,
                        color: AppColors.tint,
                        title: '已缓存轨迹',
                        value: '$_trackCount 条 · ${_fmt(_trackBytes)}',
                      ),
                      const _RowDivider(),
                      _StatRow(
                        icon: AppIcons.photo,
                        color: AppColors.accent,
                        title: '相册照片',
                        value: '$_photoFiles 张 · ${_fmt(_photoBytes)}',
                      ),
                      const _RowDivider(),
                      _StatRow(
                        icon: AppIcons.grid,
                        color: AppColors.blue,
                        title: '离线地图瓦片',
                        value: '$_tileFiles 张 · ${_fmt(_tileBytes)}',
                      ),
                      const _RowDivider(),
                      _StatRow(
                        icon: AppIcons.thumb,
                        color: AppColors.moss,
                        title: '列表缩略图',
                        value: '$_thumbFiles 张 · ${_fmt(_thumbBytes)}',
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                const Padding(
                  padding: EdgeInsets.zero,
                  child: Text(
                    '收藏轨迹会自动在后台备好离线包（详情、照片与高精度底图）；也可在详情页点「一键离线」。进山没信号也能秒开查看。',
                    style: TextStyle(fontSize: 12.5, color: AppColors.textSub, height: 1.45),
                  ),
                ),
                const SizedBox(height: 18),
                const SectionHeader(title: '离线轨迹'),
                if (entries.isEmpty)
                  const SectionCard(
                    padding: EdgeInsets.symmetric(horizontal: 16, vertical: 18),
                    child: Text(
                      '还没有离线轨迹。收藏一条轨迹，或在详情页点「一键离线」，进山前把离线包备好。',
                      style: TextStyle(fontSize: 13, color: AppColors.textSub, height: 1.45),
                    ),
                  )
                else
                  SectionCard(
                    padding: EdgeInsets.zero,
                    child: Column(
                      children: [
                        for (var i = 0; i < entries.length; i++) ...[
                          if (i > 0) const _RowDivider(),
                          _OfflineTrackRow(
                            entry: entries[i],
                            onTap: () => _openDetail(entries[i]),
                            onDownload: () => _download(entries[i]),
                            onRemove: () => _removePack(entries[i]),
                          ),
                        ],
                      ],
                    ),
                  ),
                const SizedBox(height: 18),
                const SectionHeader(title: '清理缓存'),
                SectionCard(
                  padding: const EdgeInsets.all(10),
                  child: Column(
                    children: [
                      _ActionRow(
                        icon: AppIcons.refresh,
                        label: _busy && _busyLabel == '清理中…' ? '正在清理…' : '清理地图、照片与缩略图',
                        color: AppColors.tint,
                        busy: _busy && _busyLabel == '清理中…',
                        onTap: _busy ? null : _clearMapsAndThumbs,
                      ),
                      const SizedBox(height: 8),
                      _ActionRow(
                        icon: AppIcons.delete,
                        label: _busy && _busyLabel == '正在清空…' ? '正在清空…' : '清空全部离线缓存',
                        color: AppColors.danger,
                        busy: _busy && _busyLabel == '正在清空…',
                        onTap: _busy ? null : _clearAll,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                const Padding(
                  padding: EdgeInsets.zero,
                  child: Text(
                    '清理地图、照片与缩略图不会影响已缓存轨迹详情；清空全部会删除离线包与详情缓存，收藏仍保留。',
                    style: TextStyle(fontSize: 12.5, color: AppColors.textSub, height: 1.45),
                  ),
                ),
                const SizedBox(height: 18),
                const SectionHeader(title: '版本更新'),
                SectionCard(
                  padding: const EdgeInsets.all(10),
                  child: _ActionRow(
                    icon: AppIcons.download,
                    label: _checkingUpdate ? '正在检查更新…' : '检查更新',
                    color: AppColors.tint,
                    busy: _checkingUpdate,
                    onTap: _checkingUpdate ? null : _checkUpdate,
                  ),
                ),
                const SizedBox(height: 10),
                Padding(
                  padding: EdgeInsets.zero,
                  child: Text(
                    _version.isEmpty
                        ? '更新包从 GitHub Releases 获取，下载后自动调起系统安装。'
                        : '当前版本 v$_version · 更新包从 GitHub Releases 获取，下载后自动调起系统安装。',
                    style: const TextStyle(fontSize: 12.5, color: AppColors.textSub, height: 1.45),
                  ),
                ),
              ],
            ),
    );
  }
}

class _OfflineEntry {
  const _OfflineEntry(this.summary, this.pack);
  final TrackSummary summary;
  final OfflinePack? pack;
}

class _OfflineTrackRow extends StatelessWidget {
  const _OfflineTrackRow({
    required this.entry,
    required this.onTap,
    required this.onDownload,
    required this.onRemove,
  });

  final _OfflineEntry entry;
  final VoidCallback onTap;
  final VoidCallback onDownload;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final href = entry.summary.href;
    final pack = entry.pack;
    final prog = OfflineManager.progressFor(href);
    final busy = OfflineManager.isBusy(href);
    final ready = OfflineManager.isComplete(href);
    final isLocal = href.startsWith('local://');
    final cachedDetail = DetailCache.isCached(href);
    final canRemove = !isLocal && (cachedDetail || pack != null);

    final String status;
    Color statusColor = AppColors.textSub;
    if (prog != null) {
      status = prog.fraction == null
          ? prog.label
          : '${prog.label} · ${(prog.fraction! * 100).round()}%';
      statusColor = AppColors.forest;
    } else if (pack == null) {
      status = cachedDetail ? '详情已缓存，照片与底图还没备好' : '还没离线，点右侧按钮备好';
    } else if (ready) {
      status = '已离线 · 进山没信号也能看';
      statusColor = AppColors.forest;
    } else {
      final parts = <String>[];
      parts.add('详情已缓存');
      parts.add(pack.photosKnown ? '照片 ${pack.photosCached}/${pack.photosTotal}' : '照片待补全');
      if (pack.hasTiles) parts.add('底图 ${pack.tilesOk}/${pack.tilesTotal}');
      status = parts.join(' · ');
    }
    final sizeText = pack != null && pack.bytes > 0 ? ' · ${_CachePageState._fmt(pack.bytes)}' : '';

    return AppPressable(
      onTap: onTap,
      haptic: false,
      borderRadius: BorderRadius.circular(AppRadius.control),
      pressedScale: 0.99,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 11, 8, 11),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: _OfflineThumb(summary: entry.summary),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    entry.summary.cleanTitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textMain,
                      height: 1.3,
                      letterSpacing: -0.1,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '$status$sizeText',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: statusColor, height: 1.35),
                  ),
                  if (prog != null && prog.fraction != null) ...[
                    const SizedBox(height: 6),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(2),
                      child: LinearProgressIndicator(
                        value: prog.fraction,
                        minHeight: 3,
                        backgroundColor: AppColors.lineSoft,
                        color: AppColors.forest,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 6),
            if (busy)
              const SizedBox(
                width: 34,
                height: 34,
                child: Center(
                  child: AlpineLoader(size: 22),
                ),
              )
            else
              _MiniAction(
                icon: ready
                    ? AppIcons.refresh
                    : AppIcons.download,
                color: AppColors.forest,
                semanticLabel: ready ? '更新离线包' : '离线缓存',
                onTap: onDownload,
              ),
            if (canRemove) ...[
              const SizedBox(width: 4),
              _MiniAction(
                icon: AppIcons.delete,
                color: AppColors.danger,
                semanticLabel: '删除离线包',
                onTap: onRemove,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _OfflineThumb extends StatelessWidget {
  const _OfflineThumb({required this.summary});
  final TrackSummary summary;

  @override
  Widget build(BuildContext context) {
    const double w = 46;
    const double h = 46;
    final thumb = summary.thumb;
    if (thumb == null || thumb.isEmpty || thumb.length > 2000) {
      return const AlpineThumbFallback(width: w, height: h);
    }
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return Image(
      image: ThumbImageProvider(
        thumb,
        decodeWidth: (w * dpr).ceil(),
        decodeHeight: (h * dpr).ceil(),
      ),
      width: w,
      height: h,
      fit: BoxFit.cover,
      gaplessPlayback: true,
      errorBuilder: (_, __, ___) => const AlpineThumbFallback(width: w, height: h),
    );
  }
}

class _MiniAction extends StatelessWidget {
  const _MiniAction({
    required this.icon,
    required this.color,
    required this.semanticLabel,
    required this.onTap,
  });

  final IconData icon;
  final Color color;
  final String semanticLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return AppPressable(
      onTap: onTap,
      haptic: false,
      semanticLabel: semanticLabel,
      borderRadius: BorderRadius.circular(10),
      pressedScale: 0.92,
      child: Container(
        width: 34,
        height: 34,
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.09),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Icon(icon, size: 17, color: color),
      ),
    );
  }
}

class _RowDivider extends StatelessWidget {
  const _RowDivider();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.only(left: 54),
      child: Divider(height: 0.5, thickness: 0.5, color: AppColors.line),
    );
  }
}

class _StatRow extends StatelessWidget {
  const _StatRow({
    required this.icon,
    required this.color,
    required this.title,
    required this.value,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      child: Row(
        children: [
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(icon, size: 17, color: color),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              title,
              style: const TextStyle(
                fontSize: 15.5,
                fontWeight: FontWeight.w500,
                color: AppColors.textMain,
              ),
            ),
          ),
          Text(
            value,
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w500,
              color: AppColors.textSub,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class _ActionRow extends StatelessWidget {
  const _ActionRow({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
    this.busy = false,
  });

  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback? onTap;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return AppPressable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      pressedScale: 0.98,
      child: Container(
        height: 46,
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.09),
          borderRadius: BorderRadius.circular(14),
        ),
        alignment: Alignment.center,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (busy)
              SizedBox(
                width: 16,
                height: 16,
                child: AlpineLoader(size: 16),
              )
            else
              Icon(icon, size: 17, color: color),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: color),
            ),
          ],
        ),
      ),
    );
  }
}
