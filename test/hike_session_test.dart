import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:roadbook/services/hike_session.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('打卡与脚印可以保存并在之后恢复', () async {
    final t0 = DateTime(2026, 12, 28, 9, 0);
    await HikeSessionStore.save(
      'https://www.2bulu.com/track/t-abc.htm',
      checkedMarkers: [1, 3],
      breadcrumbs: [
        [30.5928, 114.3055],
        [30.5930, 114.3058],
      ],
      lastKm: 2,
      now: t0,
    );
    final s = await HikeSessionStore.read(
      'https://www.2bulu.com/track/t-abc.htm',
      now: t0.add(const Duration(hours: 3)),
    );
    expect(s, isNotNull);
    expect(s!.checkedMarkers, [1, 3]);
    expect(s.breadcrumbs.length, 2);
    expect(s.breadcrumbs.first, [30.5928, 114.3055]);
    expect(s.lastKm, 2);
  });

  test('不同轨迹的进度互不影响', () async {
    final now = DateTime(2026, 12, 28, 10);
    await HikeSessionStore.save(
      'track-a',
      checkedMarkers: [0],
      breadcrumbs: [
        [30.1, 114.1],
        [30.2, 114.2],
      ],
      now: now,
    );
    await HikeSessionStore.save(
      'track-b',
      checkedMarkers: [2],
      breadcrumbs: [
        [31.1, 115.1],
        [31.2, 115.2],
      ],
      now: now,
    );
    final a = await HikeSessionStore.read('track-a', now: now);
    final b = await HikeSessionStore.read('track-b', now: now);
    expect(a!.checkedMarkers, [0]);
    expect(b!.checkedMarkers, [2]);
  });

  test('没有进度时不写入并在已验证会话上清除旧值', () async {
    final now = DateTime(2026, 12, 28, 10);
    await HikeSessionStore.save(
      'track-a',
      checkedMarkers: [0],
      breadcrumbs: [
        [30.1, 114.1],
        [30.2, 114.2],
      ],
      now: now,
    );
    await HikeSessionStore.save(
      'track-a',
      checkedMarkers: const [],
      breadcrumbs: const [],
      now: now,
    );
    expect(await HikeSessionStore.read('track-a', now: now), isNull);
  });

  test('超过 24 小时的旧进度自动作废，不误恢复', () async {
    final t0 = DateTime(2026, 12, 27, 9);
    await HikeSessionStore.save(
      'track-a',
      checkedMarkers: [1],
      breadcrumbs: [
        [30.1, 114.1],
        [30.2, 114.2],
      ],
      now: t0,
    );
    final fresh = await HikeSessionStore.read(
      'track-a',
      now: t0.add(const Duration(hours: 23)),
    );
    expect(fresh, isNotNull);
    final expired = await HikeSessionStore.read(
      'track-a',
      now: t0.add(const Duration(hours: 25)),
    );
    expect(expired, isNull);
    expect(
      await HikeSessionStore.read(
        'track-a',
        now: t0.add(const Duration(hours: 23)),
      ),
      isNull,
    );
  });

  test('损坏或非法坐标的会话被安全丢弃', () async {
    final prefs = await SharedPreferences.getInstance();
    // 直接写入无法解析的 JSON 与越界坐标
    final key = 'rb.hike.session.${base64Url.encode(utf8.encode('broken'))}';
    await prefs.setString(key, 'not-json');
    expect(await HikeSessionStore.read('broken'), isNull);

    final now = DateTime(2026, 12, 28, 10);
    await HikeSessionStore.save(
      'bad-coords',
      checkedMarkers: [1],
      breadcrumbs: [
        [999, 114],
        [30.2, 114.2],
      ],
      now: now,
    );
    final s = await HikeSessionStore.read('bad-coords', now: now);
    expect(s!.breadcrumbs.length, 1);
    expect(s.breadcrumbs.single, [30.2, 114.2]);
  });
}