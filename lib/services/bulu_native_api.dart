import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../models/track_models.dart';
import '../utils/geo.dart';

/// 两步路 App 原生接口异常。
class BuluApiException implements Exception {
  const BuluApiException(this.message);

  final String message;

  @override
  String toString() => message;
}

// ------------------------------------------------------------------ 签名与公共参数

const String _kSignKey = 'helper_sec_key';
const String _kHost = 'https://helper.2bulu.com';
const String _kAppUa = 'okhttp-okgo/jeasonlzy';
const String _kTrackFileUa =
    'Mozilla/5.0 (Linux; Android 17; sdk_gphone64_x86_64 Build/CE2A.260420.051.A3; wv) '
    'AppleWebKit/537.36 (KHTML, like Gecko) Version/4.0 Chrome/145.0.7632.218 '
    'Mobile Safari/537.36-2buluOA-1665-9.3.0 TbuluVersion/9.3.0 TbuluVersionCode/1665';

String _hex16() {
  final r = math.Random.secure();
  final sb = StringBuffer();
  for (var i = 0; i < 16; i++) {
    sb.write(r.nextInt(16).toRadixString(16));
  }
  return sb.toString();
}

/// `psign = md5(raw + helper_sec_key)`。
String buluSign(String raw) =>
    md5.convert(utf8.encode('$raw$_kSignKey')).toString();

/// 公共参数固定顺序拼接；[extra] 为已编码的业务参数串。
String buluCommonQuery(String extra) {
  final common = <String>[
    'p_userId=0',
    'p_productType=0',
    'p_terminalType=2',
    'p_appVersion=9.3.0',
    'p_appVersionCode=1665',
    'vs=96864b1dd20f3aa32cc0c631bdcb0f18',
    'sdkLevel=17',
    'nonce=${_hex16()}',
    'p_deviceId=42e2378f-2cec-47bc-a4a6-ae409fb97b67',
    'p_deviceName=Google%20sdk_gphone64_x86_64',
    'p_osVersion=17',
    'p_networkType=NO_NETWORK',
    'p_sessionId=f4072eb90dc741fa',
    'p_appChannel=2bulu',
  ].join('&');
  return extra.isEmpty ? common : '$common&$extra';
}

String buluEncodePairs(List<MapEntry<String, String>> pairs) =>
    pairs.map((e) => '${e.key}=${e.value}').join('&');

/// GET 请求的完整 query（含 `psign`）。
String buluSignedGetQuery(List<MapEntry<String, String>> params) {
  final q = buluCommonQuery(buluEncodePairs(params));
  return '$q&psign=${buluSign(q)}';
}

/// POST 请求体与签名（签名挂在 URL query `?psign=`）。
({String body, String sign}) buluSignedPostBody(
  List<MapEntry<String, String>> params,
) {
  final body = buluCommonQuery(buluEncodePairs(params));
  return (body: body, sign: buluSign(body));
}

// ------------------------------------------------------------------ 原生 HTTP

class BuluNativeApi {
  BuluNativeApi({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  static const _apiTimeout = Duration(seconds: 15);

  Future<http.Response> _send(Future<http.Response> Function() run) async {
    Object? last;
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        return await run().timeout(_apiTimeout);
      } on SocketException catch (e) {
        last = e;
      } on HttpException catch (e) {
        last = e;
      } on http.ClientException catch (e) {
        last = e;
      } on IOException catch (e) {
        last = e;
      }
      if (attempt == 0) {
        await Future<void>.delayed(const Duration(milliseconds: 260));
      }
    }
    throw BuluApiException('网络连接失败，请检查网络后重试（${last ?? '未知错误'}）');
  }

  Map<String, dynamic> _decodeJson(http.Response resp) {
    final text = utf8.decode(resp.bodyBytes, allowMalformed: true);
    if (resp.statusCode != 200) {
      throw BuluApiException('接口请求失败（${resp.statusCode}）');
    }
    dynamic decoded;
    try {
      decoded = jsonDecode(text);
    } catch (_) {
      throw const BuluApiException('接口返回异常，请稍后重试');
    }
    if (decoded is! Map) {
      throw const BuluApiException('接口返回异常，请稍后重试');
    }
    return Map<String, dynamic>.from(decoded);
  }

  Future<Map<String, dynamic>> postJson(
    String path,
    List<MapEntry<String, String>> params,
  ) async {
    final signed = buluSignedPostBody(params);
    final uri = Uri.parse('$_kHost$path?psign=${signed.sign}');
    final resp = await _send(
      () => _client.post(
        uri,
        headers: const {
          'accept-language': 'zh-CN,zh;q=0.9',
          'user-agent': _kAppUa,
          'encrypt-type': '1',
          'content-type': 'application/x-www-form-urlencoded',
        },
        body: utf8.encode(signed.body),
      ),
    );
    return _decodeJson(resp);
  }

  Future<Map<String, dynamic>> getJson(
    String path,
    List<MapEntry<String, String>> params,
  ) async {
    final uri = Uri.parse('$_kHost$path?${buluSignedGetQuery(params)}');
    final resp = await _send(
      () => _client.get(
        uri,
        headers: const {
          'accept-language': 'zh-CN,zh;q=0.9',
          'user-agent': _kAppUa,
          'encrypt-type': '1',
        },
      ),
    );
    return _decodeJson(resp);
  }

  void _ensureOk(Map<String, dynamic> data) {
    final code = (data['errCode'] ?? '0').toString();
    if (code == '0' || code == '200') return;
    final msg = (data['errMsg'] ?? data['errMessage'] ?? data['message'] ?? '')
        .toString()
        .trim();
    throw BuluApiException(msg.isEmpty ? '两步路接口返回异常（$code）' : msg);
  }

  // ------------------------------------------------------------------ 搜索

  static const int searchPageSize = 10;

  /// 轨迹搜索（App 地图页「查找轨迹」同款接口）。
  Future<List<TrackSummary>> searchTracks(
    String keyword, {
    int page = 1,
  }) async {
    final data = await postJson('/searchTrackByKey', [
      const MapEntry('cmdVer', '1'),
      const MapEntry('areaId', '0'),
      MapEntry('key', Uri.encodeComponent(keyword)),
      const MapEntry('sortType', '0'),
      MapEntry('currPageIndex', '$page'),
      const MapEntry('pageSize', '$searchPageSize'),
    ]);
    _ensureOk(data);
    final raw = data['tracks'];
    final out = <TrackSummary>[];
    if (raw is List) {
      for (final e in raw) {
        if (e is Map) {
          final s = nativeTrackToSummary(Map<String, dynamic>.from(e));
          if (s != null) out.add(s);
        }
      }
    }
    return out;
  }

  // ------------------------------------------------------------------ 轨迹详情

  /// 获取轨迹文件下载地址（.tblhex）。
  Future<String> trackDownloadUrl(String trackId) async {
    final data = await getJson('/v9/track/downtrackUrl', [
      MapEntry('trackId', Uri.encodeComponent(trackId)),
      const MapEntry('remark', '1'),
      const MapEntry('supportTtk', '1'),
      const MapEntry('addRecent', '0'),
    ]);
    _ensureOk(data);
    final d = data['data'];
    final url = d is Map ? (d['url'] ?? '').toString().trim() : '';
    if (url.isEmpty) {
      throw const BuluApiException('该轨迹暂无可用文件（可能已删除或设为私有）');
    }
    return url;
  }

  /// 下载并解密轨迹文件，返回 KML 文本。
  Future<String> downloadTrackKml(String trackId) async {
    final url = await trackDownloadUrl(trackId);
    final resp = await _send(
      () => _client.get(
        Uri.parse(url),
        headers: const {
          'accept-language': 'en-US,en;q=0.8',
          'user-agent': _kTrackFileUa,
          'encrypt-type': '1',
          'referer': 'http://app.2bulu.com',
        },
      ),
    );
    if (resp.statusCode != 200) {
      throw BuluApiException('轨迹文件下载失败（${resp.statusCode}）');
    }
    final kml = decodeTblhexToKml(resp.bodyBytes);
    if (kml == null) {
      throw const BuluApiException('轨迹文件解析失败，请稍后重试');
    }
    return kml;
  }

  // ------------------------------------------------------------------ 附近线路

  static const int nearbyPageSize = 20;

  /// 周边线路（App 地图页「周边线路」同款接口）。
  ///
  /// [lat]/[lng] 为 GCJ-02 选点；接口使用 WGS-84，请求前统一转换。
  Future<NearbyOutcome> fetchRouteList(
    double lat,
    double lng, {
    int page = 1,
  }) async {
    final wgs = gcj02ToWgs84(lat, lng);
    final data = await getJson('/v9/route/list', [
      const MapEntry('isSpecial', '0'),
      const MapEntry('dataId', '0'),
      const MapEntry('dataType', '0'),
      const MapEntry('cityId', '0'),
      const MapEntry('keyword', ''),
      MapEntry('latitude', wgs.latitude.toStringAsFixed(6)),
      MapEntry('longitude', wgs.longitude.toStringAsFixed(6)),
      const MapEntry('orderField', '8'),
      MapEntry('currPageIndex', '$page'),
      const MapEntry('pageSize', '$nearbyPageSize'),
    ]);
    _ensureOk(data);
    final raw = data['data'];
    final out = <NearbyTrack>[];
    if (raw is List) {
      for (final e in raw) {
        if (e is! Map) continue;
        final t = nativeRouteToNearby(
          Map<String, dynamic>.from(e),
          lat: lat,
          lng: lng,
        );
        if (t != null) out.add(t);
      }
    }
    return NearbyOutcome.ok(out, hasMore: out.length >= nearbyPageSize);
  }

  /// 由坐标反查城市名（复用周边线路接口返回的 cityName）。
  /// [lat]/[lng] 为 WGS-84（与接口一致，调用方传 GPS 原始坐标）。
  Future<String?> cityFromCoords(double lat, double lng) async {
    final data = await getJson('/v9/route/list', [
      const MapEntry('isSpecial', '0'),
      const MapEntry('dataId', '0'),
      const MapEntry('dataType', '0'),
      const MapEntry('cityId', '0'),
      const MapEntry('keyword', ''),
      MapEntry('latitude', lat.toStringAsFixed(6)),
      MapEntry('longitude', lng.toStringAsFixed(6)),
      const MapEntry('orderField', '8'),
      const MapEntry('currPageIndex', '1'),
      const MapEntry('pageSize', '1'),
    ]);
    _ensureOk(data);
    final raw = data['data'];
    if (raw is List && raw.isNotEmpty && raw.first is Map) {
      final city = (raw.first['cityName'] ?? '').toString().trim();
      if (city.isNotEmpty) return city;
    }
    return null;
  }

  /// IP 归属地城市（无定位权限时的兜底）。
  Future<String?> ipCity() async {
    try {
      final resp = await _client
          .get(
            Uri.parse('https://myip.ipip.net/json'),
            headers: const {'user-agent': _kAppUa},
          )
          .timeout(const Duration(seconds: 5));
      if (resp.statusCode != 200) return null;
      final decoded = jsonDecode(
        utf8.decode(resp.bodyBytes, allowMalformed: true),
      );
      if (decoded is! Map) return null;
      final data = decoded['data'];
      if (data is! Map) return null;
      final location = data['location'];
      if (location is List && location.length >= 3) {
        final city = (location[2] ?? '').toString().trim();
        if (city.isNotEmpty) return city;
      }
    } catch (_) {}
    return null;
  }

  // ------------------------------------------------------------------ 线路解析

  /// 轨迹基础信息（App 轨迹详情页同款接口），补充下载/点赞/收藏/点数等原生数据。
  Future<NativeTrackMeta?> fetchTrackSimpleInfo(String trackId) async {
    final data = await postJson('/getTrackSimpleInfo', [
      MapEntry('trackId', Uri.encodeComponent(trackId)),
    ]);
    _ensureOk(data);
    final d = data['data'];
    if (d is! Map) return null;
    return nativeTrackMetaFromRaw(Map<String, dynamic>.from(d));
  }

  // ------------------------------------------------------------------ 路评

  /// 线路路评（App 线路详情页同款接口，匿名可读）。
  Future<RouteCommentsOutcome> fetchRouteComments(
    String routeId, {
    int page = 1,
    int pageSize = 3,
  }) async {
    final data = await getJson('/destintion/routeCommentList', [
      MapEntry('routeId', Uri.encodeComponent(routeId)),
      const MapEntry('sortType', '0'),
      MapEntry('currPageIndex', '$page'),
      MapEntry('pageSize', '$pageSize'),
    ]);
    _ensureOk(data);
    final raw = data['data'];
    final out = <RouteComment>[];
    if (raw is List) {
      for (final e in raw) {
        if (e is! Map) continue;
        final c = routeCommentFromRaw(Map<String, dynamic>.from(e));
        if (c != null) out.add(c);
      }
    }
    return RouteCommentsOutcome.ok(out, hasMore: out.length >= pageSize);
  }

  /// 线路详情（用于解析 `/mc/route/detail` 链接）→ 对应轨迹编号、线路名与线路信息。
  Future<({String trackId, String title, NativeTrackMeta? meta})?> routeTrack(
    String routeId,
  ) async {
    final data = await postJson('/proSpecial/routeDetails', [
      MapEntry('routeId', Uri.encodeComponent(routeId)),
    ]);
    _ensureOk(data);
    final root = data['data'];
    if (root is! Map) return null;
    final details = root['details'];
    if (details is! Map) return null;
    final detailMap = Map<String, dynamic>.from(details);
    var id = (detailMap['trackId'] ?? detailMap['trackIdEncry'] ?? '')
        .toString()
        .trim();
    for (var i = 0; i < 3 && id.contains('%'); i++) {
      try {
        final next = Uri.decodeComponent(id);
        if (next == id) break;
        id = next;
      } catch (_) {
        break;
      }
    }
    if (id.isEmpty) return null;
    final title = (detailMap['name'] ?? detailMap['trackName'] ?? '')
        .toString()
        .trim();
    return (
      trackId: id,
      title: title,
      meta: nativeRouteDetailToMeta(detailMap),
    );
  }

  void close() => _client.close();
}

// ------------------------------------------------------------------ 字段映射

String? _intString(Object? v) {
  if (v == null) return null;
  final s = v.toString().trim();
  return s.isEmpty ? null : s;
}

int? _intOf(Object? v) {
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v.trim());
  return null;
}

double? _doubleOf(Object? v) {
  if (v is num) return v.toDouble();
  if (v is String) return double.tryParse(v.trim());
  return null;
}

String? _dateOf(Object? ms) {
  final v = ms is num ? ms.toInt() : int.tryParse('${ms ?? ''}');
  if (v == null || v <= 0) return null;
  final d = DateTime.fromMillisecondsSinceEpoch(v);
  String two(int n) => n.toString().padLeft(2, '0');
  return '${d.year}-${two(d.month)}-${two(d.day)}';
}

String? _firstDate(List<Object?> values) {
  for (final v in values) {
    final d = _dateOf(v);
    if (d != null) return d;
  }
  return null;
}

String _typeLabelOf({Object? typeId, Object? tags, required String title}) {
  final t = (tags ?? '').toString();
  if (t.isNotEmpty) {
    const blocked = [
      '骑行',
      '跑步',
      '自驾',
      '驾车',
      '摩托',
      '摩旅',
      '水上',
      '游泳',
      '滑雪',
      '飞行',
      '航拍',
    ];
    for (final b in blocked) {
      if (t.contains(b)) return b;
    }
    const allowed = ['徒步', '登山', '爬山', '穿越', '步行', '远足'];
    for (final a in allowed) {
      if (t.contains(a)) return a == '远足' ? '徒步' : a;
    }
  }
  if (title.contains('徒步') || title.contains('爬山') || title.contains('登山'))
    return '徒步';
  final id = int.tryParse('${typeId ?? ''}');
  if (id == 8) return '徒步';
  if (id == 2) return '骑行';
  return '轨迹';
}

String? _regionOf(Object? raw) {
  var s = (raw ?? '').toString().trim();
  if (s.isEmpty) return null;
  s = s.replaceFirst(RegExp(r'^中国'), '');
  final m = RegExp(
    r'^(?:(.{2,7}?)(?:省|自治区))?(?:(.{2,7}?)(?:市|自治州|地区|盟))(.*)$',
  ).firstMatch(s);
  if (m == null) return null;
  final prov = (m.group(1) ?? '').trim();
  final city = (m.group(2) ?? '').trim();
  final parts = <String>[];
  if (prov.isNotEmpty) parts.add(prov);
  if (city.isNotEmpty && city != prov) parts.add(city);
  if (parts.isEmpty) return null;
  return parts.join(' ');
}

String? _nonEmpty(Object? v) {
  final s = (v ?? '').toString().trim();
  return s.isEmpty ? null : s;
}

List<String> _splitTags(Object? raw) {
  final s = (raw ?? '').toString().trim();
  if (s.isEmpty) return const [];
  return [
    for (final t in s.split(RegExp(r'[,，、/]')))
      if (t.trim().isNotEmpty) t.trim(),
  ];
}

/// 两步路线路简介是富文本 HTML，转成纯文本用于详情展示。
String? _plainHtmlText(Object? raw) {
  var s = (raw ?? '').toString();
  if (s.trim().isEmpty) return null;
  s = s.replaceAll(
    RegExp(r'<(script|style)[^>]*>[\s\S]*?</\1>', caseSensitive: false),
    '',
  );
  s = s.replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n');
  s = s.replaceAll(
    RegExp(r'</(?:p|div|li|h[1-6]|tr)>', caseSensitive: false),
    '\n',
  );
  s = s.replaceAll(RegExp(r'<[^>]+>'), '');
  s = s
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&apos;', "'");
  s = s.replaceAll(RegExp(r'[ \t\u00a0]+'), ' ');
  s = s.replaceAll(RegExp(r'\n[ \t]*'), '\n');
  s = s.replaceAll(RegExp(r'\n{2,}'), '\n').trim();
  return s.isEmpty ? null : s;
}

/// 搜索条目 / getTrackSimpleInfo 数据 → 原生补充数据。
NativeTrackMeta nativeTrackMetaFromRaw(Map<String, dynamic> raw) {
  final speed = _doubleOf(raw['averageSpeed']);
  final timeUsed = _intOf(raw['timeUsed']);
  final points = _intOf(raw['points']);
  final creator = raw['originCreator'];
  final authorRaw = (raw['createrName'] ?? '').toString().trim().isNotEmpty
      ? raw['createrName']
      : (creator is Map ? creator['nickName'] : null);
  final author = TrackSummary.cleanAuthor(authorRaw?.toString());
  return NativeTrackMeta(
    difficultyName: _nonEmpty(raw['difficultyName']),
    difficulty: _intOf(raw['difficulty']),
    durationName: _nonEmpty(raw['durationName']),
    durationSeconds: timeUsed != null && timeUsed > 0 ? timeUsed : null,
    distanceMeters: _doubleOf(raw['totalMileage']),
    climbMeters: _doubleOf(raw['cumulativeClimb']),
    descentMeters: _doubleOf(raw['cumulativeDecline']),
    minEle: _doubleOf(raw['minElevation']),
    maxEle: _doubleOf(raw['maxElevation']),
    avgSpeedKmh: speed != null && speed > 0 ? speed * 3.6 : null,
    pointCount: points != null && points > 0 ? points : null,
    markPointCount: _intOf(raw['markPoints']),
    downloads: _intOf(raw['downloads']),
    likes: _intOf(raw['praisedCount']),
    comments: _intOf(raw['commentCount']),
    collects: _intOf(raw['collectCount'] ?? raw['collectNum']),
    completedCount: _intOf(raw['completedCount']),
    author: author,
    publishDate: _firstDate([raw['createTime'], raw['commitTime']]),
    recordDate: _firstDate([
      raw['beginTime'],
      raw['recordTime'],
      raw['createTime'],
      raw['commitTime'],
    ]),
    startPoint: _nonEmpty(raw['startPosName']),
    endPoint: _nonEmpty(raw['endPosName']),
    tags: _splitTags(raw['tagNames'] ?? raw['typeName']),
    description: _plainHtmlText(raw['description'] ?? raw['intro']),
    roadTypeName: _nonEmpty(raw['roadTypeName']),
    viewTypeName: _nonEmpty(raw['viewTypeName']),
    riskName: _nonEmpty(raw['riskName']),
    suitableMonth: _nonEmpty(raw['suitableMonth']),
  );
}

/// 线路详情（routeDetails）数据 → 原生补充数据。
NativeTrackMeta nativeRouteDetailToMeta(Map<String, dynamic> raw) {
  return NativeTrackMeta(
    difficultyName: _nonEmpty(raw['difficultyName']),
    difficulty: _intOf(raw['difficulty']),
    durationName: _nonEmpty(raw['durationName']),
    distanceMeters: _doubleOf(raw['totalMileage']),
    climbMeters: _doubleOf(raw['cumulativeClimb']),
    tags: _splitTags(raw['typeName']),
    description: _plainHtmlText(raw['intro']),
    roadTypeName: _nonEmpty(raw['roadTypeName']),
    viewTypeName: _nonEmpty(raw['viewTypeName']),
    riskName: _nonEmpty(raw['riskName']),
    suitableMonth: _nonEmpty(raw['suitableMonth']),
  );
}

/// 线路路评条目（routeCommentList 单项）→ [RouteComment]。
RouteComment? routeCommentFromRaw(Map<String, dynamic> raw) {
  final c = raw['routeComment'];
  if (c is! Map) return null;
  final m = Map<String, dynamic>.from(c);
  final content = (m['content'] ?? '').toString().trim();
  if (content.isEmpty) return null;
  final user = m['simpleUserInfo'];
  final nick = user is Map ? (user['nickName'] ?? '').toString().trim() : '';
  return RouteComment(
    id: _intOf(m['id']) ?? 0,
    author: nick.isEmpty ? '山友' : nick,
    content: content,
    date: _dateOf(m['createTime']),
    recommend: _intOf(m['recommend']) ?? 0,
    completed: _intOf(m['isCompleted']) == 1,
    replies: _intOf(m['replayNum']) ?? 0,
    useful: _intOf(m['usefulNum']) ?? 0,
  );
}

/// App 原生轨迹摘要 → 应用内的 [TrackSummary]。
TrackSummary? nativeTrackToSummary(Map<String, dynamic> raw) {
  final id = _intString(raw['trackid'] ?? raw['trackId']);
  if (id == null) return null;
  final name = (raw['name'] ?? '').toString().trim();
  final title = name.isEmpty ? '未命名轨迹' : name;
  final tags = raw['tagNames']?.toString();
  final meta = nativeTrackMetaFromRaw(raw);
  final author = TrackSummary.cleanAuthor(
    (raw['createrName'] ?? '').toString(),
  );
  final km = _doubleOf(raw['totalMileage']);
  final distanceKm = km != null && km > 0 ? km / 1000.0 : null;
  final official = title.startsWith('官方') || (author ?? '').contains('两步路');
  return TrackSummary(
    href: '/track/t-${Uri.encodeComponent(id)}.htm',
    title: title,
    typeLabel: _typeLabelOf(
      typeId: raw['trackTypeId'],
      tags: tags,
      title: title,
    ),
    cleanTitle: TrackSummary.formatTitle(title),
    official: official,
    author: author,
    region: _regionOf(raw['startPosName']),
    thumb: null,
    distanceKm: distanceKm,
    ascentMeters: meta.climbMeters,
    maxEle: meta.maxEle,
    likes: meta.likes,
    downloads: meta.downloads,
    collects: meta.collects,
    publishDate: meta.publishDate,
    meta: meta,
  );
}

/// App 周边线路条目 → 应用内的 [NearbyTrack]。
///
/// [lat]/[lng] 为 GCJ-02 选点；接口返回的 `latStart/lonStart` 为 WGS-84，距离计算前转换。
NearbyTrack? nativeRouteToNearby(
  Map<String, dynamic> raw, {
  required double lat,
  required double lng,
}) {
  final id = _intString(raw['trackId']);
  if (id == null) return null;
  final name = (raw['name'] ?? '').toString().trim();
  final title = name.isEmpty ? '未命名线路' : name;
  final typeName = (raw['typeName'] ?? '').toString();
  // 只保留含徒步属性的线路，纯骑行/自驾线路直接跳过
  const hiking = [
    '徒步',
    '登山',
    '爬山',
    '穿越',
    '步行',
    '远足',
    '户外',
    '短途',
    'citywalk',
    'Citywalk',
  ];
  final hasHiking = typeName.isEmpty || hiking.any(typeName.contains);
  if (!hasHiking) return null;

  final km = _doubleOf(raw['totalMileage']);
  final distanceKm = km != null && km > 0 ? km / 1000.0 : null;
  final climb = _doubleOf(raw['cumulativeClimb']);
  final latStart = _doubleOf(raw['latStart']);
  final lonStart = _doubleOf(raw['lonStart']);
  double? fromPointKm;
  if (latStart != null && lonStart != null && latStart != 0 && lonStart != 0) {
    final startGcj = wgs84ToGcj02(latStart, lonStart);
    fromPointKm = _distanceKm(
      lat,
      lng,
      startGcj.latitude,
      startGcj.longitude,
    );
  }
  final userInfo = raw['userInfo'];
  final author = userInfo is Map
      ? (userInfo['nickName'] ?? '').toString().trim()
      : '';
  final cover = (raw['coverUrl'] ?? '').toString().trim().replaceFirst(
    RegExp(r'(?:%0A|%0D|%20|\s)+$', caseSensitive: false),
    '',
  );
  final meta = NativeTrackMeta.merge([
    nativeRouteDetailToMeta(raw),
    nativeTrackMetaFromRaw(raw),
  ]);
  final summary = TrackSummary(
    href: '/track/t-${Uri.encodeComponent(id)}.htm',
    title: title,
    typeLabel: '徒步',
    cleanTitle: TrackSummary.formatTitle(title),
    author: author.isEmpty ? null : author,
    thumb: cover.isEmpty ? null : cover,
    distanceKm: distanceKm,
    ascentMeters: climb,
    maxEle: meta.maxEle,
    downloads: meta.downloads,
    publishDate: meta.publishDate,
    collects: meta.collects,
    meta: meta,
    routeId: _intString(raw['id']),
  );
  return NearbyTrack(
    id: id,
    title: title,
    distanceKm: distanceKm,
    distanceFromPointKm: fromPointKm,
    ascentMeters: climb,
    maxEle: meta.maxEle,
    paths: const [],
    publishDate: meta.publishDate,
    downloads: meta.downloads,
    summary: summary,
  );
}

/// 按标题从搜索结果中挑选最匹配的轨迹编号，用于解析无法直连的加密分享链接。
String? pickTrackIdByTitle(List<TrackSummary> items, String title) {
  if (items.isEmpty) return null;
  String norm(String s) => s
      .replaceAll(RegExp(r'[\s\u3000·：:，,。.！!？?\-—_（）()【】\[\]]+'), '')
      .toLowerCase();
  String? idOf(TrackSummary it) {
    final m = RegExp(r'/track/t-(.+)\.htm').firstMatch(it.href);
    if (m == null) return null;
    final raw = m.group(1)!;
    try {
      return Uri.decodeComponent(raw);
    } catch (_) {
      return raw;
    }
  }

  final want = norm(title);
  if (want.isEmpty) return null;
  for (final it in items) {
    if (norm(it.title) == want || norm(it.cleanTitle) == want) {
      final id = idOf(it);
      if (id != null && id.isNotEmpty) return id;
    }
  }
  if (items.length == 1) {
    final id = idOf(items.first);
    if (id != null && id.isNotEmpty) return id;
  }
  return null;
}

double _distanceKm(double lat1, double lng1, double lat2, double lng2) {
  const r = 6371.0;
  double rad(double d) => d * math.pi / 180.0;
  final dLat = rad(lat2 - lat1);
  final dLng = rad(lng2 - lng1);
  final a =
      math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(rad(lat1)) *
          math.cos(rad(lat2)) *
          math.sin(dLng / 2) *
          math.sin(dLng / 2);
  return 2 * r * math.atan2(math.sqrt(a), math.sqrt(1 - a));
}

// ------------------------------------------------------------------ tblhex 解码

/// 两步路轨迹文件（.tblhex）：逐字节变换 → ZIP → 内含 KML。
String? decodeTblhexToKml(Uint8List raw) {
  if (raw.isEmpty) return null;
  final dec = Uint8List(raw.length);
  for (var i = 0; i < raw.length; i++) {
    final x = raw[i];
    dec[i] = x < 0xb6 ? ((~x) & 0xff) : ((x + 0x4a) & 0xff);
  }
  Uint8List? zip = dec;
  // 兼容极少数未加密直接是 ZIP 的文件
  if (!(dec.length >= 4 && dec[0] == 0x50 && dec[1] == 0x4b)) {
    zip = null;
  }
  if (zip == null) return null;
  final entry = extractZipEntry(
    zip,
    (name) => name.toLowerCase().endsWith('kml'),
  );
  if (entry == null) return null;
  return utf8.decode(entry, allowMalformed: true);
}

/// 从 ZIP 字节中提取第一个满足条件的条目（支持 stored / deflate）。
Uint8List? extractZipEntry(Uint8List zip, bool Function(String name) match) {
  final len = zip.length;
  if (len < 22) return null;
  // 从尾部向前查找 EOCD（PK\x05\x06）
  var eocd = len - 22;
  final minEocd = len - 22 - 65535 < 0 ? 0 : len - 22 - 65535;
  while (eocd >= minEocd) {
    if (zip[eocd] == 0x50 &&
        zip[eocd + 1] == 0x4b &&
        zip[eocd + 2] == 0x05 &&
        zip[eocd + 3] == 0x06) {
      break;
    }
    eocd--;
  }
  if (eocd < minEocd) return null;

  int u16(int off) => zip[off] | (zip[off + 1] << 8);
  int u32(int off) =>
      zip[off] |
      (zip[off + 1] << 8) |
      (zip[off + 2] << 16) |
      (zip[off + 3] << 24);

  final count = u16(eocd + 10);
  var off = u32(eocd + 16);
  for (var i = 0; i < count; i++) {
    if (off + 46 > len || u32(off) != 0x02014b50) break;
    final method = u16(off + 10);
    final compSize = u32(off + 20);
    final nameLen = u16(off + 28);
    final extraLen = u16(off + 30);
    final commentLen = u16(off + 32);
    final localOff = u32(off + 42);
    final nameEnd = off + 46 + nameLen;
    if (nameEnd > len) break;
    final name = utf8.decode(
      Uint8List.sublistView(zip, off + 46, nameEnd),
      allowMalformed: true,
    );
    off = nameEnd + extraLen + commentLen;
    if (!match(name)) continue;
    if (localOff + 30 > len || u32(localOff) != 0x04034b50) return null;
    final lNameLen = u16(localOff + 26);
    final lExtraLen = u16(localOff + 28);
    final start = localOff + 30 + lNameLen + lExtraLen;
    final end = start + compSize;
    if (start < 0 || end > len) return null;
    final data = Uint8List.sublistView(zip, start, end);
    if (method == 0) return Uint8List.fromList(data);
    if (method == 8) {
      try {
        final out = ZLibCodec(raw: true).decode(data);
        return Uint8List.fromList(out);
      } catch (_) {
        return null;
      }
    }
    return null;
  }
  return null;
}

// ------------------------------------------------------------------ KML 解析

String _stripCdata(String s) {
  var t = s.trim();
  if (t.startsWith('<![CDATA[')) {
    t = t.substring(9);
    if (t.endsWith(']]>')) t = t.substring(0, t.length - 3);
  }
  return t.trim();
}

String _unescapeXml(String s) => s
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll('&apos;', "'")
    .replaceAll('&#39;', "'")
    .replaceAll('&amp;', '&');

String _plainText(String html) {
  final t = html
      .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), ' ')
      .replaceAll(RegExp(r'</div>', caseSensitive: false), ' ')
      .replaceAll(RegExp(r'<[^>]+>'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  return _unescapeXml(t);
}

String _normalizePhotoUrl(String raw) {
  var u = raw.trim().replaceAll('&amp;', '&');
  if (u.contains('%')) {
    try {
      u = Uri.decodeComponent(u);
    } catch (_) {}
  }
  return u.trim();
}

String? _firstGroup(String input, RegExp re) => re.firstMatch(input)?.group(1);

/// 解析两步路 KML 轨迹为 [TrackDetail]（坐标/海拔/逐点时间/标注点/相册）。
/// 两步路 KML 坐标为 WGS-84，解析时统一转为 GCJ-02。
TrackDetail parseTrackKml(
  String kml, {
  required String trackId,
  String fallbackTitle = '',
}) {
  final docNameRaw =
      _firstGroup(
        kml,
        RegExp(r'<Document[^>]*>[\s\S]*?<name>([\s\S]*?)</name>'),
      ) ??
      _firstGroup(kml, RegExp(r'<name>([\s\S]*?)</name>'));
  final docName = docNameRaw == null
      ? ''
      : _unescapeXml(_stripCdata(docNameRaw));
  final title = docName.isNotEmpty
      ? docName
      : (fallbackTitle.isNotEmpty ? fallbackTitle : '未命名轨迹');

  // 轨迹分段：每个 <gx:Track> 一段
  final segments = <List<TrackPoint>>[];
  final coordRe = RegExp(r'<gx:coord>([^<]*)</gx:coord>');
  final whenRe = RegExp(r'<when>([^<]*)</when>');
  final gxTrackRe = RegExp(r'<gx:Track(?:\s[^>]*)?>([\s\S]*?)</gx:Track>');

  for (final tm in gxTrackRe.allMatches(kml)) {
    final body = tm.group(1)!;
    final coords = coordRe.allMatches(body).toList();
    if (coords.isEmpty) continue;
    final whens = whenRe
        .allMatches(body)
        .map(
          (m) => DateTime.tryParse(m.group(1)!.trim())?.millisecondsSinceEpoch,
        )
        .toList();
    final useWhens = whens.length == coords.length;
    final seg = <TrackPoint>[];
    for (var i = 0; i < coords.length; i++) {
      final parts = coords[i].group(1)!.trim().split(RegExp(r'\s+'));
      if (parts.length < 2) continue;
      final lng = double.tryParse(parts[0]);
      final lat = double.tryParse(parts[1]);
      if (lat == null || lng == null) continue;
      final ele = parts.length > 2 ? double.tryParse(parts[2]) : null;
      final gcj = wgs84ToGcj02(lat, lng);
      seg.add(
        TrackPoint(
          lat: gcj.latitude,
          lng: gcj.longitude,
          ele: ele,
          timeMs: useWhens ? whens[i] : null,
        ),
      );
    }
    if (seg.isNotEmpty) segments.add(seg);
  }

  // 旧版 TbuluKmlVersion2 用 <LineString> 存轨迹点，没有 gx:Track/逐点时间
  if (segments.isEmpty) {
    final lineRe = RegExp(
      r'<LineString(?:\s[^>]*)?>([\s\S]*?)</LineString>',
    );
    final lineCoordRe = RegExp(
      r'<coordinates>([\s\S]*?)</coordinates>',
    );
    for (final lm in lineRe.allMatches(kml)) {
      final rawCoords = _firstGroup(lm.group(1)!, lineCoordRe);
      if (rawCoords == null) continue;
      final seg = <TrackPoint>[];
      for (final token in rawCoords.trim().split(RegExp(r'\s+'))) {
        final parts = token.split(',');
        if (parts.length < 2) continue;
        final lng = double.tryParse(parts[0]);
        final lat = double.tryParse(parts[1]);
        if (lat == null || lng == null) continue;
        final ele = parts.length > 2 ? double.tryParse(parts[2]) : null;
        final gcj = wgs84ToGcj02(lat, lng);
        seg.add(
          TrackPoint(lat: gcj.latitude, lng: gcj.longitude, ele: ele),
        );
      }
      if (seg.isNotEmpty) segments.add(seg);
    }
  }

  // 没有逐点时间时，用文档 BeginTime/EndTime 给首尾点补上总时长
  final hasPointTime = segments.any((s) => s.any((p) => p.timeMs != null));
  if (!hasPointTime && segments.isNotEmpty) {
    final begin = int.tryParse(
      _firstGroup(
            kml,
            RegExp(r'<Data name="BeginTime">\s*<value>([^<]*)</value>'),
          )?.trim() ??
          '',
    );
    final end = int.tryParse(
      _firstGroup(
            kml,
            RegExp(r'<Data name="EndTime">\s*<value>([^<]*)</value>'),
          )?.trim() ??
          '',
    );
    if (begin != null && end != null && end > begin) {
      TrackPoint withTime(TrackPoint p, int ms) => TrackPoint(
        lat: p.lat,
        lng: p.lng,
        ele: p.ele,
        timeMs: ms,
        speed: p.speed,
      );
      final firstSeg = segments.first;
      segments[0] = [withTime(firstSeg.first, begin), ...firstSeg.skip(1)];
      final lastSeg = segments.last;
      segments[segments.length - 1] = [
        ...lastSeg.take(lastSeg.length - 1),
        withTime(lastSeg.last, end),
      ];
    }
  }

  // 标注点与相册
  final markers = <TrackMarker>[];
  final images = <String>[];
  final seenImages = <String>{};
  final placemarkRe = RegExp(r'<Placemark([^>]*)>([\s\S]*?)</Placemark>');
  final descRe = RegExp(r'<description>([\s\S]*?)</description>');
  final nameRe = RegExp(r'<name>([\s\S]*?)</name>');
  final styleRe = RegExp(r'<styleUrl>([\s\S]*?)</styleUrl>');
  final coordRe2 = RegExp(r'<coordinates>([^<]*)</coordinates>');
  final imgRe = RegExp(
    r'''<img[^>]+src=["']([^"']+)["']''',
    caseSensitive: false,
  );
  final linkRe = RegExp(
    r'''<a[^>]+href=["']([^"']+)["']''',
    caseSensitive: false,
  );

  for (final pm in placemarkRe.allMatches(kml)) {
    final attrs = pm.group(1) ?? '';
    final body = pm.group(2) ?? '';
    final style = _firstGroup(body, styleRe) ?? '';
    if (attrs.contains('startPoint') ||
        attrs.contains('endPoint') ||
        style.contains('startPoint') ||
        style.contains('endPoint') ||
        style.contains('TrackStyle') ||
        style.contains('LineString') ||
        body.contains('<LineString')) {
      continue;
    }
    final coordRaw = _firstGroup(body, coordRe2);
    if (coordRaw == null) continue;
    final parts = coordRaw.trim().split(RegExp(r'\s+')).first.split(',');
    if (parts.length < 2) continue;
    final lng = double.tryParse(parts[0]);
    final lat = double.tryParse(parts[1]);
    if (lat == null || lng == null) continue;
    final ele = parts.length > 2 ? double.tryParse(parts[2]) : null;
    final gcj = wgs84ToGcj02(lat, lng);

    final descHtml = _stripCdata(_firstGroup(body, descRe) ?? '');
    final pmImages = <String>[];
    final pmSeen = <String>{};
    for (final re in [imgRe, linkRe]) {
      for (final m in re.allMatches(descHtml)) {
        final u = _normalizePhotoUrl(m.group(1)!);
        if (!u.startsWith('http')) continue;
        if (seenImages.add(u)) images.add(u);
        if (pmSeen.add(u)) pmImages.add(u);
      }
    }

    var name = _unescapeXml(_stripCdata(_firstGroup(body, nameRe) ?? ''));
    if (name.isEmpty) name = pmImages.isNotEmpty ? '照片标注点' : '标注点';
    final desc = _plainText(descHtml);
    markers.add(
      TrackMarker(
        lat: gcj.latitude,
        lng: gcj.longitude,
        name: name,
        desc: desc.isEmpty ? null : desc,
        ele: ele,
        photos: pmImages,
      ),
    );
  }

  final detail = TrackDetail(
    trackId: trackId,
    title: title,
    segments: segments,
    markers: markers,
    images: images,
    markersLoaded: true,
    imagesLoaded: true,
  );
  // 提前初始化懒加载字段，确保跨 Isolate 传递时状态完整
  detail.flatPoints;
  return detail;
}
