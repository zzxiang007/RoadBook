import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../services/cache_stats.dart';
import '../services/contour_service.dart';
import '../services/detail_cache.dart';
import '../services/engine_scope.dart';
import '../services/favorites_store.dart';
import '../services/hillshade_service.dart';
import '../services/map_tile_cache.dart';
import '../services/native_bridge.dart';
import '../services/offline_manager.dart';
import '../services/pace_settings.dart';
import '../services/photo_cache.dart';
import '../services/thumb_cache.dart';
import '../services/track_preview_cache.dart';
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

class _CacheSnapshot {
  const _CacheSnapshot({
    required this.trackCount,
    required this.trackBytes,
    required this.tileFiles,
    required this.tileBytes,
    required this.thumbFiles,
    required this.thumbBytes,
    required this.photoFiles,
    required this.photoBytes,
  });

  final int trackCount;
  final int trackBytes;
  final int tileFiles;
  final int tileBytes;
  final int thumbFiles;
  final int thumbBytes;
  final int photoFiles;
  final int photoBytes;
}

class _CachePageState extends State<CachePage> {
  // 上次统计结果：再次进入设置页时先直接展示，不再每次都闪「统计中…」
  static _CacheSnapshot? _lastSnapshot;

  bool _loading = true;
  bool _statsFailed = false;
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
    final snap = _lastSnapshot;
    if (snap != null) _apply(snap);
    OfflineManager.packs.addListener(_onPacksChanged);
    _load();
    NativeBridge.appVersion().then((v) {
      if (mounted && v != null) setState(() => _version = v);
    });
  }

  void _apply(_CacheSnapshot s) {
    _trackCount = s.trackCount;
    _trackBytes = s.trackBytes;
    _tileFiles = s.tileFiles;
    _tileBytes = s.tileBytes;
    _thumbFiles = s.thumbFiles;
    _thumbBytes = s.thumbBytes;
    _photoFiles = s.photoFiles;
    _photoBytes = s.photoBytes;
    _loading = false;
    _statsFailed = false;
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
    try {
      // 大目录在后台 Isolate 一次扫完；缩略图/照片读维护中的计数，秒出结果
      final dirs = CacheDirs(
        detail: await DetailCache.statsDirPath(),
        tiles: await MapTileCache.statsDirPath(),
        contours: await ContourService.statsDirPath(),
      );
      final usageF = measureCacheUsage(dirs);
      final tf = ThumbCache.stats();
      final pf = PhotoCache.stats();
      final usage = await usageF;
      final t = await tf;
      final p = await pf;
      if (!mounted) return;
      final snap = _CacheSnapshot(
        trackCount: OfflineManager.packs.value.length,
        trackBytes: usage.trackBytes,
        tileFiles: usage.tileFiles,
        tileBytes: usage.tileBytes,
        thumbFiles: t.files,
        thumbBytes: t.bytes,
        photoFiles: p.files,
        photoBytes: p.bytes,
      );
      _lastSnapshot = snap;
      setState(() => _apply(snap));
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _statsFailed = _lastSnapshot == null;
      });
    }
  }

  Future<void> _retryStats() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _statsFailed = false;
    });
    await _load();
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
          child: Text(
            message,
            style: AppText.body.copyWith(color: AppColors.inkSub),
          ),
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
    final freeBytes = _tileBytes + _photoBytes + _thumbBytes;
    final ok = await _confirm(
      '清理底图、等高线与照片',
      '将释放约 ${_fmt(freeBytes)}，收藏与本地导入轨迹保留；收藏路线的离线包需联网后补齐。',
    );
    if (ok != true || !mounted) return;
    AppHaptics.light();
    setState(() {
      _busy = true;
      _busyLabel = '清理中…';
    });
    var okDone = false;
    try {
      await ThumbCache.clear();
      await TrackPreviewCache.clear();
      await PhotoCache.clear();
      await MapTileCache.clear();
      await ContourService.clear();
      HillshadeService.clearMemory();
      await OfflineManager.markPhotosCleared();
      await OfflineManager.markTilesCleared();
      await OfflineManager.markContoursCleared();
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
      await _load();
      okDone = true;
    } catch (_) {
      if (mounted) showIosToast(context, '清理失败，请稍后重试');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (okDone && mounted) {
      showIosToast(context, '已清理底图、等高线、照片与缩略图');
    }
  }

  Future<void> _clearAll() async {
    if (_busy) return;
    final freeBytes = _totalBytes;
    final ok = await _confirm(
      '清空全部缓存',
      '将释放约 ${_fmt(freeBytes)}，删除在线轨迹、照片、底图与等高线；收藏和本地导入轨迹保留。',
    );
    if (ok != true || !mounted) return;
    AppHaptics.medium();
    setState(() {
      _busy = true;
      _busyLabel = '正在清空…';
    });
    var cleared = false;
    try {
      await DetailCache.clear();
      await ThumbCache.clear();
      await TrackPreviewCache.clear();
      await PhotoCache.clear();
      await MapTileCache.clear();
      await ContourService.clear();
      HillshadeService.clearMemory();
      await OfflineManager.clearIndex();
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
      await _load();
      cleared = true;
    } catch (_) {
      if (mounted) showIosToast(context, '清空失败，请稍后重试');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (cleared && mounted) showIosToast(context, '已清空全部缓存');
  }

  int get _totalBytes => _trackBytes + _tileBytes + _thumbBytes + _photoBytes;

  String _countValue(int n, String unit) => _loading ? '…' : '$n $unit';

  String _bytesValue(int bytes) => _loading ? '统计中' : _fmt(bytes);

  @override
  Widget build(BuildContext context) {
    final totalText = _loading ? '统计中…' : _fmt(_totalBytes);
    return Scaffold(
      backgroundColor: AppColors.paper,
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
          const SectionHeader(title: '出行偏好'),
          _buildPaceCard(),
          const SizedBox(height: 24),
          if (_statsFailed)
            _buildStatsErrorCard()
          else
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
                      : '清理底图、等高线与照片',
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

  Widget _buildPaceCard() {
    return ValueListenableBuilder<HikingPace>(
      valueListenable: PaceSettings.pace,
      builder: (_, current, __) => SectionCard(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text('步行节奏', style: AppText.headline),
                const Spacer(),
                Text(
                  current.speedLabel,
                  style: AppText.bodySmall.copyWith(color: AppColors.inkSub),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                for (var i = 0; i < HikingPace.values.length; i++) ...[
                  if (i > 0) const SizedBox(width: 8),
                  Expanded(
                    child: _PaceOption(
                      pace: HikingPace.values[i],
                      active: HikingPace.values[i] == current,
                      onTap: () {
                        if (HikingPace.values[i] == current) return;
                        AppHaptics.selection();
                        unawaited(PaceSettings.set(HikingPace.values[i]));
                      },
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStatsErrorCard() {
    return SectionCard(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: IosStateView(
        compact: true,
        scrollable: false,
        icon: AppIcons.warning,
        iconColor: AppColors.offRoute,
        title: '缓存统计失败',
        message: '暂时无法读取缓存占用，清理与更新仍可使用',
        actions: [
          AppStateButton(
            label: '重试',
            primary: true,
            onPressed: _retryStats,
          ),
        ],
      ),
    );
  }

  Widget _buildSummaryCard(String totalText) {
    return SectionCard(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                AppIcons.offlineDone,
                size: 18,
                color: AppColors.forest,
              ),
              const SizedBox(width: 8),
              Text('离线缓存', style: AppText.headline),
              const Spacer(),
              Text(
                _countValue(_trackCount, '条'),
                style: AppText.bodySmall.copyWith(
                  color: AppColors.inkSub,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                totalText,
                style: _loading
                    ? AppText.metric.copyWith(color: AppColors.forestDeep)
                    : AppText.metric.copyWith(
                        color: AppColors.forestDeep,
                        letterSpacing: -0.3,
                      ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '已占用 · 收藏自动缓存，最多 300 条',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.bodySmall.copyWith(color: AppColors.inkSub),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _CacheBreakdown(
            items: [
              if (_trackBytes > 0 || _trackCount > 0)
                ('轨迹与海拔', '${_countValue(_trackCount, '条')} · ${_bytesValue(_trackBytes)}'),
              if (_photoBytes > 0 || _photoFiles > 0)
                ('相册照片', '${_countValue(_photoFiles, '张')} · ${_bytesValue(_photoBytes)}'),
              if (_tileBytes > 0 || _tileFiles > 0)
                ('底图与等高线', '${_countValue(_tileFiles, '张')} · ${_bytesValue(_tileBytes)}'),
              if (_thumbBytes > 0 || _thumbFiles > 0)
                ('列表缩略图', '${_countValue(_thumbFiles, '张')} · ${_bytesValue(_thumbBytes)}'),
            ],
          ),
        ],
      ),
    );
  }
}

/// 缓存明细一行展示：各分项体积用「 · 」分隔。
class _CacheBreakdown extends StatelessWidget {
  const _CacheBreakdown({required this.items});

  final List<(String, String)> items;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) {
      return Text(
        '暂无离线内容',
        style: AppText.bodySmall.copyWith(color: AppColors.inkTertiary),
      );
    }
    return Wrap(
      spacing: 12,
      runSpacing: 4,
      children: [
        for (final item in items)
          Text(
            '${item.$1} ${item.$2}',
            style: AppText.bodySmall.copyWith(
              color: AppColors.inkSub,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
      ],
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
                  style: AppText.headline.copyWith(color: danger ? AppColors.danger : AppColors.ink),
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
                    style: AppText.label.copyWith(color: AppColors.inkSub, fontFeatures: [FontFeature.tabularFigures()]),
                  ),
                ),
              ],
              if (showChevron) ...[
                const SizedBox(width: 4),
                const Icon(AppIcons.chevronRight, size: 22, color: AppColors.inkTertiary),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _PaceOption extends StatelessWidget {
  const _PaceOption({
    required this.pace,
    required this.active,
    required this.onTap,
  });

  final HikingPace pace;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return AppPressable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.pill),
      pressedScale: 0.96,
      semanticLabel: '${pace.label} ${pace.speedLabel}',
      child: Container(
        height: 40,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: active ? AppColors.forest : AppColors.surface,
          borderRadius: BorderRadius.circular(AppRadius.pill),
          border: Border.all(
            color: active ? AppColors.forest : AppColors.lineSoft,
            width: 1,
          ),
        ),
        child: Text(
          pace.label,
          style: AppText.label.copyWith(
            color: active ? AppColors.snow : AppColors.inkSub,
            height: 1.2,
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