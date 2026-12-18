import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../services/contour_service.dart';
import '../services/detail_cache.dart';
import '../services/engine_scope.dart';
import '../services/favorites_store.dart';
import '../services/map_tile_cache.dart';
import '../services/native_bridge.dart';
import '../services/offline_manager.dart';
import '../services/photo_cache.dart';
import '../services/thumb_cache.dart';
import '../services/update_service.dart';
import '../theme.dart';
import '../widgets/outdoor_icons.dart';
import '../widgets/outdoor_states.dart';
import '../widgets/ui_kit.dart';

/// 设置页：缓存占用统计、缓存清理与版本更新。
class CachePage extends StatefulWidget {
  const CachePage({super.key});

  @override
  State<CachePage> createState() => _CachePageState();
}

class _CachePageState extends State<CachePage> {
  bool _loading = true;
  bool _busy = false;
  bool _autoRetryStarted = false;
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
    super.dispose();
  }

  void _onPacksChanged() => _load();

  Future<void> _load() async {
    // 四类缓存并行统计，避免目录较大时串行等待
    final df = DetailCache.stats();
    final mf = MapTileCache.stats();
    final tf = ThumbCache.stats();
    final pf = PhotoCache.stats();
    final cf = ContourService.stats();
    final d = await df;
    final m = await mf;
    final t = await tf;
    final p = await pf;
    final c = await cf;
    if (!mounted) return;
    setState(() {
      _trackCount = OfflineManager.packs.value.length;
      _trackBytes = d.bytes;
      _tileFiles = m.files + c.files;
      _tileBytes = m.bytes + c.bytes;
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

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_autoRetryStarted) return;
    _autoRetryStarted = true;
    unawaited(_autoRetryFavorites());
  }

  /// 进入设置页时，自动补齐未完成的收藏离线包（失败的有冷却时间，避免反复请求）。
  Future<void> _autoRetryFavorites() async {
    if (!await NativeBridge.isNetworkAvailable() || !mounted) return;
    await OfflineManager.autoCacheFavorites(FavoritesStore.items, EngineScope.of(context));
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
    await ContourService.clear();
    await OfflineManager.markPhotosCleared();
    await OfflineManager.markTilesCleared();
    await OfflineManager.markContoursCleared();
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
    await _load();
    if (!mounted) return;
    setState(() => _busy = false);
    showIosToast(context, '已清理地图、等高线、照片与缩略图');
  }

  Future<void> _clearAll() async {
    if (_busy) return;
    final ok = await _confirm(
      '清空全部缓存',
      '将删除已缓存轨迹、照片、地图与等高线，收藏保留。',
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
    await ContourService.clear();
    await OfflineManager.clearIndex();
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
    await _load();
    if (!mounted) return;
    setState(() => _busy = false);
    showIosToast(context, '已清空全部缓存');
  }

  String _statValue(int files, int bytes, {bool count = true}) {
    if (_loading) return '统计中…';
    return count ? '$files 条 · ${_fmt(bytes)}' : '$files 张 · ${_fmt(bytes)}';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        leading: const IosBackButton(),
        title: const Text('设置'),
      ),
      body: ListView(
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
                  value: _statValue(_trackCount, _trackBytes),
                ),
                const _RowDivider(),
                _StatRow(
                  icon: AppIcons.photo,
                  color: AppColors.accent,
                  title: '相册照片',
                  value: _statValue(_photoFiles, _photoBytes, count: false),
                ),
                const _RowDivider(),
                _StatRow(
                  icon: AppIcons.grid,
                  color: AppColors.blue,
                  title: '底图与等高线',
                  value: _statValue(_tileFiles, _tileBytes, count: false),
                ),
                const _RowDivider(),
                _StatRow(
                  icon: AppIcons.thumb,
                  color: AppColors.moss,
                  title: '列表缩略图',
                  value: _statValue(_thumbFiles, _thumbBytes, count: false),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          const Text(
            '收藏即自动缓存轨迹、海拔、照片、地图与等高线，最多保留 300 条。',
            style: TextStyle(fontSize: 12.5, color: AppColors.textSub, height: 1.45),
          ),
          const SizedBox(height: 18),
          const SectionHeader(title: '清理缓存'),
          SectionCard(
            padding: const EdgeInsets.all(10),
            child: Column(
              children: [
                _ActionRow(
                  icon: AppIcons.refresh,
                  label: _busy && _busyLabel == '清理中…' ? '正在清理…' : '清理地图、等高线与照片',
                  color: AppColors.tint,
                  busy: _busy && _busyLabel == '清理中…',
                  onTap: _busy ? null : _clearMapsAndThumbs,
                ),
                const SizedBox(height: 8),
                _ActionRow(
                  icon: AppIcons.delete,
                  label: _busy && _busyLabel == '正在清空…' ? '正在清空…' : '清空全部缓存',
                  color: AppColors.danger,
                  busy: _busy && _busyLabel == '正在清空…',
                  onTap: _busy ? null : _clearAll,
                ),
              ],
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
          if (_version.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              '当前版本 v$_version',
              style: const TextStyle(fontSize: 12.5, color: AppColors.textSub, height: 1.45),
            ),
          ],
        ],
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
              const SizedBox(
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