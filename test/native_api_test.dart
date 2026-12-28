import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:roadbook/models/track_models.dart';
import 'package:roadbook/services/bulu_native_api.dart';
import 'package:roadbook/utils/geo.dart';

Uint8List _storedZip(String name, List<int> data) {
  final out = BytesBuilder();
  final nameBytes = utf8.encode(name);
  void u16(int v) {
    out.addByte(v & 0xff);
    out.addByte((v >> 8) & 0xff);
  }

  void u32(int v) {
    out.addByte(v & 0xff);
    out.addByte((v >> 8) & 0xff);
    out.addByte((v >> 16) & 0xff);
    out.addByte((v >> 24) & 0xff);
  }

  // local file header（stored）
  out.add([0x50, 0x4b, 0x03, 0x04]);
  u16(20);
  u16(0);
  u16(0);
  u16(0);
  u16(0);
  u32(0);
  u32(data.length);
  u32(data.length);
  u16(nameBytes.length);
  u16(0);
  out.add(nameBytes);
  out.add(data);
  final cdOff = out.length;
  // central directory
  out.add([0x50, 0x4b, 0x01, 0x02]);
  u16(20);
  u16(20);
  u16(0);
  u16(0);
  u16(0);
  u16(0);
  u32(0);
  u32(data.length);
  u32(data.length);
  u16(nameBytes.length);
  u16(0);
  u16(0);
  u16(0);
  u16(0);
  u32(0);
  u32(0);
  out.add(nameBytes);
  final cdSize = out.length - cdOff;
  // EOCD
  out.add([0x50, 0x4b, 0x05, 0x06]);
  u16(0);
  u16(0);
  u16(1);
  u16(1);
  u32(cdSize);
  u32(cdOff);
  u16(0);
  return out.toBytes();
}

Uint8List _encryptTblhex(Uint8List zip) {
  final out = Uint8List(zip.length);
  for (var i = 0; i < zip.length; i++) {
    final x = zip[i];
    out[i] = x >= 0x4a ? (0xff - x) : (x + 0xb6);
  }
  return out;
}

const _sampleKml = '''
<?xml version="1.0" encoding="UTF-8"?>
<kml xmlns="http://www.opengis.net/kml/2.2" xmlns:gx="http://www.google.com/kml/ext/2.2">
<Document id="TbuluKmlVersion2">
<name><![CDATA[测试轨迹 &amp; 山脊]]></name>
<ExtendedData>
<Data name="BeginTime"><value>1700000000000</value></Data>
<Data name="EndTime"><value>1700003600000</value></Data>
</ExtendedData>
<Placemark id="startPoint"><name>起点</name><description><![CDATA[<div>经度: 114.1 / 纬度: 30.5 / 海拔: 100</div>]]></description><TimeStamp><when>2023-11-14T22:13:20Z</when></TimeStamp><Point><coordinates>114.1,30.5,100</coordinates></Point></Placemark>
<Placemark id="endPoint"><name>终点</name><Point><coordinates>114.2,30.6,200</coordinates></Point></Placemark>
<Placemark id="realPoint"><name></name><description><![CDATA[<a href="https://down-files.2bulu.com/f/d1?downParams=AAA=="><img src="https://down-files.2bulu.com/f/d1?downParams=AAA%3D%3D%0A"></a><div>经度: 114.11 / 纬度: 30.51 / 海拔: 120 / 时间: 2023-11-14 22:20:00</div>]]></description><styleUrl>#MarkerStylePicture</styleUrl><Point><coordinates>114.11,30.51,120</coordinates></Point></Placemark>
<Placemark id="realPoint"><name>垭口</name><description><![CDATA[这里风大]]></description><styleUrl>#MarkerStyle</styleUrl><Point><coordinates>114.12,30.52,130</coordinates></Point></Placemark>
<gx:Track><gx:coord>114.1 30.5 100</gx:coord><gx:coord>114.15 30.55 150.5</gx:coord><gx:coord>114.2 30.6 200</gx:coord><when>2023-11-14T22:13:20Z</when><when>2023-11-14T22:23:20Z</when><when>2023-11-14T22:33:20Z</when></gx:Track>
</Document>
</kml>
''';

void main() {
  group('原生签名', () {
    test('md5(raw + helper_sec_key)', () {
      expect(buluSign('abc'), 'f25c6253638eb6fc9108aff33d347ea7');
      expect(
        buluSign('p_userId=0&keyword=%E6%AD%A6%E6%B1%89'),
        '1e1310d6d48281bc2040765bb5ecb140',
      );
    });

    test('公共参数顺序固定，GET 末尾追加 psign', () {
      final q = buluSignedGetQuery(const [MapEntry('trackId', '123')]);
      expect(
        q,
        contains(
          'p_userId=0&p_productType=0&p_terminalType=2&p_appVersion=9.3.0',
        ),
      );
      expect(q, contains('&p_appChannel=2bulu&trackId=123&psign='));
      final raw = q.substring(0, q.lastIndexOf('&psign='));
      expect(q.substring(q.lastIndexOf('&psign=') + 7), buluSign(raw));
    });

    test('POST 体与签名一致', () {
      final s = buluSignedPostBody(const [MapEntry('cmdVer', '1')]);
      expect(s.body.endsWith('&p_appChannel=2bulu&cmdVer=1'), isTrue);
      expect(s.sign, buluSign(s.body));
    });
  });

  group('tblhex 解码', () {
    test('解码后得到 ZIP 并提取 KML', () {
      final zip = _storedZip('kml', utf8.encode('hello-kml'));
      final kml = decodeTblhexToKml(_encryptTblhex(zip));
      expect(kml, 'hello-kml');
    });

    test('非 ZIP 数据返回 null', () {
      expect(decodeTblhexToKml(Uint8List.fromList([1, 2, 3, 4])), isNull);
    });
  });

  group('KML 解析', () {
    test('坐标/海拔/逐点时间/标注点/相册/起终点过滤', () {
      final d = parseTrackKml(_sampleKml, trackId: '42', fallbackTitle: '备用标题');
      expect(d.trackId, '42');
      expect(d.title, '测试轨迹 & 山脊');
      expect(d.segments.length, 1);
      expect(d.flatPoints.length, 3);
      final p0 = d.flatPoints[0];
      final p0Gcj = wgs84ToGcj02(30.5, 114.1);
      expect(p0.lat, closeTo(p0Gcj.latitude, 1e-9));
      expect(p0.lng, closeTo(p0Gcj.longitude, 1e-9));
      expect(p0.ele, 100);
      expect(p0.timeMs, 1700000000000);
      expect(d.flatPoints[1].ele, 150.5);
      expect(d.flatPoints[2].timeMs, 1700001200000);

      expect(d.markers.length, 2);
      expect(d.markers[0].name, '照片标注点');
      final m0Gcj = wgs84ToGcj02(30.51, 114.11);
      expect(d.markers[0].lat, closeTo(m0Gcj.latitude, 1e-9));
      expect(d.markers[0].lng, closeTo(m0Gcj.longitude, 1e-9));
      expect(d.markers[0].ele, 120);
      expect(d.markers[0].desc, contains('经度'));
      expect(d.markers[0].photos, [
        'https://down-files.2bulu.com/f/d1?downParams=AAA==',
      ]);
      expect(d.markers[1].name, '垭口');
      expect(d.markers[1].desc, '这里风大');
      expect(d.markers[1].photos, isEmpty);

      expect(d.images, ['https://down-files.2bulu.com/f/d1?downParams=AAA==']);
      expect(d.markersLoaded, isTrue);
      expect(d.imagesLoaded, isTrue);
    });

    test('文档名为空时使用备用标题；无逐点时间时用 Begin/EndTime 补首尾', () {
      const kml = '''
<Document><name><![CDATA[ ]]></name>
<ExtendedData><Data name="BeginTime"><value>1000</value></Data><Data name="EndTime"><value>9000</value></Data></ExtendedData>
<gx:Track><gx:coord>114.0 30.0 10</gx:coord><gx:coord>114.1 30.1 20</gx:coord></gx:Track>
</Document>''';
      final d = parseTrackKml(kml, trackId: '7', fallbackTitle: '备用标题');
      expect(d.title, '备用标题');
      expect(d.flatPoints.first.timeMs, 1000);
      expect(d.flatPoints.last.timeMs, 9000);
      expect(d.markers, isEmpty);
      expect(d.images, isEmpty);
    });

    test('多段 gx:Track 拆成多个 segments', () {
      const kml = '''
<Document><name>两段</name>
<gx:Track><gx:coord>114.0 30.0 10</gx:coord><gx:coord>114.1 30.1 20</gx:coord></gx:Track>
<gx:Track><gx:coord>114.2 30.2 30</gx:coord><gx:coord>114.3 30.3 40</gx:coord></gx:Track>
</Document>''';
      final d = parseTrackKml(kml, trackId: '8');
      expect(d.segments.length, 2);
      expect(d.flatPoints.length, 4);
    });

    test('旧版 TbuluKmlVersion2 的 LineString 轨迹能解析成 segments', () {
      const kml = '''
<Document><name>旧版轨迹</name>
<Folder id="TbuluLineStringFolder"><name>导航线</name>
<Placemark><styleUrl>#LineStringStyle</styleUrl><LineString><coordinates>
114.580310,30.490860,45.396339 114.580228,30.490801,44.742247
114.580119,30.490785,45.304247
</coordinates></LineString></Placemark>
<Placemark><styleUrl>#LineStringStyle</styleUrl><LineString><coordinates>114.581000,30.491000,50 114.581200,30.491200,51</coordinates></LineString></Placemark>
</Folder></Document>''';
      final d = parseTrackKml(kml, trackId: '9', fallbackTitle: '旧版轨迹');
      expect(d.segments.length, 2);
      expect(d.flatPoints.length, 5);
      final firstGcj = wgs84ToGcj02(30.490860, 114.580310);
      expect(d.flatPoints.first.lat, closeTo(firstGcj.latitude, 1e-9));
      expect(d.flatPoints.first.lng, closeTo(firstGcj.longitude, 1e-9));
      expect(d.flatPoints.first.ele, 45.396339);
      expect(d.flatPoints.last.ele, 51);
      expect(d.markers, isEmpty);
    });
  });

  group('字段映射', () {
    test('原生轨迹摘要 → TrackSummary', () {
      final s = nativeTrackToSummary({
        'trackid': 55326980,
        'name': '虞山雄鹰线',
        'totalMileage': 10480,
        'cumulativeClimb': 795.14,
        'cumulativeDecline': 812.3,
        'maxElevation': 259.3,
        'minElevation': 16.73,
        'timeUsed': 8841,
        'averageSpeed': 0.934,
        'points': 944,
        'markPoints': 52,
        'praisedCount': 88,
        'commentCount': 637,
        'downloads': 80781,
        'collectCount': 727,
        'createrName': '常熟虞山文化旅游度假区',
        'tagNames': '徒步,爬山',
        'trackTypeId': 8,
        'startPosName': '中国江苏省苏州市常熟市',
        'description': '轻越野线路',
        'createTime': 1779519559000,
      })!;
      expect(s.href, '/track/t-55326980.htm');
      expect(s.title, '虞山雄鹰线');
      expect(s.cleanTitle, '虞山雄鹰线');
      expect(s.typeLabel, '徒步');
      expect(s.author, '常熟虞山文化旅游度假区');
      expect(s.region, '江苏 苏州');
      expect(s.distanceKm, closeTo(10.48, 1e-6));
      expect(s.ascentMeters, closeTo(795.14, 1e-6));
      expect(s.maxEle, 259.3);
      expect(s.likes, 88);
      expect(s.downloads, 80781);
      expect(s.collects, 727);
      expect(s.publishDate, matches(r'^\d{4}-\d{2}-\d{2}$'));
      final m = s.meta!;
      expect(m.climbMeters, closeTo(795.14, 1e-6));
      expect(m.descentMeters, 812.3);
      expect(m.minEle, closeTo(16.73, 1e-6));
      expect(m.durationSeconds, 8841);
      expect(m.avgSpeedKmh, closeTo(3.3624, 1e-3));
      expect(m.pointCount, 944);
      expect(m.markPointCount, 52);
      expect(m.comments, 637);
      expect(m.startPoint, '中国江苏省苏州市常熟市');
      expect(m.tags, ['徒步', '爬山']);
      expect(m.description, '轻越野线路');
      // 缓存序列化往返保留原生数据
      final back = TrackSummary.fromJson(s.toJson());
      expect(back.meta?.pointCount, 944);
      expect(back.meta?.tags, ['徒步', '爬山']);
    });

    test('骑行摘要标记为非徒步类型', () {
      final s = nativeTrackToSummary({
        'trackid': 1,
        'name': '环湖骑行',
        'tagNames': '骑行,环湖',
        'trackTypeId': 2,
      })!;
      expect(s.typeLabel, '骑行');
    });

    test('周边查询把 GCJ-02 选点转成 WGS-84 发给接口', () async {
      Uri? captured;
      final client = MockClient((req) async {
        captured = req.url;
        return http.Response.bytes(
          utf8.encode(jsonEncode({'errCode': 0, 'data': []})),
          200,
        );
      });
      final api = BuluNativeApi(client: client);
      final gcj = wgs84ToGcj02(30.5928, 114.3055);
      await api.fetchRouteList(gcj.latitude, gcj.longitude);
      final sentLat = double.parse(captured!.queryParameters['latitude']!);
      final sentLng = double.parse(captured!.queryParameters['longitude']!);
      expect(sentLat, closeTo(30.5928, 1e-4));
      expect(sentLng, closeTo(114.3055, 1e-4));
    });

    test('周边线路 → NearbyTrack（清理封面换行、计算距选点距离）', () {
      final startGcj = wgs84ToGcj02(30.59, 114.31);
      final n = nativeRouteToNearby(
        {
          'id': 1,
          'trackId': '92951491',
          'name': '武汉城市漫游citywalk',
          'typeName': '短途,徒步,跑步,骑行',
          'difficultyName': '困难',
          'difficulty': 6,
          'durationName': '1',
          'timeUsed': 26587,
          'totalMileage': 43417,
          'cumulativeClimb': 453,
          'collectNum': 1,
          'completedCount': 151,
          'suitableMonth': '1,2,3',
          'latStart': 30.59,
          'lonStart': 114.31,
          'coverUrl':
              'https://down-files.2bulu.com/f/d1?downParams=5jj%2B%2F%3D%3D%0A',
          'userInfo': {'nickName': '良友哥'},
        },
        lat: startGcj.latitude,
        lng: startGcj.longitude,
      )!;
      expect(n.id, '92951491');
      expect(n.title, '武汉城市漫游citywalk');
      expect(n.distanceKm, closeTo(43.417, 1e-3));
      expect(n.distanceFromPointKm, closeTo(0, 1e-3));
      expect(n.ascentMeters, 453);
      expect(n.summary?.href, '/track/t-92951491.htm');
      expect(n.summary?.routeId, '1');
      expect(n.summary?.resolvedRouteId, '1');
      expect(n.summary?.author, '良友哥');
      expect(
        n.summary?.thumb,
        'https://down-files.2bulu.com/f/d1?downParams=5jj%2B%2F%3D%3D',
      );
      final meta = n.summary!.meta!;
      expect(meta.difficultyName, '困难');
      expect(meta.difficulty, 6);
      expect(meta.durationSeconds, 26587);
      expect(meta.completedCount, 151);
      expect(meta.collects, 1);
      expect(meta.tags, ['短途', '徒步', '跑步', '骑行']);
      expect(meta.suitableMonth, '1,2,3');
    });

    test('纯骑行线路被过滤', () {
      expect(
        nativeRouteToNearby(
          {'trackId': '1', 'name': '东湖骑行', 'typeName': '骑行'},
          lat: 30.59,
          lng: 114.31,
        ),
        isNull,
      );
    });
  });

  group('pickTrackIdByTitle', () {
    test('标题标准化后精确匹配返回数字编号', () {
      final s1 = nativeTrackToSummary({'trackid': 111, 'name': '武汉之巅徒步'})!;
      final s2 = nativeTrackToSummary({'trackid': 222, 'name': '武汉 之巅 徒步'})!;
      expect(pickTrackIdByTitle([s1], '武汉之巅徒步'), '111');
      expect(pickTrackIdByTitle([s1], '武汉 之巅 徒步'), '111');
      expect(pickTrackIdByTitle([s2, s1], '武汉之巅徒步'), '222');
    });

    test('标题不匹配且结果不唯一时返回 null', () {
      final s1 = nativeTrackToSummary({'trackid': 111, 'name': '黄山一日'})!;
      final s2 = nativeTrackToSummary({'trackid': 222, 'name': '黄山两日'})!;
      expect(pickTrackIdByTitle([s1, s2], '黄山徒步'), isNull);
      expect(pickTrackIdByTitle([s1], '黄山徒步'), '111');
      expect(pickTrackIdByTitle([s1], '  '), isNull);
    });
  });

  group('原生补充数据', () {
    test('线路详情映射：难度/路况/视野/风险/适宜月份/富文本简介清洗', () {
      final m = nativeRouteDetailToMeta({
        'difficultyName': '困难',
        'difficulty': 6,
        'durationName': '1',
        'typeName': '短途,徒步,登山',
        'riskName': '无风险',
        'viewTypeName': '优美',
        'roadTypeName': '石板路,台阶,手作步道',
        'suitableMonth': '5,10',
        'intro': '<p>第一段&nbsp;介绍</p><p>第二段<br/>换行 &amp; 继续</p>',
      });
      expect(m.difficultyName, '困难');
      expect(m.difficulty, 6);
      expect(m.roadTypeName, '石板路,台阶,手作步道');
      expect(m.viewTypeName, '优美');
      expect(m.riskName, '无风险');
      expect(m.suitableMonth, '5,10');
      expect(m.tags, ['短途', '徒步', '登山']);
      expect(m.description, '第一段 介绍\n第二段\n换行 & 继续');
    });

    test('合并补充数据：非空字段覆盖，空字段保留', () {
      final merged = NativeTrackMeta.merge([
        const NativeTrackMeta(difficultyName: '困难', roadTypeName: '石板路'),
        const NativeTrackMeta(likes: 10, comments: 0, description: '简介'),
        const NativeTrackMeta(difficultyName: null, description: null),
      ]);
      expect(merged.difficultyName, '困难');
      expect(merged.roadTypeName, '石板路');
      expect(merged.likes, 10);
      expect(merged.comments, 0);
      expect(merged.description, '简介');
    });

    test('强度参考按距离与爬升分四档', () {
      expect(intensityLabelOf(distanceKm: 5, ascentMeters: 100), '入门');
      expect(intensityLabelOf(distanceKm: 10, ascentMeters: 400), '适中');
      expect(intensityLabelOf(distanceKm: 20, ascentMeters: 900), '进阶');
      expect(intensityLabelOf(distanceKm: 30, ascentMeters: 400), '挑战');
      expect(intensityLabelOf(distanceKm: 3, ascentMeters: 1600), '挑战');
      expect(intensityLabelOf(), isNull);
    });

    test('TrackDetail 缓存往返保留 meta', () {
      final d = TrackDetail(
        trackId: '1',
        title: '测试',
        segments: [
          [
            const TrackPoint(lat: 30, lng: 114, ele: 100),
            const TrackPoint(lat: 30.01, lng: 114.01, ele: 120),
          ],
        ],
        markers: const [],
        meta: const NativeTrackMeta(
          difficultyName: '标准',
          likes: 5,
          tags: ['徒步'],
          description: '说明',
        ),
      );
      final back = TrackDetail.fromJson(d.toJson());
      expect(back.meta?.difficultyName, '标准');
      expect(back.meta?.likes, 5);
      expect(back.meta?.tags, ['徒步']);
      expect(back.meta?.description, '说明');
      // 更新标题/附属模块时不丢 meta
      expect(back.copyWithTitle('新标题').meta?.difficultyName, '标准');
      expect(back.copyWithExtras(markersLoaded: false).meta?.likes, 5);
    });

    test('记录时间优先 beginTime，起终点与线路编号往返保留', () {
      final s = nativeTrackToSummary({
        'trackid': 55326980,
        'name': '记录时间测试',
        'startPosName': '龙潭',
        'endPosName': '龙潭',
        'beginTime': 1716537600000,
        'createTime': 1716000000000,
      })!;
      expect(s.meta!.recordDate, '2024-05-24');
      expect(s.meta!.startPoint, '龙潭');
      expect(s.meta!.endPoint, '龙潭');
      final back = TrackSummary.fromJson(s.toJson());
      expect(back.meta!.recordDate, '2024-05-24');
      expect(back.meta!.endPoint, '龙潭');
      // 无 beginTime 时回退 recordTime / createTime
      expect(
        nativeTrackMetaFromRaw({'recordTime': 1716537600000}).recordDate,
        '2024-05-24',
      );
      expect(
        nativeTrackMetaFromRaw({'createTime': 1716537600000}).recordDate,
        '2024-05-24',
      );

      const link = TrackSummary(
        href: '/mc/route/detail?id=290180',
        title: '黄山',
        typeLabel: '徒步',
        cleanTitle: '黄山',
      );
      expect(link.resolvedRouteId, '290180');
    });

    test('路评映射：作者/内容/时间/推荐/已走完/回复与有用数', () {
      final c = routeCommentFromRaw({
        'routeComment': {
          'id': 6157,
          'simpleUserInfo': {'nickName': '厦门-胡一刀'},
          'content': '本来想去西海大峡谷的，说关闭了',
          'createTime': 1797826715000,
          'recommend': -1,
          'isCompleted': 0,
          'replayNum': 2,
          'usefulNum': 3,
        },
      })!;
      expect(c.id, 6157);
      expect(c.author, '厦门-胡一刀');
      expect(c.content, '本来想去西海大峡谷的，说关闭了');
      expect(c.recommend, -1);
      expect(c.completed, isFalse);
      expect(c.replies, 2);
      expect(c.useful, 3);
      expect(c.date, matches(r'^\d{4}-\d{2}-\d{2}$'));
      final recommended = routeCommentFromRaw({
        'routeComment': {
          'id': 1,
          'content': '值得走',
          'recommend': 1,
          'isCompleted': 1,
        },
      })!;
      expect(recommended.author, '山友');
      expect(recommended.recommend, 1);
      expect(recommended.completed, isTrue);
      expect(
        routeCommentFromRaw({
          'routeComment': {'content': '  '},
        }),
        isNull,
      );
      expect(routeCommentFromRaw({'routeComment': null}), isNull);
    });

    test('标注点照片缓存往返；旧缓存无 photos 回退空列表', () {
      final d = TrackDetail(
        trackId: '1',
        title: '标注点测试',
        segments: const [
          [
            TrackPoint(lat: 30, lng: 114, ele: 100),
            TrackPoint(lat: 30.01, lng: 114.01, ele: 120),
          ],
        ],
        markers: const [
          TrackMarker(
            lat: 30.005,
            lng: 114.005,
            name: '右转',
            desc: '走左边',
            ele: 110,
            photos: ['https://down-files.2bulu.com/f/dn1?downParams=abc'],
          ),
        ],
      );
      final back = TrackDetail.fromJson(d.toJson());
      expect(back.markers.single.name, '右转');
      expect(back.markers.single.desc, '走左边');
      expect(back.markers.single.photos, [
        'https://down-files.2bulu.com/f/dn1?downParams=abc',
      ]);
      final legacy = d.toJson();
      (legacy['markers'] as List).first.remove('photos');
      expect(TrackDetail.fromJson(legacy).markers.single.photos, isEmpty);
    });
  });
}
