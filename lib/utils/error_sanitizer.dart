/// 统一错误类别：界面据此展示不同状态与操作；匿名只读模式下不出现登录引导。
enum ApiErrorKind {
  /// 站点要求登录：统一收敛为可重试的普通加载失败。
  needLogin,

  /// 被站点限流（22007）：告知需要等待多少秒才能重试。
  rateLimited,

  /// 网络异常、超时、页面未就绪：提示重试。
  network,

  /// 其他失败（轨迹不存在、私有等）：提示具体原因并重试。
  other,
}

/// 分类后的接口错误：界面只按 [kind] 决定状态样式和可执行操作。
class ApiErrorInfo {
  const ApiErrorInfo(this.kind, this.message, {this.waitSeconds});

  final ApiErrorKind kind;
  final String message;

  /// 被限流时建议等待的秒数（界面倒计时结束后才允许重试）。
  final int? waitSeconds;

  bool get canRetry => true;
}

/// 站点限流（errorCode 22007）后建议的冷却时长。
const int kRateLimitWaitSeconds = 30;

/// 原始错误是否属于站点限流。
bool looksRateLimited(Object? raw) {
  final s = (raw ?? '').toString().toLowerCase();
  return s.contains('频繁') ||
      s.contains('22007') ||
      s.contains('too many') ||
      s.contains('rate limit') ||
      s.contains('操作过快');
}

/// 把原始错误归类并清洗成可读中文，供各页面统一展示状态。
ApiErrorInfo classifyApiError(
  Object? raw, {
  bool needLogin = false,
  bool rateLimited = false,
  String fallback = '操作失败，请稍后重试',
}) {
  const neutralLoginError = ApiErrorInfo(
    ApiErrorKind.needLogin,
    '当前内容暂时无法加载，请稍后重试',
  );
  if (needLogin) return neutralLoginError;
  final rawText = raw?.toString() ?? '';
  final lowerRaw = rawText.toLowerCase();
  if (rawText.contains('登录') ||
      rawText.contains('登陆') ||
      lowerRaw.contains('login') ||
      lowerRaw.contains('unauthorized')) {
    return neutralLoginError;
  }
  final msg = sanitizeError(raw, fallback: fallback);
  if (rateLimited || looksRateLimited(raw)) {
    return const ApiErrorInfo(
      ApiErrorKind.rateLimited,
      '请求过于频繁，请 $kRateLimitWaitSeconds 秒后重试',
      waitSeconds: kRateLimitWaitSeconds,
    );
  }
  if (msg.contains('登录')) {
    return neutralLoginError;
  }
  if (RegExp(r'网络|超时|连接|未就绪|无响应', caseSensitive: false).hasMatch(msg)) {
    return ApiErrorInfo(ApiErrorKind.network, msg);
  }
  return ApiErrorInfo(ApiErrorKind.other, msg);
}

/// 把来自引擎/网页/网络的原始错误文本清洗为可读的中文提示。
///
/// 两步路异常时可能返回加密空壳（如 `%>''`）、整页 HTML、控制字符或
/// 浏览器 JS 异常堆栈；这些内容直接展示就是“乱码报错”，统一在这里兜底。
String sanitizeError(Object? raw, {String fallback = '操作失败，请稍后重试'}) {
  if (raw == null) return fallback;
  var s = raw.toString();

  // 去掉常见的异常前缀
  s = s.replaceFirst(RegExp(r'^(Exception|Error|HttpException|SocketException):\s*',
      caseSensitive: false), '');

  // 空内容直接兜底
  if (s.trim().isEmpty) return fallback;

  // 整页 HTML / XML 报错页：不展示源码，匿名只读模式不透出登录引导
  if (RegExp(r'<\s*(!doctype|html|head|body|script|div|p|title)\b', caseSensitive: false)
      .hasMatch(s)) {
    return fallback;
  }

  // 加密空壳、二进制、替换字符
  if (s.contains('%>') || s.contains('\u0000') || s.contains('\uFFFD')) {
    return fallback;
  }

  // 去掉控制字符并压缩空白
  s = s.replaceAll(RegExp(r'[\x00-\x1F\x7F]+'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

  // JS 异常堆栈 / 明显技术报错
  if (RegExp(r'\bat\s+\w+\s*\(|TypeError|ReferenceError|SyntaxError|undefined is not|'
          r'Null check operator|Failed to fetch|XMLHttpRequest|net::ERR_',
      caseSensitive: false)
      .hasMatch(s)) {
    return fallback;
  }

  // 大量不可读字符（乱码）时兜底：只统计常见可读字符占比
  final readable = RegExp(r'[\u4e00-\u9fa5A-Za-z0-9\s，。！？、：；,.!?:;()（）\-_/%]');
  final readableCount = readable.allMatches(s).length;
  if (s.length > 12 && readableCount / s.length < 0.7) {
    return fallback;
  }

  // 常见英文技术消息映射：绝不把 HTTP 状态码 / 英文报错直接展示给用户
  final lower = s.toLowerCase();
  if (RegExp(r'status code\s*(468|401|403)|statuscode\s*(468|401|403)').hasMatch(lower)) {
    return fallback;
  }
  if (RegExp(r'status code\s*\d{3}|request failed|network error|failed to fetch|'
          r'xmlhttprequest|socketexception|connection (refused|reset|closed)')
      .hasMatch(lower)) {
    return '网络请求失败，请稍后重试';
  }
  if (lower.contains('timeout') || lower.contains('timed out')) {
    return '请求超时，请稍后重试';
  }
  // 匿名只读模式不透出登录引导：登录类文案统一回落到调用方的中性提示。
  if (s.contains('登录') ||
      s.contains('登陆') ||
      lower.contains('login') ||
      lower.contains('unauthorized')) {
    return fallback;
  }
  // 兜底：仍是英文技术报错（含 error/code/status 且几乎没有中文）时不透出原文
  if (RegExp(r'\b(error|failed|code|status|exception)\b', caseSensitive: false).hasMatch(s) &&
      !RegExp(r'[\u4e00-\u9fa5]').hasMatch(s)) {
    return fallback;
  }

  // 超长文本截断，避免把整段 HTML/JSON 铺到界面上
  if (s.length > 120) s = '${s.substring(0, 120)}…';
  return s;
}

/// 是否是两步路 WAF 的人机验证/拦截文案。
bool isChallengeMessage(String raw) {
  return RegExp(r'正在进行安全检测|当前环境正在被调试|客户端异常|确认您是合法用户|安全检测')
      .hasMatch(raw);
}
