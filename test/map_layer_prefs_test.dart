import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:roadbook/services/map_layer_prefs.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    MapLayerPrefs.base.value = BaseMapLayer.standard;
    MapLayerPrefs.hillshade.value = false;
  });

  test('默认值为标准底图、关闭山体阴影', () async {
    await MapLayerPrefs.load();
    expect(MapLayerPrefs.base.value, BaseMapLayer.standard);
    expect(MapLayerPrefs.hillshade.value, isFalse);
  });

  test('从本地偏好恢复并持久化修改', () async {
    SharedPreferences.setMockInitialValues({
      'rb.map.base': 'satellite',
      'rb.map.hillshade': true,
    });
    await MapLayerPrefs.load();
    expect(MapLayerPrefs.base.value, BaseMapLayer.satellite);
    expect(MapLayerPrefs.hillshade.value, isTrue);

    await MapLayerPrefs.setBase(BaseMapLayer.standard);
    await MapLayerPrefs.setHillshade(false);
    expect(MapLayerPrefs.base.value, BaseMapLayer.standard);
    expect(MapLayerPrefs.hillshade.value, isFalse);
    final sp = await SharedPreferences.getInstance();
    expect(sp.getString('rb.map.base'), 'standard');
    expect(sp.getBool('rb.map.hillshade'), isFalse);
  });
}