part of '../track_detail_page.dart';

/// 徒步详情页“图层与工具”入口：点开底部面板统一开关各图层，不再占一列图标按钮。
class _MapToolsButton extends StatelessWidget {
  const _MapToolsButton({
    required this.loading,
    required this.onTap,
  });

  final bool loading;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final btn = AppPressable(
      onTap: onTap,
      pressedScale: 0.92,
      semanticLabel: '图层与工具',
      borderRadius: BorderRadius.circular(22),
      child: GlassSurface(
        borderRadius: BorderRadius.circular(22),
        padding: EdgeInsets.zero,
        blur: 0,
        tint: AppColors.glassTint,
        borderColor: AppColors.glassBorder,
        shadow: true,
        child: SizedBox(
          width: 44,
          height: 44,
          child: Center(
            child: loading
                ? const AlpineLoader(size: 20)
                : const Icon(
                    AppIcons.layers,
                    size: 20,
                    color: AppColors.textMain,
                  ),
          ),
        ),
      ),
    );
    return Tooltip(
      message: '图层与工具',
      child: Semantics(button: true, label: '图层与工具', child: btn),
    );
  }
}

/// 底部“图层与工具”面板：降水雷达（默认关，打开才运行）/ 海拔剖面 / 原路返回。
class _MapToolsSheet extends StatefulWidget {
  const _MapToolsSheet({
    required this.radarOn,
    required this.radarLoading,
    required this.profileOn,
    required this.profileAvailable,
    required this.onToggleRadar,
    required this.onToggleProfile,
    required this.onReturnBack,
  });

  final bool radarOn;
  final bool radarLoading;
  final bool profileOn;
  final bool profileAvailable;
  final VoidCallback onToggleRadar;
  final VoidCallback onToggleProfile;
  final VoidCallback onReturnBack;

  @override
  State<_MapToolsSheet> createState() => _MapToolsSheetState();
}

class _MapToolsSheetState extends State<_MapToolsSheet> {
  late bool _radar = widget.radarOn;
  late bool _profile = widget.profileOn;

  Widget _row({
    required IconData icon,
    required String title,
    String? subtitle,
    Widget? trailing,
    VoidCallback? onTap,
    bool loading = false,
  }) {
    return AppPressable(
      onTap: onTap,
      pressedScale: 0.99,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 9),
        child: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: AppColors.fill,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Center(
                child: loading
                    ? const AlpineLoader(size: 16)
                    : Icon(icon, size: 18, color: AppColors.textMain),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textMain,
                    ),
                  ),
                  if (subtitle != null) ...[
                    const SizedBox(height: 1),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: AppColors.textSub),
                    ),
                  ],
                ],
              ),
            ),
            ?trailing,
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Container(
        margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: AppColors.lineSoft),
          boxShadow: AppShadows.floating,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: AppColors.line,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 8),
            _row(
              icon: AppIcons.rain,
              title: '降水雷达',
              subtitle: '未来 1 小时降雨预报，打开即自动播放',
              loading: _radar && widget.radarLoading,
              trailing: CupertinoSwitch(
                value: _radar,
                activeTrackColor: AppColors.forest,
                onChanged: (_) {
                  setState(() => _radar = !_radar);
                  widget.onToggleRadar();
                },
              ),
              onTap: () {
                setState(() => _radar = !_radar);
                widget.onToggleRadar();
              },
            ),
            if (widget.profileAvailable)
              _row(
                icon: AppIcons.profile,
                title: '海拔剖面',
                subtitle: '地图底部显示海拔曲线与当前位置',
                trailing: CupertinoSwitch(
                  value: _profile,
                  activeTrackColor: AppColors.forest,
                  onChanged: (_) {
                    setState(() => _profile = !_profile);
                    widget.onToggleProfile();
                  },
                ),
                onTap: () {
                  setState(() => _profile = !_profile);
                  widget.onToggleProfile();
                },
              ),
            Container(
              height: 0.5,
              margin: const EdgeInsets.symmetric(vertical: 8),
              color: AppColors.lineSoft,
            ),
            AppPressable(
              onTap: () {
                Navigator.of(context).pop();
                widget.onReturnBack();
              },
              pressedScale: 0.98,
              borderRadius: BorderRadius.circular(14),
              semanticLabel: '原路返回',
              child: Container(
                height: 48,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: AppColors.forest,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.undo_rounded, size: 18, color: Colors.white),
                    SizedBox(width: 8),
                    Text(
                      '原路返回',
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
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

/// 左下角版权 + 比例尺（随地图缩放实时更新）。
class _ScaleAttribution extends StatelessWidget {
  const _ScaleAttribution({required this.scale});

  final ValueListenable<({String label, double width})> scale;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.88),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: AppColors.line.withValues(alpha: 0.8), width: 0.6),
      ),
      child: ValueListenableBuilder<({String label, double width})>(
        valueListenable: scale,
        builder: (_, s, __) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('© 高德地图', style: TextStyle(fontSize: 10, color: Color(0xFF42524C))),
            if (s.label.isNotEmpty) ...[
              const SizedBox(width: 5),
              Container(width: 0.5, height: 10, color: const Color(0x335F6F69)),
              const SizedBox(width: 5),
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    s.label,
                    style: const TextStyle(
                      fontSize: 9.5,
                      height: 1.05,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF42524C),
                    ),
                  ),
                  const SizedBox(height: 1),
                  Container(
                    width: s.width.clamp(20.0, 72.0),
                    height: 1.8,
                    color: const Color(0xFF42524C),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 徒步详情页顶部信息面板：
/// - 距轨迹 3 km 内展示完整导航信息（在轨迹上/偏离、剩余里程/爬升/耗时/预计到达、前方拐弯、撤回/继续对比）；
/// - 3 km 外或无定位时压成单行，只说明状态；
/// - 定位过期不写长文字，只用“定位已过期”一个警示标签 + 数据降透明度，位置点本身也会变空心。
class _MapInfoPanel extends StatelessWidget {
  const _MapInfoPanel({
    required this.me,
    required this.points,
    required this.projection,
    required this.hasLocation,
    required this.accuracy,
    required this.decision,
    required this.stale,
    required this.locating,
    required this.locErr,
    required this.selected,
    required this.onDecisionTap,
    required this.onRejoin,
    required this.onRetry,
    required this.blur,
    required this.turnHints,
  });

  final LatLng? me;
  final List<TrackPoint> points;
  final TrackProjection? projection;
  final bool hasLocation;
  final double? accuracy;
  final _RouteDecision? decision;
  final bool stale;
  final bool locating;
  final String? locErr;
  final _DecisionSel? selected;
  final ValueChanged<_DecisionSel> onDecisionTap;
  final VoidCallback onRejoin;
  final VoidCallback onRetry;
  final double blur;
  final TurnHintCache turnHints;

  static const Color _offColor = _kOffColor;
  static const Color _offBg = _kOffBg;
  static const double _nearTrackMeters = 3000;

  static String _fmtDist(double meters) {
    if (meters < 1000) return '${meters.round()} m';
    final km = meters / 1000;
    return '${km >= 10 ? km.toStringAsFixed(1) : km.toStringAsFixed(2)} km';
  }

  static String _fmtDuration(int minutes) {
    if (minutes < 60) return '$minutes 分';
    final h = minutes ~/ 60;
    final m = minutes % 60;
    return m == 0 ? '$h 小时' : '$h 小时 $m 分';
  }

  static String _clock(DateTime now, int minutes) {
    final t = now.add(Duration(minutes: minutes));
    return '${two(t.hour)}:${two(t.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final p = projection;
    final nearTrack = p != null && p.offsetMeters <= _nearTrackMeters;
    final offLimit = offTrackThresholdMeters(accuracy);
    final offTrack = nearTrack && p.offsetMeters > offLimit;
    final isStale = hasLocation && stale;

    final now = DateTime.now();
    final d = nearTrack ? decision : null;
    final showRetry = locating || isStale || locErr != null || !hasLocation;
    final offset = p?.offsetMeters;
    final String? rejoinDirection =
        offTrack && me != null
            ? compassDirection(bearingDegrees(me!.latitude, me!.longitude, p.point.lat, p.point.lng))
            : null;

    // 第一行：一句话状态（在轨迹上 / 偏离多少 / 距轨迹多远 / 定位状态）
    final Widget statusLeft;
    if (!hasLocation) {
      statusLeft = locErr != null
          ? const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(AppIcons.warning, size: 13, color: AppColors.danger),
                SizedBox(width: 4),
                Flexible(
                  child: Text(
                    '未获取到定位',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.danger),
                  ),
                ),
              ],
            )
          : const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                AlpineLoader(size: 15),
                SizedBox(width: 6),
                Text('正在定位…', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: AppColors.textSub)),
              ],
            );
    } else if (isStale) {
      statusLeft = const Align(
        alignment: Alignment.centerLeft,
        child: _StatusChip(
          icon: AppIcons.warning,
          text: '定位已过期',
          color: _offColor,
          bg: _offBg,
        ),
      );
    } else if (offTrack) {
      statusLeft = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const _StatusChip(
            icon: AppIcons.warning,
            text: '偏离轨迹',
            color: _offColor,
            bg: _offBg,
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              rejoinDirection == null
                  ? '${offset!.round()} m'
                  : '${offset!.round()} m · 往$rejoinDirection方向回轨迹',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: _offColor),
            ),
          ),
        ],
      );
    } else if (nearTrack) {
      statusLeft = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(AppIcons.check, size: 15, color: AppColors.forest),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              offset! <= 15 ? '在轨迹上' : '距轨迹 ${offset.round()} m',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w800,
                color: AppColors.forestDeep,
                letterSpacing: -0.1,
              ),
            ),
          ),
        ],
      );
    } else {
      statusLeft = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(AppIcons.route, size: 13, color: AppColors.textSub),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              p == null
                  ? '不在轨迹附近'
                  : p.offsetMeters > 100000
                      ? '不在轨迹附近 · 100 km 外'
                      : '不在轨迹附近 · 距轨迹 ${_fmtDist(p.offsetMeters)}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: AppColors.textSub),
            ),
          ),
        ],
      );
    }

    final Widget? retryChip = showRetry
        ? AppPressable(
            onTap: locating ? null : onRetry,
            borderRadius: BorderRadius.circular(8),
            semanticLabel: '重新定位',
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
              decoration: BoxDecoration(
                color: AppColors.forest.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (locating) ...[
                    const AlpineLoader(size: 10),
                    const SizedBox(width: 4),
                  ],
                  Text(
                    locating ? '定位中…' : '重新定位',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppColors.forest,
                    ),
                  ),
                ],
              ),
            ),
          )
        : null;

    // 前方拐弯预告：在轨迹附近、定位正常且没有偏离时算一次
    TurnHint? turn;
    if (nearTrack && hasLocation && !isStale && !offTrack) {
      turn = turnHints.hintAt(points, p.distanceFromStart);
    }

    final showDetails = hasLocation && nearTrack && d != null;

    final panel = GlassSurface(
      borderRadius: BorderRadius.circular(20),
      blur: blur,
      padding: const EdgeInsets.fromLTRB(14, 11, 14, 11),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: statusLeft),
              if (retryChip != null) ...[
                const SizedBox(width: 8),
                retryChip,
              ] else if (offTrack && rejoinDirection != null) ...[
                const SizedBox(width: 8),
                AppPressable(
                  onTap: onRejoin,
                  borderRadius: BorderRadius.circular(8),
                  semanticLabel: '查看回到轨迹的路线',
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                    decoration: BoxDecoration(
                      color: _offBg,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(AppIcons.myLocation, size: 12, color: _offColor),
                        SizedBox(width: 4),
                        Text(
                          '回轨迹',
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: _offColor),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
          if (showDetails) ...[
            const SizedBox(height: 9),
            Container(height: 0.5, color: AppColors.line.withValues(alpha: 0.8)),
            const SizedBox(height: 9),
            Opacity(
              opacity: isStale ? 0.45 : 1,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // 第一层：按轨迹继续走的主指标，行进中扫一眼就够
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: _Metric(label: '距终点', value: _fmtDist(d.continueDist)),
                      ),
                      const _MetricDivider(),
                      Expanded(
                        child: _Metric(label: '剩余爬升', value: '${d.continueAscent.round()} m'),
                      ),
                      const _MetricDivider(),
                      Expanded(
                        child: _Metric(label: '预计到达', value: _clock(now, d.continueMinutes)),
                      ),
                    ],
                  ),
                  if (turn != null) ...[
                    const SizedBox(height: 9),
                    Row(
                      children: [
                        Icon(
                          turn.left ? Icons.turn_left_rounded : Icons.turn_right_rounded,
                          size: 15,
                          color: AppColors.textMain,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          '前方 ${_fmtDist(turn.distanceMeters)} 后${turn.left ? '左转' : '右转'}',
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textMain,
                          ),
                        ),
                      ],
                    ),
                  ],
                  // 第二层：备选方案（撤回起点），点按高亮已走路段；已接近起点时没意义，不占位
                  if (d.retreatDist >= 300) ...[
                    const SizedBox(height: 9),
                    _RetreatRow(
                      bearing: compassDirection(d.retreatBearing),
                      dist: _fmtDist(d.retreatDist),
                      ascent: d.retreatAscent.round(),
                      minutes: _fmtDuration(d.retreatMinutes),
                      selected: selected == _DecisionSel.retreat,
                      onTap: () => onDecisionTap(_DecisionSel.retreat),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );

    // 没有可展开的轨迹信息时只有一行，保持与标题栏同宽同左边界
    return panel;
  }
}

/// 顶部状态条里的小胶囊标签（偏离 / 过期等警示态）。
class _StatusChip extends StatelessWidget {
  const _StatusChip({
    required this.icon,
    required this.text,
    required this.color,
    required this.bg,
  });

  final IconData icon;
  final String text;
  final Color color;
  final Color bg;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(8)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: color),
          const SizedBox(width: 4),
          Text(
            text,
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: color),
          ),
        ],
      ),
    );
  }
}

/// 行进主指标：大号读数在上、说明标签在下，行进中扫一眼即可。
class _Metric extends StatelessWidget {
  const _Metric({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppText.metric.copyWith(fontSize: 18, color: AppColors.textMain),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w500, color: AppColors.textSub),
        ),
      ],
    );
  }
}

class _MetricDivider extends StatelessWidget {
  const _MetricDivider();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 0.5,
      height: 26,
      margin: const EdgeInsets.only(right: 10),
      color: AppColors.line,
    );
  }
}

/// 备选方案：撤回起点。点按高亮已走路段，再点取消。
class _RetreatRow extends StatelessWidget {
  const _RetreatRow({
    required this.bearing,
    required this.dist,
    required this.ascent,
    required this.minutes,
    required this.selected,
    required this.onTap,
  });

  final String bearing;
  final String dist;
  final int ascent;
  final String minutes;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fg = selected ? _kOffColor : AppColors.textMain;
    return AppPressable(
      onTap: onTap,
      pressedScale: 0.99,
      borderRadius: BorderRadius.circular(10),
      semanticLabel: '撤回起点，$bearing $dist，需爬升 $ascent 米，约 $minutes',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? _kOffBg : AppColors.forest.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: selected ? _kOffColor.withValues(alpha: 0.45) : Colors.transparent,
            width: 1,
          ),
        ),
        child: Row(
          children: [
            Icon(Icons.u_turn_left_rounded, size: 15, color: selected ? _kOffColor : AppColors.textSub),
            const SizedBox(width: 6),
            Text(
              '撤回起点',
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: fg),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                '$bearing $dist · 爬升 $ascent m · 约 $minutes',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: AppColors.textSub,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ),
            Icon(
              selected ? AppIcons.check : Icons.chevron_right_rounded,
              size: selected ? 15 : 17,
              color: selected ? _kOffColor : AppColors.textTertiary,
            ),
          ],
        ),
      ),
    );
  }
}

/// 徒步详情页底部的降水雷达面板：标题/一句话结论 + 时间轴播放 + 强度图例。
class _RadarPanel extends StatelessWidget {
  const _RadarPanel({
    required this.compact,
    required this.collapsed,
    required this.timeline,
    required this.frames,
    required this.frame,
    required this.index,
    required this.playing,
    required this.loading,
    required this.advice,
    required this.onTogglePlay,
    required this.onSlide,
    required this.blur,
  });

  /// 与海拔剖面同时显示时压缩：收起天气建议行、缩小内边距。
  final bool compact;

  /// 拖动/缩放地图时自动半收起：只留标题行，松手后恢复。
  final bool collapsed;
  final RadarTimeline? timeline;

  /// 时间轴实际展示的帧（“现在”及以后）。
  final List<RadarFrame> frames;
  final RadarFrame? frame;
  final int index;
  final bool playing;
  final bool loading;
  final String advice;
  final VoidCallback onTogglePlay;
  final ValueChanged<double> onSlide;
  final double blur;

  static String _hm(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  static List<RadarFrame> _ticks(List<RadarFrame> frames) {
    if (frames.length <= 5) return frames;
    return [
      for (var i = 0; i < 5; i++)
        frames[(i * (frames.length - 1) / 4).round()],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final t = timeline;
    final f = frame;
    final hasTimeline = f != null && frames.length > 1;
    final title = (t?.hasForecast ?? false) ? '降水预报' : '降水雷达';
    final frameText = f == null ? '' : '${_hm(f.time)}${f.forecast ? ' 预报' : ''}';
    final fallback = loading
        ? '正在加载天气图层…'
        : (t == null ? '离线或暂无雷达图层' : '');
    final subtitle = compact
        ? (t == null ? fallback : '')
        : (advice.isNotEmpty ? advice : fallback);

    if (collapsed) {
      // 拖图时只保留标题行（标题 + 当前帧时间），把地图视野让出来
      return GlassSurface(
        borderRadius: BorderRadius.circular(18),
        blur: blur,
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
        child: Row(
          children: [
            const Icon(AppIcons.rain, size: 13, color: AppColors.blue),
            const SizedBox(width: 4),
            Text(
              title,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: AppColors.textMain,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, color: AppColors.textSub),
              ),
            ),
            if (frameText.isNotEmpty)
              Text(
                frameText,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textMain,
                ),
              ),
          ],
        ),
      );
    }

    return GlassSurface(
      borderRadius: BorderRadius.circular(18),
      blur: blur,
      padding: compact
          ? const EdgeInsets.fromLTRB(12, 7, 12, 6)
          : const EdgeInsets.fromLTRB(12, 9, 12, 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(AppIcons.rain, size: 13, color: AppColors.blue),
              const SizedBox(width: 4),
              Text(
                title,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textMain,
                ),
              ),
              const Spacer(),
              if (frameText.isNotEmpty)
                Text(
                  frameText,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textMain,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
            ],
          ),
          if (subtitle.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, color: AppColors.textSub, height: 1.25),
              ),
            ),
          if (hasTimeline) ...[
            const SizedBox(height: 2),
            Row(
              children: [
                AppPressable(
                  onTap: onTogglePlay,
                  borderRadius: BorderRadius.circular(14),
                  semanticLabel: playing ? '暂停雷达播放' : '播放雷达',
                  child: Container(
                    width: 26,
                    height: 26,
                    decoration: const BoxDecoration(
                      color: AppColors.forest,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                      size: 17,
                      color: AppColors.snow,
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        height: 24,
                        child: SliderTheme(
                          data: SliderThemeData(
                            trackHeight: 2.5,
                            activeTrackColor: AppColors.forest,
                            inactiveTrackColor: AppColors.line,
                            thumbColor: AppColors.forest,
                            overlayShape: const RoundSliderOverlayShape(overlayRadius: 9),
                            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
                            trackShape: const RectangularSliderTrackShape(),
                          ),
                          child: Slider(
                            value: index.clamp(0, frames.length - 1).toDouble(),
                            min: 0,
                            max: (frames.length - 1).toDouble(),
                            divisions: frames.length - 1,
                            onChanged: onSlide,
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            for (final tf in _ticks(frames))
                              Text(
                                _hm(tf.time),
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w500,
                                  color: tf.forecast ? AppColors.blue : AppColors.textSub,
                                  fontFeatures: const [FontFeature.tabularFigures()],
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                const Text('弱', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w500, color: AppColors.textSub)),
                const SizedBox(width: 5),
                Expanded(
                  child: Container(
                    height: 5,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(3),
                      // 与 LibreWXR 实际回波瓦片取到的调色板一致：浅青 → 蓝 → 深蓝
                      gradient: const LinearGradient(
                        colors: [
                          Color(0xFFB9F2FF),
                          Color(0xFF7FD3F2),
                          Color(0xFF3FA9D9),
                          Color(0xFF0E7FB0),
                          Color(0xFF005588),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 5),
                const Text('强', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w500, color: AppColors.textSub)),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _ProfileSample {
  const _ProfileSample(this.dist, this.ele);

  final double dist;
  final double ele;
}

/// 从轨迹点抽样生成剖面点：只保留有高程的点，最多 360 个，够画满一条剖面。
List<_ProfileSample> _buildProfileSamples(List<TrackPoint> points) {
  if (points.length < 2) return const [];
  final cum = cumulativeDistances(points);
  final total = cum.last;
  if (total <= 0) return const [];
  final withEle = <_ProfileSample>[];
  for (var i = 0; i < points.length; i++) {
    final e = points[i].ele;
    if (e != null) withEle.add(_ProfileSample(cum[i], e));
  }
  if (withEle.length < 2) return const [];
  const maxSamples = 360;
  if (withEle.length <= maxSamples) return withEle;
  final out = <_ProfileSample>[];
  final step = (withEle.length - 1) / (maxSamples - 1);
  for (var i = 0; i < maxSamples; i++) {
    out.add(withEle[(i * step).round()]);
  }
  return out;
}

/// 徒步详情页底部的紧凑海拔剖面：标出当前轨迹位置，点按/拖动可读任意距离的海拔。
class _MapElevationPanel extends StatefulWidget {
  const _MapElevationPanel({
    required this.samples,
    required this.totalDist,
    required this.minEle,
    required this.maxEle,
    required this.userDist,
    required this.selDist,
    required this.onSelect,
    required this.blur,
  });

  final List<_ProfileSample> samples;
  final double totalDist;
  final double minEle;
  final double maxEle;
  final double? userDist;
  final double? selDist;

  /// 海拔剖面是导航必需信息，拖动地图时始终保持完整曲线可见。
  final ValueChanged<double> onSelect;
  final double blur;

  @override
  State<_MapElevationPanel> createState() => _MapElevationPanelState();
}

class _MapElevationPanelState extends State<_MapElevationPanel> {
  final _chartKey = GlobalKey();

  double _eleAt(double d) {
    final s = widget.samples;
    if (s.isEmpty) return widget.minEle;
    if (s.length == 1) return s.first.ele;
    var lo = 1;
    var hi = s.length - 1;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (s[mid].dist >= d) {
        hi = mid;
      } else {
        lo = mid + 1;
      }
    }
    final a = s[lo - 1];
    final b = s[lo];
    final seg = b.dist - a.dist;
    final t = seg > 0 ? ((d - a.dist) / seg).clamp(0.0, 1.0) : 0.0;
    return a.ele + (b.ele - a.ele) * t;
  }

  void _selectAt(double x) {
    final box = _chartKey.currentContext?.findRenderObject() as RenderBox?;
    final w = box?.size.width ?? 0;
    if (w <= 0 || widget.totalDist <= 0) return;
    final d = (x / w).clamp(0.0, 1.0) * widget.totalDist;
    if (widget.selDist == d) return;
    widget.onSelect(d);
  }

  @override
  Widget build(BuildContext context) {
    final sel = widget.selDist;
    final user = widget.userDist;
    final totalKm = widget.totalDist / 1000;
    final String info;
    if (sel != null) {
      info = '${(sel / 1000).toStringAsFixed(2)} km · 海拔 ${_eleAt(sel).round()} m';
    } else if (user != null) {
      info = '已走 ${(user / 1000).toStringAsFixed(2)} km · 海拔 ${_eleAt(user).round()} m';
    } else {
      info = '全程 ${totalKm.toStringAsFixed(totalKm >= 10 ? 1 : 2)} km';
    }

    final header = Row(
      children: [
        const Icon(AppIcons.profile, size: 13, color: AppColors.forest),
        const SizedBox(width: 4),
        const Text(
          '海拔剖面',
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: AppColors.textMain,
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            info,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: AppColors.textSub,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ),
        const SizedBox(width: 4),
        Text(
          '${widget.minEle.round()}–${widget.maxEle.round()} m',
          style: const TextStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w500,
            color: AppColors.textSub,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );

    return GlassSurface(
      borderRadius: BorderRadius.circular(18),
      blur: widget.blur,
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header,
          const SizedBox(height: 4),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (d) => _selectAt(d.localPosition.dx),
            onHorizontalDragUpdate: (d) => _selectAt(d.localPosition.dx),
            child: SizedBox(
              key: _chartKey,
              height: 58,
              width: double.infinity,
              child: CustomPaint(
                painter: _MapProfilePainter(
                  samples: widget.samples,
                  totalDist: widget.totalDist,
                  minEle: widget.minEle,
                  maxEle: widget.maxEle,
                  userDist: user,
                  selDist: sel,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MapProfilePainter extends CustomPainter {
  _MapProfilePainter({
    required this.samples,
    required this.totalDist,
    required this.minEle,
    required this.maxEle,
    this.userDist,
    this.selDist,
  });

  final List<_ProfileSample> samples;
  final double totalDist;
  final double minEle;
  final double maxEle;
  final double? userDist;
  final double? selDist;

  static const double _axisH = 10.0;

  double _eleAt(double d) {
    if (samples.isEmpty) return minEle;
    if (samples.length == 1) return samples.first.ele;
    var lo = 1;
    var hi = samples.length - 1;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (samples[mid].dist >= d) {
        hi = mid;
      } else {
        lo = mid + 1;
      }
    }
    final a = samples[lo - 1];
    final b = samples[lo];
    final seg = b.dist - a.dist;
    final t = seg > 0 ? ((d - a.dist) / seg).clamp(0.0, 1.0) : 0.0;
    return a.ele + (b.ele - a.ele) * t;
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (samples.length < 2 || totalDist <= 0) return;
    final w = size.width;
    final chartH = size.height - _axisH;
    if (w <= 0 || chartH <= 4) return;
    final range = math.max(maxEle - minEle, 1.0);
    double xOf(double d) => (d / totalDist).clamp(0.0, 1.0) * w;
    double yOf(double e) =>
        2 + (1 - ((e - minEle) / range).clamp(0.0, 1.0)) * (chartH - 4);

    final grid = Paint()
      ..color = AppColors.line.withValues(alpha: 0.75)
      ..strokeWidth = 0.8;
    canvas.drawLine(Offset(0, chartH), Offset(w, chartH), grid);
    canvas.drawLine(
      Offset(0, chartH * 0.5),
      Offset(w, chartH * 0.5),
      grid..color = AppColors.line.withValues(alpha: 0.35),
    );

    final line = ui.Path();
    final area = ui.Path();
    for (var i = 0; i < samples.length; i++) {
      final x = xOf(samples[i].dist);
      final y = yOf(samples[i].ele);
      if (i == 0) {
        line.moveTo(x, y);
        area.moveTo(x, chartH);
        area.lineTo(x, y);
      } else {
        line.lineTo(x, y);
        area.lineTo(x, y);
      }
    }
    area.lineTo(xOf(samples.last.dist), chartH);
    area.close();
    canvas.drawPath(
      area,
      Paint()
        ..shader = ui.Gradient.linear(
          Offset(0, 0),
          Offset(0, chartH),
          [
            AppColors.forestLight.withValues(alpha: 0.36),
            AppColors.forest.withValues(alpha: 0.03),
          ],
        ),
    );
    canvas.drawPath(
      line,
      Paint()
        ..color = AppColors.forest
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round,
    );

    // 当前轨迹位置：蓝色竖线 + 蓝点
    final u = userDist;
    if (u != null && u >= 0 && u <= totalDist) {
      final ux = xOf(u);
      final uy = yOf(_eleAt(u));
      canvas.drawLine(
        Offset(ux, 0),
        Offset(ux, chartH),
        Paint()
          ..color = AppColors.blue.withValues(alpha: 0.5)
          ..strokeWidth = 1.2,
      );
      canvas.drawCircle(
        Offset(ux, uy),
        5.5,
        Paint()..color = AppColors.blue.withValues(alpha: 0.16),
      );
      canvas.drawCircle(Offset(ux, uy), 3.2, Paint()..color = AppColors.blue);
      canvas.drawCircle(
        Offset(ux, uy),
        3.2,
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2,
      );
    }

    // 选中游标：橙色圆点 + 细竖线
    final s = selDist;
    if (s != null && s >= 0 && s <= totalDist) {
      final sx = xOf(s);
      final sy = yOf(_eleAt(s));
      canvas.drawLine(
        Offset(sx, 0),
        Offset(sx, chartH),
        Paint()
          ..color = AppColors.forestDeep.withValues(alpha: 0.55)
          ..strokeWidth = 1.0,
      );
      canvas.drawCircle(Offset(sx, sy), 3.8, Paint()..color = AppColors.sunrise);
      canvas.drawCircle(
        Offset(sx, sy),
        3.8,
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4,
      );
    }

    // 距离轴：起点 0，终点总里程
    const labelStyle = TextStyle(fontSize: 8.5, color: AppColors.textTertiary);
    void drawLabel(String text, double x, {bool alignRight = false}) {
      final tp = TextPainter(
        text: TextSpan(text: text, style: labelStyle),
        textDirection: TextDirection.ltr,
      )..layout();
      final dx = (alignRight
              ? (x - tp.width).clamp(0.0, math.max(0.0, w - tp.width))
              : x.clamp(0.0, math.max(0.0, w - tp.width)))
          .toDouble();
      tp.paint(canvas, Offset(dx, chartH + 1));
    }

    drawLabel('0', 0);
    final km = totalDist / 1000;
    drawLabel('${km.toStringAsFixed(km >= 10 ? 1 : 2)} km', w, alignRight: true);
  }

  @override
  bool shouldRepaint(covariant _MapProfilePainter oldDelegate) =>
      !identical(oldDelegate.samples, samples) ||
      oldDelegate.totalDist != totalDist ||
      oldDelegate.minEle != minEle ||
      oldDelegate.maxEle != maxEle ||
      oldDelegate.userDist != userDist ||
      oldDelegate.selDist != selDist;
}
