import 'package:flutter/cupertino.dart';

import '../models/track_models.dart';
import '../services/bulu_data_source.dart';
import '../services/engine_scope.dart';
import '../services/favorites_store.dart';
import '../services/thumb_cache.dart';
import '../services/track_preview_cache.dart';
import '../theme.dart';
import '../utils/formatters.dart';
import '../utils/track_preview.dart';
import 'alpine_decor.dart';
import 'alpine_motion.dart';
import 'outdoor_icons.dart';
import 'track_grade_badge.dart';
import 'track_route_preview.dart';
import 'ui_kit.dart';

/// 轨迹卡片：纸张卡片样式，标题 / 距离 / 地区 / 概览数据。
class TrackCard extends StatelessWidget {
  const TrackCard({super.key, required this.item, required this.onTap});

  final TrackSummary item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    // 标题固定两行高度：单行标题也占满两行，列表卡片高度保持一致
    final titleHeight =
        MediaQuery.textScalerOf(context).scale(AppText.headline.fontSize!) *
            AppText.headline.height! *
            2 +
        1;
    final meta = item.meta;
    final grade = TrackGradeBadge.resolve(
      difficultyName: meta?.difficultyName,
      distanceKm:
          item.distanceKm ??
          (meta?.distanceMeters != null ? meta!.distanceMeters! / 1000 : null),
      ascentMeters: item.ascentMeters ?? meta?.climbMeters,
    );
    final publishDate =
        (item.publishDate ?? meta?.publishDate ?? meta?.recordDate ?? '')
            .trim();
    return AppPressable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.card),
      pressedScale: 0.985,
      child: Container(
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(AppRadius.card),
          border: Border.all(color: AppColors.lineSoft, width: 0.5),
        ),
        padding: const EdgeInsets.all(10),
        child: Row(
          children: [
            _ThumbWithBadges(item: item),
            const SizedBox(width: 13),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  // 固定两行高度：单行标题也占满两行，列表卡片高度保持一致；强度徽标固定在右上角
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: SizedBox(
                          height: titleHeight,
                          child: Text(
                            item.displayTitle,
                            maxLines: 2,
                            softWrap: true,
                            overflow: TextOverflow.ellipsis,
                            style: AppText.headline.copyWith(
                              color: AppColors.ink,
                            ),
                          ),
                        ),
                      ),
                      if (grade != null) ...[
                        const SizedBox(width: 6),
                        Padding(
                          padding: const EdgeInsets.only(top: 1),
                          child: TrackGradeBadge(
                            label: grade.label,
                            color: grade.color,
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 5),
                  Row(
                    children: [
                      if (item.distanceKm != null) ...[
                        Text(
                          formatKm(item.distanceKm!),
                          style: AppText.metricSmall.copyWith(
                            color: AppColors.forest,
                          ),
                        ),
                        if (publishDate.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 5),
                            child: Text(
                              '·',
                              style: AppText.bodySmall.copyWith(
                                color: AppColors.inkTertiary,
                              ),
                            ),
                          ),
                      ],
                      if (publishDate.isNotEmpty)
                        Expanded(
                          child: Text(
                            publishDate,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppText.bodySmall.copyWith(
                              color: AppColors.inkSub,
                            ),
                          ),
                        ),
                    ],
                  ),
                  if (item.ascentMeters != null ||
                      item.maxEle != null ||
                      item.downloads != null) ...[
                    const SizedBox(height: 7),
                    TrackStatsRow(
                      ascentMeters: item.ascentMeters,
                      maxEle: item.maxEle,
                      downloads: item.downloads,
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ThumbWithBadges extends StatelessWidget {
  const _ThumbWithBadges({required this.item});

  final TrackSummary item;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: _ThumbState._w,
      height: _ThumbState._h,
      child: Stack(
        children: [
          Positioned.fill(child: _Thumb(item: item)),
          Positioned.fill(
            child: IgnorePointer(child: _TrackStatusOverlay(item: item)),
          ),
        ],
      ),
    );
  }
}

/// 卡片缩略图上的收藏角标（右上）。
class _TrackStatusOverlay extends StatelessWidget {
  const _TrackStatusOverlay({required this.item});

  final TrackSummary item;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: FavoritesStore.changes,
      builder: (_, __) {
        if (!FavoritesStore.contains(item.href)) {
          return const SizedBox.shrink();
        }
        return Align(
          alignment: Alignment.topRight,
          child: Container(
            width: 22,
            height: 22,
            margin: const EdgeInsets.all(4),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: AppColors.surface.withValues(alpha: 0.94),
              shape: BoxShape.circle,
              border: Border.all(color: AppColors.lineSoft, width: 0.6),
            ),
            child: const Icon(
              AppIcons.favorite,
              size: 12,
              color: AppColors.sunrise,
            ),
          ),
        );
      },
    );
  }
}

class _Thumb extends StatefulWidget {
  const _Thumb({required this.item});

  final TrackSummary item;

  @override
  State<_Thumb> createState() => _ThumbState();
}

class _ThumbState extends State<_Thumb> {
  static const double _w = 92;
  static const double _h = 80;

  BuluDataSource? _engine;
  TrackPreview? _preview;
  String? _requestHref;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _engine = EngineScope.maybeOf(context);
    _ensurePreview();
  }

  @override
  void didUpdateWidget(covariant _Thumb oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.href != widget.item.href ||
        oldWidget.item.thumb != widget.item.thumb) {
      _preview = TrackPreviewCache.peek(widget.item.href);
      _requestHref = null;
      _ensurePreview();
    }
  }

  void _ensurePreview() {
    final thumb = widget.item.thumb;
    if (thumb != null && thumb.isNotEmpty && thumb.length <= 2000) return;
    final cached = TrackPreviewCache.peek(widget.item.href);
    if (cached != null) {
      _preview = cached;
      return;
    }
    final href = widget.item.href;
    if (_requestHref == href) return;
    final engine = _engine;
    if (engine == null) return;
    _requestHref = href;
    TrackPreviewCache.load(item: widget.item, engine: engine).then((preview) {
      if (!mounted || widget.item.href != href || preview == null) return;
      setState(() => _preview = preview);
    });
  }

  @override
  Widget build(BuildContext context) {
    const fallback = ClipRRect(
      borderRadius: BorderRadius.all(Radius.circular(AppRadius.control)),
      child: AlpineThumbFallback(width: _w, height: _h),
    );
    final item = widget.item;
    final thumb = item.thumb;
    if (thumb == null || thumb.isEmpty || thumb.length > 2000) {
      final preview = _preview;
      if (preview == null) return fallback;
      return ClipRRect(
        borderRadius: const BorderRadius.all(
          Radius.circular(AppRadius.control),
        ),
        child: TrackRoutePreview(preview: preview, width: _w, height: _h),
      );
    }

    // 按实际物理像素解码，避免放大后的缩略图发虚
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final cacheW = (_w * dpr).ceil();
    final cacheH = (_h * dpr).ceil();

    return ClipRRect(
      borderRadius: const BorderRadius.all(Radius.circular(AppRadius.control)),
      child: Image(
        // 磁盘缓存优先：看过的缩略图离线也能直接显示。
        image: ThumbImageProvider(
          thumb,
          decodeWidth: cacheW,
          decodeHeight: cacheH,
        ),
        width: _w,
        height: _h,
        fit: BoxFit.cover,
        // 限制解码尺寸：弱网 / 低端机上避免解码全尺寸大图，降低内存与卡顿。
        gaplessPlayback: true,
        errorBuilder: (_, __, ___) => fallback,
        frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
          if (wasSynchronouslyLoaded) return child;
          if (frame == null) {
            // 加载中先用山野插画兜底，避免空白灰块突兀
            return Opacity(opacity: 0.85, child: fallback);
          }
          // 缩略图加载完成时轻柔浮现，避免生硬跳变
          return FadeInScale(
            duration: AppMotion.fast,
            beginScale: 0.94,
            child: child,
          );
        },
      ),
    );
  }
}

/// 轨迹概览数据：爬升 / 最高海拔 / 下载量（线型小图标 + 14 号数值，一行放得下）。
/// 发布日期决定路线是否还可用，下载量反映热度，均保留在列表卡片上。
class TrackStatsRow extends StatelessWidget {
  const TrackStatsRow({
    super.key,
    required this.ascentMeters,
    required this.maxEle,
    this.downloads,
    this.trailing,
  });

  final double? ascentMeters;
  final double? maxEle;
  final int? downloads;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final stats = <Widget>[
      if (ascentMeters != null)
        _MiniStat(icon: AppIcons.ascent, value: '${ascentMeters!.round()} m'),
      if (maxEle != null)
        _MiniStat(icon: AppIcons.elevation, value: '${maxEle!.round()} m'),
      if (downloads != null)
        _MiniStat(icon: AppIcons.downloads, value: formatCount(downloads)),
      if (trailing != null) trailing!,
    ];
    if (stats.isEmpty) return const SizedBox.shrink();
    return Wrap(
      spacing: 12,
      runSpacing: 2,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: stats,
    );
  }
}

class _MiniStat extends StatelessWidget {
  const _MiniStat({required this.icon, required this.value});

  final IconData icon;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 15, color: AppColors.moss),
        const SizedBox(width: 4),
        Text(value, style: AppText.meta.copyWith(color: AppColors.inkSub)),
      ],
    );
  }
}
