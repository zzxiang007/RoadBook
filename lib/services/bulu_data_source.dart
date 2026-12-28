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

  /// 是否因为未登录被站点拦截：仅作失败归类，界面统一按可重试错误展示。
  final bool needLogin;
}

/// 自动定位得到的城市（已去掉“市/省/自治区”等后缀）。
class CityResult {
  const CityResult(this.city, {this.raw, this.fromDefault = false});

  final String city;
  final String? raw;
  final bool fromDefault;
}

/// 数据源抽象：真机走原生匿名接口，Web 预览走本机桥接服务。
abstract class BuluDataSource {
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

  /// 自动定位所在城市。失败时各实现自行回退到默认城市并标记 fromDefault。
  /// 传入设备定位坐标（WGS-84）时优先按坐标反查城市，否则走 IP 定位。
  Future<CityResult> detectCity({double? lat, double? lng});
}
