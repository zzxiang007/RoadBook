import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'models/track_models.dart';
import 'pages/home_page.dart';

import 'pages/track_detail_page.dart';
import 'services/bulu_data_source.dart';
import 'services/detail_cache.dart';
import 'services/engine_factory.dart';
import 'services/engine_scope.dart';
import 'services/favorites_store.dart';
import 'services/local_track_import.dart';
import 'services/map_layer_prefs.dart';
import 'services/map_tile_cache.dart';
import 'services/native_bridge.dart';
import 'services/nearby_cache.dart';
import 'services/offline_manager.dart';
import 'services/pace_settings.dart';
import 'services/search_cache.dart';
import 'services/session_store.dart';
import 'services/track_link_parser.dart';
import 'theme.dart';
import 'widgets/ui_kit.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // 边到边布局 + 透明状态栏，与 iOS 全屏内容一致
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.dark,
      statusBarBrightness: Brightness.light,
      systemNavigationBarColor: AppColors.paper,
      systemNavigationBarIconBrightness: Brightness.dark,
      systemNavigationBarDividerColor: Colors.transparent,
    ),
  );
  // 冷启动前只等首屏必需的轻量读取（SharedPreferences / 平台通道）：
  // 如果应用曾在轨迹详情页被系统回收，第一屏就直接是原轨迹详情页（数据走本地缓存）。
  final restoreFuture = SessionStore.readDetail();
  final launchLinkFuture = NativeBridge.takeLaunchLink();
  final launchFileFuture = NativeBridge.takeLaunchTrackFile();
  final favoritesFuture = FavoritesStore.load();
  final paceFuture = PaceSettings.load();
  final mapLayerFuture = MapLayerPrefs.load();
  // 文件型缓存与索引不阻塞首帧：与首帧渲染并行加载，完成后通过 notifier 刷新界面，
  // 保证任何时候点开应用都能立刻看到首屏。
  unawaited(MapTileCache.init());
  unawaited(DetailCache.warmIndex().then((_) => OfflineManager.init()));
  // 旧版搜索/附近缓存存在 SharedPreferences 里，首帧后迁入文件缓存并清理，缩小 prefs 体积
  unawaited(SearchCache.migrateLegacyPrefs().then((_) => NearbyCache.migrateLegacyPrefs()));
  final restoreDetail = await restoreFuture;
  await favoritesFuture;
  await paceFuture;
  await mapLayerFuture;
  final launchLink = await launchLinkFuture;
  final launchFile = await launchFileFuture;
  final shared = launchLink == null || launchLink.isEmpty
      ? null
      : parseBuluTrackLink(launchLink);
  LocalTrackResult? imported;
  if (shared == null && launchFile != null) {
    imported = await importLocalTrackFile(name: launchFile.name, content: launchFile.content);
  }
  final importedSummary = imported != null && imported.ok ? imported.summary : null;
  final initialDetail = shared?.summary ?? importedSummary ?? restoreDetail;
  if (shared != null) unawaited(SessionStore.saveDetail(shared.summary));
  if (importedSummary != null) unawaited(SessionStore.saveDetail(importedSummary));
  runApp(RoadBookApp(restoreDetail: initialDetail));
}

class RoadBookApp extends StatefulWidget {
  const RoadBookApp({super.key, this.restoreDetail});

  final TrackSummary? restoreDetail;

  @override
  State<RoadBookApp> createState() => _RoadBookAppState();
}

class _RoadBookAppState extends State<RoadBookApp> with WidgetsBindingObserver {
  late final BuluDataSource _engine = createBuluEngine();
  final GlobalKey<NavigatorState> _navKey = GlobalKey<NavigatorState>();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    NativeBridge.setLinkListener(_onIncomingLink);
    NativeBridge.setTrackFileListener(_onIncomingTrackFile);
    // 首帧之后补齐收藏轨迹未完成的离线包，与首页缓存渲染并行。
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      unawaited(_autoCompleteOffline());
      // 若运行中/启动瞬间收到的链接/文件尚未消费，这里补一次关闭竞态
      final pending = await NativeBridge.takeLaunchLink();
      if (pending != null && pending.isNotEmpty && mounted) {
        _onIncomingLink(pending);
      }
      final pendingFile = await NativeBridge.takeLaunchTrackFile();
      if (pendingFile != null && mounted) {
        _onIncomingTrackFile(pendingFile);
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_autoCompleteOffline());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// 启动与回到前台时，自动补齐收藏轨迹未完成的离线包。
  Future<void> _autoCompleteOffline() async {
    if (FavoritesStore.items.isEmpty) return;
    if (!await NativeBridge.isNetworkAvailable()) return;
    if (!mounted) return;
    await OfflineManager.autoCacheFavorites(FavoritesStore.items, _engine);
  }

  /// 收到外部打开的本地 GPX / KML：解析导入并直接打开详情。
  Future<void> _onIncomingTrackFile(LocalTrackFile file) async {
    final r = await importLocalTrackFile(name: file.name, content: file.content);
    final nav = _navKey.currentState;
    final ctx = _navKey.currentContext;
    if (!r.ok) {
      if (ctx != null && ctx.mounted) showIosToast(ctx, r.error ?? '无法解析该文件');
      return;
    }
    if (nav == null) return;
    final summary = r.summary!;
    unawaited(SessionStore.saveDetail(summary));
    // 与链接一致：延后一帧再入栈并主动请求帧，避免运行中收到文件时转场卡住
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final navigator = _navKey.currentState;
      if (navigator == null) return;
      navigator
          .push(
            CupertinoPageRoute<void>(
              builder: (_) => TrackDetailPage(summary: summary),
            ),
          )
          .then((_) => SessionStore.clearDetail());
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  /// 收到外部两步路链接/分享文本：直接打开对应轨迹详情。
  void _onIncomingLink(String raw) {
    final shared = parseBuluTrackLink(raw);
    if (shared == null) {
      final ctx = _navKey.currentContext;
      if (ctx != null) showIosToast(ctx, '无法识别该两步路轨迹链接');
      return;
    }
    if (_navKey.currentState == null) return;
    unawaited(SessionStore.saveDetail(shared.summary));
    // 平台回调触发时直接 push 可能赶在引擎恢复帧调度之前，导致转场动画卡在起点；
    // 延后一帧再入栈，确保页面正常呈现。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final navigator = _navKey.currentState;
      if (navigator == null) return;
      navigator
          .push(
            CupertinoPageRoute<void>(
              builder: (_) => TrackDetailPage(summary: shared.summary),
            ),
          )
          .then((_) => SessionStore.clearDetail());
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  List<Route<dynamic>> _initialRoutes(String initialRoute) {
    final detail = widget.restoreDetail;
    return [
      CupertinoPageRoute<void>(builder: (_) => const HomePage()),
      if (detail != null)
        PageRouteBuilder<void>(
          opaque: true,
          transitionDuration: Duration.zero,
          reverseTransitionDuration: Duration.zero,
          pageBuilder: (_, __, ___) => _RestoredDetailPage(summary: detail),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final restoring = widget.restoreDetail != null;
    return EngineScope(
      engine: _engine,
      child: MaterialApp(
        title: '找轨迹',
        navigatorKey: _navKey,
        debugShowCheckedModeBanner: false,
        theme: buildAppTheme(),
        themeMode: ThemeMode.light,
        builder: (context, child) => MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.3,
          child: CupertinoTheme(
            data: buildCupertinoTheme(),
            child: child ?? const SizedBox.shrink(),
          ),
        ),
        home: restoring ? null : const HomePage(),
        initialRoute: restoring ? '/' : null,
        onGenerateInitialRoutes: restoring ? _initialRoutes : null,
        onGenerateRoute: restoring
            ? (settings) =>
                CupertinoPageRoute<void>(builder: (_) => const HomePage())
            : null,
      ),
    );
  }
}

/// 恢复出来的轨迹详情页：退出该页时清除会话记录，之后启动回到首页。
class _RestoredDetailPage extends StatefulWidget {
  const _RestoredDetailPage({required this.summary});

  final TrackSummary summary;

  @override
  State<_RestoredDetailPage> createState() => _RestoredDetailPageState();
}

class _RestoredDetailPageState extends State<_RestoredDetailPage> {
  @override
  void dispose() {
    SessionStore.clearDetail();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TrackDetailPage(summary: widget.summary);
}
