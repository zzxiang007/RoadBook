import '../models/track_models.dart';

/// 解析后的两步路分享轨迹。
class SharedTrackLink {
  const SharedTrackLink({required this.summary, required this.url});

  final TrackSummary summary;
  final String url;
}

const String _defaultTitle = '分享的轨迹';

/// 从两步路分享文本 / 链接中解析出轨迹摘要，无法识别时返回 null。
///
/// 支持：
/// - 浏览器 LINK：`https://www.2bulu.com/track/t-<id>.htm`
/// - 详情/分享页：`https://www.2bulu.com/track/track_detail.htm?trackId=<id>`
///   、`https://www.2bulu.com/share/share_track.htm?trackId=<id>`
/// - 线路页：`https://www.2bulu.com/mc/route/detail?id=<routeId>&type=2`
///   （由引擎解析为对应轨迹）
/// - 分享文字：标题 + 链接 + 其它说明文字（标题会作为轨迹名）
SharedTrackLink? parseBuluTrackLink(String raw) {
  final text = raw.trim();
  if (text.isEmpty) return null;

  final urlMatch = RegExp(
    r'''https?://[^\s<>"'，。！？、；：）】\)]+''',
    caseSensitive: false,
  ).firstMatch(text);
  if (urlMatch == null) return null;
  final rawUrl = urlMatch.group(0)!;
  final url = rawUrl.replaceAll(RegExp(r'[.,;!?]+$'), '');
  final uri = Uri.tryParse(url);
  if (uri == null) return null;

  final host = uri.host.toLowerCase();
  if (!host.endsWith('2bulu.com')) return null;

  // 线路页（两步路 App 分享的 /mc/route/detail?id=xxx&type=2）
  final routePath =
      RegExp(r'^/(?:mc/)?route/detail/?$', caseSensitive: false).hasMatch(uri.path);
  if (routePath) {
    final rid = (uri.queryParameters['id'] ?? uri.queryParameters['routeId'] ?? '').trim();
    final number = (uri.queryParameters['number'] ?? '').trim();
    if (rid.isEmpty && number.isEmpty) return null;
    final qp = <String>[
      if (rid.isNotEmpty) 'id=${Uri.encodeQueryComponent(rid)}',
      if (number.isNotEmpty) 'number=${Uri.encodeQueryComponent(number)}',
      if ((uri.queryParameters['type'] ?? '').isNotEmpty)
        'type=${Uri.encodeQueryComponent(uri.queryParameters['type']!)}',
    ].join('&');
    final href = '/mc/route/detail?$qp';
    final title = _extractTitle(text, rawUrl, fallback: '分享的线路');
    return SharedTrackLink(
      url: url,
      summary: TrackSummary(
        href: href,
        title: title,
        typeLabel: '线路',
        cleanTitle: title,
      ),
    );
  }

  String id = '';
  final pathMatch =
      RegExp(r'^/track/t-(.+)\.htm$', caseSensitive: false).firstMatch(uri.path);
  if (pathMatch != null) {
    id = pathMatch.group(1) ?? '';
  } else {
    id = uri.queryParameters['trackId'] ?? '';
  }
  // 编号可能经过多层 URL 编码
  for (var i = 0; i < 3 && id.contains('%'); i++) {
    try {
      final next = Uri.decodeComponent(id);
      if (next == id) break;
      id = next;
    } catch (_) {
      break;
    }
  }
  id = id.trim();
  if (id.isEmpty) return null;

  // 统一成引擎内部使用的详情路径（单层编码编号，避免重复缓存）
  final href = '/track/t-${Uri.encodeComponent(id)}.htm';
  final title = _extractTitle(text, rawUrl);
  return SharedTrackLink(
    url: url,
    summary: TrackSummary(
      href: href,
      title: title,
      typeLabel: '轨迹',
      cleanTitle: title,
    ),
  );
}

String _extractTitle(String raw, String url, {String fallback = _defaultTitle}) {
  var t = raw.replaceAll(url, ' ');
  t = t.replaceAll(RegExp(r'https?://\S+'), ' ');
  t = t
      .replaceAll('两步路户外助手', ' ')
      .replaceAll('两步路', ' ')
      .replaceAll('户外助手', ' ')
      .replaceAll(RegExp(r'复制[^，。！!；;\r\n]{0,20}'), ' ')
      .replaceAll(RegExp(r'打开.{0,4}?(两步路|APP|App|app)'), ' ')
      .replaceAll(RegExp(r'点击.{0,4}?查看|查看详情|来自'), ' ');
  t = t.replaceAll(RegExp(r'\s+'), ' ').trim();
  t = _trimPunct(t);
  if (t.length > 40) t = _trimPunct(t.substring(0, 40));
  return t.isEmpty ? fallback : t;
}

String _trimPunct(String s) {
  const chars = ' \t\r\n【】[]()（）「」《》<>"“”\'‘’。，,.!！?？:：-—|｜';
  var a = 0;
  var b = s.length;
  while (a < b && chars.contains(s[a])) {
    a++;
  }
  while (b > a && chars.contains(s[b - 1])) {
    b--;
  }
  return s.substring(a, b);
}
