import 'package:flutter/cupertino.dart';

import '../models/track_models.dart';
import '../services/thumb_cache.dart';
import '../theme.dart';
import '../utils/formatters.dart';
import 'alpine_decor.dart';
import 'alpine_motion.dart';
import 'outdoor_icons.dart';
import 'ui_kit.dart';

/// 轨迹卡片：纸张卡片样式，标题 / 距离 / 地区 / 概览数据。
class TrackCard extends StatelessWidget {
  const TrackCard({super.key, required this.item, required this.onTap});

  final TrackSummary item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return AppPressable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.card),
      pressedScale: 0.985,
      child: Container(
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(AppRadius.card),
          border: Border.all(color: AppColors.lineSoft, width: 1),
          boxShadow: AppShadows.card,
        ),
        padding: const EdgeInsets.all(10),
        child: Row(
          children: [
            _Thumb(item: item),
            const SizedBox(width: 13),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  // 固定两行高度：单行标题也占满两行，列表卡片高度保持一致
                  SizedBox(
                    height: 41,
                    child: Text(
                      item.cleanTitle,
                      maxLines: 2,
                      softWrap: true,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textMain,
                        height: 1.32,
                        letterSpacing: -0.1,
                      ),
                    ),
                  ),
                  const SizedBox(height: 5),
                  Row(
                    children: [
                      if (item.distanceKm != null) ...[
                        Text(
                          formatKm(item.distanceKm!),
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: AppColors.forest,
                          ),
                        ),
                        const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 5),
                          child: Text('·', style: TextStyle(color: AppColors.textTertiary, fontSize: 13)),
                        ),
                      ],
                      Expanded(
                        child: Text(
                          (item.region != null && item.region!.isNotEmpty)
                              ? item.region!
                              : item.typeLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: AppColors.textSub),
                        ),
                      ),
                    ],
                  ),
                  if (item.ascentMeters != null ||
                      item.maxEle != null ||
                      (item.publishDate?.isNotEmpty ?? false) ||
                      item.downloads != null) ...[
                    const SizedBox(height: 7),
                    TrackStatsRow(
                      ascentMeters: item.ascentMeters,
                      maxEle: item.maxEle,
                      publishDate: item.publishDate,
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

class _Thumb extends StatelessWidget {
  const _Thumb({required this.item});

  final TrackSummary item;

  @override
  Widget build(BuildContext context) {
    const double w = 92;
    const double h = 80;
    const fallback = ClipRRect(
      borderRadius: BorderRadius.all(Radius.circular(AppRadius.thumb)),
      child: AlpineThumbFallback(width: w, height: h),
    );

    final thumb = item.thumb;
    if (thumb == null || thumb.isEmpty || thumb.length > 2000) return fallback;

    // 按实际物理像素解码，避免放大后的缩略图发虚
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final cacheW = (w * dpr).ceil();
    final cacheH = (h * dpr).ceil();

    return ClipRRect(
      borderRadius: const BorderRadius.all(Radius.circular(AppRadius.thumb)),
      child: Image(
        // 磁盘缓存优先：看过的缩略图离线也能直接显示。
        image: ThumbImageProvider(thumb, decodeWidth: cacheW, decodeHeight: cacheH),
        width: w,
        height: h,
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
          if (!motionAllowed(context)) return child;
          return TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: 1),
            duration: AppMotion.fast,
            curve: AppMotion.easeOut,
            builder: (_, t, c) => Opacity(
              opacity: t.clamp(0.0, 1.0),
              child: Transform.scale(scale: 0.94 + 0.06 * t, child: c),
            ),
            child: child,
          );
        },
      ),
    );
  }
}

/// 轨迹概览数据：爬升 / 最高海拔 / 下载量 / 日期（SF 风格小图标 + 数值）。
class TrackStatsRow extends StatelessWidget {
  const TrackStatsRow({
    super.key,
    required this.ascentMeters,
    required this.maxEle,
    required this.publishDate,
    this.downloads,
  });

  final double? ascentMeters;
  final double? maxEle;
  final String? publishDate;
  final int? downloads;

  @override
  Widget build(BuildContext context) {
    final stats = <Widget>[
      if (ascentMeters != null)
        _MiniStat(icon: AppIcons.ascent, value: '${ascentMeters!.round()} m'),
      if (maxEle != null)
        _MiniStat(icon: AppIcons.elevation, value: '${maxEle!.round()} m'),
      if (publishDate != null && publishDate!.isNotEmpty)
        _MiniStat(icon: AppIcons.date, value: publishDate!),
      if (downloads != null)
        _MiniStat(icon: AppIcons.downloads, value: formatCount(downloads)),
    ];
    if (stats.isEmpty) return const SizedBox.shrink();
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < stats.length; i++) ...[
            if (i > 0) const SizedBox(width: 12),
            stats[i],
          ],
        ],
      ),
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
        Icon(icon, size: 14, color: AppColors.moss),
        const SizedBox(width: 3),
        Text(
          value,
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w500,
            color: AppColors.textSub,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}
