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

  int get _totalBytes => _trackBytes + _tileBytes + _thumbBytes + _photoBytes;

  String _countValue(int n, String unit) => _loading ? '…' : '$n $unit';

  String _bytesValue(int bytes) => _loading ? '统计中' : _fmt(bytes);

  @override
  Widget build(BuildContext context) {
    final totalText = _loading ? '统计中…' : _fmt(_totalBytes);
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
          32 + MediaQuery.paddingOf(context).bottom,
        ),
        physics: const BouncingScrollPhysics(),
        children: [
          _buildSummaryCard(totalText),
          const SizedBox(height: 24),
          const SectionHeader(title: '缓存管理'),
          SectionCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                _SettingActionRow(
                  icon: AppIcons.refresh,
                  color: AppColors.forest,
                  title: _busy && _busyLabel == '清理中…'
                      ? '正在清理…'
                      : '清理地图、等高线与照片',
                  busy: _busy && _busyLabel == '清理中…',
                  onTap: _busy ? null : _clearMapsAndThumbs,
                ),
                const _RowDivider(),
                _SettingActionRow(
                  icon: AppIcons.delete,
                  color: AppColors.danger,
                  title: _busy && _busyLabel == '正在清空…'
                      ? '正在清空…'
                      : '清空全部缓存',
                  busy: _busy && _busyLabel == '正在清空…',
                  danger: true,
                  onTap: _busy ? null : _clearAll,
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          const SectionHeader(title: '关于应用'),
          SectionCard(
            padding: EdgeInsets.zero,
            child: _SettingActionRow(
              icon: AppIcons.download,
              color: AppColors.forest,
              title: _checkingUpdate ? '正在检查更新…' : '检查更新',
              trailingText: _version.isNotEmpty ? 'v$_version' : null,
              showChevron: !_checkingUpdate,
              busy: _checkingUpdate,
              onTap: _checkingUpdate ? null : _checkUpdate,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSummaryCard(String totalText) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFEAF4EC), Color(0xFFFBF7EB)],
        ),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: const Color(0xFFD3E1D4), width: 1),
        boxShadow: AppShadows.card,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  gradient: AppGradients.forest,
                  borderRadius: BorderRadius.circular(14),
                  boxShadow: const [
                    BoxShadow(color: Color(0x330A3F31), blurRadius: 10, offset: Offset(0, 4)),
                  ],
                ),
                child: const Icon(AppIcons.offlineDone, size: 24, color: AppColors.snow),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '离线缓存',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textMain,
                        height: 1.2,
                      ),
                    ),
                    const SizedBox(height: 3),
                    const Text(
                      '收藏即自动缓存 · 最多保留 300 条',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w500,
                        color: AppColors.textSub,
                        height: 1.3,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: AppColors.surface.withValues(alpha: 0.9),
                  borderRadius: BorderRadius.circular(AppRadius.pill),
                  border: Border.all(color: AppColors.line, width: 1),
                ),
                child: Text(
                  _countValue(_trackCount, '条'),
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppColors.forestDeep,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                totalText,
                style: TextStyle(
                  fontSize: _loading ? 26 : 34,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.6,
                  color: AppColors.forestDeep,
                  height: 1.05,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(width: 8),
              const Text(
                '已占用空间',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: AppColors.textSub,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: _CacheTile(
                  icon: AppIcons.route,
                  color: AppColors.forest,
                  title: '轨迹与海拔',
                  value: _countValue(_trackCount, '条'),
                  sub: _bytesValue(_trackBytes),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _CacheTile(
                  icon: AppIcons.photo,
                  color: const Color(0xFFB4531F),
                  title: '相册照片',
                  value: _countValue(_photoFiles, '张'),
                  sub: _bytesValue(_photoBytes),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: _CacheTile(
                  icon: AppIcons.grid,
                  color: AppColors.blue,
                  title: '底图与等高线',
                  value: _countValue(_tileFiles, '张'),
                  sub: _bytesValue(_tileBytes),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _CacheTile(
                  icon: AppIcons.thumb,
                  color: AppColors.moss,
                  title: '列表缩略图',
                  value: _countValue(_thumbFiles, '张'),
                  sub: _bytesValue(_thumbBytes),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _CacheTile extends StatelessWidget {
  const _CacheTile({
    required this.icon,
    required this.color,
    required this.title,
    required this.value,
    required this.sub,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String value;
  final String sub;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(11, 10, 11, 11),
      decoration: BoxDecoration(
        color: AppColors.surface.withValues(alpha: 0.88),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.lineSoft, width: 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 15, color: color),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textSub,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 7),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: AppColors.textMain,
              height: 1.2,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 2),
          Text(
            sub,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: AppColors.textTertiary,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class _SettingActionRow extends StatelessWidget {
  const _SettingActionRow({
    required this.icon,
    required this.color,
    required this.title,
    required this.onTap,
    this.trailingText,
    this.busy = false,
    this.danger = false,
    this.showChevron = true,
  });

  final IconData icon;
  final Color color;
  final String title;
  final VoidCallback? onTap;
  final String? trailingText;
  final bool busy;
  final bool danger;
  final bool showChevron;

  @override
  Widget build(BuildContext context) {
    return AppPressable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.card),
      pressedScale: 0.99,
      semanticLabel: title,
      child: Opacity(
        opacity: onTap == null && !busy ? 0.6 : 1,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Center(
                  child: busy
                      ? AlpineLoader(size: 18)
                      : Icon(icon, size: 19, color: color),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w600,
                    color: danger ? AppColors.danger : AppColors.textMain,
                  ),
                ),
              ),
              if (trailingText != null) ...[
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                  decoration: BoxDecoration(
                    color: AppColors.surfaceAlt,
                    borderRadius: BorderRadius.circular(AppRadius.pill),
                    border: Border.all(color: AppColors.line, width: 1),
                  ),
                  child: Text(
                    trailingText!,
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textSub,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
              if (showChevron) ...[
                const SizedBox(width: 4),
                const Icon(Icons.chevron_right_rounded, size: 22, color: AppColors.textTertiary),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _RowDivider extends StatelessWidget {
  const _RowDivider();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.only(left: 62),
      child: Divider(height: 0.5, thickness: 0.5, color: AppColors.line),
    );
  }
}