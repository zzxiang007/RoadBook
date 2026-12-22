import 'package:flutter_test/flutter_test.dart';

import 'package:roadbook/models/track_models.dart';
import 'package:roadbook/services/update_service.dart';
import 'package:roadbook/utils/formatters.dart';

void main() {
  group('formatDuration', () {
    test('统一使用中文单位', () {
      expect(formatDuration(null), '--');
      expect(formatDuration(const Duration(seconds: 30)), '不足 1 分');
      expect(formatDuration(const Duration(minutes: 45)), '45 分');
      expect(formatDuration(const Duration(hours: 2)), '2 小时');
      expect(formatDuration(const Duration(hours: 4, minutes: 14)), '4 小时 14 分');
    });
  });

  group('轨迹标题整理', () {
    test('时间与名称粘连时补分隔符', () {
      expect(
        TrackSummary.formatTitle('2025-11-09 10:46武汉之巅徒步'),
        '2025-11-09 10:46 · 武汉之巅徒步',
      );
      expect(
        TrackSummary.formatTitle('2019-09-06 15:19:50Palo Alto到Los Altos'),
        '2019-09-06 15:19:50 · Palo Alto到Los Altos',
      );
      expect(TrackSummary.formatTitle('北京后花园徒步'), '北京后花园徒步');
    });

    test('展示标题去掉与发布日期重复的时间前缀', () {
      expect(TrackSummary.displayTitleOf('2025-11-09 10:46武汉之巅徒步'), '武汉之巅徒步');
      expect(TrackSummary.displayTitleOf('武汉之巅清凉寨(土豆徒步)'), '武汉之巅清凉寨(土豆徒步)');
      // 只有时间、没有名称时保留原样
      expect(TrackSummary.displayTitleOf('2024-03-16 13:41:08'), '2024-03-16 13:41:08');
    });
  });

  group('UpdateInfo.downloadUrls', () {
    test('GitHub 直链后追加镜像兜底', () {
      const info = UpdateInfo(
        version: '1.6.0',
        tag: 'v1.6.0',
        notes: '',
        apkUrl:
            'https://github.com/zzxiang007/RoadBook/releases/download/v1.6.0/app.apk',
        apkName: 'app.apk',
        apkSize: 100,
      );
      expect(info.downloadUrls, [
        'https://github.com/zzxiang007/RoadBook/releases/download/v1.6.0/app.apk',
        'https://gh-proxy.org/https://github.com/zzxiang007/RoadBook/releases/download/v1.6.0/app.apk',
        'https://gh.monlor.com/https://github.com/zzxiang007/RoadBook/releases/download/v1.6.0/app.apk',
      ]);
    });

    test('非 GitHub 地址不套镜像', () {
      const info = UpdateInfo(
        version: '1.6.0',
        tag: 'v1.6.0',
        notes: '',
        apkUrl: 'https://example.com/app.apk',
        apkName: 'app.apk',
        apkSize: 100,
      );
      expect(info.downloadUrls, ['https://example.com/app.apk']);
    });
  });

  group('UpdateService.formatNotes', () {
    test('清洗 Markdown 标记', () {
      final out = UpdateService.formatNotes(
        '## 更新\n- **修复** 海拔剖面\n> [详情](https://example.com)\n---\n![img](a.png)\n`code`',
      );
      expect(out, '更新\n· 修复 海拔剖面\n详情\ncode');
    });

    test('超出行数时截断并追加省略号', () {
      final raw = List.generate(10, (i) => '第 $i 行更新内容').join('\n');
      final out = UpdateService.formatNotes(raw);
      expect(out.split('\n').length, 6);
      expect(out.endsWith('…'), isTrue);
    });
  });
}