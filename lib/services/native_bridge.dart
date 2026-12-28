import 'package:flutter/services.dart';

/// 从外部传入/本地选择的轨迹文件。
class LocalTrackFile {
  const LocalTrackFile({required this.name, required this.content});
  final String name;
  final String content;
}

/// 原生能力桥接：打开地图导航、保存 GPX、接收外部分享/链接。
class NativeBridge {
  NativeBridge._();

  static const MethodChannel _channel = MethodChannel('roadbook/native');
  static void Function(String raw)? _linkListener;
  static void Function(LocalTrackFile file)? _fileListener;

  /// 冷启动时通过 VIEW / SEND 传入的原始链接或分享文本（读取后清空）。
  static Future<String?> takeLaunchLink() async {
    try {
      return await _channel.invokeMethod<String>('takeLaunchLink');
    } catch (_) {
      return null;
    }
  }

  /// 冷启动时通过「用其他应用打开」传入的 GPX / KML 文件（读取后清空）。
  static Future<LocalTrackFile?> takeLaunchTrackFile() async {
    try {
      final map = await _channel.invokeMethod<Map>('takeLaunchTrackFile');
      return _parseFileMap(map);
    } catch (_) {
      return null;
    }
  }

  /// 弹出系统文件选择器挑一个本地 GPX / KML，返回文件内容；取消返回 null。
  static Future<LocalTrackFile?> pickTrackFile() async {
    try {
      final map = await _channel.invokeMapMethod<String, dynamic>('pickTrackFile');
      return _parseFileMap(map);
    } catch (_) {
      return null;
    }
  }

  static LocalTrackFile? _parseFileMap(Map<dynamic, dynamic>? map) {
    if (map == null) return null;
    final name = (map['name'] ?? '').toString();
    final content = (map['content'] ?? '').toString();
    if (content.isEmpty) return null;
    return LocalTrackFile(name: name.isEmpty ? 'track.gpx' : name, content: content);
  }

  /// 应用运行中收到新的分享/链接或本地轨迹文件时回调。
  static void setLinkListener(void Function(String raw)? listener) {
    _linkListener = listener;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'openLink') {
        final raw = call.arguments;
        if (raw is String && raw.isNotEmpty) _linkListener?.call(raw);
      } else if (call.method == 'openTrackFile') {
        final args = call.arguments;
        if (args is Map) {
          final f = _parseFileMap(args);
          if (f != null) _fileListener?.call(f);
        }
      }
      return null;
    });
  }

  /// 应用运行中通过外部打开 GPX / KML 时回调。
  static void setTrackFileListener(void Function(LocalTrackFile file)? listener) {
    _fileListener = listener;
  }

  /// 调起高德/百度导航到指定坐标（GCJ-02）；都不可用时退回系统地图。
  static Future<bool> openNavigation({
    required double lat,
    required double lng,
    required String name,
  }) async {
    try {
      final ok = await _channel.invokeMethod<bool>('openNavigation', {
        'lat': lat,
        'lng': lng,
        'name': name,
      });
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }

  /// 原生地理编码：把经纬度反查成所在城市名；失败返回 null。
  static Future<String?> reverseGeocodeCity(double lat, double lng) async {
    try {
      return await _channel.invokeMethod<String>('reverseGeocodeCity', {
        'lat': lat,
        'lng': lng,
      });
    } catch (_) {
      return null;
    }
  }

  /// 徒步详情页查看时保持屏幕常亮。
  static Future<void> setKeepScreenOn(bool on) async {
    try {
      await _channel.invokeMethod('setKeepScreenOn', on);
    } catch (_) {}
  }

  /// 保存 GPX 到系统“下载/找轨迹”目录，返回用户可见的保存位置；失败返回 null。
  static Future<String?> saveGpx({
    required String fileName,
    required String content,
  }) async {
    try {
      return await _channel.invokeMethod<String>('saveGpx', {
        'fileName': fileName,
        'content': content,
      });
    } catch (_) {
      return null;
    }
  }

  /// 调起系统分享面板分享 GPX 文件；失败返回 false。
  static Future<bool> shareGpx({
    required String fileName,
    required String content,
    required String title,
  }) async {
    try {
      final ok = await _channel.invokeMethod<bool>('shareGpx', {
        'fileName': fileName,
        'content': content,
        'title': title,
      });
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }

  /// 语音播报一段文字（Android TextToSpeech）；不可用或未就绪时静默失败。
  static Future<bool> speak(String text) async {
    try {
      final ok = await _channel.invokeMethod<bool>('speak', {'text': text});
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }

  /// 立即停止正在进行的语音播报。
  static Future<void> stopSpeak() async {
    try {
      await _channel.invokeMethod('stopSpeak');
    } catch (_) {}
  }

  /// 徒步详情页开始/结束持续定位：结束时恢复普通保活服务，开始前停掉它避免双通知。
  static Future<void> setMapTracking(bool on) async {
    try {
      await _channel.invokeMethod('setMapTracking', on);
    } catch (_) {}
  }

  /// 是否有可用网络；读取失败时默认按有网处理，避免误判离线。
  static Future<bool> isNetworkAvailable() async {
    try {
      final ok = await _channel.invokeMethod<bool>('isNetworkAvailable');
      return ok ?? true;
    } catch (_) {
      return true;
    }
  }

  /// 当前应用版本号（versionName，如 1.0.0）；失败返回 null。
  static Future<String?> appVersion() async {
    try {
      return await _channel.invokeMethod<String>('appVersion');
    } catch (_) {
      return null;
    }
  }

  /// 调起系统安装器安装已下载的 APK；失败返回 false。
  static Future<bool> installApk(String path) async {
    try {
      final ok = await _channel.invokeMethod<bool>('installApk', {'path': path});
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }
}
