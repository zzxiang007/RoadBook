import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/marker_kind.dart';

/// 底图样式：标准矢量底图 / 高德卫星影像。
enum BaseMapLayer { standard, satellite }

/// 底图与山体阴影开关：全局持久化，轨迹详情页与徒步详情页共用。
class MapLayerPrefs {
  MapLayerPrefs._();

  static const String _baseKey = 'rb.map.base';
  static const String _hillshadeKey = 'rb.map.hillshade';

  static final ValueNotifier<BaseMapLayer> base = ValueNotifier(
    BaseMapLayer.standard,
  );
  static final ValueNotifier<bool> hillshade = ValueNotifier(false);

  /// 标注点分类筛选：空集合表示显示全部（仅会话内生效，不持久化）。
  static final ValueNotifier<Set<MarkerKind>> markerKinds = ValueNotifier(
    const <MarkerKind>{},
  );

  static void setMarkerKinds(Set<MarkerKind> kinds) {
    markerKinds.value = Set.unmodifiable(kinds);
  }

  static Future<void> load() async {
    try {
      final sp = await SharedPreferences.getInstance();
      final saved = sp.getString(_baseKey);
      if (saved == BaseMapLayer.satellite.name) {
        base.value = BaseMapLayer.satellite;
      }
      hillshade.value = sp.getBool(_hillshadeKey) ?? false;
    } catch (_) {}
  }

  static Future<void> setBase(BaseMapLayer layer) async {
    base.value = layer;
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setString(_baseKey, layer.name);
    } catch (_) {}
  }

  static Future<void> setHillshade(bool on) async {
    hillshade.value = on;
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setBool(_hillshadeKey, on);
    } catch (_) {}
  }
}