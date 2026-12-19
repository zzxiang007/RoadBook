part of '../track_detail_page.dart';

/// 轨迹详情页右下悬浮工具：两个同样的白底圆钮（导航到起点 / 导出 GPX），
/// 横向排列降低占位高度，给底部留出更多内容空间。
/// 不用实底区分主次，避免看起来像被选中；长按有 Tooltip、读屏有语义标签。
class _DetailActions extends StatelessWidget {
  const _DetailActions({
    required this.onNavigate,
    required this.onExport,
  });

  final VoidCallback onNavigate;
  final VoidCallback onExport;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _ActionButton(
          icon: AppIcons.navigation,
          // 箭头顺时针倾斜 45° 指向右上，避免竖直箭头被看成「返回顶部」
          iconAngle: math.pi / 4,
          label: '导航到起点',
          onTap: onNavigate,
        ),
        const SizedBox(width: 10),
        _ActionButton(
          icon: AppIcons.exportGpx,
          label: '导出 GPX',
          onTap: onExport,
        ),
      ],
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.icon,
    required this.label,
    this.iconAngle = 0,
    this.onTap,
  });

  final IconData icon;
  final String label;
  final double iconAngle;
  final VoidCallback? onTap;

  static const double _size = 52;

  @override
  Widget build(BuildContext context) {
    final disabled = onTap == null;
    final Color bg;
    final Color fg;
    final Color border;
    if (disabled) {
      bg = AppColors.surfaceAlt;
      fg = AppColors.textTertiary;
      border = AppColors.line;
    } else {
      bg = AppColors.surface;
      fg = AppColors.forest;
      border = AppColors.forest.withValues(alpha: 0.30);
    }
    final glyph = Icon(icon, size: 25, color: fg);
    final btn = AppPressable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(_size / 2),
      pressedScale: 0.94,
      semanticLabel: label,
      child: Container(
        width: _size,
        height: _size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: bg,
          shape: BoxShape.circle,
          border: Border.all(color: border, width: 1),
          boxShadow: disabled ? null : AppShadows.floating,
        ),
        child: iconAngle == 0 ? glyph : Transform.rotate(angle: iconAngle, child: glyph),
      ),
    );
    return Tooltip(message: label, child: btn);
  }
}

/// 导出结果弹层里的操作按钮：分享文件 / 复制路径。
class _ExportActionButton extends StatelessWidget {
  const _ExportActionButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.primary = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final fg = primary ? AppColors.snow : AppColors.forest;
    return AppPressable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      pressedScale: 0.97,
      child: Container(
        height: 46,
        decoration: BoxDecoration(
          color: primary
              ? AppColors.forest
              : AppColors.forest.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: primary
                ? AppColors.forest
                : AppColors.forest.withValues(alpha: 0.16),
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 17, color: fg),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w600,
                color: fg,
              ),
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
              const Text(
                '照片',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textMain,
                  letterSpacing: -0.2,
                ),
              ),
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
                    color: AppColors.fill,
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
                            child: Transform.scale(scale: 0.96 + 0.04 * t, child: ch),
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
    final cacheW = (MediaQuery.sizeOf(context).width * MediaQuery.devicePixelRatioOf(context))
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
                    image: PhotoImageProvider(widget.images[i], decodeWidth: cacheW),
                    fit: BoxFit.contain,
                    gaplessPlayback: true,
                    frameBuilder: (c, child, frame, wasSynchronouslyLoaded) {
                      if (wasSynchronouslyLoaded || frame != null) return child;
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
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Row(
                children: [
                  GlassIconButton(
                    icon: AppIcons.back,
                    iconSize: 22,
                    iconColor: Colors.white,
                    tooltip: '返回',
                    tint: const Color(0x33FFFFFF),
                    borderColor: const Color(0x33FFFFFF),
                    shadow: false,
                    onTap: () => Navigator.of(context).pop(),
                  ),
                  const Spacer(),
                  GlassSurface(
                    borderRadius: BorderRadius.circular(16),
                    tint: const Color(0x33FFFFFF),
                    borderColor: const Color(0x2EFFFFFF),
                    shadow: false,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                    child: Text(
                      '${_current + 1} / ${widget.images.length}',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                      ),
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
                const Icon(AppIcons.partlyCloudy, size: 14, color: AppColors.sunrise),
                const SizedBox(width: 5),
                const Text(
                  '起点天气',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: AppColors.textSub,
                  ),
                ),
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

/// 单日天气：固定各元素高度，保证 7 列逐行对齐。
class _WeatherDay extends StatelessWidget {
  const _WeatherDay({required this.d});

  final DayWeather d;

  ({IconData icon, Color color}) get _glyph {
    final c = d.code;
    if (c == 0 || c == 1) return (icon: AppIcons.sunny, color: const Color(0xFFF5A623));
    if (c == 2) return (icon: AppIcons.partlyCloudy, color: const Color(0xFFF5A623));
    if (c == 3) return (icon: AppIcons.cloudy, color: AppColors.textSub);
    if (c == 45 || c == 48) return (icon: AppIcons.cloudy, color: AppColors.textTertiary);
    if (c >= 51 && c <= 57) return (icon: AppIcons.drizzle, color: AppColors.blue);
    if (c >= 61 && c <= 67) return (icon: AppIcons.rain, color: AppColors.blue);
    if (c >= 71 && c <= 77) return (icon: AppIcons.snow, color: AppColors.blue);
    if (c >= 80 && c <= 82) return (icon: AppIcons.drizzle, color: AppColors.blue);
    if (c >= 85 && c <= 86) return (icon: AppIcons.snow, color: AppColors.blue);
    if (c >= 95) return (icon: AppIcons.thunder, color: const Color(0xFFF5A623));
    return (icon: AppIcons.partlyCloudy, color: AppColors.textSub);
  }

  @override
  Widget build(BuildContext context) {
    final g = _glyph;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          height: 16,
          child: Text(d.weekday, style: const TextStyle(fontSize: 12, color: AppColors.textSub)),
        ),
        SizedBox(
          height: 28,
          child: Center(child: Icon(g.icon, size: 21, color: g.color)),
        ),
        SizedBox(
          height: 19,
          child: Text(
            '${d.maxTemp.round()}°',
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: AppColors.textMain,
            ),
          ),
        ),
        SizedBox(
          height: 17,
          child: Text(
            '${d.minTemp.round()}°',
            style: const TextStyle(fontSize: 13, color: AppColors.textSub),
          ),
        ),
        SizedBox(
          height: 14,
          child: d.precipProb >= 30
              ? Text(
                  '${d.precipProb}%',
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    color: AppColors.blue,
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
              boxShadow: const [
                BoxShadow(color: Color(0x66000000), blurRadius: 5, offset: Offset(0, 1)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _EndpointBadge extends StatelessWidget {
  const _EndpointBadge({
    required this.label,
    required this.color,
    this.fontSize = 12,
  });

  final String label;
  final Color color;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    return Container(
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white, width: 2),
        boxShadow: const [
          BoxShadow(color: Color(0x40000000), blurRadius: 4, offset: Offset(0, 1)),
        ],
      ),
      child: Text(
        label,
        style: TextStyle(
          color: Colors.white,
          fontSize: fontSize,
          fontWeight: FontWeight.w700,
          height: 1.0,
        ),
      ),
    );
  }
}

/// 轨迹关键数据：距离为主视觉，旁边标环线；右侧作者与下载量，发布日期降为小字；
/// 下方爬升 / 最高海拔 / 用时并列。
class _KeyFactsCard extends StatelessWidget {
  const _KeyFactsCard({
    required this.detail,
    required this.publishDate,
    this.author,
    this.downloads,
    this.isLoop = false,
    this.compact = false,
  });

  final TrackDetail detail;
  final String? publishDate;
  final String? author;
  final int? downloads;
  final bool isLoop;

  /// 海拔剖面放大时收起为一行摘要，把纵向空间让给地图。
  final bool compact;

  @override
  Widget build(BuildContext context) {
    String date = publishDate ?? '--';
    if (date == '--' && detail.startTimeMs != null) {
      final dt = DateTime.fromMillisecondsSinceEpoch(detail.startTimeMs!);
      date = '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
    }

    if (compact) {
      final distDecimals = detail.distanceKm >= 10 ? 1 : 2;
      final maxEle = detail.maxEle == null ? '--' : '${detail.maxEle!.round()} m';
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
                    '${detail.distanceKm.toStringAsFixed(distDecimals)} km',
                    style: AppText.metricSmall.copyWith(
                      fontSize: 18,
                      color: AppColors.snow,
                      letterSpacing: -0.2,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      '爬升 ${detail.ascentMeters.round()} m · 最高 $maxEle · ${formatDuration(detail.duration)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: AppColors.mossSoft,
                      ),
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
          value: detail.ascentMeters,
          format: (v) => '${v.round()} m',
          style: _factValueStyle,
        ),
      ),
      (
        '最高海拔',
        detail.maxEle == null
            ? const Text('--', style: _factValueStyle)
            : CountUpText(
                value: detail.maxEle!,
                format: (v) => '${v.round()} m',
                style: _factValueStyle,
              ),
      ),
      (
        '用时',
        detail.duration == null
            ? Text(formatDuration(detail.duration), style: _factValueStyle)
            : CountUpText(
                value: detail.duration!.inSeconds.toDouble(),
                format: (v) => formatDuration(Duration(seconds: v.round())),
                style: _factValueStyle,
              ),
      ),
    ];

    final distDecimals = detail.distanceKm >= 10 ? 1 : 2;
    final hasAuthor = author != null && author!.trim().isNotEmpty;
    final meta = <Widget>[
      if (hasAuthor)
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 132),
          child: Text(
            author!.trim(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: AppColors.snow,
              height: 1.2,
            ),
          ),
        ),
      if (downloads != null)
        Text(
          '${formatCount(downloads)} 人下载',
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: AppColors.mossSoft,
            height: 1.2,
          ),
        ),
      if (date != '--')
        Text(
          '$date 发布',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w500,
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
                          value: detail.distanceKm,
                          format: (v) => v.toStringAsFixed(distDecimals),
                          style: AppText.metricHero.copyWith(color: AppColors.snow),
                        ),
                        const SizedBox(width: 5),
                        const Text(
                          'km',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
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
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.38),
                              width: 0.8,
                            ),
                          ),
                          child: const Text(
                            '环线',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: AppColors.snow,
                              height: 1.2,
                            ),
                          ),
                        ),
                      ),
                    ],
                    const Spacer(),
                    if (meta.isNotEmpty)
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (var i = 0; i < meta.length; i++) ...[
                            if (i > 0) const SizedBox(height: 3),
                            meta[i],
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
                        child: _FactCell(label: facts[i].$1, value: facts[i].$2),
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

const _factValueStyle = TextStyle(
  fontFamily: AppFonts.numeric,
  fontSize: 18,
  fontWeight: FontWeight.w700,
  color: AppColors.snow,
  letterSpacing: -0.2,
  fontFeatures: [FontFeature.tabularFigures()],
);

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
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: AppColors.mossSoft),
        ),
      ],
    );
  }
}
