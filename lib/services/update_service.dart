import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../theme.dart';
import '../widgets/ui_kit.dart';
import 'native_bridge.dart';

/// 从 GitHub Releases 获取到的新版本信息。
class UpdateInfo {
  const UpdateInfo({
    required this.version,
    required this.tag,
    required this.notes,
    required this.apkUrl,
    required this.apkName,
    required this.apkSize,
    this.apkDigest = '',
  });

  final String version;
  final String tag;
  final String notes;
  final String apkUrl;
  final String apkName;
  final int apkSize;

  /// APK 的 SHA-256（小写十六进制，无前缀）；为空时不校验摘要。
  final String apkDigest;

  /// 下载地址列表：GitHub 直链优先，失败后依次回退到国内可访问的镜像。
  List<String> get downloadUrls {
    if (apkUrl.isEmpty) return const [];
    final urls = <String>[apkUrl];
    if (apkUrl.startsWith('https://github.com/')) {
      urls.add('https://gh-proxy.org/$apkUrl');
      urls.add('https://gh.monlor.com/$apkUrl');
    }
    return urls;
  }
}

/// 应用自动更新：检查 GitHub 最新 Release，下载 APK 并调起系统安装器。
class UpdateService {
  UpdateService._();

  static const String _repo = 'zzxiang007/RoadBook';
  static const String _apiUrl = 'https://api.github.com/repos/$_repo/releases/latest';
  static const String _lastCheckKey = 'update_last_check_v1';
  static const Duration _autoInterval = Duration(hours: 6);
  static bool _checking = false;

  static bool get checking => _checking;

  /// 拉取最新 Release；没有新版本返回 null，网络/接口异常抛异常。
  static Future<UpdateInfo?> fetchLatest() async {
    final current = await NativeBridge.appVersion();
    if (current == null || current.isEmpty) return null;
    final client = http.Client();
    try {
      final resp = await client
          .get(
            Uri.parse(_apiUrl),
            headers: const {
              'Accept': 'application/vnd.github+json',
              'User-Agent': 'RoadBook-Android',
            },
          )
          .timeout(const Duration(seconds: 10));
      if (resp.statusCode != 200) {
        throw HttpException('GitHub API ${resp.statusCode}');
      }
      final json = jsonDecode(utf8.decode(resp.bodyBytes));
      if (json is! Map<String, dynamic>) return null;
      final tag = (json['tag_name'] ?? '').toString().trim();
      final version = tag.replaceFirst(RegExp(r'^[vV]'), '');
      if (version.isEmpty || !_isNewer(version, current)) return null;
      final assets = json['assets'];
      Map<String, dynamic>? apk;
      if (assets is List) {
        for (final a in assets) {
          if (a is Map && (a['name'] ?? '').toString().toLowerCase().endsWith('.apk')) {
            apk = Map<String, dynamic>.from(a);
            break;
          }
        }
      }
      if (apk == null) return null;
      final url = (apk['browser_download_url'] ?? '').toString();
      if (url.isEmpty) return null;
      final rawDigest = (apk['digest'] ?? '').toString().trim().toLowerCase();
      return UpdateInfo(
        version: version,
        tag: tag,
        notes: (json['body'] ?? '').toString().trim(),
        apkUrl: url,
        apkName: (apk['name'] ?? '找轨迹-$tag.apk').toString(),
        apkSize: (apk['size'] as num?)?.toInt() ?? 0,
        apkDigest: rawDigest.startsWith('sha256:')
            ? rawDigest.substring(7)
            : '',
      );
    } finally {
      client.close();
    }
  }

  /// 语义化版本比较：remote > current 返回 true。
  static bool _isNewer(String remote, String current) {
    List<int> parse(String v) {
      final core = v.split('+').first.split('-').first;
      return core.split('.').map((e) => int.tryParse(e.trim()) ?? 0).toList();
    }

    final a = parse(remote);
    final b = parse(current);
    final n = a.length > b.length ? a.length : b.length;
    for (var i = 0; i < n; i++) {
      final x = i < a.length ? a[i] : 0;
      final y = i < b.length ? b[i] : 0;
      if (x != y) return x > y;
    }
    return false;
  }

  /// 启动时静默检查更新（6 小时内最多检查一次），有新版本弹窗提示。
  static Future<void> autoCheck(BuildContext context) async {
    if (_checking) return;
    try {
      final sp = await SharedPreferences.getInstance();
      final last = sp.getInt(_lastCheckKey) ?? 0;
      final now = DateTime.now().millisecondsSinceEpoch;
      if (now - last < _autoInterval.inMilliseconds) return;
      await sp.setInt(_lastCheckKey, now);
    } catch (_) {
      return;
    }
    if (_checking) return;
    _checking = true;
    try {
      final info = await fetchLatest();
      if (info == null || !context.mounted) return;
      await _promptUpdate(context, info);
    } catch (_) {
      // 自动检查失败保持静默，不打扰使用
    } finally {
      _checking = false;
    }
  }

  /// 手动检查更新：始终联网检查，并给出明确结果提示。
  static Future<void> checkManual(BuildContext context) async {
    if (_checking) return;
    _checking = true;
    try {
      final info = await fetchLatest();
      if (!context.mounted) return;
      if (info == null) {
        showIosToast(context, '已是最新版本');
        return;
      }
      await _promptUpdate(context, info);
    } catch (_) {
      if (context.mounted) {
        showIosToast(context, '检查更新失败，请检查网络');
      }
    } finally {
      _checking = false;
    }
  }

  static Future<void> _promptUpdate(BuildContext context, UpdateInfo info) async {
    final go = await showCupertinoDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => CupertinoAlertDialog(
        title: Text('发现新版本 v${info.version}'),
        content: Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            _notesText(info),
            maxLines: 10,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.left,
            style: AppText.body.copyWith(
              color: AppColors.inkSub,
              height: 1.4,
            ),
          ),
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(ctx, 'later'),
            child: const Text('稍后'),
          ),
          CupertinoDialogAction(
            isDefaultAction: true,
            onPressed: () => Navigator.pop(ctx, 'now'),
            child: const Text('立即更新'),
          ),
        ],
      ),
    );
    if (go != 'now' || !context.mounted) return;
    await _downloadAndInstall(context, info);
  }

  static String _notesText(UpdateInfo info) {
    final text = formatNotes(info.notes);
    return text.isEmpty ? '修复问题并优化使用体验。' : text;
  }

  /// 把 GitHub Release 的 Markdown 正文清洗成弹窗可读的纯文本（最多 6 行 / 180 字）。
  static String formatNotes(String raw, {int maxLines = 6, int maxChars = 180}) {
    final cleaned = raw
        .replaceAll('\r', '')
        .replaceAll(RegExp(r'<!--[\s\S]*?-->'), '')
        .replaceAll(RegExp(r'!\[[^\]]*\]\([^)]*\)'), '');
    final lines = <String>[];
    for (final line in cleaned.split('\n')) {
      var t = line.trim();
      if (t.isEmpty) continue;
      if (RegExp(r'^([-*_])\1{2,}$').hasMatch(t)) continue;
      t = t.replaceFirst(RegExp(r'^#{1,6}\s*'), '');
      t = t.replaceFirst(RegExp(r'^>\s*'), '');
      t = t.replaceFirstMapped(RegExp(r'^[-*+]\s+'), (_) => '· ');
      t = t.replaceAllMapped(RegExp(r'\[([^\]]+)\]\([^)]*\)'), (m) => m.group(1)!);
      t = t.replaceAllMapped(RegExp(r'\*\*(.+?)\*\*'), (m) => m.group(1)!);
      t = t.replaceAllMapped(RegExp(r'__(.+?)__'), (m) => m.group(1)!);
      t = t.replaceAll('`', '');
      t = t.replaceAll(RegExp(r'\s{2,}'), ' ').trim();
      if (t.isNotEmpty) lines.add(t);
    }
    final kept = <String>[];
    var chars = 0;
    var truncated = false;
    for (final line in lines) {
      final extra = line.length + (kept.isEmpty ? 0 : 1);
      if (kept.length >= maxLines || chars + extra > maxChars) {
        truncated = true;
        if (kept.isEmpty) {
          kept.add('${String.fromCharCodes(line.runes.take(maxChars))}…');
        }
        break;
      }
      kept.add(line);
      chars += extra;
    }
    final text = kept.join('\n');
    return truncated && !text.endsWith('…') ? '$text…' : text;
  }

  static Future<void> _downloadAndInstall(BuildContext context, UpdateInfo info) async {
    final progress = ValueNotifier<double?>(null);
    final nav = Navigator.of(context, rootNavigator: true);
    unawaited(
      showCupertinoDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => CupertinoAlertDialog(
          title: const Text('正在下载更新'),
          content: Padding(
            padding: const EdgeInsets.only(top: 12),
            child: ValueListenableBuilder<double?>(
              valueListenable: progress,
              builder: (_, p, __) => Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const CupertinoActivityIndicator(radius: 12),
                  const SizedBox(height: 10),
                  Text(
                    p == null
                        ? '正在连接下载源…'
                        : '${(p * 100).clamp(0, 100).toStringAsFixed(0)}% · ${_fmtSize(info.apkSize)}',
                    style: AppText.bodySmall,
                  ),
                  const SizedBox(height: 8),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: p,
                      minHeight: 5,
                      backgroundColor: AppColors.lineSoft,
                      color: AppColors.forest,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    try {
      final dir = await getTemporaryDirectory();
      final updateDir = Directory('${dir.path}/update');
      if (!await updateDir.exists()) await updateDir.create(recursive: true);
      // 保留中文附件名，只替换路径非法字符
      final safeName = info.apkName.replaceAll(RegExp(r'[\\/:*?"<>|\s]'), '_');
      final file = File('${updateDir.path}/${safeName.isEmpty ? '找轨迹-update.apk' : safeName}');
      // 已经下载过同一个包（例如上次在系统权限页返回）直接复用，避免重复等待
      final reusable = await _isComplete(file, info.apkSize, info.apkDigest);
      if (!reusable) {
        await _downloadWithFallback(info, file, progress);
      }
      progress.value = 1.0;
      if (nav.canPop()) nav.pop();
      if (!context.mounted) return;
      final ok = await NativeBridge.installApk(file.path);
      if (!ok && context.mounted) {
        showIosToast(context, '无法启动安装，请稍后重试');
      }
    } catch (_) {
      if (nav.canPop()) nav.pop();
      if (context.mounted) {
        showIosToast(context, '下载更新失败，请检查网络后重试');
      }
    }
  }

  static Future<bool> _isComplete(
    File file,
    int expectedSize,
    String expectedSha,
  ) async {
    if (!await file.exists()) return false;
    if (expectedSize > 0 && await file.length() != expectedSize) return false;
    if (expectedSha.isEmpty) return true;
    try {
      final digest = sha256.convert(await file.readAsBytes()).toString();
      return digest == expectedSha;
    } catch (_) {
      return false;
    }
  }

  static Future<void> _downloadWithFallback(
    UpdateInfo info,
    File file,
    ValueNotifier<double?> progress,
  ) async {
    Object? lastError;
    for (final url in info.downloadUrls) {
      try {
        progress.value = null;
        await _download(url, file, info.apkSize, info.apkDigest, progress);
        return;
      } catch (e) {
        lastError = e;
        try {
          if (await file.exists()) await file.delete();
        } catch (_) {}
      }
    }
    throw lastError ?? Exception('no download source');
  }

  static Future<void> _download(
    String url,
    File file,
    int expectedSize,
    String expectedSha,
    ValueNotifier<double?> progress,
  ) async {
    final client = http.Client();
    try {
      final req = http.Request('GET', Uri.parse(url));
      req.headers['User-Agent'] = 'RoadBook-Android';
      final resp = await client.send(req).timeout(const Duration(seconds: 20));
      if (resp.statusCode != 200) {
        throw HttpException('HTTP ${resp.statusCode}');
      }
      final total = expectedSize > 0 ? expectedSize : (resp.contentLength ?? 0);
      final sink = file.openWrite();
      final digestSink = _DigestSink();
      final hasher = sha256.startChunkedConversion(digestSink);
      var received = 0;
      try {
        await for (final chunk in resp.stream.timeout(const Duration(seconds: 30))) {
          sink.add(chunk);
          hasher.add(chunk);
          received += chunk.length;
          if (total > 0) progress.value = (received / total).clamp(0.0, 1.0);
        }
      } finally {
        await sink.flush();
        await sink.close();
      }
      hasher.close();
      if (expectedSize > 0 && received != expectedSize) {
        throw Exception('size mismatch');
      }
      if (received <= 0) throw Exception('empty file');
      if (expectedSha.isNotEmpty && digestSink.value.toString() != expectedSha) {
        throw Exception('sha256 mismatch');
      }
    } finally {
      client.close();
    }
  }

  static String _fmtSize(int bytes) {
    if (bytes <= 0) return '';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  }
}

class _DigestSink implements Sink<Digest> {
  Digest? value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}
