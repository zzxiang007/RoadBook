part of '../track_detail_page.dart';

/// 徒步详情页“图层与工具”入口：点开底部面板统一开关各图层，不再占一列图标按钮。
/// 地图右侧工具坞中的单个图标按钮：统一 44×44 点击区，无独立浮层影。
class _MapDockButton extends StatelessWidget {
  const _MapDockButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.loading = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        label: tooltip,
        child: AppPressable(
          onTap: onTap,
          pressedScale: 0.92,
          borderRadius: BorderRadius.circular(AppRadius.control),
          child: SizedBox(
            width: 44,
            height: 44,
            child: Center(
              child: loading
                  ? const AlpineLoader(size: 18)
                  : Icon(icon, size: 20, color: AppColors.ink),
            ),
          ),
        ),
      ),
    );
  }
}

/// 工具坞按钮之间的发丝分隔线。
class _MapDockDivider extends StatelessWidget {
  const _MapDockDivider();

  @override
  Widget build(BuildContext context) {
    return Container(width: 24, height: 0.5, color: AppColors.lineSoft);
  }
}

/// 底部“图层与工具”面板：卫星影像 / 山体阴影 / 降水雷达（默认关，打开才运行）/
/// 海拔剖面 / 公里数 / 语音播报 / 测距 / 原路返回。
class _MapToolsSheet extends StatefulWidget {
  const _MapToolsSheet({
    required this.radarOn,
    required this.radarLoading,
    required this.profileOn,
    required this.profileAvailable,
    required this.kmOn,
    required this.kmAvailable,
    required this.voiceOn,
    required this.satelliteOn,
    required this.hillshadeOn,
    required this.onToggleRadar,
    required this.onToggleProfile,
    required this.onToggleKm,
    required this.onToggleVoice,
    required this.onToggleSatellite,
    required this.onToggleHillshade,
    required this.onMeasure,
    required this.onReturnBack,
    required this.markerCounts,
    required this.onTerrain3d,
  });

  final bool radarOn;
  final bool radarLoading;
  final bool profileOn;
  final bool profileAvailable;
  final bool kmOn;
  final bool kmAvailable;
  final bool voiceOn;
  final bool satelliteOn;
  final bool hillshadeOn;
  final VoidCallback onToggleRadar;
  final VoidCallback onToggleProfile;
  final VoidCallback onToggleKm;
  final VoidCallback onToggleVoice;
  final VoidCallback onToggleSatellite;
  final VoidCallback onToggleHillshade;
  final VoidCallback onMeasure;
  final VoidCallback onReturnBack;
  final Map<MarkerKind, int> markerCounts;
  final VoidCallback onTerrain3d;

  @override
  State<_MapToolsSheet> createState() => _MapToolsSheetState();
}

class _MapToolsSheetState extends State<_MapToolsSheet> {
  late bool _radar = widget.radarOn;
  late bool _profile = widget.profileOn;
  late bool _km = widget.kmOn;
  late bool _voice = widget.voiceOn;
  late bool _satellite = widget.satelliteOn;
  late bool _hillshade = widget.hillshadeOn;

  Widget _row({
    required IconData icon,
    required String title,
    Widget? trailing,
    VoidCallback? onTap,
    bool loading = false,
  }) {
    return AppPressable(
      onTap: onTap,
      pressedScale: 0.99,
      borderRadius: BorderRadius.circular(AppRadius.control),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 9),
        child: Row(
          children: [
            SizedBox(
              width: 22,
              child: Center(
                child: loading
                    ? const AlpineLoader(size: 15)
                    : Icon(icon, size: 19, color: AppColors.inkSub),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                title,
                style: AppText.label.copyWith(
                  color: AppColors.ink,
                  fontWeight: FontWeight.w500,
                ),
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
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.85,
        ),
        child: Container(
          margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(AppRadius.card),
            boxShadow: AppShadows.floating,
          ),
          child: SingleChildScrollView(
            physics: const BouncingScrollPhysics(),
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
                  icon: AppIcons.satellite,
                  title: '卫星影像',
                  trailing: CupertinoSwitch(
                    value: _satellite,
                    activeTrackColor: AppColors.forest,
                    onChanged: (_) {
                      setState(() => _satellite = !_satellite);
                      widget.onToggleSatellite();
                    },
                  ),
                  onTap: () {
                    setState(() => _satellite = !_satellite);
                    widget.onToggleSatellite();
                  },
                ),
                _row(
                  icon: AppIcons.hillshade,
                  title: '山体阴影',
                  trailing: CupertinoSwitch(
                    value: _hillshade,
                    activeTrackColor: AppColors.forest,
                    onChanged: (_) {
                      setState(() => _hillshade = !_hillshade);
                      widget.onToggleHillshade();
                    },
                  ),
                  onTap: () {
                    setState(() => _hillshade = !_hillshade);
                    widget.onToggleHillshade();
                  },
                ),
                if (widget.markerCounts.isNotEmpty)
                  _row(
                    icon: AppIcons.marker,
                    title: '标注点分类',
                    trailing: ValueListenableBuilder<Set<MarkerKind>>(
                      valueListenable: MapLayerPrefs.markerKinds,
                      builder: (_, selected, _) => Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            selected.isEmpty ? '全部' : '已选 ${selected.length} 类',
                            style: AppText.bodySmall.copyWith(
                              color: AppColors.inkSub,
                            ),
                          ),
                          const SizedBox(width: 2),
                          const Icon(
                            AppIcons.chevronRight,
                            size: 18,
                            color: AppColors.inkTertiary,
                          ),
                        ],
                      ),
                    ),
                    onTap: () {
                      final nav = Navigator.of(context);
                      nav.pop();
                      unawaited(
                        _showMarkerKindSheet(nav.context, widget.markerCounts),
                      );
                    },
                  ),
                Container(
                  height: 0.5,
                  margin: const EdgeInsets.symmetric(vertical: 8),
                  color: AppColors.lineSoft,
                ),
                _row(
                  icon: AppIcons.rain,
                  title: '降水雷达',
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
                if (widget.kmAvailable)
                  _row(
                    icon: AppIcons.kilometer,
                    title: '公里数',
                    trailing: CupertinoSwitch(
                      value: _km,
                      activeTrackColor: AppColors.forest,
                      onChanged: (_) {
                        setState(() => _km = !_km);
                        widget.onToggleKm();
                      },
                    ),
                    onTap: () {
                      setState(() => _km = !_km);
                      widget.onToggleKm();
                    },
                  ),
                _row(
                  icon: AppIcons.voice,
                  title: '语音播报',
                  trailing: CupertinoSwitch(
                    value: _voice,
                    activeTrackColor: AppColors.forest,
                    onChanged: (_) {
                      setState(() => _voice = !_voice);
                      widget.onToggleVoice();
                    },
                  ),
                  onTap: () {
                    setState(() => _voice = !_voice);
                    widget.onToggleVoice();
                  },
                ),
                _row(
                  icon: AppIcons.terrain3d,
                  title: '3D 地形',
                  trailing: const Icon(
                    AppIcons.chevronRight,
                    size: 18,
                    color: AppColors.inkTertiary,
                  ),
                  onTap: () {
                    Navigator.of(context).pop();
                    widget.onTerrain3d();
                  },
                ),
                _row(
                  icon: AppIcons.ruler,
                  title: '测距',
                  trailing: const Icon(
                    AppIcons.chevronRight,
                    size: 18,
                    color: AppColors.inkTertiary,
                  ),
                  onTap: () {
                    Navigator.of(context).pop();
                    widget.onMeasure();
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
                  borderRadius: BorderRadius.circular(AppRadius.control),
                  semanticLabel: '原路返回',
                  child: Container(
                    height: 46,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: AppColors.forest.withValues(alpha: 0.10),
                      borderRadius: BorderRadius.circular(AppRadius.control),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          AppIcons.undo,
                          size: 18,
                          color: AppColors.forest,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '原路返回',
                          style: AppText.label.copyWith(
                            color: AppColors.forest,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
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
        border: Border.all(
          color: AppColors.line.withValues(alpha: 0.8),
          width: 0.6,
        ),
      ),
      child: ValueListenableBuilder<({String label, double width})>(
        valueListenable: scale,
        builder: (_, s, __) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '© 高德地图',
              style: AppText.caption.copyWith(color: AppColors.inkSub),
            ),
            if (s.label.isNotEmpty) ...[
              const SizedBox(width: 5),
              Container(
                width: 0.5,
                height: 10,
                color: AppColors.inkSub.withValues(alpha: 0.2),
              ),
              const SizedBox(width: 5),
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    s.label,
                    style: AppText.captionStrong.copyWith(
                      height: 1.05,
                      color: AppColors.inkSub,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Container(
                    width: s.width.clamp(20.0, 72.0),
                    height: 1.8,
                    color: AppColors.inkSub,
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
/// - 常态只保留当前状态、距终点与预计到达；拐弯提示仅在临近时出现；
/// - 日落只在剩余不足 30 分钟或已过时提醒，安全时不再常驻；
/// - 远离轨迹或无定位时压成状态条，明确说明定位进度、失败原因或距离。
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
    required this.inTrack,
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
  final bool inTrack;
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
    final showRetry = shouldShowLocationRetry(
      hasLocation: hasLocation,
      stale: isStale,
      hasError: locErr != null,
    );
    final offset = p?.offsetMeters;
    final String? rejoinDirection = offTrack && me != null
        ? compassDirection(
            bearingDegrees(
              me!.latitude,
              me!.longitude,
              p.point.lat,
              p.point.lng,
            ),
          )
        : null;

    final status = trackStatusInfo(
      hasLocation: hasLocation,
      locating: locating,
      locErr: locErr,
      stale: isStale,
      nearTrack: nearTrack,
      offTrack: offTrack,
      onTrack: inTrack,
      offsetMeters: offset,
      rejoinDirection: rejoinDirection,
    );

    // 状态标签 + 说明行：所有顶部状态统一按同一结构展示。
    final statusColor = switch (status.kind) {
      TrackStatusKind.locating => AppColors.forest,
      TrackStatusKind.locFailed => AppColors.danger,
      TrackStatusKind.stale || TrackStatusKind.offTrack => _offColor,
      TrackStatusKind.onTrack => AppColors.forest,
      TrackStatusKind.nearTrack || TrackStatusKind.away => AppColors.inkSub,
    };
    final statusBg = switch (status.kind) {
      TrackStatusKind.locating => AppColors.forest.withValues(alpha: 0.09),
      TrackStatusKind.locFailed => AppColors.danger.withValues(alpha: 0.09),
      TrackStatusKind.stale || TrackStatusKind.offTrack => _offBg,
      TrackStatusKind.onTrack => AppColors.forest.withValues(alpha: 0.10),
      TrackStatusKind.nearTrack || TrackStatusKind.away => AppColors.surfaceAlt,
    };
    final statusIcon = switch (status.kind) {
      TrackStatusKind.locating => AppIcons.myLocation,
      TrackStatusKind.locFailed ||
      TrackStatusKind.stale ||
      TrackStatusKind.offTrack => AppIcons.warning,
      TrackStatusKind.onTrack => AppIcons.check,
      TrackStatusKind.nearTrack || TrackStatusKind.away => AppIcons.route,
    };
    final statusDetailColor = switch (status.kind) {
      TrackStatusKind.locFailed => AppColors.danger,
      TrackStatusKind.stale || TrackStatusKind.offTrack => _offColor,
      TrackStatusKind.locating ||
      TrackStatusKind.onTrack ||
      TrackStatusKind.nearTrack ||
      TrackStatusKind.away => AppColors.inkSub,
    };

    final statusChip = _StatusChip(
      icon: statusIcon,
      text: status.label,
      color: statusColor,
      bg: statusBg,
      loading: status.kind == TrackStatusKind.locating,
    );

    // 偏航时右侧已有「回轨迹」动作按钮，说明只留距离，避免同一语义重复三遍。
    final detailText = offTrack && rejoinDirection != null && offset != null
        ? '距轨迹 ${_fmtDist(offset)}'
        : status.detail;

    final Widget? retryChip =
        showRetry && status.kind != TrackStatusKind.locating
        ? AppPressable(
            onTap: locating ? null : onRetry,
            borderRadius: BorderRadius.circular(8),
            semanticLabel: locationRetryLabel(locating),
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
                    locationRetryLabel(locating),
                    style: AppText.label.copyWith(
                      color: locating
                          ? AppColors.inkTertiary
                          : AppColors.forest,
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
    // 预计到达与终点日落联动：留给下山的时间不够时明确提醒。
    DateTime? sunset;
    int? sunsetMargin;
    if (showDetails && points.isNotEmpty) {
      sunset = sunTimes(
        day: now,
        lat: points.last.lat,
        lng: points.last.lng,
      )?.sunset;
      if (sunset != null) {
        sunsetMargin = sunset
            .difference(now.add(Duration(minutes: d.continueMinutes)))
            .inMinutes;
      }
    }
    final sunsetWarn = sunsetMargin != null && sunsetMargin < 30;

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
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: statusChip,
                ),
              ),
              if (retryChip != null) ...[
                const SizedBox(width: 8),
                retryChip,
              ] else if (offTrack && rejoinDirection != null) ...[
                const SizedBox(width: 8),
                AppPressable(
                  onTap: onRejoin,
                  borderRadius: BorderRadius.circular(10),
                  semanticLabel: '查看回到轨迹的路线',
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      color: _offColor,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          AppIcons.myLocation,
                          size: 13,
                          color: AppColors.snow,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          '回轨迹',
                          style: AppText.label.copyWith(color: AppColors.snow),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
          if (detailText != null) ...[
            const SizedBox(height: 6),
            Text(
              detailText,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: AppText.meta.copyWith(
                color: statusDetailColor,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
          if (showDetails) ...[
            const SizedBox(height: 9),
            Container(
              height: 0.5,
              color: AppColors.line.withValues(alpha: 0.8),
            ),
            const SizedBox(height: 9),
            Opacity(
              opacity: isStale ? 0.45 : 1,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // 行进主指标：距终点 / 剩余爬升 / 预计到达
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: _Metric(
                          label: '距终点',
                          value: _fmtDist(d.continueDist),
                        ),
                      ),
                      const _MetricDivider(),
                      Expanded(
                        child: _Metric(
                          label: '剩余爬升',
                          value: '${d.continueAscent.round()} m',
                        ),
                      ),
                      const _MetricDivider(),
                      Expanded(
                        child: _Metric(
                          label: '预计到达',
                          value: _clock(now, d.continueMinutes),
                        ),
                      ),
                    ],
                  ),
                  if (sunsetWarn && sunset != null) ...[
                    const SizedBox(height: 7),
                    Row(
                      children: [
                        Icon(AppIcons.sunny, size: 15, color: _offColor),
                        const SizedBox(width: 5),
                        Expanded(
                          child: Text(
                            sunsetMargin >= 0
                                ? '日落 ${two(sunset.hour)}:${two(sunset.minute)} · 距日落不足 30 分钟'
                                : '日落 ${two(sunset.hour)}:${two(sunset.minute)} · 预计到达已过日落',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppText.label.copyWith(
                              color: _offColor,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                  if (turn != null) ...[
                    const SizedBox(height: 9),
                    Row(
                      children: [
                        Icon(
                          turn.left ? AppIcons.turnLeft : AppIcons.turnRight,
                          size: 15,
                          color: AppColors.ink,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          '前方 ${_fmtDist(turn.distanceMeters)} 后${turn.left ? '左转' : '右转'}',
                          style: AppText.label.copyWith(
                            color: AppColors.ink,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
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

/// 顶部状态条里的状态标签：所有状态共用同一胶囊结构与字重。
class _StatusChip extends StatelessWidget {
  const _StatusChip({
    required this.icon,
    required this.text,
    required this.color,
    required this.bg,
    this.loading = false,
  });

  final IconData icon;
  final String text;
  final Color color;
  final Color bg;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (loading)
            const AlpineLoader(size: 12)
          else
            Icon(icon, size: 13, color: color),
          const SizedBox(width: 4),
          Text(
            text,
            style: AppText.label.copyWith(
              color: color,
              fontWeight: FontWeight.w700,
            ),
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
          style: AppText.metric.copyWith(color: AppColors.ink),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppText.bodySmall.copyWith(
            color: AppColors.inkSub,
            fontWeight: FontWeight.w500,
            height: 1.3,
          ),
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
      height: 30,
      margin: const EdgeInsets.only(right: 10),
      color: AppColors.line,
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
      for (var i = 0; i < 5; i++) frames[(i * (frames.length - 1) / 4).round()],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final t = timeline;
    final f = frame;
    final hasTimeline = f != null && frames.length > 1;
    final title = (t?.hasForecast ?? false) ? '降水预报' : '降水雷达';
    final frameText = f == null
        ? ''
        : '${_hm(f.time)}${f.forecast ? ' 预报' : ''}';
    final fallback = loading ? '正在加载天气图层…' : (t == null ? '离线或暂无雷达图层' : '');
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
            Text(title, style: AppText.label.copyWith(color: AppColors.ink)),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppText.bodySmall.copyWith(color: AppColors.inkSub),
              ),
            ),
            if (frameText.isNotEmpty)
              Text(
                frameText,
                style: AppText.label.copyWith(color: AppColors.ink),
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
              Text(title, style: AppText.label.copyWith(color: AppColors.ink)),
              const Spacer(),
              if (frameText.isNotEmpty)
                Text(
                  frameText,
                  style: AppText.label.copyWith(
                    color: AppColors.ink,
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
                style: AppText.bodySmall.copyWith(
                  color: AppColors.inkSub,
                  height: 1.25,
                ),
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
                      playing ? AppIcons.pause : AppIcons.play,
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
                            overlayShape: const RoundSliderOverlayShape(
                              overlayRadius: 9,
                            ),
                            thumbShape: const RoundSliderThumbShape(
                              enabledThumbRadius: 5,
                            ),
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
                                style: AppText.caption.copyWith(
                                  color: tf.forecast
                                      ? AppColors.blue
                                      : AppColors.inkSub,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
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
                Text(
                  '弱',
                  style: AppText.caption.copyWith(color: AppColors.inkSub),
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: Container(
                    height: 5,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(3),
                      // 与 LibreWXR 实际回波瓦片取到的调色板一致：浅青 → 蓝 → 深蓝
                      gradient: const LinearGradient(
                        colors: AppColors.radarRamp,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 5),
                Text(
                  '强',
                  style: AppText.caption.copyWith(color: AppColors.inkSub),
                ),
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
    // 默认只留标题；点选或行进中才显示当前里程与海拔读数
    final String? readout = sel != null
        ? '${(sel / 1000).toStringAsFixed(2)} km · 海拔 ${_eleAt(sel).round()} m'
        : (user != null
              ? '已走 ${(user / 1000).toStringAsFixed(2)} km · 海拔 ${_eleAt(user).round()} m'
              : null);

    final header = Row(
      children: [
        Text('海拔剖面', style: AppText.label.copyWith(color: AppColors.ink)),
        if (readout != null) ...[
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              readout,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.right,
              style: AppText.bodySmall.copyWith(
                color: AppColors.inkSub,
                fontWeight: FontWeight.w500,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ],
    );

    return GlassSurface(
      borderRadius: BorderRadius.circular(16),
      blur: widget.blur,
      padding: const EdgeInsets.fromLTRB(12, 7, 12, 7),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header,
          const SizedBox(height: 3),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (d) => _selectAt(d.localPosition.dx),
            onHorizontalDragUpdate: (d) => _selectAt(d.localPosition.dx),
            child: SizedBox(
              key: _chartKey,
              height: 50,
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
        5 + (1 - ((e - minEle) / range).clamp(0.0, 1.0)) * (chartH - 10);

    final grid = Paint()
      ..color = AppColors.line.withValues(alpha: 0.62)
      ..strokeWidth = 0.8;
    for (double x = 0; x < w; x += 7) {
      canvas.drawLine(
        Offset(x, chartH * 0.5),
        Offset(math.min(x + 3, w), chartH * 0.5),
        grid,
      );
    }
    canvas.drawLine(
      Offset(0, chartH),
      Offset(w, chartH),
      Paint()
        ..color = AppColors.line.withValues(alpha: 0.95)
        ..strokeWidth = 0.9,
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
    // 与轨迹详情页完整剖面共用 AppElevationPaint：色阶、填充、描边、阴影完全一致
    final plot = Rect.fromLTWH(0, 0, w, chartH);
    canvas.drawPath(area, AppElevationPaint.fill(plot));
    canvas.drawPath(line, AppElevationPaint.shadow(strokeWidth: 5.0));
    canvas.drawPath(line, AppElevationPaint.line(plot, strokeWidth: 2.2));

    // 最高/最低点：直接在曲线对应位置标出海拔，替代顶部范围数字
    var hiIdx = 0;
    var loIdx = 0;
    for (var i = 1; i < samples.length; i++) {
      if (samples[i].ele > samples[hiIdx].ele) hiIdx = i;
      if (samples[i].ele < samples[loIdx].ele) loIdx = i;
    }
    void drawExtremum(int idx, {required bool high}) {
      final s = samples[idx];
      final x = xOf(s.dist);
      final y = yOf(s.ele);
      final color = high ? AppColors.sunriseInk : AppColors.forest;
      canvas.drawCircle(Offset(x, y), 4.2, Paint()..color = AppColors.surface);
      canvas.drawCircle(Offset(x, y), 2.6, Paint()..color = color);
      final tp = TextPainter(
        text: TextSpan(
          text: '${s.ele.round()}',
          style: AppText.caption.copyWith(
            color: color,
            fontWeight: FontWeight.w700,
            height: 1.0,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      var left = x + 6;
      if (left + tp.width > w - 1) left = x - 6 - tp.width;
      left = left.clamp(0.0, math.max(0.0, w - tp.width)).toDouble();
      final top = high ? 0.5 : math.max(0.5, chartH - tp.height - 0.5);
      tp.paint(canvas, Offset(left, top));
    }

    drawExtremum(loIdx, high: false);
    drawExtremum(hiIdx, high: true);

    // 当前轨迹位置：蓝色竖线 + 蓝点
    final u = userDist;
    if (u != null && u >= 0 && u <= totalDist) {
      final ux = xOf(u);
      final uy = yOf(_eleAt(u));
      canvas.drawLine(
        Offset(ux, 0),
        Offset(ux, chartH),
        Paint()
          ..color = AppColors.blue.withValues(alpha: 0.55)
          ..strokeWidth = 1.4,
      );
      canvas.drawCircle(
        Offset(ux, uy),
        6.5,
        Paint()..color = AppColors.blue.withValues(alpha: 0.16),
      );
      canvas.drawCircle(Offset(ux, uy), 3.8, Paint()..color = AppColors.blue);
      canvas.drawCircle(
        Offset(ux, uy),
        3.8,
        Paint()
          ..color = AppColors.snow
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
    }

    // 选中游标：日出橙圆点 + 细竖线
    final s = selDist;
    if (s != null && s >= 0 && s <= totalDist) {
      final sx = xOf(s);
      final sy = yOf(_eleAt(s));
      canvas.drawLine(
        Offset(sx, 0),
        Offset(sx, chartH),
        Paint()
          ..color = AppColors.forestDeep.withValues(alpha: 0.55)
          ..strokeWidth = 1.2,
      );
      canvas.drawCircle(
        Offset(sx, sy),
        7.5,
        Paint()..color = AppColors.sunrise.withValues(alpha: 0.22),
      );
      canvas.drawCircle(
        Offset(sx, sy),
        4.2,
        Paint()..color = AppColors.sunrise,
      );
      canvas.drawCircle(
        Offset(sx, sy),
        4.2,
        Paint()
          ..color = AppColors.snow
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6,
      );
    }

    // 距离轴：起点 0，终点总里程
    const labelStyle = AppText.caption;
    void drawLabel(String text, double x, {bool alignRight = false}) {
      final tp = TextPainter(
        text: TextSpan(text: text, style: labelStyle),
        textDirection: TextDirection.ltr,
      )..layout();
      final dx =
          (alignRight
                  ? (x - tp.width).clamp(0.0, math.max(0.0, w - tp.width))
                  : x.clamp(0.0, math.max(0.0, w - tp.width)))
              .toDouble();
      tp.paint(canvas, Offset(dx, chartH + 1));
    }

    drawLabel('0', 0);
    final km = totalDist / 1000;
    drawLabel(
      '${km.toStringAsFixed(km >= 10 ? 1 : 2)} km',
      w,
      alignRight: true,
    );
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
