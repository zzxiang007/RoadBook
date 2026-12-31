import 'package:flutter_test/flutter_test.dart';

import 'package:roadbook/models/track_models.dart';
import 'package:roadbook/utils/marker_kind.dart';

TrackMarker _m(String name, [String? desc]) =>
    TrackMarker(lat: 30, lng: 114, name: name, desc: desc);

void main() {
  group('markerKindOf', () {
    test('常见户外标注点按名称识别', () {
      expect(markerKindOf(_m('山泉水源')), MarkerKind.water);
      expect(markerKindOf(_m('白云溪')), MarkerKind.water);
      expect(markerKindOf(_m('1号营地')), MarkerKind.camp);
      expect(markerKindOf(_m('西峰尖')), MarkerKind.peak);
      expect(markerKindOf(_m('三岔路口')), MarkerKind.junction);
      expect(markerKindOf(_m('景区停车场')), MarkerKind.parking);
      expect(markerKindOf(_m('公共厕所')), MarkerKind.toilet);
      expect(markerKindOf(_m('农家乐补给点')), MarkerKind.supply);
      expect(markerKindOf(_m('观景台')), MarkerKind.viewpoint);
      expect(markerKindOf(_m('避雨亭')), MarkerKind.shelter);
      expect(markerKindOf(_m('龙潭村')), MarkerKind.village);
      expect(markerKindOf(_m('公交站')), MarkerKind.transit);
    });

    test('具体类别优先：停车场不吃成普通车、观景台不吃成亭庙', () {
      expect(markerKindOf(_m('停车场入口')), MarkerKind.parking);
      expect(markerKindOf(_m('云顶观景台')), MarkerKind.viewpoint);
      expect(markerKindOf(_m('驿站补给')), MarkerKind.supply);
    });

    test('名称无关键词时回退描述', () {
      expect(markerKindOf(_m('补水点', '可接山泉水')), MarkerKind.water);
      expect(markerKindOf(_m('休息处', '有凉亭可避雨')), MarkerKind.shelter);
    });

    test('无匹配或空文本归为其他', () {
      expect(markerKindOfText(''), MarkerKind.other);
      expect(markerKindOfText('   '), MarkerKind.other);
      expect(markerKindOf(_m('WC')), MarkerKind.toilet);
      expect(markerKindOf(_m('神秘地点')), MarkerKind.other);
      expect(markerKindLabel(MarkerKind.other), '记录');
    });
  });

  group('markerKindsPresent / filterMarkersByKinds', () {
    final markers = [_m('山泉'), _m('1号营地'), _m('西峰'), _m('休息平台'), _m('', '   ')];

    test('按枚举顺序去重并跳过空标注点', () {
      expect(markerKindsPresent(markers), [
        MarkerKind.water,
        MarkerKind.camp,
        MarkerKind.peak,
        MarkerKind.other,
      ]);
    });

    test('空筛选原样返回，否则只保留命中类别', () {
      expect(
        identical(filterMarkersByKinds(markers, const {}), markers),
        isTrue,
      );
      final onlyWater = filterMarkersByKinds(markers, {MarkerKind.water});
      expect(onlyWater.map((m) => m.name), ['山泉']);
      final two = filterMarkersByKinds(markers, {
        MarkerKind.camp,
        MarkerKind.peak,
      });
      expect(two.map((m) => m.name), ['1号营地', '西峰']);
    });
  });
}
