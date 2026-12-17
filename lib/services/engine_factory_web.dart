import 'bulu_data_source.dart';
import 'bulu_engine_bridge.dart';

// Web 预览改为读取本机桥接服务的两步路真实数据；演示数据源仅作留档备用。
BuluDataSource createBuluEngine() => BridgeBuluEngine();
