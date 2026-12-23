import 'package:flutter/widgets.dart';

import '../models/track_models.dart';

/// 搜索返回结果。
class SearchOutcome {
  const SearchOutcome.ok(this.items, {this.hasMore = false})
    : error = null,
      needLogin = false;
  const SearchOutcome.error(this.error, {this.needLogin = false})
    : items = const [],
      hasMore = false;

  final List<TrackSummary> items;
  final String? error;
  final bool hasMore;

  /// 是否因为未登录被站点拦截：界面应展示明确的登录引导，而不是通用报错。
  final bool needLogin;
}

/// 两步路登录态。
class AuthStatus {
  const AuthStatus({
    required this.loggedIn,
    this.username,
    this.nickname,
    this.avatarUrl,
    this.error,
  });

  final bool loggedIn;
  final String? username;
  final String? nickname;
  final String? avatarUrl;
  final String? error;

  /// 界面展示名：优先两步路昵称，其次账号/手机号。
  String get displayName {
    final nick = (nickname ?? '').trim();
    if (nick.isNotEmpty) return nick;
    return (username ?? '').trim();
  }

  static const unknown = AuthStatus(loggedIn: false);
}

/// 登录入口的打开方式。
enum LoginKind {
  /// 由宿主在应用内打开可交互的登录 WebView（Android）。
  inAppWebView,

  /// 由本机桥接服务在已登录浏览器里打开登录标签页（Web 预览）。
  externalBrowser,
}

class LoginLaunch {
  const LoginLaunch(this.kind, {this.message});

  final LoginKind kind;
  final String? message;
}

/// 原生账号密码登录结果。
class LoginResult {
  const LoginResult.ok(this.status) : error = null;
  const LoginResult.error(this.error) : status = null;

  final AuthStatus? status;
  final String? error;

  bool get ok => error == null;
}

/// 登录验证码浮层开关：为 true 时宿主把隐藏 WebView 提到前台，让用户亲手拖动滑块。
final ValueNotifier<bool> loginCaptchaOverlayActive = ValueNotifier<bool>(
  false,
);

/// 发送短信验证码结果。
class SmsCodeResult {
  const SmsCodeResult.ok() : error = null;
  const SmsCodeResult.error(this.error);

  final String? error;

  bool get ok => error == null;
}

/// 自动定位得到的城市（已去掉“市/省/自治区”等后缀）。
class CityResult {
  const CityResult(this.city, {this.raw, this.fromDefault = false});

  final String city;
  final String? raw;
  final bool fromDefault;
}

/// 数据源抽象：真机走内嵌 WebView 复用两步路网页会话，Web 预览走本机桥接服务。
abstract class BuluDataSource {
  /// 展示在首页角落的模式说明
  String get modeLabel;

  /// 数据源是否需要两步路账号登录；原生匿名接口返回 false，界面不展示登录入口。
  bool get requiresLogin => true;

  /// 需要在界面树中挂载的“离线 WebView”宿主；Web 预览返回 null。
  Widget? buildOffscreenHost();

  /// 预热数据源（如提前加载签名请求运行时），默认无需处理。
  Future<void> warmUp() async {}

  Future<SearchOutcome> search(String keyword, {int page = 1});

  /// [forceRefresh] 为 true 时跳过本地缓存重新拉取（下拉刷新用）。
  /// 只拉取必需的轨迹点，标注点/相册由 [fetchTrackExtras] 分阶段补拉，
  /// 提升首次加载成功率并让主内容尽快展示。
  Future<TrackFetchResult> fetchTrack(
    TrackSummary summary, {
    bool forceRefresh = false,
  });

  /// 分阶段加载详情的附属模块（标注点 / 相册），只请求缺失或上次失败的模块。
  Future<TrackExtrasResult> fetchTrackExtras(
    TrackSummary summary, {
    bool fetchMarkers = true,
    bool fetchImages = true,
  });

  /// 地图选点：取指定坐标附近的轨迹列表与轨迹线。
  Future<NearbyOutcome> fetchNearby(double lat, double lng, {int page = 1});

  /// 是否支持「先列表、后补轨迹线」的两段式附近加载；默认不支持，走一次性 [fetchNearby]。
  bool get supportsStagedNearby => false;

  /// 附近加载第一段：只取列表（不含轨迹线），一次请求即可返回，便于列表先上图。
  /// [isStale] 返回 true 表示调用方已改选其他点，应尽快放弃。
  Future<NearbyOutcome> fetchNearbyList(
    double lat,
    double lng, {
    int page = 1,
    bool Function()? isStale,
  }) => fetchNearby(lat, lng, page: page);

  /// 附近加载第二段：按列表 id 补拉轨迹线；每完成一批即触发 [onPaths]，
  /// 值为 null 表示该条拉取失败（界面需给出可见提示）。
  /// 支持时返回 true；默认实现返回 false。
  Future<bool> fetchNearbyPaths(
    List<String> ids, {
    required void Function(Map<String, List<List<TrackPoint>>?> paths) onPaths,
    bool Function()? isStale,
  }) async => false;

  /// 按轨迹编号补拉原生基础信息（下载量、发布时间、最高海拔等）；默认无数据。
  Future<NativeTrackMeta?> fetchTrackMeta(String id) async => null;

  /// 两步路线路路评（只读）；仅线路详情可用，默认返回空列表。
  Future<RouteCommentsOutcome> fetchRouteComments(
    String routeId, {
    int page = 1,
    int pageSize = 3,
  }) async => const RouteCommentsOutcome.ok([], hasMore: false);

  /// 读取当前两步路登录态。
  Future<AuthStatus> checkLogin();

  /// 快速读取登录态（用于登录期间的轮询）；默认退化为 checkLogin。
  Future<AuthStatus> checkLoginFast() => checkLogin();

  /// 打开登录入口。具体方式由平台决定。
  Future<LoginLaunch> openLogin();

  /// 原生账号密码登录（Android 端在隐藏 WebView 里完成两步路官方登录流程）。
  /// 默认不支持，由具体实现覆盖。
  Future<LoginResult> login(String username, String password) async =>
      const LoginResult.error('当前平台不支持账号密码直接登录');

  /// 原生短信验证码登录：向手机号发送验证码。
  /// Android 端在隐藏 WebView 中调用两步路官方发送验证码流程。
  Future<SmsCodeResult> sendSmsCode(String phone) async =>
      const SmsCodeResult.error('当前平台不支持短信验证码登录');

  /// 原生短信验证码登录：填写手机号与验证码完成登录。
  Future<LoginResult> loginWithSms(String phone, String code) async =>
      const LoginResult.error('当前平台不支持短信验证码登录');

  /// 自动定位所在城市。失败时各实现自行回退到默认城市并标记 fromDefault。
  /// 传入设备定位坐标（WGS-84）时优先按坐标反查城市，否则走 IP 定位。
  Future<CityResult> detectCity({double? lat, double? lng});
}
