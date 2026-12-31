import '../models/track_models.dart';

/// 标注点语义分类：按名称 / 描述的常见关键词识别，未知归入 [other]。
enum MarkerKind {
  water,
  camp,
  peak,
  junction,
  parking,
  toilet,
  supply,
  viewpoint,
  shelter,
  village,
  transit,
  other,
}

/// 分类展示名。
String markerKindLabel(MarkerKind kind) => switch (kind) {
  MarkerKind.water => '水源',
  MarkerKind.camp => '营地',
  MarkerKind.peak => '山峰',
  MarkerKind.junction => '岔路',
  MarkerKind.parking => '停车',
  MarkerKind.toilet => '厕所',
  MarkerKind.supply => '补给',
  MarkerKind.viewpoint => '观景',
  MarkerKind.shelter => '亭庙',
  MarkerKind.village => '村落',
  MarkerKind.transit => '车站',
  MarkerKind.other => '记录',
};

/// 关键词按匹配优先级排列：更具体的类别在前，避免「观景台」被归到亭庙。
const List<(MarkerKind, List<String>)> _rules = [
  (MarkerKind.toilet, ['厕所', '卫生间', '洗手间', '公厕', '解手', 'wc']),
  (MarkerKind.parking, ['停车场', '停车', '泊车', '车位']),
  (MarkerKind.junction, ['岔路', '岔口', '三岔', '分岔', '路口', '叉路', '拐弯', '转角']),
  (
    MarkerKind.water,
    [
      '水源',
      '取水',
      '补水',
      '山泉',
      '泉水',
      '泉眼',
      '泉',
      '溪',
      '瀑布',
      '水井',
      '井水',
      '水潭',
      '水库',
      '河边',
    ],
  ),
  (MarkerKind.camp, ['营地', '露营', '扎营', '宿营', '帐篷']),
  (
    MarkerKind.supply,
    ['补给', '商店', '超市', '小卖部', '小卖', '农家', '饭店', '餐厅', '餐', '茶棚', '驿站', '售卖'],
  ),
  (
    MarkerKind.viewpoint,
    ['观景', '展望', '视野', '拍照', '摄影', '打卡', '景点', '风景', '看台'],
  ),
  (MarkerKind.shelter, ['亭', '庙', '寺', '庵', '祠', '避雨', '庇护', '棚', '洞']),
  (MarkerKind.peak, ['峰', '顶', '垭口', '山口', '山脊', '岭', '尖', '最高点']),
  (MarkerKind.village, ['村', '寨', '庄', '屯', '古镇', '民居', '农户', '屋']),
  (MarkerKind.transit, ['公交', '车站', '地铁', '渡口', '码头', '站牌', '火车站', '高铁']),
];

/// 标注点分类：拼接名称与描述后按关键词识别。
MarkerKind markerKindOf(TrackMarker marker) =>
    markerKindOfText('${marker.name} ${marker.desc ?? ''}');

/// 文本分类：空文本返回 [MarkerKind.other]。
MarkerKind markerKindOfText(String text) {
  final t = text.trim().toLowerCase();
  if (t.isEmpty) return MarkerKind.other;
  for (final (kind, keywords) in _rules) {
    for (final k in keywords) {
      if (t.contains(k)) return kind;
    }
  }
  return MarkerKind.other;
}

/// 轨迹现有标注点中出现的类别，按枚举顺序去重。
List<MarkerKind> markerKindsPresent(Iterable<TrackMarker> markers) {
  final set = <MarkerKind>{
    for (final m in markers)
      if (m.name.trim().isNotEmpty || (m.desc ?? '').trim().isNotEmpty)
        markerKindOf(m),
  };
  return [
    for (final k in MarkerKind.values)
      if (set.contains(k)) k,
  ];
}

/// 按类别筛选标注点；[kinds] 为空表示不过滤，返回原列表。
List<TrackMarker> filterMarkersByKinds(
  List<TrackMarker> markers,
  Set<MarkerKind> kinds,
) {
  if (kinds.isEmpty) return markers;
  return [
    for (final m in markers)
      if (kinds.contains(markerKindOf(m))) m,
  ];
}
