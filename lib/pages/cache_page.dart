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
import '../services/nearby_cache.dart';
import '../services/offline_manager.dart';
import '../services/pace_settings.dart';
import '../services/photo_cache.dart';
import '../services/search_cache.dart';
import '../services/thumb_cache.dart';
import '../services/track_preview_cache.dart';
import '../services/update_service.dart';
import '../services/weather_service.dart';
import '../theme.dart';
import '../widgets/outdoor_icons.dart';
import '../widgets/outdoor_states.dart';
import '../widgets/ui_kit.dart';

class CachePage extends StatefulWidget {
  const CachePage({super.key});

  @override
  State<CachePage> createState() => _CachePageState();
}

class _CacheSnapshot {
  const _CacheSnapshot({
    required this.usage,
    required this.weatherBytes,
    required this.packCount,
    required this.packPending,
    required this.packIncomplete,
  });

  final CacheUsage usage;
  final int weatherBytes;
  final int packCount;
  final int packPending;
  final int packIncomplete;

  int get totalBytes => usage.totalBytes + weatherBytes;
}

class _CachePageState extends State<CachePage> {
  // 保留上次统计，进入页面立即展示并后台刷新。
  static _CacheSnapshot? _lastSnapshot;

  bool _loading = true;
  bool _statsFailed = false;
  bool _busy = false;
  bool _autoRetryStarted = false;
  String _busyLabel = '';
  _CacheSnapshot? _snap;
  bool _checkingUpdate = false;
  String _version = '';

  @override
  void initState() {
    super.initState();
    final last = _lastSnapshot;
    if (last != null) {
      _snap = last;
      _loading = false;
    }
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
    try {
      final dirs = CacheDirs(
        detail: await DetailCache.statsDirPath(),
        photos: await PhotoCache.statsDirPath(),
        thumbs: await ThumbCache.statsDirPath(),
        previews: await TrackPreviewCache.statsDirPath(),
        tiles: await MapTileCache.statsDirPath(),
        contours: await ContourService.statsDirPath(),
        search: await SearchCache.statsDirPath(),
        nearby: await NearbyCache.statsDirPath(),
      );
      final usageF = measureCacheUsage(dirs);
      final weatherF = WeatherService.cacheBytes();
      final usage = await usageF;
      final weatherBytes = await weatherF;
      if (!mounted) return;
      final packs = OfflineManager.packs.value;
      var pending = 0;
      var incomplete = 0;
      for (final p in packs) {
        if (OfflineManager.isBusy(p.href)) {
          pending++;
        } else if (!OfflineManager.isComplete(p.href)) {
          incomplete++;
        }
      }
      final snap = _CacheSnapshot(
        usage: usage,
        weatherBytes: weatherBytes,
        packCount: packs.length,
        packPending: pending,
        packIncomplete: incomplete,
      );
      _lastSnapshot = snap;
      if (!mounted) return;
      setState(() {
        _snap = snap;
        _loading = false;
        _statsFailed = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _statsFailed = _snap == null;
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

  Future<bool> _confirm(
    String title,
    String message, {
    required String actionLabel,
    bool destructive = true,
  }) async {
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
            isDestructiveAction: destructive,
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(actionLabel),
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
    await OfflineManager.autoCacheFavorites(
      FavoritesStore.items,
      EngineScope.of(context),
    );
  }

  int get _imageBytes {
    final u = _snap?.usage;
    if (u == null) return 0;
    return u.tileBytes + u.photoBytes + u.thumbBytes + u.previewBytes;
  }

  int get _totalBytes => _snap?.totalBytes ?? 0;

  Future<void> _clearImagesAndMaps() async {
    if (_busy) return;
    final freeBytes = _imageBytes;
    final ok = await _confirm(
      '清理图片与底图',
      '将释放约 ${_fmt(freeBytes)}，保留轨迹详情与收藏。',
      actionLabel: '清理',
      destructive: false,
    );
    if (ok != true || !mounted) return;
    AppHaptics.light();
    setState(() {
      _busy = true;
      _busyLabel = 'clean';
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
      showIosToast(context, '已清理图片与底图');
    }
  }

  Future<void> _clearAll() async {
    if (_busy) return;
    final freeBytes = _totalBytes;
    final ok = await _confirm(
      '清空全部缓存',
      '将释放约 ${_fmt(freeBytes)}，保留收藏与本地导入轨迹。',
      actionLabel: '清空',
    );
    if (ok != true || !mounted) return;
    AppHaptics.medium();
    setState(() {
      _busy = true;
      _busyLabel = 'clearAll';
    });
    var cleared = false;
    try {
      await DetailCache.clear();
      await ThumbCache.clear();
      await TrackPreviewCache.clear();
      await PhotoCache.clear();
      await MapTileCache.clear();
      await ContourService.clear();
      await SearchCache.clear();
      await NearbyCache.clear();
      await WeatherService.clearCache();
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

  @override
  Widget build(BuildContext context) {
    final snap = _snap;
    final loadingFirst = _loading && snap == null;
    final totalText = loadingFirst ? '统计中…' : _fmt(_totalBytes);
    final clearBusy = _busy && _busyLabel == 'clean';
    final clearAllBusy = _busy && _busyLabel == 'clearAll';
    return Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(leading: const IosBackButton(), title: const Text('设置')),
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
          const SizedBox(height: 20),
          const SectionHeader(title: '存储与缓存'),
          if (_statsFailed)
            _buildStatsErrorCard()
          else ...[
            _buildSummaryCard(totalText, loadingFirst),
            const SizedBox(height: 12),
            SectionCard(
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  _SettingActionRow(
                    title: clearBusy ? '正在清理…' : '清理图片与底图',
                    trailingText: loadingFirst || _imageBytes == 0
                        ? null
                        : '约 ${_fmt(_imageBytes)}',
                    busy: clearBusy,
                    showChevron: !clearBusy,
                    onTap: _busy || loadingFirst || _imageBytes == 0
                        ? null
                        : _clearImagesAndMaps,
                  ),
                  const _RowDivider(),
                  _SettingActionRow(
                    title: clearAllBusy ? '正在清空…' : '清空全部缓存',
                    busy: clearAllBusy,
                    danger: true,
                    showChevron: !clearAllBusy,
                    onTap: _busy || loadingFirst || _totalBytes == 0
                        ? null
                        : _clearAll,
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 20),
          const SectionHeader(title: '关于应用'),
          SectionCard(
            padding: EdgeInsets.zero,
            child: _SettingActionRow(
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
        message: '暂时无法读取，清理与更新仍可使用',
        actions: [
          AppStateButton(label: '重试', primary: true, onPressed: _retryStats),
        ],
      ),
    );
  }

  Widget _buildSummaryCard(String totalText, bool loadingFirst) {
    final snap = _snap;
    final usage = snap?.usage;
    final rows = <({String label, String value})>[];
    if (usage != null) {
      if (usage.trackBytes > 0) {
        rows.add((label: '轨迹详情', value: _fmt(usage.trackBytes)));
      }
      if (usage.photoBytes > 0) {
        rows.add((label: '照片', value: _fmt(usage.photoBytes)));
      }
      if (usage.tileBytes > 0) {
        rows.add((label: '底图与等高线', value: _fmt(usage.tileBytes)));
      }
      final otherBytes =
          usage.thumbBytes +
          usage.previewBytes +
          usage.searchBytes +
          usage.nearbyBytes +
          (snap?.weatherBytes ?? 0);
      if (otherBytes > 0) {
        rows.add((label: '其他缓存', value: _fmt(otherBytes)));
      }
    }
    return SectionCard(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                totalText,
                style: AppText.metric.copyWith(color: AppColors.ink),
              ),
              const SizedBox(width: 8),
              Text(
                '缓存占用',
                style: AppText.bodySmall.copyWith(color: AppColors.inkTertiary),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _buildOfflineRow(snap, loadingFirst),
          if (rows.isNotEmpty) ...[
            const SizedBox(height: 12),
            const Divider(height: 1, thickness: 1, color: AppColors.lineSoft),
            const SizedBox(height: 8),
            for (final row in rows)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: _CacheDetailRow(label: row.label, value: row.value),
              ),
          ] else if (!loadingFirst) ...[
            const SizedBox(height: 8),
            Text(
              '暂无缓存',
              style: AppText.bodySmall.copyWith(color: AppColors.inkTertiary),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildOfflineRow(_CacheSnapshot? snap, bool loadingFirst) {
    if (snap == null || snap.packCount == 0) {
      return Row(
        children: [
          Text(
            '离线收藏',
            style: AppText.bodySmall.copyWith(color: AppColors.inkSub),
          ),
          const Spacer(),
          Text(
            loadingFirst ? '统计中…' : '暂无',
            style: AppText.bodySmall.copyWith(color: AppColors.inkTertiary),
          ),
        ],
      );
    }
    final String stateText;
    final pending = snap.packPending > 0 || snap.packIncomplete > 0;
    if (snap.packPending > 0) {
      stateText = '${snap.packCount} 条 · ${snap.packPending} 条缓存中';
    } else if (snap.packIncomplete > 0) {
      stateText = '${snap.packCount} 条 · ${snap.packIncomplete} 条待补齐';
    } else {
      stateText = '${snap.packCount} 条 · 已缓存';
    }
    return Row(
      children: [
        Text(
          '离线收藏',
          style: AppText.bodySmall.copyWith(color: AppColors.inkSub),
        ),
        const Spacer(),
        Text(
          stateText,
          style: AppText.bodySmall.copyWith(
            color: pending ? AppColors.offRoute : AppColors.inkTertiary,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }
}

class _CacheDetailRow extends StatelessWidget {
  const _CacheDetailRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: AppText.bodySmall.copyWith(color: AppColors.inkSub),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          value,
          style: AppText.bodySmall.copyWith(
            color: AppColors.ink,
            fontWeight: FontWeight.w500,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

class _SettingActionRow extends StatelessWidget {
  const _SettingActionRow({
    required this.title,
    required this.onTap,
    this.trailingText,
    this.busy = false,
    this.danger = false,
    this.showChevron = true,
  });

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
        opacity: onTap == null && !busy ? 0.45 : 1,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              if (busy) ...[
                const AlpineLoader(size: 16),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: Text(
                  title,
                  style: AppText.label.copyWith(
                    color: danger ? AppColors.danger : AppColors.ink,
                    fontWeight: danger ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ),
              if (trailingText != null) ...[
                const SizedBox(width: 8),
                Text(
                  trailingText!,
                  style: AppText.bodySmall.copyWith(
                    color: AppColors.inkSub,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
              if (showChevron) ...[
                const SizedBox(width: 2),
                const Icon(
                  AppIcons.chevronRight,
                  size: 20,
                  color: AppColors.inkTertiary,
                ),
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
          color: active
              ? AppColors.forest.withValues(alpha: 0.10)
              : AppColors.surfaceAlt,
          borderRadius: BorderRadius.circular(AppRadius.pill),
        ),
        child: Text(
          pace.label,
          style: AppText.label.copyWith(
            color: active ? AppColors.forest : AppColors.inkSub,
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
      padding: EdgeInsets.symmetric(horizontal: 16),
      child: Divider(height: 1, thickness: 1, color: AppColors.lineSoft),
    );
  }
}
