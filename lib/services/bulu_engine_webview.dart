import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:webview_flutter/webview_flutter.dart';

import '../models/track_models.dart';
import '../utils/app_log.dart';
import '../utils/error_sanitizer.dart';
import '../utils/geo.dart';
import 'bulu_data_source.dart';
import 'engine_js.dart';
import 'engine_parsers.dart';

/// 基于内嵌 WebView 的两步路数据引擎（原生接口直连版）。
///
/// WebView 只承担两件事：
/// 1. 登录时的安全检测/滑块验证（登录页 + 用户手动拖动验证码）；
/// 2. 作为两步路站点的“签名请求运行时”：页面自带的浏览器端 WASM 负责请求加签
///    （x-web-signature 等头）与响应解密，我们直接调用站点数据接口。
///
/// 搜索、轨迹详情、附近轨迹都不再加载完整网页，只发接口请求，
/// 原生界面负责解析与展示，响应速度接近原生 App。
class WebViewBuluEngine implements BuluDataSource {
  WebViewController? _controller;
  bool _queueBusy = false;
  final List<Completer<void>> _queueNormal = <Completer<void>>[];
  final List<Completer<void>> _queueUrgent = <Completer<void>>[];
  String _currentUrl = '';
  bool _mainFrameFailed = false;
  bool _warmedUp = false;
  String? _smsLoginPhone;
  String? _mobileUa;

  static const String _origin = 'https://www.2bulu.com';
  static const String _anchorUrl = '$_origin/';
  static const String _wafPageUrl = '$_origin/track/';

  /// 搜索接口用桌面 UA 请求：两步路对移动端模板会把列表标题截断成约 15 字 + "..."，
  /// 桌面端模板返回完整标题（卡片可正常展示两行后省略）。仅在搜索请求瞬间切换，随后恢复。
  static const String _desktopUa =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36';

  @override
  String get modeLabel => '两步路接口直连';

  @override
  bool get requiresLogin => true;

  WebViewController get controller => _controller ??= _createController();

  @override
  Widget? buildOffscreenHost() => WebViewWidget(controller: controller);

  /// 首帧后预热：在后台提前把锚点页与签名请求环境准备好，
  /// 与首页本地缓存渲染并行，缩短首次搜索/详情的等待。
  @override
  Future<void> warmUp() {
    if (_warmedUp) return Future<void>.value();
    _warmedUp = true;
    return _serialized(() async {
      try {
        await _ensureApi(controller);
      } catch (_) {}
    });
  }

  WebViewController _createController() {
    return WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(const Color(0xFFFFFFFF))
      ..setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (request) => NavigationDecision.navigate,
          onUrlChange: (change) {
            final url = change.url;
            if (url != null && url.isNotEmpty) _currentUrl = url;
          },
          onWebResourceError: (error) {
            // 主文档加载失败（断网 / 弱网）：标记后让轮询等待提前结束，避免白等超时
            if (error.isForMainFrame ?? true) _mainFrameFailed = true;
          },
        ),
      );
  }

  /// 当前是否有高优先级任务在排队：长轮询任务据此主动让路。
  bool get _urgentPending => _queueUrgent.isNotEmpty;

  /// 所有网页操作串行执行，避免导航互相覆盖。
  /// [urgent] 为 true 时插到普通任务前面（当前正在执行的任务不受影响）。
  Future<T> _serialized<T>(
    Future<T> Function() task, {
    bool urgent = false,
  }) async {
    if (_queueBusy) {
      final gate = Completer<void>();
      (urgent ? _queueUrgent : _queueNormal).add(gate);
      await gate.future;
    } else {
      _queueBusy = true;
    }
    try {
      return await task();
    } finally {
      final next = _queueUrgent.isNotEmpty
          ? _queueUrgent.removeAt(0)
          : (_queueNormal.isNotEmpty ? _queueNormal.removeAt(0) : null);
      if (next != null) {
        next.complete();
      } else {
        _queueBusy = false;
      }
    }
  }

  // ---------------------------------------------------------------- 基础设施

  Future<bool> _navigate(WebViewController c, String url) async {
    if (_currentUrl == url || _hrefMatches(_currentUrl, url)) return true;
    try {
      _mainFrameFailed = false;
      await c.loadRequest(Uri.parse(url));
      _currentUrl = url;
      return true;
    } catch (_) {
      return false;
    }
  }

  /// 线路页链接解析结果缓存：routeId -> 对应轨迹编号与线路名。
  static final Map<String, ({String id, String title})> _routeResolved = {};

  static bool _isRouteLink(Uri u) => RegExp(
    r'^/(?:mc/)?route/detail/?$',
    caseSensitive: false,
  ).hasMatch(u.path);

  /// 两步路线路页（/mc/route/detail?id=xxx）→ 线路对应的轨迹编号。
  /// 线路详情接口返回 trackIdEncry（用于轨迹接口）与线路名称。
  Future<({String id, String title})?> _resolveRoute(Uri u) async {
    final routeId =
        (u.queryParameters['id'] ?? u.queryParameters['routeId'] ?? '').trim();
    final number = (u.queryParameters['number'] ?? '').trim();
    final key = routeId.isNotEmpty ? routeId : 'n:$number';
    if (routeId.isEmpty && number.isEmpty) return null;
    final cached = _routeResolved[key];
    if (cached != null) return cached;
    try {
      final api = Uri.parse('$_origin/api/proSpecial/routeDetails').replace(
        queryParameters: {'routeId': routeId, 'number': number, 'userId': ''},
      );
      final resp = await http
          .get(
            api,
            headers: const {
              'User-Agent':
                  'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36',
              'Accept': 'application/json, text/plain, */*',
            },
          )
          .timeout(const Duration(seconds: 12));
      if (resp.statusCode != 200) return null;
      final decoded = jsonDecode(resp.body);
      if (decoded is! Map) return null;
      final data = decoded['data'];
      if (data is! Map) return null;
      final details = data['details'];
      if (details is! Map) return null;
      var id = (details['trackIdEncry'] ?? details['trackId'] ?? '')
          .toString()
          .trim();
      for (var i = 0; i < 2 && id.contains('%'); i++) {
        try {
          final next = Uri.decodeComponent(id);
          if (next == id) break;
          id = next;
        } catch (_) {
          break;
        }
      }
      if (id.isEmpty) return null;
      final title = (details['name'] ?? details['trackName'] ?? '')
          .toString()
          .trim();
      final resolved = (id: id, title: title);
      _routeResolved[key] = resolved;
      return resolved;
    } catch (_) {
      return null;
    }
  }

  /// 从轨迹详情页 URL 提取轨迹编号：兼容 `/track/t-<id>.htm`、跳转后的
  /// `/share/share_track.htm?trackId=<id>`，以及附近列表的
  /// `/track/track_detail.htm?trackId=<id>`（编号经过多层 URL 编码）。
  static String _trackIdOf(Uri u) {
    String id = '';
    final m = RegExp(
      r'^/track/t-(.+)\.htm$',
      caseSensitive: false,
    ).firstMatch(u.path);
    if (m != null) {
      id = m.group(1) ?? '';
    } else {
      id = u.queryParameters['trackId'] ?? '';
    }
    for (var i = 0; i < 3 && id.contains('%'); i++) {
      try {
        final nxt = Uri.decodeComponent(id);
        if (nxt == id) break;
        id = nxt;
      } catch (_) {
        break;
      }
    }
    return id;
  }

  static bool _hrefMatches(String actual, String target) {
    if (actual.isEmpty) return false;
    final a = Uri.tryParse(actual);
    final t = Uri.tryParse(target);
    if (a == null || t == null) return false;
    if (a.host != t.host) return false;
    final samePath = a.path == t.path;
    if (!samePath) {
      // 移动端访问 /track/t-xxx.htm 会被重定向到 /share/share_track.htm?trackId=xxx
      // 同一个轨迹仍应视为匹配。
      final aid = _trackIdOf(a);
      final tid = _trackIdOf(t);
      if (aid.isEmpty || tid.isEmpty || aid != tid) return false;
    }
    for (final key in const ['trackId', 'lat', 'lng', 'page']) {
      if (!samePath && key == 'trackId') continue;
      final tv = t.queryParameters[key];
      if (tv == null) continue;
      final av = a.queryParameters[key];
      if (av != null && tv == av) continue;
      final tn = double.tryParse(tv);
      final an = double.tryParse(av ?? '');
      if (tn != null && an != null && (tn - an).abs() < 1e-6) continue;
      return false;
    }
    return true;
  }

  Future<Map<String, dynamic>?> _evalJson(
    WebViewController c,
    String js,
  ) async {
    try {
      final raw = await c
          .runJavaScriptReturningResult(js)
          .timeout(const Duration(seconds: 4));
      dynamic v = raw;
      for (var i = 0; i < 4; i++) {
        if (v is String) {
          final t = v.trim();
          if (t.isEmpty || t == 'null') return null;
          if (t.startsWith('{') || t.startsWith('[') || t.startsWith('"')) {
            try {
              v = jsonDecode(t);
            } catch (_) {
              return null;
            }
          } else {
            return null;
          }
        } else {
          break;
        }
      }
      if (v is Map) return Map<String, dynamic>.from(v);
      return null;
    } catch (_) {
      return null;
    }
  }

  /// 读取当前页面登录态（仅当当前页面已在两步路域名下，否则返回 null）。
  Future<Map<String, dynamic>?> _authOnOrigin(WebViewController c) async {
    final data = await _evalJson(c, kAuthStateJs);
    if (data == null) return null;
    if (data['onOrigin'] != true) return null;
    return data;
  }

  /// 自适应轮询间隔：先快后慢。
  static int _nextDelay(int current, {int min = 60, int max = 260}) =>
      (current * 1.4).round().clamp(min, max);

  // ---------------------------------------------------------------- 搜索

  static String searchUrl(String keyword, {int page = 1}) {
    final kw = Uri.encodeComponent(Uri.encodeComponent(keyword.trim()));
    if (page <= 1) return '$_origin/track/search-$kw.htm';
    return '$_origin/track/list-$kw-----$page.htm';
  }

  @override
  Future<SearchOutcome> search(String keyword, {int page = 1}) {
    return _serialized(() => _doSearch(keyword, page: page));
  }

  Future<SearchOutcome> _doSearch(String keyword, {int page = 1}) async {
    final c = controller;
    final kw = keyword.trim();
    if (!await _ensureApi(c)) {
      return const SearchOutcome.error('两步路页面未就绪，请检查网络后重试');
    }
    final js = kSearchApiJs
        .replaceAll('__RB_KW__', jsonEncode(kw))
        .replaceAll('__RB_PAGE__', '$page');
    var data = await _runSearchJs(c, js);
    // 冷启动时 WAF 安全检测脚本可能尚未写入 Cookie，导致首次请求被拦截或挂起：
    // 自动过一遍站点安全页后重试一次，用户无需手动重试
    if (data == null || _looksBlocked(data)) {
      if (await _passWaf(c)) {
        data = await _runSearchJs(c, js);
      }
    }
    if (data == null) {
      return const SearchOutcome.error('搜索超时，请检查网络后重试');
    }
    if (data['ok'] != true) {
      if (_looksBlocked(data)) {
        return const SearchOutcome.error('登录后即可搜索和查看轨迹', needLogin: true);
      }
      if (data['needLogin'] == true) {
        return const SearchOutcome.error('登录后即可搜索和查看轨迹', needLogin: true);
      }
      if (data['needCaptcha'] == true) {
        return const SearchOutcome.error('两步路要求完成安全验证，请稍后重试');
      }
      if (data['rateLimited'] == true) {
        return const SearchOutcome.error('请求过于频繁，请稍后重试');
      }
      return SearchOutcome.error(
        sanitizeError(data['error'], fallback: '搜索失败，请稍后重试'),
      );
    }
    final rawItems = (data['items'] as List?) ?? const [];
    final parsed = <TrackSummary>[];
    for (final raw in rawItems) {
      if (raw is Map) {
        parsed.add(TrackSummary.fromRaw(Map<String, dynamic>.from(raw)));
      }
    }
    return SearchOutcome.ok(parsed, hasMore: data['hasMore'] == true);
  }

  /// 用桌面 UA 发起搜索接口请求，结束后立刻恢复移动端 UA（不影响登录/安全检测等页面）。
  Future<Map<String, dynamic>?> _runSearchJs(
    WebViewController c,
    String js,
  ) async {
    final mobileUa = _mobileUa ??= await _currentUserAgent(c);
    if (mobileUa == null || mobileUa.isEmpty) {
      return _runAsyncAndWait(c, js, timeout: const Duration(seconds: 12));
    }
    try {
      await c.setUserAgent(_desktopUa);
      return await _runAsyncAndWait(
        c,
        js,
        timeout: const Duration(seconds: 12),
      );
    } finally {
      try {
        await c.setUserAgent(mobileUa);
      } catch (_) {}
    }
  }

  Future<String?> _currentUserAgent(WebViewController c) async {
    try {
      final raw = await c
          .runJavaScriptReturningResult('navigator.userAgent')
          .timeout(const Duration(seconds: 3));
      var s = raw.toString().trim();
      if (s.startsWith('"') && s.endsWith('"')) {
        try {
          s = jsonDecode(s) as String;
        } catch (_) {}
      }
      return s.isEmpty ? null : s;
    } catch (_) {
      return null;
    }
  }

  // ---------------------------------------------------------------- 接口运行环境

  /// 确保当前页面在两步路域名下，并且具备可用的签名请求组件（window.request）。
  /// 当前页不是两步路页面时，打开站点首页作为轻量锚点页；随后按需动态注入
  /// axios / 加密脚本并初始化 WASM（可重复调用，开销极小）。
  Future<bool> _ensureApi(WebViewController c) async {
    var st = await _evalJson(c, kApiRuntimeStateJs);
    if (st == null || st['onOrigin'] != true || st['ready'] != true) {
      _currentUrl = '';
      if (!await _navigate(c, _anchorUrl)) return false;
      final sw = Stopwatch()..start();
      var delay = 70;
      while (sw.elapsedMilliseconds < 12000) {
        await Future<void>.delayed(Duration(milliseconds: delay));
        delay = _nextDelay(delay, min: 70, max: 220);
        if (_mainFrameFailed) break;
        st = await _evalJson(c, kApiRuntimeStateJs);
        if (st != null && st['onOrigin'] == true && st['ready'] == true) break;
      }
      if (st == null || st['onOrigin'] != true || st['ready'] != true)
        return false;
    }
    final ensured = await _runAsyncAndWait(
      c,
      kEnsureApiJs,
      timeout: const Duration(seconds: 10),
    );
    return ensured != null && ensured['ok'] == true;
  }

  /// 判断接口失败是否因为站点安全检测（WAF）未通过：Http 468/403。
  static bool _looksBlocked(Map<String, dynamic>? data) {
    if (data == null || data['ok'] == true) return false;
    if (data['blocked'] == true) return true;
    final err = (data['error'] ?? '').toString();
    return err.contains('468') || err.contains('403');
  }

  /// 未登录 / 清空应用数据后没有 WAF Cookie，直接调接口会被 468 拦截。
  /// 这里打开一个真实轨迹页让站点的安全检测脚本执行，拿到 Cookie 后再重试接口。
  Future<bool> _passWaf(WebViewController c) async {
    _currentUrl = '';
    if (!await _navigate(c, _wafPageUrl)) return false;
    final sw = Stopwatch()..start();
    var delay = 80;
    var st = await _evalJson(c, kApiRuntimeStateJs);
    while (sw.elapsedMilliseconds < 15000) {
      await Future<void>.delayed(Duration(milliseconds: delay));
      delay = _nextDelay(delay, min: 80, max: 240);
      if (_mainFrameFailed) break;
      st = await _evalJson(c, kApiRuntimeStateJs);
      if (st != null &&
          st['onOrigin'] == true &&
          st['ready'] == true &&
          st['loaded'] == true) {
        break;
      }
    }
    if (st == null || st['onOrigin'] != true) return false;
    // 给安全检测脚本留出写入 Cookie / 自动刷新页面的时间
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    final ensured = await _runAsyncAndWait(
      c,
      kEnsureApiJs,
      timeout: const Duration(seconds: 10),
    );
    return ensured != null && ensured['ok'] == true;
  }

  // ---------------------------------------------------------------- 详情

  @override
  Future<TrackFetchResult> fetchTrack(
    TrackSummary summary, {
    bool forceRefresh = false,
  }) {
    return _serialized(() => _doFetchTrack(summary));
  }

  Future<TrackFetchResult> _doFetchTrack(TrackSummary summary) async {
    final c = controller;
    final href = summary.href;
    final url = href.startsWith('http') ? href : '$_origin$href';
    final parsedUrl = Uri.tryParse(url) ?? Uri.parse(_origin);
    var decodedId = _trackIdOf(parsedUrl);
    String? routeTitle;
    if (decodedId.isEmpty || _isRouteLink(parsedUrl)) {
      // 线路链接（两步路 App 分享的 /mc/route/detail）先解析出对应轨迹
      final resolved = await _resolveRoute(parsedUrl);
      if (resolved == null) {
        return const TrackFetchResult.error('线路解析失败，请检查网络后重试');
      }
      decodedId = resolved.id;
      routeTitle = resolved.title;
    }
    if (decodedId.isEmpty) {
      return const TrackFetchResult.error('轨迹编号无效，请返回重试');
    }
    // 与网页端一致：编号中若含 / = + 需要再编码一次传给接口
    final idParam = RegExp(r'[/=+]').hasMatch(decodedId)
        ? Uri.encodeComponent(decodedId)
        : decodedId;

    if (!await _ensureApi(c)) {
      return const TrackFetchResult.error('两步路页面未就绪，请检查网络后重试');
    }

    // 未登录快速路径：只有在页面明确显示“登录 | 注册”且没有用户名时才秒回 needLogin。
    // token/utoken 可能是 HttpOnly（JS 读不到），用户名选择器也可能改版，
    // 不能把“没检测到登录态”直接当成未登录，否则已登录也会被拦去登录页。
    final auth = await _authOnOrigin(c);
    if (auth != null &&
        auth['ready'] == true &&
        auth['logged'] != true &&
        auth['loggedOut'] == true) {
      return const TrackFetchResult.needLogin();
    }

    // 直接调用接口取轨迹点/标注点/相册，不再加载整张轨迹详情页
    final js = kFetchTrackApiJs
        .replaceAll('__RB_TRACK_ID__', jsonEncode(idParam))
        .replaceAll('__RB_SHARE_URL__', jsonEncode(url));
    final fallbackTitle = summary.cleanTitle;
    // 请求在 JS 内串行错峰并自带限流退避，这里只跑一轮，避免重复请求加剧限流
    var parsed = await _runTrackJs(c, js, fallbackTitle);
    if (parsed != null && parsed.rateLimited) {
      // 仍被限流时再等 2 秒重试一次
      await Future<void>.delayed(const Duration(seconds: 2));
      parsed = await _runTrackJs(c, js, fallbackTitle);
    }
    // 首次加载偶发被站点安全检测挂起（返回 null）或 468/403 拦截：
    // 自动通过安全检测页拿到 Cookie 后重试一次，避免用户手动点重试
    if (parsed == null || parsed.blocked) {
      if (await _passWaf(c)) {
        parsed = await _runTrackJs(c, js, fallbackTitle);
        if (parsed != null && parsed.rateLimited) {
          await Future<void>.delayed(const Duration(seconds: 2));
          parsed = await _runTrackJs(c, js, fallbackTitle);
        }
      }
    }
    if (parsed == null) {
      return const TrackFetchResult.error('读取轨迹数据超时，请重试。');
    }
    if (parsed.needLogin) return const TrackFetchResult.needLogin();
    if (parsed.ok && parsed.detail != null) {
      var detail = parsed.detail!;
      if (routeTitle != null && routeTitle.isNotEmpty) {
        detail = detail.copyWithTitle(routeTitle);
      }
      return TrackFetchResult.ok(detail);
    }
    return TrackFetchResult.error(parsed.error ?? '轨迹加载失败，请稍后重试');
  }

  /// 读取轨迹接口原始 JSON，并在后台 Isolate 解析轨迹点与统计（大 JSON 不阻塞 UI）。
  Future<TrackApiParse?> _runTrackJs(
    WebViewController c,
    String js,
    String fallbackTitle,
  ) async {
    final raw = await _runAsyncAndWaitRaw(
      c,
      js,
      timeout: const Duration(seconds: 22),
    );
    if (raw == null) return null;
    if (raw.length < 4096) return parseTrackApiPayload(raw, fallbackTitle);
    return Isolate.run(() => parseTrackApiPayload(raw, fallbackTitle));
  }

  // ---------------------------------------------------------------- 详情附属模块

  @override
  Future<TrackExtrasResult> fetchTrackExtras(
    TrackSummary summary, {
    bool fetchMarkers = true,
    bool fetchImages = true,
  }) {
    return _serialized(
      () => _doFetchTrackExtras(
        summary,
        fetchMarkers: fetchMarkers,
        fetchImages: fetchImages,
      ),
    );
  }

  Future<TrackExtrasResult> _doFetchTrackExtras(
    TrackSummary summary, {
    required bool fetchMarkers,
    required bool fetchImages,
  }) async {
    if (!fetchMarkers && !fetchImages) return const TrackExtrasResult();

    final href = summary.href;
    final url = href.startsWith('http') ? href : '$_origin$href';
    final parsedUrl = Uri.tryParse(url) ?? Uri.parse(_origin);
    var decodedId = _trackIdOf(parsedUrl);
    if (decodedId.isEmpty || _isRouteLink(parsedUrl)) {
      final resolved = await _resolveRoute(parsedUrl);
      decodedId = resolved?.id ?? '';
    }
    if (decodedId.isEmpty) {
      return TrackExtrasResult(
        requestedMarkers: fetchMarkers,
        requestedImages: fetchImages,
        error: '轨迹编号无效',
      );
    }
    final idParam = RegExp(r'[/=+]').hasMatch(decodedId)
        ? Uri.encodeComponent(decodedId)
        : decodedId;

    final c = controller;
    if (!await _ensureApi(c)) {
      return TrackExtrasResult(
        requestedMarkers: fetchMarkers,
        requestedImages: fetchImages,
        error: '网络连接失败，请检查网络后重试',
      );
    }
    final js = kFetchTrackExtrasJs
        .replaceAll('__RB_TRACK_ID__', jsonEncode(idParam))
        .replaceAll('__RB_DO_MARKERS__', fetchMarkers ? 'true' : 'false')
        .replaceAll('__RB_DO_IMAGES__', fetchImages ? 'true' : 'false');
    var data = await _runAsyncAndWait(
      c,
      js,
      timeout: const Duration(seconds: 18),
    );
    if (data == null || _looksBlocked(data)) {
      if (await _passWaf(c)) {
        data = await _runAsyncAndWait(
          c,
          js,
          timeout: const Duration(seconds: 18),
        );
      }
    }
    if (data == null) {
      return TrackExtrasResult(
        requestedMarkers: fetchMarkers,
        requestedImages: fetchImages,
        error: '附属内容加载超时，下次进入会自动重试',
      );
    }
    if (data['ok'] != true) {
      final login = _looksBlocked(data) || data['needLogin'] == true;
      return TrackExtrasResult(
        requestedMarkers: fetchMarkers,
        requestedImages: fetchImages,
        needLogin: login,
        error: login
            ? '未登录两步路，请先登录'
            : sanitizeError(data['error'], fallback: '附属内容加载失败，下次进入会自动重试'),
      );
    }

    final markersOk = fetchMarkers && data['markersOk'] == true;
    final imagesOk = fetchImages && data['imagesOk'] == true;
    String? err;
    if (fetchMarkers && !markersOk && fetchImages && !imagesOk) {
      err = '标注点与相册加载失败，下次进入会自动重试';
    } else if (fetchMarkers && !markersOk) {
      err = '标注点加载失败，下次进入会自动重试';
    } else if (fetchImages && !imagesOk) {
      err = '相册加载失败，下次进入会自动重试';
    }
    return TrackExtrasResult(
      markers: markersOk ? _parseMarkers(data['markers']) : null,
      markersOk: markersOk,
      images: imagesOk ? _parseImages(data['images']) : null,
      imagesOk: imagesOk,
      requestedMarkers: fetchMarkers,
      requestedImages: fetchImages,
      error: err,
    );
  }

  List<TrackMarker> _parseMarkers(dynamic rawList) =>
      parseTrackMarkers(rawList);

  List<String> _parseImages(dynamic rawList) => parseTrackImages(rawList);

  // ---------------------------------------------------------------- 登录态 / 城市 / 登录入口

  @override
  Future<NativeTrackMeta?> fetchTrackMeta(String id) async => null;

  @override
  Future<RouteCommentsOutcome> fetchRouteComments(
    String routeId, {
    int page = 1,
    int pageSize = 3,
  }) async => const RouteCommentsOutcome.ok([], hasMore: false);

  @override
  Future<AuthStatus> checkLogin() {
    return _serialized(() => _doCheckLogin());
  }

  Future<AuthStatus> _doCheckLogin() async {
    final c = controller;
    Map<String, dynamic>? data = await _authOnOrigin(c);
    if (data == null || data['ready'] != true) {
      if (!await _navigate(c, _anchorUrl)) {
        return const AuthStatus(loggedIn: false, error: '登录态检测失败');
      }
      final sw = Stopwatch()..start();
      var delay = 70;
      while (sw.elapsedMilliseconds < 7000) {
        // 前台有更急的请求（附近/详情）时不占着队列，本次静默检测作废
        if (_urgentPending) {
          return const AuthStatus(loggedIn: false, error: '稍后重试');
        }
        await Future<void>.delayed(Duration(milliseconds: delay));
        delay = _nextDelay(delay);
        final d = await _authOnOrigin(c);
        if (d != null && d['ready'] == true) {
          data = d;
          break;
        }
      }
    }
    if (data == null) {
      return const AuthStatus(loggedIn: false, error: '登录态检测超时');
    }
    final logged = data['logged'] == true;
    var username = data['username']?.toString().trim();
    if (username != null && username.isEmpty) username = null;
    if (!logged) return AuthStatus(loggedIn: false, username: username);

    // 登录后顺带同步两步路昵称与头像，供「我的」页展示；有更急的请求时跳过，不拖队列
    final profile = _urgentPending ? null : await _fetchProfile(c);
    String? nickname;
    String? avatarUrl;
    if (profile != null) {
      nickname = profile['nickname'];
      avatarUrl = profile['avatarUrl'];
      username ??= profile['username'];
    }
    return AuthStatus(
      loggedIn: true,
      username: username,
      nickname: nickname,
      avatarUrl: avatarUrl,
    );
  }

  /// 通过两步路 H5 接口读取当前账号的昵称与头像；
  /// 失败时返回 null（不影响登录态，界面保留上次缓存的资料）。
  Future<Map<String, String?>?> _fetchProfile(WebViewController c) async {
    try {
      final id = await _runAsyncAndWait(
        c,
        kProfileIdJs,
        timeout: const Duration(seconds: 6),
      );
      if (id == null || id['ok'] != true) return null;
      final uid = (id['userId'] ?? '').toString().trim();
      if (uid.isEmpty) return null;
      final raw = 'authType=1&customerId=$uid&ver=1';
      if (_urgentPending) return null;
      final sign = md5.convert(utf8.encode('${raw}helper_sec_key')).toString();
      final js = kProfileInfoJs
          .replaceAll('__RB_UID__', jsonEncode(uid))
          .replaceAll('__RB_SIGN__', jsonEncode(sign));
      final info = await _runAsyncAndWait(
        c,
        js,
        timeout: const Duration(seconds: 6),
      );
      if (info == null || info['ok'] != true) return null;
      final nick = (info['nickname'] ?? '').toString().trim();
      final user = (info['userName'] ?? '').toString().trim();
      var avatar = (info['avatar'] ?? '').toString().trim();
      if (avatar.startsWith('/')) avatar = 'https://www.2bulu.com$avatar';
      if (avatar.contains('default_head')) avatar = '';
      return {
        'nickname': nick.isEmpty ? null : nick,
        'username': user.isEmpty ? null : user,
        'avatarUrl': avatar.isEmpty ? null : avatar,
      };
    } catch (_) {
      return null;
    }
  }

  /// 快速读取登录态（登录轮询用）：只读当前页面 Cookie，不触发任何导航。
  @override
  Future<AuthStatus> checkLoginFast() async {
    try {
      final c = controller;
      final d = await _authOnOrigin(c);
      if (d == null) return const AuthStatus(loggedIn: false);
      final username = d['username']?.toString().trim();
      return AuthStatus(
        loggedIn: d['logged'] == true,
        username: (username == null || username.isEmpty) ? null : username,
      );
    } catch (_) {
      return const AuthStatus(loggedIn: false);
    }
  }

  @override
  Future<LoginLaunch> openLogin() async {
    // Android 端由界面层 push 原生登录页（pages/login_page.dart）。
    return const LoginLaunch(LoginKind.inAppWebView);
  }

  // ---------------------------------------------------------------- 原生登录

  static const String _loginUrl = '$_origin/login.htm';

  @override
  Future<LoginResult> login(String username, String password) {
    return _serialized(() => _doLogin(username.trim(), password));
  }

  Future<LoginResult> _doLogin(String username, String password) async {
    if (username.isEmpty || password.isEmpty) {
      return const LoginResult.error('请输入两步路账号和密码');
    }
    final c = controller;
    loginCaptchaOverlayActive.value = false;
    _smsLoginPhone = null;
    try {
      // 1) 打开两步路登录页
      try {
        // 给旧页面打个标记，避免同一 URL 重新加载时误把旧页面当新页面
        await c.runJavaScriptReturningResult('window.__rbLoginNav = true;');
      } catch (_) {}
      try {
        await c.loadRequest(Uri.parse(_loginUrl));
      } catch (_) {
        return const LoginResult.error('无法打开两步路登录页，请检查网络后重试');
      }
      _currentUrl = _loginUrl;
      final ready = await _waitLoginForm(c, timeoutMs: 30000);
      if (ready == null) {
        return const LoginResult.error('登录页加载超时，请检查网络后重试');
      }
      if (ready['challenge'] == true) {
        return const LoginResult.error('两步路人机验证未通过，请稍后重试');
      }
      if (ready['hasForm'] != true) {
        return const LoginResult.error('登录页结构异常，请稍后重试');
      }

      // 2) 填表并触发登录（未通过验证码时会挂上回调并准备滑块）
      final fillJs = kLoginFillJs
          .replaceAll('__RB_USER__', jsonEncode(username))
          .replaceAll('__RB_PASS__', jsonEncode(password));
      final fill = await _evalJson(c, '(function(){ return $fillJs; })()');
      if (fill == null || fill['ok'] != true) {
        return const LoginResult.error('登录页表单异常，请稍后重试');
      }

      // 3) 等验证码实例就绪并打开弹窗（移动端 SDK 异步初始化）
      Map<String, dynamic>? cap;
      final swCap = Stopwatch()..start();
      var tick = 0;
      while (swCap.elapsedMilliseconds < 15000) {
        await Future<void>.delayed(const Duration(milliseconds: 150));
        tick++;
        final st = await _loginState(c);
        if (st == null) continue;
        final err = (st['err'] ?? '').toString().trim();
        final layer = (st['layerText'] ?? '').toString().trim();
        final msg = err.isNotEmpty ? err : layer;
        if (msg.isNotEmpty) return LoginResult.error(_loginErrorText(msg));
        if (st['challenge'] == true) {
          return const LoginResult.error('两步路人机验证未通过，请稍后重试');
        }
        if (st['shown'] == true) {
          cap = st;
          break;
        }
        if (tick % 3 == 0) {
          // 只保留验证码区域，并把弹窗打开
          await _evalJson(c, kLoginHidePageJs);
          await _evalJson(c, kLoginShowCaptchaJs);
        }
      }
      if (cap == null) {
        return const LoginResult.error('验证码加载超时，请稍后重试');
      }

      // 4) 把 WebView 提到前台，由用户亲手拖动滑块
      await _evalJson(c, kLoginHidePageJs);
      await c.setBackgroundColor(const Color(0x00000000));
      loginCaptchaOverlayActive.value = true;
      await Future<void>.delayed(const Duration(milliseconds: 400));

      final swUser = Stopwatch()..start();
      var passed = false;
      int? closedSince;
      while (swUser.elapsedMilliseconds < 120000) {
        await Future<void>.delayed(const Duration(milliseconds: 160));
        final st = await _loginState(c);
        if (st == null) continue;
        final paramLen = (st['paramLen'] as num?)?.toInt() ?? 0;
        if (paramLen > 0) {
          passed = true;
          break;
        }
        final href = (st['href'] ?? '').toString();
        final onLogin =
            (Uri.tryParse(href)?.path.toLowerCase().contains('login.htm') ??
            true);
        if (!onLogin && href.contains('2bulu.com')) {
          passed = true;
          break;
        }
        final err = (st['err'] ?? '').toString().trim();
        final layer = (st['layerText'] ?? '').toString().trim();
        final msg = err.isNotEmpty ? err : layer;
        if (msg.isNotEmpty) {
          loginCaptchaOverlayActive.value = false;
          return LoginResult.error(_loginErrorText(msg));
        }
        if (st['shown'] != true) {
          closedSince ??= swUser.elapsedMilliseconds;
          if (swUser.elapsedMilliseconds - closedSince > 2500) {
            loginCaptchaOverlayActive.value = false;
            return const LoginResult.error('已取消安全验证');
          }
        } else {
          closedSince = null;
        }
      }
      loginCaptchaOverlayActive.value = false;
      await c.setBackgroundColor(const Color(0xFFFFFFFF));
      if (!passed) {
        return const LoginResult.error('安全验证超时，请重试');
      }

      // 5) 验证通过后页面会自动提交登录请求，等结果
      final outcome = await _waitLoginOutcome(c, timeoutMs: 15000);
      if (outcome == '__success__') {
        final status = await _doCheckLogin();
        if (status.loggedIn) return LoginResult.ok(status);
        return LoginResult.ok(AuthStatus(loggedIn: true, username: username));
      }
      if (outcome == null) {
        return const LoginResult.error('登录超时，请稍后重试');
      }
      if (outcome == '__retry__') {
        return const LoginResult.error('验证未通过，请重新拖动滑块');
      }
      return LoginResult.error(_loginErrorText(outcome));
    } finally {
      loginCaptchaOverlayActive.value = false;
      try {
        await c.setBackgroundColor(const Color(0xFFFFFFFF));
      } catch (_) {}
    }
  }

  Future<Map<String, dynamic>?> _loginState(WebViewController c) =>
      _evalJson(c, kLoginStateJs);

  // ---------------------------------------------------------------- 短信验证码登录（原生）

  /// 打开两步路登录页并等到表单就绪；返回错误文案，成功返回 null。
  Future<String?> _prepareLoginPage(WebViewController c) async {
    try {
      // 给旧页面打标记，避免同一 URL 重新加载时误把旧页面当新页面
      await c.runJavaScriptReturningResult('window.__rbLoginNav = true;');
    } catch (_) {}
    try {
      await c.loadRequest(Uri.parse(_loginUrl));
    } catch (_) {
      return '无法打开两步路登录页，请检查网络后重试';
    }
    _currentUrl = _loginUrl;
    final ready = await _waitLoginForm(c, timeoutMs: 30000);
    if (ready == null) return '登录页加载超时，请检查网络后重试';
    if (ready['challenge'] == true) return '两步路人机验证未通过，请稍后重试';
    if (ready['hasForm'] != true) return '登录页结构异常，请稍后重试';
    return null;
  }

  @override
  Future<SmsCodeResult> sendSmsCode(String phone) {
    return _serialized(() => _doSendSmsCode(phone.trim()));
  }

  /// 在隐藏 WebView 里切到短信登录、填入手机号并触发官方发送验证码；
  /// 若出现滑块验证则把 WebView 临时提到前台，由用户亲手拖动完成。
  Future<SmsCodeResult> _doSendSmsCode(String phone) async {
    if (!RegExp(r'^1\d{10}$').hasMatch(phone)) {
      return const SmsCodeResult.error('请输入正确的 11 位手机号');
    }
    final c = controller;
    loginCaptchaOverlayActive.value = false;
    _smsLoginPhone = null;
    try {
      final err = await _prepareLoginPage(c);
      if (err != null) return SmsCodeResult.error(err);

      final sendJs = kLoginSendCodeJs.replaceAll(
        '__RB_PHONE__',
        jsonEncode(phone),
      );
      final res = await _evalJson(c, sendJs);
      if (res == null || res['ok'] != true) {
        return const SmsCodeResult.error('登录页结构异常，请稍后重试');
      }

      final sw = Stopwatch()..start();
      var tick = 0;
      var captchaShown = false;
      int? closedSince;
      while (sw.elapsedMilliseconds < 120000) {
        await Future<void>.delayed(const Duration(milliseconds: 150));
        tick++;
        final st = await _evalJson(c, kLoginSmsStateJs);
        if (st == null) continue;
        if (st['sent'] == true) {
          _smsLoginPhone = phone;
          return const SmsCodeResult.ok();
        }
        if (st['challenge'] == true) {
          return const SmsCodeResult.error('两步路人机验证未通过，请稍后重试');
        }
        final layer = (st['layerText'] ?? '').toString().trim();
        if (layer.isNotEmpty && !RegExp(r'发送成功|已发送').hasMatch(layer)) {
          return SmsCodeResult.error(_loginErrorText(layer));
        }
        if (st['shown'] == true) {
          if (!captchaShown) {
            captchaShown = true;
            await _evalJson(c, kLoginHidePageJs);
            await c.setBackgroundColor(const Color(0x00000000));
            loginCaptchaOverlayActive.value = true;
            await Future<void>.delayed(const Duration(milliseconds: 300));
          }
          closedSince = null;
        } else if (captchaShown) {
          // 滑块完成后弹窗隐藏，等待页面回调自动重发验证码
          closedSince ??= sw.elapsedMilliseconds;
          if (sw.elapsedMilliseconds - closedSince > 3500) {
            return const SmsCodeResult.error('已取消安全验证');
          }
        } else if (tick % 4 == 0) {
          await _evalJson(c, kLoginHidePageJs);
          await _evalJson(c, kLoginShowCaptchaJs);
        }
      }
      return const SmsCodeResult.error('验证码发送超时，请重试');
    } finally {
      loginCaptchaOverlayActive.value = false;
      try {
        await c.setBackgroundColor(const Color(0xFFFFFFFF));
        await _evalJson(c, kLoginRestorePageJs);
      } catch (_) {}
    }
  }

  @override
  Future<LoginResult> loginWithSms(String phone, String code) {
    return _serialized(() => _doLoginWithSms(phone.trim(), code.trim()));
  }

  /// 在隐藏 WebView 的短信登录表单中填入验证码并提交，等待登录结果。
  Future<LoginResult> _doLoginWithSms(String phone, String code) async {
    if (!RegExp(r'^1\d{10}$').hasMatch(phone)) {
      return const LoginResult.error('请输入正确的 11 位手机号');
    }
    if (code.isEmpty) {
      return const LoginResult.error('请输入验证码');
    }
    final c = controller;
    loginCaptchaOverlayActive.value = false;
    try {
      // 优先复用发送验证码时已打开的短信登录页，省去重新加载
      Map<String, dynamic>? st;
      if (_smsLoginPhone == phone) {
        st = await _evalJson(c, kLoginSmsStateJs);
      }
      if (st == null ||
          st['stale'] == true ||
          st['hasForm'] != true ||
          st['smsTab'] != true) {
        final err = await _prepareLoginPage(c);
        if (err != null) return LoginResult.error(err);
        final tab = await _evalJson(c, kLoginSwitchSmsJs);
        if (tab == null || tab['ok'] != true) {
          return const LoginResult.error('登录页结构异常，请稍后重试');
        }
      }
      _smsLoginPhone = phone;
      final js = kLoginSubmitSmsJs
          .replaceAll('__RB_PHONE__', jsonEncode(phone))
          .replaceAll('__RB_CODE__', jsonEncode(code));
      final res = await _evalJson(c, js);
      if (res == null || res['ok'] != true) {
        return const LoginResult.error('登录页结构异常，请稍后重试');
      }

      final outcome = await _waitLoginOutcome(c, timeoutMs: 20000);
      if (outcome == '__success__') {
        _smsLoginPhone = null;
        final status = await _doCheckLogin();
        if (status.loggedIn) return LoginResult.ok(status);
        return LoginResult.ok(AuthStatus(loggedIn: true, username: phone));
      }
      if (outcome == null) {
        return const LoginResult.error('登录超时，请稍后重试');
      }
      return LoginResult.error(_loginErrorText(outcome));
    } finally {
      try {
        await _evalJson(c, kLoginRestorePageJs);
      } catch (_) {}
    }
  }

  Future<Map<String, dynamic>?> _waitLoginForm(
    WebViewController c, {
    required int timeoutMs,
  }) async {
    final sw = Stopwatch()..start();
    var delay = 80;
    Map<String, dynamic>? last;
    while (sw.elapsedMilliseconds < timeoutMs) {
      await Future<void>.delayed(Duration(milliseconds: delay));
      delay = _nextDelay(delay);
      final st = await _loginState(c);
      if (st == null) continue;
      last = st;
      if (st['challenge'] == true) return st;
      if (st['stale'] == true) continue;
      if (st['ready'] == true && st['hasForm'] == true) return st;
    }
    return last;
  }

  Future<String?> _waitLoginOutcome(
    WebViewController c, {
    required int timeoutMs,
  }) async {
    final sw = Stopwatch()..start();
    var delay = 100;
    while (sw.elapsedMilliseconds < timeoutMs) {
      await Future<void>.delayed(Duration(milliseconds: delay));
      delay = _nextDelay(delay, min: 100, max: 240);
      final st = await _loginState(c);
      if (st == null) continue;
      final href = (st['href'] ?? '').toString();
      final onLogin =
          (Uri.tryParse(href)?.path.toLowerCase().contains('login.htm') ??
          true);
      if (!onLogin && href.contains('2bulu.com')) return '__success__';
      final err = (st['err'] ?? '').toString().trim();
      final layer = (st['layerText'] ?? '').toString().trim();
      final msg = err.isNotEmpty ? err : layer;
      if (msg.isNotEmpty) return msg;
      if (st['challenge'] == true) {
        return '两步路人机验证未通过，请稍后重试';
      }
    }
    return null;
  }

  static String _loginErrorText(String raw) {
    final t = raw.trim();
    if (t.isEmpty) return '登录失败，请稍后重试';
    if (t.contains('系统异常')) return '两步路登录服务返回异常，请稍后重试';
    if (t.contains('账号或密码错误') || t.contains('NAME_ERROR')) return '账号或密码错误';
    if (t.contains('该账号不存在')) return '该账号不存在';
    if (t.contains('验证码错误')) return '验证码错误';
    if (t.contains('验证码已超时') || t.contains('CODE_TIMEOUT')) {
      return '验证码已超时，请重新获取';
    }
    if (t.contains('验证码不存在') || t.contains('CODE_NOT_EXIST')) {
      return '验证码不存在，请重新获取';
    }
    if (t.contains('账号已注销')) return '该账号已注销';
    if (t.contains('锁定')) return t;
    return t.length > 60 ? '${t.substring(0, 60)}…' : t;
  }

  static const String _startCityJs = r'''
(function(){
  window.__rbCity = '';
  var lat = __RB_LAT__, lng = __RB_LNG__;
  function finish(city){ window.__rbCity = city || ''; }
  function fallbackCitySearch(){
    try{
      if (typeof AMap === 'undefined' || !AMap.CitySearch) { finish(''); return; }
      var cs = new AMap.CitySearch();
      cs.getLocalCity(function(status, result){
        finish(status==='complete' && result ? (result.city||'') : '');
      });
      setTimeout(function(){ if (!window.__rbCity) finish(''); }, 4500);
    }catch(e){ finish(''); }
  }
  function run(){
    try{
      if (typeof AMap === 'undefined') { finish(''); return; }
      if (lat !== null && lng !== null && AMap.Geocoder) {
        var geo = new AMap.Geocoder({radius: 1000});
        geo.getAddress([lng, lat], function(status, result){
          if (status === 'complete' && result && result.regeocode && result.regeocode.addressComponent) {
            var ac = result.regeocode.addressComponent;
            var city = ac.city;
            if (city && typeof city === 'string') { finish(city); return; }
            if (ac.province && typeof ac.province === 'string') { finish(ac.province); return; }
          }
          fallbackCitySearch();
        });
        setTimeout(function(){ if (!window.__rbCity) finish(''); }, 5500);
        return;
      }
      fallbackCitySearch();
    }catch(e){ finish(''); }
  }
  function loadPlugin(){
    var s = document.createElement('script');
    s.src = 'https://webapi.amap.com/maps?v=2.0&key=5fa5366a49162e3eb9114897168acdd8&plugin=AMap.CitySearch,AMap.Geocoder';
    s.onload = function(){ setTimeout(run, 80); };
    s.onerror = function(){ finish(''); };
    document.head.appendChild(s);
  }
  if (typeof AMap !== 'undefined') {
    if (AMap.Geocoder && AMap.CitySearch) { run(); return 'started'; }
    if (AMap.plugin) { AMap.plugin(['AMap.CitySearch','AMap.Geocoder'], function(){ run(); }); return 'started'; }
  }
  loadPlugin();
  return 'started';
})()
''';

  static const String _readCityJs = r'''
(function(){ return JSON.stringify({city: window.__rbCity||''}); })()
''';

  @override
  Future<CityResult> detectCity({double? lat, double? lng}) {
    return _serialized(() => _doDetectCity(lat: lat, lng: lng));
  }

  Future<CityResult> _doDetectCity({double? lat, double? lng}) async {
    final c = controller;
    try {
      if (!await _ensureApi(c)) {
        return const CityResult('武汉', fromDefault: true);
      }
      var jsLat = 'null';
      var jsLng = 'null';
      if (lat != null && lng != null) {
        // 高德 JS 使用 GCJ-02，先把设备 WGS-84 坐标转换后再反查城市
        final gcj = wgs84ToGcj02(lat, lng);
        jsLat = gcj.latitude.toString();
        jsLng = gcj.longitude.toString();
      }
      final js = _startCityJs
          .replaceAll('__RB_LAT__', jsLat)
          .replaceAll('__RB_LNG__', jsLng);
      // 在城市定位脚本里按需加载高德 JS 插件，无需再打开完整轨迹页
      await _safeEval(c, js);
      final sw = Stopwatch()..start();
      var delay = 80;
      while (sw.elapsedMilliseconds < 6500) {
        // 用户正在等待附近/详情等前台请求时立即让路，城市定位稍后可再补
        if (_urgentPending) return const CityResult('武汉', fromDefault: true);
        await Future<void>.delayed(Duration(milliseconds: delay));
        delay = _nextDelay(delay);
        final data = await _evalJson(c, _readCityJs);
        final raw = data?['city']?.toString().trim();
        if (raw != null && raw.isNotEmpty) {
          return CityResult(_normalizeCity(raw), raw: raw);
        }
      }
    } catch (_) {}
    return const CityResult('武汉', fromDefault: true);
  }

  static String _normalizeCity(String city) {
    var c = city.trim();
    c = c.replaceFirst(RegExp(r'(市|地区|自治州|盟)$'), '');
    const municipalities = ['北京', '上海', '天津', '重庆'];
    for (final p in municipalities) {
      if (c == p || c == '$p市') return p;
    }
    return c.isEmpty ? '武汉' : c;
  }

  // ---------------------------------------------------------------- 地图选点

  static String nearbyUrl(double lat, double lng, {int page = 1}) {
    return '$_origin/track/track_nearby_map.htm?lng=$lng&lat=$lat&page=$page&remark=%E5%9C%B0%E5%9B%BE%E9%80%89%E7%82%B9';
  }

  @override
  Future<NearbyOutcome> fetchNearby(double lat, double lng, {int page = 1}) {
    return _serialized(
      () => _doFetchNearby(lat, lng, page: page),
      urgent: true,
    );
  }

  Future<NearbyOutcome> _doFetchNearby(
    double lat,
    double lng, {
    int page = 1,
  }) async {
    final c = controller;
    if (!await _ensureApi(c)) {
      return const NearbyOutcome.error('两步路页面未就绪，请检查网络后重试');
    }
    final js = kFetchNearbyApiJs
        .replaceAll('__RB_LAT__', lat.toString())
        .replaceAll('__RB_LNG__', lng.toString())
        .replaceAll('__RB_PAGE__', '$page');
    NearbyApiParse? parsed;
    for (var attempt = 0; attempt < 2; attempt++) {
      parsed = await _runNearbyJs(c, js);
      if (parsed != null && parsed.ok) break;
      if (attempt == 0) {
        await Future<void>.delayed(const Duration(milliseconds: 400));
      }
    }
    if (parsed != null && parsed.blocked && await _passWaf(c)) {
      parsed = await _runNearbyJs(c, js);
    }
    if (parsed == null) return const NearbyOutcome.error('读取附近轨迹超时，请重试。');
    if (parsed.blocked || parsed.needLogin) {
      return const NearbyOutcome.error('未登录两步路，请先登录', needLogin: true);
    }
    if (!parsed.ok) {
      return NearbyOutcome.error(parsed.error ?? '附近轨迹加载失败，请稍后重试');
    }
    return NearbyOutcome.ok(parsed.items, hasMore: parsed.hasMore);
  }

  /// 读取附近轨迹原始 JSON，并在后台 Isolate 解析折线点（大 JSON 不阻塞 UI）。
  Future<NearbyApiParse?> _runNearbyJs(WebViewController c, String js) async {
    final raw = await _runAsyncAndWaitRaw(
      c,
      js,
      timeout: const Duration(seconds: 12),
    );
    if (raw == null) return null;
    if (raw.length < 4096) return parseNearbyApiPayload(raw);
    return Isolate.run(() => parseNearbyApiPayload(raw));
  }

  @override
  bool get supportsStagedNearby => true;

  @override
  Future<NearbyOutcome> fetchNearbyList(
    double lat,
    double lng, {
    int page = 1,
    bool Function()? isStale,
  }) {
    return _serialized(() {
      if (isStale?.call() == true)
        return Future.value(const NearbyOutcome.error('已取消'));
      return _doFetchNearbyList(lat, lng, page: page);
    }, urgent: true);
  }

  Future<NearbyOutcome> _doFetchNearbyList(
    double lat,
    double lng, {
    int page = 1,
  }) async {
    final c = controller;
    if (!await _ensureApi(c)) {
      return const NearbyOutcome.error('两步路页面未就绪，请检查网络后重试');
    }
    final js = kFetchNearbyListJs
        .replaceAll('__RB_LAT__', lat.toString())
        .replaceAll('__RB_LNG__', lng.toString())
        .replaceAll('__RB_PAGE__', '$page');
    NearbyApiParse? parsed;
    for (var attempt = 0; attempt < 2; attempt++) {
      parsed = await _runNearbyJs(c, js);
      if (parsed != null && parsed.ok) break;
      if (attempt == 0) {
        await Future<void>.delayed(const Duration(milliseconds: 400));
      }
    }
    if (parsed != null && parsed.blocked && await _passWaf(c)) {
      parsed = await _runNearbyJs(c, js);
    }
    if (parsed == null) return const NearbyOutcome.error('读取附近轨迹超时，请重试。');
    if (parsed.blocked || parsed.needLogin) {
      return const NearbyOutcome.error('未登录两步路，请先登录', needLogin: true);
    }
    if (!parsed.ok) {
      return NearbyOutcome.error(parsed.error ?? '附近轨迹加载失败，请稍后重试');
    }
    return NearbyOutcome.ok(parsed.items, hasMore: parsed.hasMore);
  }

  @override
  Future<bool> fetchNearbyPaths(
    List<String> ids, {
    required void Function(Map<String, List<List<TrackPoint>>?> paths) onPaths,
    bool Function()? isStale,
  }) async {
    if (ids.isEmpty || isStale?.call() == true) return true;
    final token = 'np${DateTime.now().microsecondsSinceEpoch}';
    final tokenJs = jsonEncode(token);
    final startJs = kFetchNearbyPathsStartJs
        .replaceAll('__RB_IDS_JSON__', jsonEncode(ids))
        .replaceAll('__RB_TOKEN_JSON__', tokenJs);
    // 启动任务独占队列，后台拉取与后续轮询不占队列，避免拖住详情等其他请求
    final started = await _serialized(() async {
      if (isStale?.call() == true) return true;
      final c = controller;
      if (!await _ensureApi(c)) return false;
      final res = await _evalJson(c, startJs);
      return res != null && res['ok'] == true;
    }, urgent: true);
    if (!started) return false;
    final readJs = kFetchNearbyPathsReadJs.replaceAll(
      '__RB_TOKEN_JSON__',
      tokenJs,
    );
    final sw = Stopwatch()..start();
    var nullReads = 0;
    while (sw.elapsedMilliseconds < 15000) {
      await Future<void>.delayed(const Duration(milliseconds: 90));
      if (isStale?.call() == true) {
        // 已改选其他点：放弃等待，页面里的后台任务自行结束即可
        unawaited(
          _serialized<void>(() async {
            await _safeEval(
              controller,
              'try{delete (window.__rbNearbyPathJobs||{})[$tokenJs]}catch(e){}',
            );
          }, urgent: true).catchError((Object _) {}),
        );
        return true;
      }
      final data = await _serialized(
        () => _evalJson(controller, readJs),
        urgent: true,
      );
      if (isStale?.call() == true) return true;
      if (data == null) {
        if (++nullReads >= 6) return false;
        continue;
      }
      nullReads = 0;
      final raw = data['results'];
      final batch = <String, List<List<TrackPoint>>?>{};
      if (raw is Map) {
        raw.forEach((k, v) {
          batch[k.toString()] = parseNearbyPathsPayload(v);
        });
      }
      if (batch.isNotEmpty) onPaths(batch);
      if (data['finished'] == true) return true;
    }
    return true;
  }

  // ---------------------------------------------------------------- 工具

  Future<String?> _safeEval(WebViewController c, String js) async {
    try {
      final v = await c
          .runJavaScriptReturningResult(js)
          .timeout(const Duration(seconds: 3));
      return v.toString();
    } catch (_) {
      return null;
    }
  }

  /// 在页面上下文执行一个 async JS 脚本并取回结果。
  ///
  /// Android 的 `evaluateJavascript` 不会 await Promise：这里把 Promise 的
  /// JSON 结果写入 `window.__rbAsyncResult`，再以 50ms 起的高频轮询读取，
  /// 结果一出现立即返回。
  Future<Map<String, dynamic>?> _runAsyncAndWait(
    WebViewController c,
    String asyncJs, {
    Duration timeout = const Duration(seconds: 12),
  }) async {
    final raw = await _runAsyncAndWaitRaw(c, asyncJs, timeout: timeout);
    if (raw == null) return null;
    try {
      final v = jsonDecode(raw);
      if (v is Map) return Map<String, dynamic>.from(v);
      return null;
    } catch (e) {
      AppLog.w('WebViewEngine', 'async js result decode failed', e);
      return null;
    }
  }

  /// 与 [_runAsyncAndWait] 相同，但返回未解析的原始 JSON 字符串，
  /// 供调用方丢到后台 Isolate 解析，避免大 JSON 在 UI 线程解码卡顿。
  Future<String?> _runAsyncAndWaitRaw(
    WebViewController c,
    String asyncJs, {
    Duration timeout = const Duration(seconds: 12),
  }) async {
    const String flag = '__rbAsyncDone';
    const String slot = '__rbAsyncResult';
    final wrapped =
        '''
(function(){
  window.$flag = false;
  window.$slot = null;
  var __p = ($asyncJs);
  if (__p && typeof __p.then === 'function') {
    __p.then(function(v){ try { window.$slot = (typeof v === 'string') ? v : JSON.stringify(v); } catch(e) {} window.$flag = true; })
       .catch(function(e){ try { window.$slot = JSON.stringify({ok:false,error:String((e&&e.message)||e||'未知错误')}); } catch(_) {} window.$flag = true; });
  } else {
    try { window.$slot = (typeof __p === 'string') ? __p : JSON.stringify(__p); } catch(e) {}
    window.$flag = true;
  }
  return 'started';
})()
''';
    try {
      await c.runJavaScript(wrapped);
    } catch (e) {
      AppLog.w('WebViewEngine', 'async js inject failed', e);
      return null;
    }

    const String readJs = r'''(function(){
  if (!window.__rbAsyncDone) return '';
  var v = window.__rbAsyncResult;
  if (typeof v !== 'string' || !v) return '';
  return v;
})()''';
    final sw = Stopwatch()..start();
    var delay = 50;
    while (sw.elapsed < timeout) {
      await Future<void>.delayed(Duration(milliseconds: delay));
      delay = _nextDelay(delay, min: 50, max: 200);
      try {
        final raw = await c
            .runJavaScriptReturningResult(readJs)
            .timeout(const Duration(seconds: 4));
        final payload = _unwrapRawPayload(raw);
        if (payload != null) return payload;
      } catch (_) {}
    }
    return null;
  }

  /// 取出 JS 返回字符串里包裹的原始 JSON 文本（兼容平台对字符串的多层 JSON 编码）。
  static String? _unwrapRawPayload(dynamic raw) {
    dynamic v = raw;
    for (var i = 0; i < 4; i++) {
      if (v is! String) return null;
      final t = v.trim();
      if (t.isEmpty || t == 'null') return null;
      if (t.startsWith('{') || t.startsWith('[')) return t;
      if (t.startsWith('"')) {
        try {
          v = jsonDecode(t);
        } catch (_) {
          return null;
        }
        continue;
      }
      return null;
    }
    return null;
  }
}
