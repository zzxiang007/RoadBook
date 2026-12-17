import 'bulu_data_source.dart';
import 'cached_bulu_engine.dart';
import 'engine_factory_stub.dart'
    if (dart.library.io) 'engine_factory_io.dart'
    if (dart.library.js_interop) 'engine_factory_web.dart' as impl;

/// 按运行平台创建数据源：Android 走 WebView 引擎，Web 预览走本机桥接。
/// 统一套一层缓存装饰器：重复搜索/详情/附近轨迹直接命中缓存，零等待。
BuluDataSource createBuluEngine() => CachedBuluEngine(impl.createBuluEngine());
