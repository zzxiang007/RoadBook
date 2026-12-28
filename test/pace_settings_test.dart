import 'package:flutter_test/flutter_test.dart';
import 'package:roadbook/models/track_models.dart';
import 'package:roadbook/services/pace_settings.dart';
import 'package:roadbook/utils/formatters.dart';
import 'package:roadbook/utils/geo.dart';
import 'package:roadbook/utils/hike_plan.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    PaceSettings.resetForTest();
  });

  test('节奏速度标签统一展示口径', () {
    expect(HikingPace.relaxed.speedLabel, '2.5 km/h');
    expect(HikingPace.standard.speedLabel, '3 km/h');
    expect(HikingPace.brisk.speedLabel, '4 km/h');
  });

  test('保守耗时按步行节奏变化，默认标准 3 km/h', () {
    expect(conservativeMinutes(3000, 0), 60);
    expect(conservativeMinutes(3000, 0, speedKmh: 2.5), 72);
    expect(conservativeMinutes(3000, 0, speedKmh: 4.0), 45);
    // 爬升附加耗时保持每 300 m 加 1 小时
    expect(conservativeMinutes(0, 300, speedKmh: 4.0), 60);
  });

  test('里程里程碑沿用传入的步行节奏', () {
    final points = [
      for (var i = 0; i <= 30; i++)
        TrackPoint(lat: 30.0 + i * 0.0009, lng: 114.0, ele: 50),
    ];
    final relaxed = hikeMilestones(points, speedKmh: 2.5);
    final brisk = hikeMilestones(points, speedKmh: 4.0);
    expect(relaxed.last.elapsedMinutes, closeTo(72, 2));
    expect(brisk.last.elapsedMinutes, closeTo(45, 2));
  });

  test('步行节奏设置持久化并在重启后恢复', () async {
    await PaceSettings.set(HikingPace.relaxed);
    expect(PaceSettings.speedKmh, 2.5);
    PaceSettings.resetForTest();
    expect(PaceSettings.speedKmh, 3.0);
    await PaceSettings.load();
    expect(PaceSettings.pace.value, HikingPace.relaxed);
    expect(PaceSettings.speedKmh, 2.5);
  });

  test('展示用时统一口径：原生时长优先，缺失回退轨迹点', () {
    final base = TrackDetail(
      trackId: 't',
      title: 't',
      segments: const [
        [
          TrackPoint(lat: 30, lng: 114, timeMs: 0),
          TrackPoint(lat: 30.01, lng: 114, timeMs: 3600000),
        ],
      ],
      markers: const [],
    );
    final fromPoints = TrackDetail(
      trackId: 't',
      title: 't',
      segments: base.segments,
      markers: const [],
      meta: null,
    );
    expect(formatTrackDuration(fromPoints), '1 小时');
    final withName = TrackDetail(
      trackId: 't',
      title: 't',
      segments: base.segments,
      markers: const [],
      meta: const NativeTrackMeta(durationName: '5 小时 32 分', durationSeconds: 19920),
    );
    expect(formatTrackDuration(withName), '5 小时 32 分');
    final withSeconds = TrackDetail(
      trackId: 't',
      title: 't',
      segments: base.segments,
      markers: const [],
      meta: const NativeTrackMeta(durationSeconds: 5400),
    );
    expect(formatTrackDuration(withSeconds), '1 小时 30 分');
  });
}
