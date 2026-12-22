part of '../track_detail_page.dart';

/// 轨迹详情页右下悬浮入口：单个圆形按钮，点开操作面板。
class _DetailActionButton extends StatelessWidget {
  const _DetailActionButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return AppPressable(
      onTap: onTap,
      semanticLabel: '轨迹操作',
      borderRadius: BorderRadius.circular(AppRadius.pill),
      pressedScale: 0.94,
      child: Container(
        width: 50,
        height: 50,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: AppColors.forest,
          shape: BoxShape.circle,
          border: Border.all(
            color: AppColors.snow.withValues(alpha: 0.55),
            width: 1.2,
          ),
          boxShadow: AppShadows.soft,
        ),
        child: const Icon(AppIcons.more, size: 24, color: AppColors.snow),
      ),
    );
  }
}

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
                const Text('轨迹操作', style: AppText.headline),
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
                  subtitle: reversed ? '从反向后的起点开始导航' : '从起点开始导航',
                  onTap: onNavigate,
                ),
                const Divider(
                  height: 0.5,
                  thickness: 0.5,
                  indent: 60,
                  endIndent: 10,
                  color: AppColors.lineSoft,
                ),
                _DetailActionRow(
                  icon: AppIcons.reverse,
                  title: reversed ? '恢复正向轨迹' : '反向轨迹',
                  subtitle: reversed ? '当前按反向显示，点按切回正向' : '起终点互换，从终点出发',
                  highlight: reversed,
                  onTap: onReverse,
                ),
                const Divider(
                  height: 0.5,
                  thickness: 0.5,
                  indent: 60,
                  endIndent: 10,
                  color: AppColors.lineSoft,
                ),
                _DetailActionRow(
                  icon: AppIcons.exportGpx,
                  title: '导出 GPX',
                  subtitle: reversed ? '按反向顺序保存到手机' : '保存到手机下载目录',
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
    required this.subtitle,
    required this.onTap,
    this.iconAngle = 0,
    this.highlight = false,
  });

  final IconData icon;
  final String title;
  final String subtitle;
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
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: highlight ? AppColors.sunriseSoft : AppColors.surfaceAlt,
                shape: BoxShape.circle,
              ),
              child: iconAngle == 0
                  ? glyph
                  : Transform.rotate(angle: iconAngle, child: glyph),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: AppText.headline.copyWith(
                      color: highlight ? AppColors.sunriseInk : AppColors.ink,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: AppText.caption.copyWith(color: AppColors.inkSub),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            const Icon(
              AppIcons.chevronRight,
              size: 18,
              color: AppColors.moss,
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
            Text(
              label,
              style: AppText.headline.copyWith(color: AppColors.snow),
            ),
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
    return SectionCard(
      padding: const EdgeInsets.fromLTRB(16, 15, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text('照片', style: AppText.headline),
              const Spacer(),
              Text('${images.length} 张', style: AppText.caption),
            ],
          ),
          const SizedBox(height: 12),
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
                        if (!motionAllowed(c)) return child;
                        return TweenAnimationBuilder<double>(
                          tween: Tween(begin: 0, end: 1),
                          duration: AppMotion.normal,
                          curve: AppMotion.easeOut,
                          builder: (_, t, ch) => Opacity(
                            opacity: t.clamp(0.0, 1.0),
                            child: Transform.scale(
                              scale: 0.96 + 0.04 * t,
                              child: ch,
                            ),
                          ),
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

/// 未来一周天气卡片：7 天等宽列，每行固定高度严格对齐。
class _WeatherCard extends StatelessWidget {
  const _WeatherCard({required this.days});

  final List<DayWeather> days;

  @override
  Widget build(BuildContext context) {
    final show = days.take(7).toList();
    return SectionCard(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: Row(
              children: [
                Text('起点天气', style: AppText.headline),
                const Spacer(),
                const Text('未来 7 天', style: AppText.caption),
              ],
            ),
          ),
          const SizedBox(height: 8),
          const Divider(height: 0.5, thickness: 0.5, color: AppColors.line),
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var i = 0; i < show.length; i++) ...[
                if (i > 0)
                  Container(
                    width: 0.5,
                    height: 88,
                    color: AppColors.line.withValues(alpha: 0.6),
                  ),
                Expanded(child: _WeatherDay(d: show[i])),
              ],
            ],
          ),
        ],
      ),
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
            style: AppText.headline.copyWith(color: AppColors.ink),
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
          height: lineH(11, 1.3),
          child: d.precipProb >= 30
              ? Text(
                  '${d.precipProb}%',
                  style: AppText.caption.copyWith(color: AppColors.blue),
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

/// 轨迹关键数据：距离为主视觉，旁边标环线；右侧作者与下载量，发布日期降为小字；
/// 下方爬升 / 最高海拔 / 用时 / 难度并列。
class _KeyFactsCard extends StatelessWidget {
  const _KeyFactsCard({
    required this.detail,
    required this.publishDate,
    this.meta,
    this.author,
    this.downloads,
    this.isLoop = false,
    this.compact = false,
  });

  final TrackDetail detail;
  final NativeTrackMeta? meta;
  final String? publishDate;
  final String? author;
  final int? downloads;
  final bool isLoop;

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

  @override
  Widget build(BuildContext context) {
    String? recordDate = (meta?.recordDate ?? '').trim();
    if (recordDate.isEmpty) recordDate = null;
    if (recordDate == null && detail.startTimeMs != null) {
      final dt = DateTime.fromMillisecondsSinceEpoch(detail.startTimeMs!);
      recordDate =
          '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
    }
    final pubDate = (publishDate ?? '').trim();
    final dateText = recordDate != null
        ? '记录于 $recordDate'
        : (pubDate.isNotEmpty ? '$pubDate 发布' : null);
    final grade = _gradeOf(detail, meta);

    final displayKm = detail.displayDistanceKm;
    if (compact) {
      final distDecimals = displayKm >= 10 ? 1 : 2;
      final maxEle = (meta?.maxEle ?? detail.maxEle) == null
          ? '--'
          : '${(meta?.maxEle ?? detail.maxEle)!.round()} m';
      return Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppRadius.card),
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          children: [
            const Positioned.fill(
              child: CustomPaint(
                painter: AlpineScenePainter(
                  showTrail: true,
                  trailOpacity: 0.24,
                  trailWidth: 1.8,
                  showContours: true,
                  // 右侧留给作者/下载量/发布日期，不放太阳避免文字压在亮色圆盘上
                  showSun: false,
                  ridges: 2,
                  denseRidges: true,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
              child: Row(
                children: [
                  Text(
                    '${displayKm.toStringAsFixed(distDecimals)} km',
                    style: AppText.metricMid.copyWith(color: AppColors.snow),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      '爬升 ${(meta?.climbMeters ?? detail.ascentMeters).round()} m · 最高 $maxEle · ${formatDuration(detail.duration)}'
                      '${grade == null ? '' : ' · ${grade.label} ${grade.value}'}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.label.copyWith(color: AppColors.mossSoft),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    final facts = <(String, Widget)>[
      (
        '累计爬升',
        CountUpText(
          value: meta?.climbMeters ?? detail.ascentMeters,
          format: (v) => '${v.round()} m',
          style: _factValueStyle,
        ),
      ),
      (
        '最高海拔',
        (meta?.maxEle ?? detail.maxEle) == null
            ? Text('--', style: _factValueStyle)
            : CountUpText(
                value: (meta?.maxEle ?? detail.maxEle)!,
                format: (v) => '${v.round()} m',
                style: _factValueStyle,
              ),
      ),
      (
        '用时',
        detail.duration == null
            ? Text(_compactDuration(detail.duration), style: _factValueStyle)
            : CountUpText(
                value: detail.duration!.inSeconds.toDouble(),
                format: (v) => _compactDuration(Duration(seconds: v.round())),
                style: _factValueStyle,
              ),
      ),
      if (grade != null)
        (grade.label, Text(grade.value, style: _factValueStyle)),
    ];

    final distDecimals = displayKm >= 10 ? 1 : 2;
    final hasAuthor = author != null && author!.trim().isNotEmpty;
    final rightInfo = <Widget>[
      if (hasAuthor)
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 132),
          child: Text(
            author!.trim(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppText.headline.copyWith(
              color: AppColors.snow,
              height: 1.2,
            ),
          ),
        ),
      if (downloads != null)
        Text(
          '${formatCount(downloads)} 人下载',
          style: AppText.bodySmall.copyWith(
            color: AppColors.mossSoft,
            height: 1.2,
          ),
        ),
      if (dateText != null)
        Text(
          dateText,
          style: AppText.caption.copyWith(
            color: AppColors.mossSoft.withValues(alpha: 0.85),
            height: 1.2,
          ),
        ),
    ];
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadius.card),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          const Positioned.fill(
            child: CustomPaint(
              painter: AlpineScenePainter(
                showTrail: true,
                trailOpacity: 0.24,
                trailWidth: 1.8,
                showContours: true,
                showSun: false,
                ridges: 2,
                denseRidges: true,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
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
                          style: AppText.metricHero.copyWith(
                            color: AppColors.snow,
                          ),
                        ),
                        const SizedBox(width: 5),
                        Text(
                          'km',
                          style: AppText.headline.copyWith(
                            color: AppColors.mossSoft,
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
                            color: Colors.white.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.38),
                              width: 0.8,
                            ),
                          ),
                          child: Text(
                            '环线',
                            style: AppText.captionStrong.copyWith(
                              color: AppColors.snow,
                              height: 1.2,
                            ),
                          ),
                        ),
                      ),
                    ],
                    const Spacer(),
                    if (rightInfo.isNotEmpty)
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (var i = 0; i < rightInfo.length; i++) ...[
                            if (i > 0) const SizedBox(height: 3),
                            rightInfo[i],
                          ],
                        ],
                      ),
                  ],
                ),
                const SizedBox(height: 15),
                Divider(
                  height: 0.5,
                  thickness: 0.5,
                  color: Colors.white.withValues(alpha: 0.16),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    for (var i = 0; i < facts.length; i++) ...[
                      if (i > 0)
                        Container(
                          width: 0.5,
                          height: 32,
                          color: Colors.white.withValues(alpha: 0.16),
                        ),
                      Expanded(
                        child: _FactCell(
                          label: facts[i].$1,
                          value: facts[i].$2,
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

TextStyle get _factValueStyle =>
    AppText.metricMid.copyWith(color: AppColors.snow);

class _FactCell extends StatelessWidget {
  const _FactCell({required this.label, required this.value});

  final String label;
  final Widget value;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        FittedBox(fit: BoxFit.scaleDown, child: value),
        const SizedBox(height: 4),
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppText.bodySmall.copyWith(color: AppColors.mossSoft),
        ),
      ],
    );
  }
}

/// 轨迹补充数据：下降 / 最低海拔 / 平均速度 / 点数 / 标注点 / 互动数据。
class _TrackDataCard extends StatelessWidget {
  const _TrackDataCard({required this.detail, this.meta, this.onMarkersTap});

  final TrackDetail detail;
  final NativeTrackMeta? meta;
  final VoidCallback? onMarkersTap;

  @override
  Widget build(BuildContext context) {
    final m = meta;
    final durationSeconds = m?.durationSeconds ?? detail.duration?.inSeconds;
    double? avgSpeed = m?.avgSpeedKmh;
    if (avgSpeed == null && durationSeconds != null && durationSeconds > 0) {
      avgSpeed = detail.displayDistanceKm / (durationSeconds / 3600);
    }
    final cells = <_DataCellData>[];
    void add(
      IconData icon,
      String label,
      String? value, {
      VoidCallback? onTap,
    }) {
      if (value == null || value.isEmpty) return;
      cells.add(
        _DataCellData(icon: icon, label: label, value: value, onTap: onTap),
      );
    }

    final descent =
        m?.descentMeters ??
        (detail.descentMeters > 0 ? detail.descentMeters : null);
    final minEle = m?.minEle ?? detail.minEle;
    final points =
        m?.pointCount ?? (detail.pointCount > 0 ? detail.pointCount : null);
    final nativeMarkers = m?.markPointCount ?? 0;
    final kmlMarkers = detail.markersLoaded ? detail.markers.length : 0;
    final markers = nativeMarkers > 0
        ? nativeMarkers
        : (kmlMarkers > 0 ? kmlMarkers : null);
    String? positiveCount(int? n) => n != null && n > 0 ? formatCount(n) : null;
    add(
      AppIcons.descent,
      '累计下降',
      descent == null ? null : formatMeters(descent),
    );
    add(
      AppIcons.minElevation,
      '最低海拔',
      minEle == null ? null : formatMeters(minEle),
    );
    add(
      AppIcons.speed,
      '平均速度',
      avgSpeed == null ? null : '${avgSpeed.toStringAsFixed(1)} km/h',
    );
    add(AppIcons.trackPoints, '轨迹点', points == null ? null : '$points');
    add(
      AppIcons.marker,
      '标注点',
      markers == null ? null : '$markers',
      onTap: onMarkersTap != null && detail.markers.isNotEmpty
          ? onMarkersTap
          : null,
    );
    add(AppIcons.collect, '收藏', positiveCount(m?.collects));
    add(AppIcons.like, '点赞', positiveCount(m?.likes));
    add(AppIcons.comment, '评论', positiveCount(m?.comments));
    if (cells.isEmpty) return const SizedBox.shrink();

    final rows = <List<_DataCellData>>[];
    for (var i = 0; i < cells.length; i += 4) {
      rows.add(cells.sublist(i, math.min(i + 4, cells.length)));
    }
    return SectionCard(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 15),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: const [Text('轨迹数据', style: AppText.headline)],
          ),
          const SizedBox(height: 13),
          for (var r = 0; r < rows.length; r++) ...[
            if (r > 0) ...[
              const SizedBox(height: 12),
              const Divider(
                height: 0.5,
                thickness: 0.5,
                color: AppColors.lineSoft,
              ),
              const SizedBox(height: 12),
            ],
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var c = 0; c < 4; c++)
                  Expanded(
                    child: c < rows[r].length
                        ? _DataCell(data: rows[r][c])
                        : const SizedBox.shrink(),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _DataCellData {
  const _DataCellData({
    required this.icon,
    required this.label,
    required this.value,
    this.onTap,
  });

  final IconData icon;
  final String label;
  final String value;
  final VoidCallback? onTap;
}

class _DataCell extends StatelessWidget {
  const _DataCell({required this.data});

  final _DataCellData data;

  @override
  Widget build(BuildContext context) {
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(data.icon, size: 12, color: AppColors.moss),
            const SizedBox(width: 3),
            Flexible(
              child: Text(
                data.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppText.caption.copyWith(color: AppColors.inkSub),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        if (data.onTap == null)
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              data.value,
              maxLines: 1,
              style: AppText.metricMid.copyWith(color: AppColors.ink),
            ),
          )
        else
          Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    data.value,
                    maxLines: 1,
                    style: AppText.metricMid.copyWith(color: AppColors.ink),
                  ),
                ),
              ),
              const SizedBox(width: 3),
              const Icon(
                AppIcons.chevronRight,
                size: 17,
                color: AppColors.moss,
              ),
            ],
          ),
      ],
    );
    if (data.onTap == null) return content;
    return AppPressable(
      onTap: data.onTap!,
      borderRadius: BorderRadius.circular(8),
      pressedScale: 0.96,
      child: content,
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

  static String? _months(String? raw) {
    final s = (raw ?? '').trim();
    if (s.isEmpty) return null;
    final tokens = [
      for (final p in s.split(RegExp(r'[,，、\s]+')))
        if (p.trim().isNotEmpty) p.trim(),
    ];
    if (tokens.isEmpty) return null;
    final months = tokens
        .map(int.tryParse)
        .whereType<int>()
        .where((m) => m >= 1 && m <= 12)
        .toSet();
    if (months.length == 12) return '全年';
    return '${tokens.join('、')} 月';
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.meta;
    final rawStart = (m.startPoint ?? '').trim();
    final rawEnd = (m.endPoint ?? '').trim();
    final start = widget.reversed ? rawEnd : rawStart;
    final end = widget.reversed ? rawStart : rawEnd;
    final hasRouteInfo = [
      m.startPoint,
      m.endPoint,
      m.roadTypeName,
      m.viewTypeName,
      m.riskName,
      _months(m.suitableMonth),
      m.completedCount == null ? null : '${m.completedCount}',
    ].any((v) => v != null && v.trim().isNotEmpty);
    final desc = (m.description ?? '').trim();
    final tags = m.tags.take(8).toList();
    if (!hasRouteInfo && desc.isEmpty && tags.isEmpty)
      return const SizedBox.shrink();

    final rows = <(String, String)>[
      if (start.isNotEmpty && end.isNotEmpty)
        if (start == end)
          ('起终点', widget.isLoop ? '$start · 环线' : start)
        else
          ('起终点', '$start → $end')
      else if (start.isNotEmpty)
        ('起点', start)
      else if (end.isNotEmpty)
        ('终点', end),
      if ((m.roadTypeName ?? '').trim().isNotEmpty)
        ('路况', m.roadTypeName!.trim()),
      if ((m.viewTypeName ?? '').trim().isNotEmpty)
        ('视野', m.viewTypeName!.trim()),
      if ((m.riskName ?? '').trim().isNotEmpty) ('风险', m.riskName!.trim()),
      if (_months(m.suitableMonth) != null) ('适宜月份', _months(m.suitableMonth)!),
      if (m.completedCount != null && m.completedCount! > 0)
        ('已走过', '${formatCount(m.completedCount)} 人'),
    ];
    final needToggle = desc.length > 140;

    return SectionCard(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 15),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(hasRouteInfo ? '线路信息' : '轨迹说明', style: AppText.headline),
          if (tags.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final t in tags)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.surfaceAlt,
                      borderRadius: BorderRadius.circular(AppRadius.pill),
                      border: Border.all(color: AppColors.lineSoft, width: 0.5),
                    ),
                    child: Text(
                      t,
                      style: AppText.captionStrong.copyWith(
                        color: AppColors.forest,
                      ),
                    ),
                  ),
              ],
            ),
          ],
          if (rows.isNotEmpty) ...[
            const SizedBox(height: 12),
            for (var i = 0; i < rows.length; i++) ...[
              if (i > 0)
                const Divider(
                  height: 0.5,
                  thickness: 0.5,
                  color: AppColors.lineSoft,
                ),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 7),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 64,
                      child: Text(
                        rows[i].$1,
                        style: AppText.bodySmall.copyWith(
                          color: AppColors.inkTertiary,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        rows[i].$2,
                        style: AppText.bodySmall.copyWith(color: AppColors.ink),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
          if (desc.isNotEmpty) ...[
            if (rows.isNotEmpty || tags.isNotEmpty) ...[
              const SizedBox(height: 6),
              const Divider(
                height: 0.5,
                thickness: 0.5,
                color: AppColors.lineSoft,
              ),
              const SizedBox(height: 10),
            ] else
              const SizedBox(height: 10),
            Text(
              desc,
              maxLines: _expanded || !needToggle ? null : 5,
              overflow: _expanded || !needToggle
                  ? TextOverflow.visible
                  : TextOverflow.ellipsis,
              style: AppText.body.copyWith(color: AppColors.inkSub),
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
    final meta = <String>[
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
                          decoration: const BoxDecoration(
                            color: AppColors.sunriseSoft,
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            AppIcons.marker,
                            size: 18,
                            color: AppColors.sunriseInk,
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
                                  style: AppText.caption.copyWith(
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
              if (!motionAllowed(c)) return child;
              return TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: 1),
                duration: AppMotion.normal,
                curve: AppMotion.easeOut,
                builder: (_, t, ch) =>
                    Opacity(opacity: t.clamp(0.0, 1.0), child: ch),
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

class _MarkerListItem {
  const _MarkerListItem({
    required this.index,
    required this.marker,
    required this.distanceMeters,
  });

  final int index;
  final TrackMarker marker;
  final double? distanceMeters;
}

class _MarkersListSheet extends StatelessWidget {
  const _MarkersListSheet({required this.items, required this.onPick});

  final List<_MarkerListItem> items;
  final ValueChanged<int> onPick;

  @override
  Widget build(BuildContext context) {
    final height = MediaQuery.sizeOf(context).height * 0.72;
    final bottom = MediaQuery.paddingOf(context).bottom;
    return Container(
      height: height,
      decoration: const BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(AppRadius.card),
        ),
      ),
      padding: EdgeInsets.only(bottom: bottom),
      child: Column(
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
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                const Text('沿途标注', style: AppText.headline),
                const Spacer(),
                Text('${items.length} 个', style: AppText.caption),
              ],
            ),
          ),
          Expanded(
            child: ListView.separated(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
              physics: const BouncingScrollPhysics(),
              itemCount: items.length,
              separatorBuilder: (_, __) => const Divider(
                height: 0.5,
                thickness: 0.5,
                indent: 58,
                endIndent: 10,
                color: AppColors.lineSoft,
              ),
              itemBuilder: (_, i) {
                final item = items[i];
                final name = item.marker.name.trim().isEmpty
                    ? '标注点'
                    : item.marker.name.trim();
                final meta = <String>[
                  if (item.distanceMeters != null)
                    '距起点 ${formatNearbyDistance(item.distanceMeters! / 1000)}',
                  if (item.marker.ele != null && item.marker.ele!.isFinite)
                    '海拔 ${item.marker.ele!.round()} m',
                  if (item.marker.photos.isNotEmpty)
                    '${item.marker.photos.length} 张照片',
                ];
                return AppPressable(
                  onTap: () => onPick(item.index),
                  borderRadius: BorderRadius.circular(AppRadius.control),
                  pressedScale: 0.99,
                  haptic: false,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 11,
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 28,
                          height: 28,
                          alignment: Alignment.center,
                          decoration: const BoxDecoration(
                            color: AppColors.surfaceAlt,
                            shape: BoxShape.circle,
                          ),
                          child: Text(
                            '${i + 1}',
                            style: AppText.captionStrong.copyWith(
                              color: AppColors.forest,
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
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppText.body.copyWith(
                                  color: AppColors.ink,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              if (meta.isNotEmpty) ...[
                                const SizedBox(height: 2),
                                Text(
                                  meta.join(' · '),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppText.caption.copyWith(
                                    color: AppColors.inkSub,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(width: 6),
                        const Icon(
                          AppIcons.chevronRight,
                          size: 18,
                          color: AppColors.moss,
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// 线路路评（只读）。
class _RouteCommentsCard extends StatelessWidget {
  const _RouteCommentsCard({
    required this.comments,
    required this.hasMore,
    required this.loadingMore,
    this.onMore,
  });

  final List<RouteComment> comments;
  final bool hasMore;
  final bool loadingMore;
  final VoidCallback? onMore;

  @override
  Widget build(BuildContext context) {
    return SectionCard(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('路评', style: AppText.headline),
          for (var i = 0; i < comments.length; i++) ...[
            if (i > 0)
              const Divider(
                height: 0.5,
                thickness: 0.5,
                color: AppColors.lineSoft,
              ),
            _RouteCommentRow(comment: comments[i]),
          ],
          if (onMore != null || loadingMore)
            Center(
              child: TextButton(
                onPressed: loadingMore ? null : onMore,
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  minimumSize: const Size(0, 36),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: loadingMore
                    ? const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          AlpineLoader(size: 14),
                          SizedBox(width: 6),
                          Text('加载中', style: AppText.caption),
                        ],
                      )
                    : Text(
                        hasMore ? '查看更多路评' : '已显示全部',
                        style: AppText.label.copyWith(color: AppColors.forest),
                      ),
              ),
            ),
        ],
      ),
    );
  }
}

class _RouteCommentRow extends StatelessWidget {
  const _RouteCommentRow({required this.comment});

  final RouteComment comment;

  @override
  Widget build(BuildContext context) {
    final author = comment.author.trim().isEmpty ? '山友' : comment.author.trim();
    final initial = author.characters.first;
    final date = (comment.date ?? '').trim();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 26,
                height: 26,
                alignment: Alignment.center,
                decoration: const BoxDecoration(
                  color: AppColors.surfaceAlt,
                  shape: BoxShape.circle,
                ),
                child: Text(
                  initial,
                  style: AppText.captionStrong.copyWith(
                    color: AppColors.forest,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  author,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.label.copyWith(color: AppColors.ink),
                ),
              ),
              if (comment.recommend == 1) ...[
                const SizedBox(width: 6),
                const _CommentBadge(
                  label: '推荐',
                  background: AppColors.sunriseSoft,
                  foreground: AppColors.sunriseInk,
                ),
              ],
              if (comment.completed) ...[
                const SizedBox(width: 6),
                const _CommentBadge(
                  label: '已走完',
                  background: AppArt.mist,
                  foreground: AppColors.forest,
                ),
              ],
            ],
          ),
          const SizedBox(height: 6),
          Text(
            comment.content,
            style: AppText.body.copyWith(color: AppColors.inkSub, height: 1.45),
          ),
          if (date.isNotEmpty) ...[
            const SizedBox(height: 5),
            Text(
              date,
              style: AppText.caption.copyWith(color: AppColors.inkTertiary),
            ),
          ],
        ],
      ),
    );
  }
}

class _CommentBadge extends StatelessWidget {
  const _CommentBadge({
    required this.label,
    required this.background,
    required this.foreground,
  });

  final String label;
  final Color background;
  final Color foreground;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(AppRadius.pill),
      ),
      child: Text(
        label,
        style: AppText.captionStrong.copyWith(color: foreground, height: 1.2),
      ),
    );
  }
}
