part of '../track_detail_page.dart';

/// 轨迹操作面板：导航到起点 / 反向轨迹 / 导出 GPX。
class _DetailActionSheet extends StatelessWidget {
  const _DetailActionSheet({
    required this.reversed,
    required this.onNavigate,
    required this.onReverse,
    required this.onExport,
  });

  final bool reversed;
  final VoidCallback onNavigate;
  final VoidCallback onReverse;
  final VoidCallback onExport;

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    return Container(
      decoration: const BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(AppRadius.card),
        ),
      ),
      padding: EdgeInsets.only(bottom: 8 + bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: 10),
          Container(
            width: 38,
            height: 4,
            decoration: BoxDecoration(
              color: AppColors.line,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 14, 18, 8),
            child: Row(
              children: [
                const Text('轨迹操作', style: AppText.nav),
                const Spacer(),
                if (reversed)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.sunriseSoft,
                      borderRadius: BorderRadius.circular(AppRadius.pill),
                    ),
                    child: Text(
                      '已反向',
                      style: AppText.captionStrong.copyWith(
                        color: AppColors.sunriseInk,
                        height: 1.1,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 4),
            child: Column(
              children: [
                _DetailActionRow(
                  icon: AppIcons.navigation,
                  iconAngle: math.pi / 4,
                  title: '导航到起点',
                  onTap: onNavigate,
                ),
                const Divider(
                  height: 0.5,
                  thickness: 0.5,
                  indent: 36,
                  endIndent: 8,
                  color: AppColors.lineSoft,
                ),
                _DetailActionRow(
                  icon: AppIcons.reverse,
                  title: reversed ? '恢复正向轨迹' : '反向轨迹',
                  highlight: reversed,
                  onTap: onReverse,
                ),
                const Divider(
                  height: 0.5,
                  thickness: 0.5,
                  indent: 36,
                  endIndent: 8,
                  color: AppColors.lineSoft,
                ),
                _DetailActionRow(
                  icon: AppIcons.exportGpx,
                  title: '导出 GPX',
                  onTap: onExport,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DetailActionRow extends StatelessWidget {
  const _DetailActionRow({
    required this.icon,
    required this.title,
    required this.onTap,
    this.iconAngle = 0,
    this.highlight = false,
  });

  final IconData icon;
  final String title;
  final VoidCallback onTap;
  final double iconAngle;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final fg = highlight ? AppColors.sunriseInk : AppColors.forest;
    final glyph = Icon(icon, size: 19, color: fg);
    return AppPressable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.control),
      pressedScale: 0.98,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
        child: Row(
          children: [
            SizedBox(
              width: 20,
              child: iconAngle == 0
                  ? glyph
                  : Transform.rotate(angle: iconAngle, child: glyph),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                title,
                style: AppText.body.copyWith(
                  color: highlight ? AppColors.sunriseInk : AppColors.ink,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            const SizedBox(width: 6),
            const Icon(
              AppIcons.chevronRight,
              size: 18,
              color: AppColors.inkTertiary,
            ),
          ],
        ),
      ),
    );
  }
}

/// 导出结果弹层里的主操作按钮（分享文件）。
class _ExportActionButton extends StatelessWidget {
  const _ExportActionButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return AppPressable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      pressedScale: 0.97,
      child: Container(
        height: 48,
        decoration: BoxDecoration(
          color: AppColors.forest,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppColors.forest),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 17, color: AppColors.snow),
            const SizedBox(width: 6),
            Text(label, style: AppText.label.copyWith(color: AppColors.snow)),
          ],
        ),
      ),
    );
  }
}

/// 轨迹图片横向展示条：可横滑，点击进全屏大图浏览。
class _PhotoStrip extends StatelessWidget {
  const _PhotoStrip({required this.images});

  final List<String> images;

  void _openGallery(BuildContext context, int initial) {
    AppHaptics.light();
    Navigator.of(context).push(
      CupertinoPageRoute(
        builder: (_) => _GalleryPage(images: images, initial: initial),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // 说明层：不再套白卡，直接落在纸面上，与上方决策卡拉开层级。
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                '照片',
                style: AppText.labelStrong.copyWith(color: AppColors.inkSub),
              ),
              const Spacer(),
              Text(
                '${images.length} 张',
                style: AppText.bodySmall.copyWith(color: AppColors.inkTertiary),
              ),
            ],
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 124,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.zero,
              physics: const BouncingScrollPhysics(),
              itemCount: images.length,
              separatorBuilder: (_, __) => const SizedBox(width: 10),
              itemBuilder: (_, i) => AppPressable(
                onTap: () => _openGallery(context, i),
                borderRadius: BorderRadius.circular(14),
                pressedScale: 0.96,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: Container(
                    width: 160,
                    height: 124,
                    color: AppColors.surfaceAlt,
                    child: Image(
                      image: PhotoImageProvider(images[i], decodeWidth: 480),
                      fit: BoxFit.cover,
                      frameBuilder: (c, child, frame, wasSynchronouslyLoaded) {
                        if (wasSynchronouslyLoaded) return child;
                        if (frame == null) return const SizedBox.shrink();
                        return FadeInScale(
                          duration: AppMotion.normal,
                          beginScale: 0.96,
                          child: child,
                        );
                      },
                      loadingBuilder: (c, child, progress) {
                        if (progress == null) return child;
                        return const Center(child: AlpineLoader(size: 22));
                      },
                      errorBuilder: (_, __, ___) => const Center(
                        child: Icon(
                          AppIcons.landscape,
                          size: 28,
                          color: AppColors.mossSoft,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 全屏图片浏览器：左右滑动切换，双指缩放，点击返回。
class _GalleryPage extends StatefulWidget {
  const _GalleryPage({required this.images, required this.initial});

  final List<String> images;
  final int initial;

  @override
  State<_GalleryPage> createState() => _GalleryPageState();
}

class _GalleryPageState extends State<_GalleryPage> {
  late final PageController _ctrl;
  late int _current;

  @override
  void initState() {
    super.initState();
    _current = widget.initial;
    _ctrl = PageController(initialPage: widget.initial);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 按屏幕物理宽度限制解码尺寸：大图浏览不再解码原始超大图，切换不卡顿
    final cacheW =
        (MediaQuery.sizeOf(context).width *
                MediaQuery.devicePixelRatioOf(context))
            .round()
            .clamp(480, 2160);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
        systemNavigationBarColor: Colors.black,
        systemNavigationBarIconBrightness: Brightness.light,
      ),
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          children: [
            PageView.builder(
              controller: _ctrl,
              itemCount: widget.images.length,
              onPageChanged: (i) {
                AppHaptics.selection();
                setState(() => _current = i);
              },
              itemBuilder: (_, i) => GestureDetector(
                behavior: HitTestBehavior.opaque,
                // 看图时轻点画面任意处即可返回，和系统相册一致
                onTap: () {
                  AppHaptics.light();
                  Navigator.of(context).pop();
                },
                child: InteractiveViewer(
                  minScale: 1,
                  maxScale: 4,
                  child: Center(
                    child: Image(
                      image: PhotoImageProvider(
                        widget.images[i],
                        decodeWidth: cacheW,
                      ),
                      fit: BoxFit.contain,
                      gaplessPlayback: true,
                      frameBuilder: (c, child, frame, wasSynchronouslyLoaded) {
                        if (wasSynchronouslyLoaded || frame != null)
                          return child;
                        return const AlpineLoader(size: 30, onDark: true);
                      },
                      errorBuilder: (_, __, ___) => const Icon(
                        AppIcons.landscape,
                        size: 48,
                        color: Colors.white30,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                child: Row(
                  children: [
                    GlassIconButton(
                      icon: AppIcons.back,
                      iconSize: 22,
                      iconColor: Colors.white,
                      tooltip: '返回',
                      tint: AppColors.snow.withValues(alpha: 0.2),
                      borderColor: AppColors.snow.withValues(alpha: 0.2),
                      shadow: false,
                      onTap: () => Navigator.of(context).pop(),
                    ),
                    const Spacer(),
                    GlassSurface(
                      borderRadius: BorderRadius.circular(16),
                      tint: AppColors.snow.withValues(alpha: 0.2),
                      borderColor: AppColors.snow.withValues(alpha: 0.18),
                      shadow: false,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 7,
                      ),
                      child: Text(
                        '${_current + 1} / ${widget.images.length}',
                        style: AppText.body.copyWith(color: Colors.white),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DepartureWeatherBlock extends StatelessWidget {
  const _DepartureWeatherBlock({
    required this.days,
    this.fetchedAt,
    this.showLabel = true,
  });

  final List<DayWeather> days;
  final DateTime? fetchedAt;
  final bool showLabel;

  String _updatedLabel() {
    final at = fetchedAt;
    if (at == null) return '';
    final now = DateTime.now();
    final hm =
        '${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}';
    final sameDay =
        at.year == now.year && at.month == now.month && at.day == now.day;
    final date = sameDay ? '' : '${at.month}-${at.day} ';
    final stale = now.difference(at) > const Duration(hours: 6);
    return '${stale ? '缓存 ' : '更新 '}$date$hm';
  }

  @override
  Widget build(BuildContext context) {
    final show = days.take(7).toList();
    if (show.isEmpty) return const SizedBox.shrink();
    DayWeather? windy;
    for (final d in show) {
      if (d.windMax >= 8) {
        windy = d;
        break;
      }
    }
    final updated = _updatedLabel();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showLabel || updated.isNotEmpty) ...[
          Row(
            children: [
              if (showLabel) ...[
                Text(
                  '起点天气',
                  style: AppText.bodySmall.copyWith(
                    color: AppColors.inkSub,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const Spacer(),
              ] else
                const Spacer(),
              Text(
                updated,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppText.bodySmall.copyWith(color: AppColors.inkTertiary),
              ),
            ],
          ),
          const SizedBox(height: 8),
        ],
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [for (final d in show) Expanded(child: _WeatherDay(d: d))],
        ),
        if (windy != null) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              const Icon(AppIcons.wind, size: 15, color: AppColors.inkSub),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  '${windy.weekday} 风力较大 · ${windy.windMax.round()} m/s',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.bodySmall.copyWith(color: AppColors.inkSub),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

/// 单日天气：按文字缩放计算各元素高度，保证 7 列逐行对齐。
class _WeatherDay extends StatelessWidget {
  const _WeatherDay({required this.d});

  final DayWeather d;

  @override
  Widget build(BuildContext context) {
    final g = weatherGlyph(d.code);
    final scaler = MediaQuery.textScalerOf(context);
    double lineH(double size, double height) => scaler.scale(size) * height;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          height: lineH(13, 1.4),
          child: Text(
            d.weekday,
            style: AppText.bodySmall.copyWith(color: AppColors.inkSub),
          ),
        ),
        SizedBox(
          height: 28,
          child: Center(child: Icon(g.icon, size: 21, color: g.color)),
        ),
        SizedBox(
          height: lineH(15, 1.3),
          child: Text(
            '${d.maxTemp.round()}°',
            style: AppText.metricSmall.copyWith(color: AppColors.ink),
          ),
        ),
        SizedBox(
          height: lineH(13, 1.4),
          child: Text(
            '${d.minTemp.round()}°',
            style: AppText.bodySmall.copyWith(color: AppColors.inkSub),
          ),
        ),
        SizedBox(
          height: lineH(13, 1.3),
          child: d.precipProb >= 30
              ? Text(
                  '${d.precipProb}%',
                  style: AppText.bodySmall.copyWith(
                    color: AppColors.blue,
                    fontWeight: FontWeight.w500,
                    height: 1.3,
                  ),
                )
              : const SizedBox.shrink(),
        ),
      ],
    );
  }
}

/// 详情地图上的“我的位置”蓝点：醒目清晰，一眼能看出与轨迹的相对位置。
class _MyLocationBadge extends StatelessWidget {
  const _MyLocationBadge();

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 40,
      height: 40,
      child: Stack(
        alignment: Alignment.center,
        children: [
          BreathingHalo(
            minScale: 0.82,
            maxScale: 1.18,
            minOpacity: 0.35,
            maxOpacity: 1.0,
            child: Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: AppColors.blue.withValues(alpha: 0.16),
                shape: BoxShape.circle,
              ),
            ),
          ),
          Container(
            width: 20,
            height: 20,
            decoration: BoxDecoration(
              color: AppColors.blue,
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white, width: 3),
              boxShadow: AppShadows.marker,
            ),
          ),
        ],
      ),
    );
  }
}

class _EndpointBadge extends StatelessWidget {
  const _EndpointBadge({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: Border.all(color: AppColors.snow, width: 2),
        boxShadow: AppShadows.marker,
      ),
      child: Text(
        label,
        maxLines: 1,
        softWrap: false,
        // 地图徽标是固定像素尺寸的标注，不随系统字号放大
        textScaler: TextScaler.noScaling,
        style: AppText.captionStrong.copyWith(
          color: AppColors.snow,
          height: 1.0,
        ),
      ),
    );
  }
}

class _KeyFactsCard extends StatelessWidget {
  const _KeyFactsCard({
    required this.detail,
    this.meta,
    this.isLoop = false,
    this.compact = false,
    this.downloads,
    this.publishDate,
  });

  final TrackDetail detail;
  final NativeTrackMeta? meta;
  final bool isLoop;
  final int? downloads;
  final String? publishDate;

  /// 海拔剖面放大时收起为一行摘要，把纵向空间让给地图。
  final bool compact;

  static ({String label, String value})? _gradeOf(
    TrackDetail detail,
    NativeTrackMeta? meta,
  ) {
    final native = (meta?.difficultyName ?? '').trim();
    if (native.isNotEmpty) return (label: '难度', value: native);
    final distMeters = meta?.distanceMeters ?? detail.distanceMeters;
    final climb = meta?.climbMeters ?? detail.ascentMeters;
    if (distMeters <= 0 && climb <= 0) return null;
    final inferred = intensityLabelOf(
      distanceKm: distMeters / 1000,
      ascentMeters: climb,
    );
    if (inferred == null) return null;
    return (label: '强度', value: inferred);
  }

  /// 事实栏单格较窄，用紧排时长避免长文案被截断。
  static String _compactDuration(Duration? d) {
    if (d == null) return '--';
    final minutes = d.inMinutes;
    if (minutes < 1) return '不足1分';
    if (minutes < 60) return '$minutes分';
    final h = minutes ~/ 60;
    final m = minutes % 60;
    return m == 0 ? '$h时' : '$h时$m分';
  }

  static String _compactDurationOf(TrackDetail detail) {
    final seconds = detail.meta?.durationSeconds;
    if (seconds != null && seconds > 0) {
      return _compactDuration(Duration(seconds: seconds));
    }
    final name = detail.meta?.durationName?.trim();
    if (name != null && name.isNotEmpty) {
      return name
          .replaceAll(' ', '')
          .replaceAll('小时', '时')
          .replaceAll('分钟', '分');
    }
    return _compactDuration(detail.duration);
  }

  @override
  Widget build(BuildContext context) {
    final grade = _gradeOf(detail, meta);

    var recordDate = (meta?.recordDate ?? '').trim();
    if (recordDate.isEmpty && detail.startTimeMs != null) {
      final dt = DateTime.fromMillisecondsSinceEpoch(
        detail.startTimeMs!,
        isUtc: true,
      ).toLocal();
      recordDate =
          '${dt.year.toString().padLeft(4, '0')}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
    }
    final pubDate = (publishDate ?? '').trim();
    if (recordDate.isEmpty && pubDate.isNotEmpty) recordDate = pubDate;

    final displayKm = detail.displayDistanceKm;
    if (compact) {
      final distDecimals = displayKm >= 10 ? 1 : 2;
      final maxEle = (meta?.maxEle ?? detail.maxEle) == null
          ? '--'
          : '${(meta?.maxEle ?? detail.maxEle)!.round()} m';
      return Container(
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(AppRadius.card),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        child: Row(
          children: [
            Text(
              '${displayKm.toStringAsFixed(distDecimals)} km',
              style: AppText.metricMid.copyWith(color: AppColors.forest),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                '爬升 ${(meta?.climbMeters ?? detail.ascentMeters).round()} m · 最高 $maxEle · ${formatTrackDuration(detail)}'
                '${grade == null ? '' : ' · ${grade.label} ${grade.value}'}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppText.bodySmall.copyWith(color: AppColors.inkSub),
              ),
            ),
          ],
        ),
      );
    }

    final facts = <(String, Widget)>[
      (
        '爬升',
        CountUpText(
          value: meta?.climbMeters ?? detail.ascentMeters,
          format: (v) => '${v.round()} m',
          style: _factValueStyle,
        ),
      ),
      (
        '最高',
        (meta?.maxEle ?? detail.maxEle) == null
            ? Text('--', style: _factValueStyle)
            : CountUpText(
                value: (meta?.maxEle ?? detail.maxEle)!,
                format: (v) => '${v.round()} m',
                style: _factValueStyle,
              ),
      ),
      ('用时', Text(_compactDurationOf(detail), style: _factValueStyle)),
      if (grade != null)
        (grade.label, Text(grade.value, style: _factValueStyle)),
    ];

    final distDecimals = displayKm >= 10 ? 1 : 2;
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.card),
      ),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  CountUpText(
                    value: displayKm,
                    format: (v) => v.toStringAsFixed(distDecimals),
                    style: AppText.metricHero.copyWith(color: AppColors.forest),
                  ),
                  const SizedBox(width: 5),
                  Text(
                    'km',
                    style: AppText.label.copyWith(
                      color: AppColors.inkSub,
                      height: 1.2,
                    ),
                  ),
                ],
              ),
              if (isLoop) ...[
                const SizedBox(width: 8),
                Padding(
                  padding: const EdgeInsets.only(bottom: 5),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.surfaceAlt,
                      borderRadius: BorderRadius.circular(AppRadius.pill),
                      border: Border.all(color: AppColors.lineSoft, width: 1),
                    ),
                    child: Text(
                      '环线',
                      style: AppText.captionStrong.copyWith(
                        color: AppColors.inkSub,
                        height: 1.2,
                      ),
                    ),
                  ),
                ),
              ],
              if (downloads != null || recordDate.isNotEmpty) ...[
                const Spacer(),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (downloads != null)
                      Text(
                        '${formatCount(downloads!)} 人下载',
                        style: AppText.bodySmall.copyWith(
                          color: AppColors.inkSub,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    if (downloads != null && recordDate.isNotEmpty)
                      const SizedBox(height: 2),
                    if (recordDate.isNotEmpty)
                      Text(
                        '记录于 $recordDate',
                        style: AppText.bodySmall.copyWith(
                          color: AppColors.inkTertiary,
                        ),
                      ),
                  ],
                ),
              ],
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              for (var i = 0; i < facts.length; i++) ...[
                if (i > 0) const SizedBox(width: 4),
                Expanded(
                  child: _FactCell(label: facts[i].$1, value: facts[i].$2),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

TextStyle get _factValueStyle =>
    AppText.metricMid.copyWith(color: AppColors.ink);

class _FactCell extends StatelessWidget {
  const _FactCell({required this.label, required this.value});

  final String label;
  final Widget value;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        value,
        const SizedBox(height: 4),
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppText.bodySmall.copyWith(color: AppColors.inkTertiary),
        ),
      ],
    );
  }
}

/// 线路信息 / 轨迹说明：难度、路况、视野、风险、适宜月份与原生简介。
class _TrackInfoCard extends StatefulWidget {
  const _TrackInfoCard({
    required this.meta,
    this.isLoop = false,
    this.reversed = false,
  });

  final NativeTrackMeta meta;
  final bool isLoop;
  final bool reversed;

  @override
  State<_TrackInfoCard> createState() => _TrackInfoCardState();
}

class _TrackInfoCardState extends State<_TrackInfoCard> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final m = widget.meta;
    final rawStart = (m.startPoint ?? '').trim();
    final rawEnd = (m.endPoint ?? '').trim();
    final start = widget.reversed ? rawEnd : rawStart;
    final end = widget.reversed ? rawStart : rawEnd;
    final endpoint = start.isNotEmpty && end.isNotEmpty
        ? (start == end
              ? (widget.isLoop ? '$start · 环线' : start)
              : '$start → $end')
        : (start.isNotEmpty ? start : (end.isNotEmpty ? end : null));
    final desc = (m.description ?? '').trim();
    if (endpoint == null && desc.isEmpty) return const SizedBox.shrink();

    final needToggle = desc.length > 140;
    final nowMonth = DateTime.now().month;
    final offSeason = suitableMonthsContain(m.suitableMonth, nowMonth) == false;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            endpoint != null ? '线路说明' : '轨迹说明',
            style: AppText.labelStrong.copyWith(color: AppColors.inkSub),
          ),
          if (offSeason) ...[
            const SizedBox(height: 10),
            AppStateNotice(
              icon: AppIcons.warning,
              title: '当前 $nowMonth 月不在适宜月份',
              message: '出发前留意天气与路况',
              tone: AppStateTone.warning,
            ),
          ],
          if (endpoint != null) ...[
            const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 64,
                  child: Text(
                    start.isNotEmpty && end.isNotEmpty
                        ? '起终点'
                        : (start.isNotEmpty ? '起点' : '终点'),
                    style: AppText.bodySmall.copyWith(
                      color: AppColors.inkTertiary,
                    ),
                  ),
                ),
                Expanded(
                  child: Text(
                    endpoint,
                    style: AppText.body.copyWith(color: AppColors.ink),
                  ),
                ),
              ],
            ),
          ],
          if (desc.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              desc,
              maxLines: _expanded || !needToggle ? null : 5,
              overflow: _expanded || !needToggle
                  ? TextOverflow.visible
                  : TextOverflow.ellipsis,
              style: AppText.body.copyWith(
                color: AppColors.inkSub,
                height: 1.55,
              ),
            ),
            if (needToggle)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: () {
                    AppHaptics.selection();
                    setState(() => _expanded = !_expanded);
                  },
                  style: TextButton.styleFrom(
                    padding: EdgeInsets.zero,
                    minimumSize: const Size(0, 34),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Text(
                    _expanded ? '收起' : '展开全文',
                    style: AppText.label.copyWith(color: AppColors.forest),
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

/// 标注点分类图标（统一线型）。
IconData _markerKindIcon(MarkerKind kind) => switch (kind) {
  MarkerKind.water => AppIcons.waterSource,
  MarkerKind.camp => AppIcons.campSite,
  MarkerKind.peak => AppIcons.peakSite,
  MarkerKind.junction => AppIcons.junction,
  MarkerKind.parking => AppIcons.parking,
  MarkerKind.toilet => AppIcons.toilet,
  MarkerKind.supply => AppIcons.supply,
  MarkerKind.viewpoint => AppIcons.viewpoint,
  MarkerKind.shelter => AppIcons.shelter,
  MarkerKind.village => AppIcons.village,
  MarkerKind.transit => AppIcons.transit,
  MarkerKind.other => AppIcons.marker,
};

/// 标注点分类主色：与地图徽标 / 详情图标 / 筛选面板共用。
Color _markerKindColor(MarkerKind kind) => switch (kind) {
  MarkerKind.water => AppColors.blue,
  MarkerKind.camp => AppColors.forest,
  MarkerKind.peak => AppColors.sunriseInk,
  MarkerKind.viewpoint => AppColors.forestMid,
  MarkerKind.supply => AppColors.gradeAdvanced,
  MarkerKind.shelter => AppColors.sunriseInk,
  MarkerKind.parking => AppColors.gradeModerate,
  MarkerKind.toilet => AppColors.gradeModerate,
  MarkerKind.transit => AppColors.gradeModerate,
  MarkerKind.junction => AppColors.inkSub,
  MarkerKind.village => AppColors.inkSub,
  MarkerKind.other => AppColors.inkSub,
};

class _MarkerKindBadge extends StatelessWidget {
  const _MarkerKindBadge({required this.kind});

  final MarkerKind kind;

  @override
  Widget build(BuildContext context) {
    if (kind == MarkerKind.other) {
      return Container(
        width: 10,
        height: 10,
        decoration: BoxDecoration(
          color: AppColors.surface,
          shape: BoxShape.circle,
          border: Border.all(
            color: AppColors.inkTertiary.withValues(alpha: 0.85),
            width: 2,
          ),
          boxShadow: AppShadows.tiny,
        ),
      );
    }
    final color = _markerKindColor(kind);
    return Container(
      width: 24,
      height: 24,
      decoration: BoxDecoration(
        color: AppColors.surface,
        shape: BoxShape.circle,
        border: Border.all(color: color.withValues(alpha: 0.4), width: 1.2),
        boxShadow: AppShadows.tiny,
      ),
      child: Center(
        child: Icon(_markerKindIcon(kind), size: 14.4, color: color),
      ),
    );
  }
}

/// 标注点说明：去掉 KML 里重复的经纬度 / 海拔 / 时间等模板字段。
String? _markerNote(TrackMarker m) {
  final raw = (m.desc ?? '').trim();
  if (raw.isEmpty) return null;
  final boilerplate = RegExp(r'^(经度|纬度|海拔|时间|坐标|经纬度)\s*[:：]');
  final lines = <String>[];
  for (final line in raw.split('\n')) {
    final l = line.trim();
    if (l.isEmpty) continue;
    if (boilerplate.hasMatch(l)) continue;
    lines.add(l);
  }
  return lines.isEmpty ? null : lines.join('\n');
}

Future<void> _showMarkerDetailSheet(
  BuildContext context,
  TrackMarker marker, {
  double? distanceMeters,
}) {
  AppHaptics.light();
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (_) =>
        _MarkerDetailSheet(marker: marker, distanceMeters: distanceMeters),
  );
}

class _MarkerDetailSheet extends StatelessWidget {
  const _MarkerDetailSheet({required this.marker, this.distanceMeters});

  final TrackMarker marker;
  final double? distanceMeters;

  void _openPhoto(BuildContext context, int index) {
    AppHaptics.light();
    Navigator.of(context).push(
      CupertinoPageRoute(
        builder: (_) => _GalleryPage(images: marker.photos, initial: index),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final note = _markerNote(marker);
    final photos = marker.photos;
    final maxH = MediaQuery.sizeOf(context).height * 0.78;
    final bottom = MediaQuery.paddingOf(context).bottom;
    final kind = markerKindOf(marker);
    final kindColor = _markerKindColor(kind);
    final meta = <String>[
      markerKindLabel(kind),
      if (distanceMeters != null)
        '距起点 ${formatNearbyDistance(distanceMeters! / 1000)}',
      if (marker.ele != null && marker.ele!.isFinite)
        '海拔 ${marker.ele!.round()} m',
    ];
    final name = marker.name.trim().isEmpty ? '标注点' : marker.name.trim();
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxH),
      child: Container(
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: const BorderRadius.vertical(
            top: Radius.circular(AppRadius.card),
          ),
        ),
        padding: EdgeInsets.fromLTRB(18, 10, 18, 16 + bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 38,
              height: 4,
              decoration: BoxDecoration(
                color: AppColors.line,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 14),
            Flexible(
              child: SingleChildScrollView(
                physics: const BouncingScrollPhysics(),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            color: kindColor.withValues(alpha: 0.12),
                            shape: BoxShape.circle,
                          ),
                          child: Center(
                            child: Icon(
                              _markerKindIcon(kind),
                              size: 18,
                              color: kindColor,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                name,
                                style: AppText.headline.copyWith(
                                  color: AppColors.ink,
                                ),
                              ),
                              if (meta.isNotEmpty) ...[
                                const SizedBox(height: 3),
                                Text(
                                  meta.join(' · '),
                                  style: AppText.bodySmall.copyWith(
                                    color: AppColors.inkSub,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        AppPressable(
                          onTap: () => Navigator.of(context).maybePop(),
                          borderRadius: BorderRadius.circular(16),
                          pressedScale: 0.9,
                          haptic: false,
                          child: const SizedBox(
                            width: 32,
                            height: 32,
                            child: Center(
                              child: Icon(
                                AppIcons.close,
                                size: 19,
                                color: AppColors.inkTertiary,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (note != null) ...[
                      const SizedBox(height: 12),
                      Text(
                        note,
                        style: AppText.body.copyWith(color: AppColors.inkSub),
                      ),
                    ],
                    if (photos.isNotEmpty) ...[
                      const SizedBox(height: 14),
                      if (photos.length == 1)
                        _MarkerPhoto(
                          url: photos.first,
                          width: double.infinity,
                          height: 200,
                          onTap: () => _openPhoto(context, 0),
                        )
                      else
                        SizedBox(
                          height: 118,
                          child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            padding: EdgeInsets.zero,
                            physics: const BouncingScrollPhysics(),
                            itemCount: photos.length,
                            separatorBuilder: (_, __) =>
                                const SizedBox(width: 10),
                            itemBuilder: (_, i) => _MarkerPhoto(
                              url: photos[i],
                              width: 166,
                              height: 118,
                              onTap: () => _openPhoto(context, i),
                            ),
                          ),
                        ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MarkerPhoto extends StatelessWidget {
  const _MarkerPhoto({
    required this.url,
    required this.width,
    required this.height,
    required this.onTap,
  });

  final String url;
  final double width;
  final double height;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    const fallback = Center(
      child: Icon(AppIcons.landscape, size: 28, color: AppColors.mossSoft),
    );
    return AppPressable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      pressedScale: 0.97,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Container(
          width: width,
          height: height,
          color: AppColors.surfaceAlt,
          child: Image(
            image: PhotoImageProvider(url, decodeWidth: 640),
            fit: BoxFit.cover,
            frameBuilder: (c, child, frame, wasSynchronouslyLoaded) {
              if (wasSynchronouslyLoaded) return child;
              if (frame == null) return fallback;
              return FadeInScale(
                duration: AppMotion.normal,
                beginScale: 1.0,
                child: child,
              );
            },
            loadingBuilder: (c, child, progress) => progress == null
                ? child
                : const Center(child: AlpineLoader(size: 22)),
            errorBuilder: (_, __, ___) => fallback,
          ),
        ),
      ),
    );
  }
}

class _DeparturePlanCard extends StatefulWidget {
  const _DeparturePlanCard({
    required this.points,
    required this.days,
    this.fetchedAt,
  });

  final List<TrackPoint> points;
  final List<DayWeather> days;
  final DateTime? fetchedAt;

  @override
  State<_DeparturePlanCard> createState() => _DeparturePlanCardState();
}

class _DeparturePlanCardState extends State<_DeparturePlanCard> {
  static const int _safetyMarginMinutes = 30;

  late DateTime _selectedDate;
  late int _departMinutes;
  List<HikeMilestone>? _milestones;
  ({DateTime sunrise, DateTime sunset})? _sun;
  List<TrackPoint>? _computedPoints;
  DateTime? _computedDate;
  double? _computedSpeed;

  @override
  void initState() {
    super.initState();
    final plan = defaultPlanDeparture(
      points: widget.points,
      speedKmh: PaceSettings.speedKmh,
    );
    _selectedDate = plan.day;
    _departMinutes = plan.minutes;
    PaceSettings.pace.addListener(_onPaceChanged);
  }

  @override
  void dispose() {
    PaceSettings.pace.removeListener(_onPaceChanged);
    super.dispose();
  }

  void _onPaceChanged() {
    if (mounted) setState(() {});
  }

  void _ensureComputed(DateTime today) {
    if (_selectedDate.isBefore(today)) _selectedDate = today;
    final speed = PaceSettings.speedKmh;
    if (identical(_computedPoints, widget.points) &&
        _computedDate == _selectedDate &&
        _computedSpeed == speed) {
      return;
    }
    _computedPoints = widget.points;
    _computedDate = _selectedDate;
    _computedSpeed = speed;
    _milestones = hikeMilestones(widget.points, speedKmh: speed);
    final end = widget.points.isEmpty ? null : widget.points.last;
    _sun = end == null
        ? null
        : sunTimes(day: _selectedDate, lat: end.lat, lng: end.lng);
  }

  static String _hm(DateTime t) => '${two(t.hour)}:${two(t.minute)}';

  Future<void> _pickTime() async {
    var temp = _departMinutes;
    final picked = await showCupertinoModalPopup<int>(
      context: context,
      builder: (ctx) => _PlanPickerSheet(
        title: '选择出发时刻',
        onCancel: () => Navigator.of(ctx).pop(),
        onDone: () => Navigator.of(ctx).pop(temp),
        child: CupertinoDatePicker(
          mode: CupertinoDatePickerMode.time,
          use24hFormat: true,
          minuteInterval: 5,
          initialDateTime: DateTime(2000, 1, 1, temp ~/ 60, temp % 60),
          onDateTimeChanged: (t) => temp = t.hour * 60 + t.minute,
        ),
      ),
    );
    if (picked != null && mounted) {
      AppHaptics.selection();
      setState(() => _departMinutes = picked);
    }
  }

  Widget? _buildPlanRow(DateTime now, DateTime today) {
    final milestones = _milestones ?? const <HikeMilestone>[];
    if (widget.points.length < 2 || milestones.isEmpty) return null;
    final departure = _selectedDate.add(Duration(minutes: _departMinutes));
    final total = milestones.last;
    final arrival = departure.add(Duration(minutes: total.elapsedMinutes));
    final sunset = _sun?.sunset;
    final latest = sunset?.subtract(
      Duration(minutes: _safetyMarginMinutes + total.elapsedMinutes),
    );
    final noWindow = latest != null && latest.isBefore(_selectedDate);
    final latestPast =
        latest != null && _selectedDate == today && !latest.isAfter(now);
    final margin = sunset?.difference(arrival);
    final unsafe =
        margin != null &&
        margin < const Duration(minutes: _safetyMarginMinutes);
    final tomorrow = _selectedDate.difference(today).inDays >= 1;
    final latestValue = sunset == null
        ? '--'
        : noWindow
        ? '走不完'
        : _hm(latest!);
    final latestWarn = latestPast || noWindow;
    final latestLabel = latestPast ? '最晚已过' : '最晚出发';
    return Row(
      children: [
        Expanded(
          child: _PlanTimeCell(
            label: tomorrow ? '明天出发' : '出发',
            value: _hm(departure),
            color: AppColors.forest,
            trailing: const Icon(
              AppIcons.expandMore,
              size: 16,
              color: AppColors.forest,
            ),
            onTap: _pickTime,
            semanticLabel: '选择出发时刻，当前 ${_hm(departure)}',
          ),
        ),
        Expanded(
          child: _PlanTimeCell(
            label: '到达',
            value: _hm(arrival),
            color: unsafe ? AppColors.offRoute : AppColors.ink,
          ),
        ),
        Expanded(
          child: _PlanTimeCell(
            label: latestLabel,
            value: latestValue,
            color: latestWarn
                ? AppColors.offRoute
                : (sunset == null ? AppColors.inkTertiary : AppColors.ink),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    _ensureComputed(today);
    final planRow = _buildPlanRow(now, today);
    final hasWeather = widget.days.isNotEmpty;
    if (planRow == null && !hasWeather) return const SizedBox.shrink();
    final sunset = planRow == null ? null : _sun?.sunset;
    return GlassCard(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  planRow == null ? '起点天气' : '出发计划',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.headline,
                ),
              ),
              if (planRow != null) ...[
                const SizedBox(width: 8),
                Text(
                  sunset == null ? '暂无日落' : '日落 ${_hm(sunset)}',
                  style: AppText.bodySmall.copyWith(
                    color: AppColors.inkTertiary,
                  ),
                ),
              ],
            ],
          ),
          if (planRow != null) ...[const SizedBox(height: 14), planRow],
          if (hasWeather) ...[
            SizedBox(height: planRow == null ? 10 : 14),
            if (planRow != null) ...[
              Container(
                height: 0.5,
                color: AppColors.forest.withValues(alpha: 0.10),
              ),
              const SizedBox(height: 12),
            ],
            _DepartureWeatherBlock(
              days: widget.days,
              fetchedAt: widget.fetchedAt,
              showLabel: planRow != null,
            ),
          ],
        ],
      ),
    );
  }
}

class _PlanTimeCell extends StatelessWidget {
  const _PlanTimeCell({
    required this.label,
    required this.value,
    required this.color,
    this.trailing,
    this.onTap,
    this.semanticLabel,
  });

  final String label;
  final String value;
  final Color color;
  final Widget? trailing;
  final VoidCallback? onTap;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final content = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            maxLines: 1,
            style: AppText.bodySmall.copyWith(color: AppColors.inkTertiary),
          ),
          const SizedBox(height: 5),
          Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Text(
                value,
                maxLines: 1,
                style: AppText.metricMid.copyWith(
                  fontSize: 20,
                  color: color,
                  height: 1.15,
                ),
              ),
              if (trailing != null) ...[const SizedBox(width: 1), trailing!],
            ],
          ),
        ],
      ),
    );
    if (onTap == null) return content;
    return AppPressable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.control),
      pressedScale: 0.96,
      semanticLabel: semanticLabel,
      child: content,
    );
  }
}

class _PlanPickerSheet extends StatelessWidget {
  const _PlanPickerSheet({
    required this.title,
    required this.child,
    required this.onCancel,
    required this.onDone,
  });

  final String title;
  final Widget child;
  final VoidCallback onCancel;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    return Container(
      height: 316 + bottom,
      decoration: const BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(AppRadius.card),
        ),
      ),
      padding: EdgeInsets.only(bottom: bottom),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
            child: Row(
              children: [
                AppPressable(
                  onTap: onCancel,
                  borderRadius: BorderRadius.circular(AppRadius.control),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    child: Text(
                      '取消',
                      style: AppText.label.copyWith(color: AppColors.inkSub),
                    ),
                  ),
                ),
                Expanded(
                  child: Text(
                    title,
                    textAlign: TextAlign.center,
                    style: AppText.headline,
                  ),
                ),
                AppPressable(
                  onTap: onDone,
                  borderRadius: BorderRadius.circular(AppRadius.control),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    child: Text(
                      '完成',
                      style: AppText.label.copyWith(
                        color: AppColors.forest,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Expanded(child: child),
        ],
      ),
    );
  }
}
