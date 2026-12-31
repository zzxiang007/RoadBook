part of '../track_detail_page.dart';

/// 长按取点弹层的操作结果。
enum _PickAction { measure }

/// 长按取点底部弹层：显示 WGS-84 坐标、海拔与轨迹关系，可复制坐标或进入测距。
Future<_PickAction?> _showPickPointSheet(
  BuildContext context, {
  required LatLng gcj,
  required TrackProjection? projection,
  required String trackTitle,
}) {
  return showModalBottomSheet<_PickAction>(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.18),
    builder: (_) => _PickPointSheet(
      gcj: gcj,
      projection: projection,
      trackTitle: trackTitle,
    ),
  );
}

class _PickPointSheet extends StatefulWidget {
  const _PickPointSheet({
    required this.gcj,
    required this.projection,
    required this.trackTitle,
  });

  final LatLng gcj;
  final TrackProjection? projection;
  final String trackTitle;

  @override
  State<_PickPointSheet> createState() => _PickPointSheetState();
}

class _PickPointSheetState extends State<_PickPointSheet> {
  late final LatLng _wgs = gcj02ToWgs84(
    widget.gcj.latitude,
    widget.gcj.longitude,
  );
  double? _ele;
  bool _eleLoading = true;
  bool _copied = false;
  Timer? _copyTimer;

  @override
  void initState() {
    super.initState();
    unawaited(_loadElevation());
  }

  @override
  void dispose() {
    _copyTimer?.cancel();
    super.dispose();
  }

  Future<void> _loadElevation() async {
    double? ele;
    try {
      final online = await NativeBridge.isNetworkAvailable();
      ele = await ContourService.elevationAt(
        widget.gcj.latitude,
        widget.gcj.longitude,
        allowNetwork: online,
      );
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _ele = ele;
      _eleLoading = false;
    });
  }

  Future<void> _copy() async {
    final text = buildPickShareText(
      trackTitle: widget.trackTitle,
      wgs: _wgs,
      elevation: _ele,
      projection: widget.projection,
    );
    try {
      await Clipboard.setData(ClipboardData(text: text));
    } catch (_) {
      if (mounted) showIosToast(context, '复制失败，请稍后重试');
      return;
    }
    if (!mounted) return;
    AppHaptics.success();
    _copyTimer?.cancel();
    setState(() => _copied = true);
    _copyTimer = Timer(const Duration(milliseconds: 1600), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    final relation = pickTrackRelation(widget.projection);
    return Container(
      decoration: const BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(AppRadius.card),
        ),
      ),
      padding: EdgeInsets.fromLTRB(18, 10, 18, 16 + bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 38,
              height: 4,
              decoration: BoxDecoration(
                color: AppColors.line,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: AppColors.forest.withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  AppIcons.location,
                  size: 18,
                  color: AppColors.forest,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '地图取点',
                  style: AppText.headline.copyWith(color: AppColors.ink),
                ),
              ),
              AppPressable(
                onTap: () => Navigator.of(context).maybePop(),
                borderRadius: BorderRadius.circular(16),
                pressedScale: 0.9,
                haptic: false,
                semanticLabel: '关闭',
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
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: AppColors.surfaceAlt,
              borderRadius: BorderRadius.circular(AppRadius.control),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _PickInfoRow(
                  label: '坐标',
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        formatPickCoord(_wgs),
                        style: AppText.labelStrong.copyWith(
                          color: AppColors.ink,
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.surface,
                          borderRadius: BorderRadius.circular(AppRadius.pill),
                          border: Border.all(color: AppColors.lineSoft),
                        ),
                        child: Text(
                          'WGS-84',
                          style: AppText.captionStrong.copyWith(
                            color: AppColors.inkSub,
                            height: 1.1,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                _PickInfoRow(
                  label: '海拔',
                  child: _eleLoading
                      ? const Padding(
                          padding: EdgeInsets.symmetric(vertical: 2),
                          child: AlpineLoader(size: 14),
                        )
                      : Text(
                          _ele == null || !_ele!.isFinite
                              ? '暂无数据'
                              : '${_ele!.round()} m',
                          style: AppText.labelStrong.copyWith(
                            color: _ele == null
                                ? AppColors.inkSub
                                : AppColors.ink,
                          ),
                        ),
                ),
                if (relation != null) ...[
                  const SizedBox(height: 8),
                  _PickInfoRow(
                    label: '位置',
                    child: Text(
                      relation,
                      style: AppText.bodySmall.copyWith(color: AppColors.ink),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _PickSheetButton(
                  icon: _copied ? AppIcons.checkMark : AppIcons.copy,
                  label: _copied ? '已复制' : '复制坐标',
                  onTap: _copy,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _PickSheetButton(
                  icon: AppIcons.ruler,
                  label: '测距',
                  primary: true,
                  onTap: () => Navigator.of(context).pop(_PickAction.measure),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _PickInfoRow extends StatelessWidget {
  const _PickInfoRow({required this.label, required this.child});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 42,
          child: Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              label,
              style: AppText.bodySmall.copyWith(color: AppColors.inkSub),
            ),
          ),
        ),
        Expanded(child: child),
      ],
    );
  }
}

class _PickSheetButton extends StatelessWidget {
  const _PickSheetButton({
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
    final fg = primary ? Colors.white : AppColors.ink;
    return AppPressable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.control),
      pressedScale: 0.97,
      semanticLabel: label,
      child: Container(
        height: 48,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: primary ? AppColors.forest : AppColors.surfaceAlt,
          borderRadius: BorderRadius.circular(AppRadius.control),
          border: Border.all(
            color: primary ? AppColors.forest : AppColors.lineSoft,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 17, color: fg),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppText.labelStrong.copyWith(color: fg),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 测距时顶部提示 / 结果条：未选终点显示引导，选好两端显示直线距离与方位。
class _MeasureBar extends StatelessWidget {
  const _MeasureBar({
    required this.start,
    required this.end,
    required this.onClose,
  });

  final LatLng? start;
  final LatLng? end;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final summary = start != null && end != null
        ? measureSummary(start!, end!)
        : null;
    final hint = start == null
        ? '点地图选择测距起点'
        : (end == null ? '点地图选择测距终点' : null);
    return GlassSurface(
      borderRadius: BorderRadius.circular(18),
      padding: const EdgeInsets.fromLTRB(12, 5, 5, 5),
      blur: 12,
      child: Row(
        children: [
          const Icon(AppIcons.ruler, size: 17, color: AppColors.forest),
          const SizedBox(width: 8),
          Expanded(
            child: hint != null
                ? Text(
                    hint,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.label.copyWith(color: AppColors.ink),
                  )
                : Row(
                    children: [
                      Text(
                        '直线距离',
                        style: AppText.bodySmall.copyWith(
                          color: AppColors.inkSub,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          summary ?? '',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.metricSmall.copyWith(
                            color: AppColors.ink,
                          ),
                        ),
                      ),
                    ],
                  ),
          ),
          AppPressable(
            onTap: onClose,
            borderRadius: BorderRadius.circular(16),
            pressedScale: 0.9,
            semanticLabel: '结束测距',
            child: const SizedBox(
              width: 34,
              height: 34,
              child: Center(
                child: Icon(
                  AppIcons.close,
                  size: 18,
                  color: AppColors.inkTertiary,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 长按取点标记：森林绿圆点。
class _PickPin extends StatelessWidget {
  const _PickPin();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Container(
        width: 28,
        height: 28,
        decoration: BoxDecoration(
          color: AppColors.forest,
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white, width: 2.4),
          boxShadow: AppShadows.marker,
        ),
        child: const Center(
          child: Icon(AppIcons.location, size: 14, color: Colors.white),
        ),
      ),
    );
  }
}

/// 测距端点标记（A / B）。
class _MeasurePin extends StatelessWidget {
  const _MeasurePin({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Container(
        width: 28,
        height: 28,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white, width: 2.2),
          boxShadow: AppShadows.marker,
        ),
        child: Text(
          label,
          maxLines: 1,
          softWrap: false,
          // 地图徽标是固定像素标注，不随系统字号放大
          textScaler: TextScaler.noScaling,
          style: AppText.captionStrong.copyWith(
            color: Colors.white,
            height: 1.0,
          ),
        ),
      ),
    );
  }
}

/// 测距中点距离徽标。
class _MeasureBadge extends StatelessWidget {
  const _MeasureBadge({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: IgnorePointer(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: AppColors.surface.withValues(alpha: 0.96),
            borderRadius: BorderRadius.circular(AppRadius.pill),
            border: Border.all(
              color: AppColors.forest.withValues(alpha: 0.45),
              width: 0.8,
            ),
            boxShadow: AppShadows.tiny,
          ),
          child: Text(
            text,
            maxLines: 1,
            softWrap: false,
            textScaler: TextScaler.noScaling,
            style: AppText.metricSmall.copyWith(color: AppColors.ink),
          ),
        ),
      ),
    );
  }
}

/// 统计各标注点分类数量（忽略空文本标注点）。
Map<MarkerKind, int> _markerKindCounts(Iterable<TrackMarker> markers) {
  final counts = <MarkerKind, int>{};
  for (final m in markers) {
    if (m.name.trim().isEmpty && (m.desc ?? '').trim().isEmpty) continue;
    final k = markerKindOf(m);
    counts[k] = (counts[k] ?? 0) + 1;
  }
  return counts;
}

/// 标注点分类筛选面板：多选类别，空集合代表全部显示。
Future<void> _showMarkerKindSheet(
  BuildContext context,
  Map<MarkerKind, int> counts,
) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.18),
    builder: (_) => _MarkerKindFilterSheet(counts: counts),
  );
}

/// 轨迹详情页「底图与图层」面板：卫星影像、山体阴影、标注点分类、3D 地形与测距。
class _DetailLayerSheet extends StatefulWidget {
  const _DetailLayerSheet({
    required this.onMeasure,
    required this.markerCounts,
    required this.onTerrain3d,
  });

  final VoidCallback onMeasure;
  final Map<MarkerKind, int> markerCounts;
  final VoidCallback onTerrain3d;

  @override
  State<_DetailLayerSheet> createState() => _DetailLayerSheetState();
}

class _DetailLayerSheetState extends State<_DetailLayerSheet> {
  late BaseMapLayer _base = MapLayerPrefs.base.value;
  late bool _hillshade = MapLayerPrefs.hillshade.value;

  void _toggleSatellite() {
    final next = _base == BaseMapLayer.satellite
        ? BaseMapLayer.standard
        : BaseMapLayer.satellite;
    setState(() => _base = next);
    unawaited(MapLayerPrefs.setBase(next));
  }

  void _setHillshade(bool on) {
    setState(() => _hillshade = on);
    unawaited(MapLayerPrefs.setHillshade(on));
  }

  Widget _row({
    required IconData icon,
    required String title,
    Widget? trailing,
    VoidCallback? onTap,
  }) {
    return AppPressable(
      onTap: onTap,
      pressedScale: 0.99,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 9),
        child: Row(
          children: [
            SizedBox(
              width: 22,
              child: Center(
                child: Icon(icon, size: 19, color: AppColors.inkSub),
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
    final bottom = MediaQuery.paddingOf(context).bottom;
    final kinds = [
      for (final k in MarkerKind.values)
        if (k != MarkerKind.other && (widget.markerCounts[k] ?? 0) > 0) k,
    ];
    final hasMarkers =
        kinds.isNotEmpty || (widget.markerCounts[MarkerKind.other] ?? 0) > 0;
    return Container(
      margin: EdgeInsets.fromLTRB(12, 0, 12, 12 + bottom),
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.card),
        border: Border.all(color: AppColors.lineSoft, width: 1),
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
            icon: AppIcons.satellite,
            title: '卫星影像',
            trailing: CupertinoSwitch(
              value: _base == BaseMapLayer.satellite,
              activeTrackColor: AppColors.forest,
              onChanged: (_) => _toggleSatellite(),
            ),
            onTap: _toggleSatellite,
          ),
          _row(
            icon: AppIcons.hillshade,
            title: '山体阴影',
            trailing: CupertinoSwitch(
              value: _hillshade,
              activeTrackColor: AppColors.forest,
              onChanged: _setHillshade,
            ),
            onTap: () => _setHillshade(!_hillshade),
          ),
          if (hasMarkers)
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
                Navigator.of(context).pop();
                unawaited(_showMarkerKindSheet(context, widget.markerCounts));
              },
            ),
          Container(
            height: 0.5,
            margin: const EdgeInsets.symmetric(vertical: 8),
            color: AppColors.lineSoft,
          ),
          _row(
            icon: AppIcons.terrain3d,
            title: '3D 地形',
            trailing: const Icon(
              AppIcons.chevronRight,
              size: 18,
              color: AppColors.moss,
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
              color: AppColors.moss,
            ),
            onTap: () {
              Navigator.of(context).pop();
              widget.onMeasure();
            },
          ),
        ],
      ),
    );
  }
}

class _MarkerKindFilterSheet extends StatelessWidget {
  const _MarkerKindFilterSheet({required this.counts});

  final Map<MarkerKind, int> counts;

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    final kinds = [
      for (final k in MarkerKind.values)
        if (k != MarkerKind.other && (counts[k] ?? 0) > 0) k,
    ];
    final notes = counts[MarkerKind.other] ?? 0;
    return ValueListenableBuilder<Set<MarkerKind>>(
      valueListenable: MapLayerPrefs.markerKinds,
      builder: (context, selected, _) => Container(
        margin: EdgeInsets.fromLTRB(12, 0, 12, 12 + bottom),
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(20),
          boxShadow: AppShadows.floating,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: AppColors.line,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '标注点分类',
                    style: AppText.headline.copyWith(color: AppColors.ink),
                  ),
                ),
                if (selected.isNotEmpty)
                  AppPressable(
                    onTap: () {
                      AppHaptics.selection();
                      MapLayerPrefs.setMarkerKinds(const <MarkerKind>{});
                    },
                    borderRadius: BorderRadius.circular(AppRadius.pill),
                    pressedScale: 0.95,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      child: Text(
                        '全部显示',
                        style: AppText.label.copyWith(color: AppColors.forest),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            if (kinds.isNotEmpty)
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final k in kinds)
                    _MarkerKindChip(
                      kind: k,
                      count: counts[k]!,
                      selected: selected.contains(k),
                    ),
                ],
              ),
            if (notes > 0) ...[
              if (kinds.isNotEmpty) const SizedBox(height: 12),
              Row(
                children: [
                  Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: AppColors.inkTertiary.withValues(alpha: 0.85),
                        width: 2,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '其他记录 $notes',
                    style: AppText.bodySmall.copyWith(
                      color: AppColors.inkTertiary,
                    ),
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

class _MarkerKindChip extends StatelessWidget {
  const _MarkerKindChip({
    required this.kind,
    required this.count,
    required this.selected,
  });

  final MarkerKind kind;
  final int count;
  final bool selected;

  void _toggle() {
    AppHaptics.selection();
    final next = Set<MarkerKind>.of(MapLayerPrefs.markerKinds.value);
    if (!next.remove(kind)) next.add(kind);
    MapLayerPrefs.setMarkerKinds(next);
  }

  @override
  Widget build(BuildContext context) {
    final color = _markerKindColor(kind);
    return AppPressable(
      onTap: _toggle,
      borderRadius: BorderRadius.circular(AppRadius.pill),
      pressedScale: 0.95,
      haptic: false,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: selected
              ? color.withValues(alpha: 0.12)
              : AppColors.surfaceAlt,
          borderRadius: BorderRadius.circular(AppRadius.pill),
          border: Border.all(
            color: selected
                ? color.withValues(alpha: 0.55)
                : AppColors.lineSoft,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              _markerKindIcon(kind),
              size: 16,
              color: selected ? color : AppColors.inkSub,
            ),
            const SizedBox(width: 5),
            Text(
              markerKindLabel(kind),
              style: AppText.label.copyWith(
                color: AppColors.ink,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
            const SizedBox(width: 4),
            Text(
              '$count',
              style: AppText.caption.copyWith(color: AppColors.inkSub),
            ),
          ],
        ),
      ),
    );
  }
}

/// 取点 / 测距图层：测距中画 A→B 虚线、端点与中点距离徽标；纯取点只画取点标记。
List<Widget> _pickMeasureLayers({
  required LatLng? anchor,
  required LatLng? end,
  required bool measuring,
}) {
  final markers = <Marker>[];
  final polylines = <Polyline>[];
  if (measuring) {
    if (anchor != null && end != null) {
      polylines.add(
        Polyline(
          points: [anchor, end],
          strokeWidth: 2.6,
          color: AppColors.sunrise,
          pattern: StrokePattern.dashed(segments: const [7, 5]),
          strokeCap: StrokeCap.round,
        ),
      );
    }
    if (anchor != null) {
      markers.add(
        Marker(
          point: anchor,
          width: 30,
          height: 30,
          child: const _MeasurePin(label: 'A', color: AppColors.forest),
        ),
      );
    }
    if (end != null) {
      markers.add(
        Marker(
          point: end,
          width: 30,
          height: 30,
          child: const _MeasurePin(label: 'B', color: AppColors.sunrise),
        ),
      );
    }
    if (anchor != null && end != null) {
      final mid = LatLng(
        (anchor.latitude + end.latitude) / 2,
        (anchor.longitude + end.longitude) / 2,
      );
      markers.add(
        Marker(
          point: mid,
          width: 170,
          height: 32,
          child: _MeasureBadge(text: measureSummary(anchor, end)),
        ),
      );
    }
  } else if (anchor != null) {
    markers.add(
      Marker(point: anchor, width: 30, height: 30, child: const _PickPin()),
    );
  }
  return [
    if (polylines.isNotEmpty) PolylineLayer(polylines: polylines),
    if (markers.isNotEmpty) MarkerLayer(markers: markers),
  ];
}
