import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:roadbook/models/track_models.dart';
import 'package:roadbook/utils/geo.dart';
import 'package:roadbook/utils/map_nav.dart';

void main() {
  test('阈值随精度放宽且有上下限', () {
    expect(inTrackThresholdMeters(null), 50);
    expect(inTrackThresholdMeters(5), 50);
    expect(inTrackThresholdMeters(20), 60);
    expect(inTrackThresholdMeters(80), 100);
    expect(offTrackThresholdMeters(5), 30);
    expect(offTrackThresholdMeters(10), 30);
    expect(offTrackThresholdMeters(20), 60);
    expect(offTrackThresholdMeters(100), 120);
  });

  test('定位过期判定：超过 90 秒才过期', () {
    final now = DateTime(2026, 12, 18, 10, 0, 0);
    expect(isFixStale(null, now), isFalse);
    expect(isFixStale(now.subtract(const Duration(seconds: 89)), now), isFalse);
    expect(isFixStale(now.subtract(const Duration(seconds: 91)), now), isTrue);
    expect(isFixStale(now.subtract(const Duration(minutes: 11)), now), isTrue);
  });

  test('跟随状态：进入轨迹放大，离开轨迹保持近景跟走', () {
    expect(
      nextFollowAction(wasInTrack: false, nowOnTrack: true),
      FollowAction.zoomToMe,
    );
    expect(
      nextFollowAction(wasInTrack: true, nowOnTrack: false),
      FollowAction.keep,
    );
    expect(
      nextFollowAction(wasInTrack: true, nowOnTrack: true),
      FollowAction.keep,
    );
    expect(
      nextFollowAction(wasInTrack: false, nowOnTrack: false),
      FollowAction.keep,
    );
  });

  test('已走/剩余路径在起点、中点、终点都正确', () {
    final latLngs = <LatLng>[
      const LatLng(30.5000, 114.4000),
      const LatLng(30.5000, 114.4010),
      const LatLng(30.5000, 114.4020),
    ];
    final cum = cumulativeDistances(<TrackPoint>[
      const TrackPoint(lat: 30.5000, lng: 114.4000),
      const TrackPoint(lat: 30.5000, lng: 114.4010),
      const TrackPoint(lat: 30.5000, lng: 114.4020),
    ]);
    final total = cum.last;

    expect(buildWalkedPath(latLngs, cum, 0), isNull);
    expect(buildRemainingPath(latLngs, cum, total), isNull);

    final walked = buildWalkedPath(latLngs, cum, total * 0.25)!;
    expect(walked.length, 2);
    expect(walked.first, latLngs.first);
    expect(walked.last.longitude, closeTo(114.4005, 0.0001));

    final remaining = buildRemainingPath(latLngs, cum, total * 0.25)!;
    expect(remaining.length, 3);
    expect(remaining.first.longitude, closeTo(114.4005, 0.0001));
    expect(remaining.last, latLngs.last);

    final fullWalked = buildWalkedPath(latLngs, cum, total)!;
    expect(fullWalked.length, 3);
    expect(fullWalked.last, latLngs.last);
    final fullRemaining = buildRemainingPath(latLngs, cum, 0)!;
    expect(fullRemaining.length, 3);
  });

  test('比例尺取不超过最大宽度的最大整距离', () {
    // 4 m/px，最大 84px → 上限 336m → 选 200m
    final s = niceScaleBar(4.0)!;
    expect(s.meters, 200);
    expect(s.label, '200 m');
    expect(s.widthPx, closeTo(50, 1e-9));

    final km = niceScaleBar(0.5)!;
    expect(km.meters, 20);
    expect(km.label, '20 m');

    final far = niceScaleBar(120)!;
    expect(far.meters, 10000);
    expect(far.label, '10 km');
    expect(far.widthPx, lessThanOrEqualTo(84));

    expect(niceScaleBar(0), isNull);
    expect(niceScaleBar(double.nan), isNull);
  });

  test('标记抽稀：间距过近只保留先出现的点', () {
    final markers = <TrackMarker>[
      const TrackMarker(lat: 30.5000, lng: 114.4000, name: 'a'),
      const TrackMarker(lat: 30.50010, lng: 114.40000, name: 'b'), // 约 11 m
      const TrackMarker(lat: 30.5010, lng: 114.4000, name: 'c'), // 约 111 m
    ];
    final out = thinMarkers(markers, 50);
    expect(out.map((m) => m.name).toList(), ['a', 'c']);
  });

  test('投影 hintAlong 局部窗口结果与全量一致', () {
    final pts = <TrackPoint>[
      for (var i = 0; i < 400; i++)
        TrackPoint(
          lat: 30.5 + i * 0.00005,
          lng: 114.4 + (i % 7) * 0.00002,
          ele: 100 + i * 0.5,
        ),
    ];
    final full = projectToTrack(points: pts, myLat: 30.5090, myLng: 114.4001)!;
    final hinted = projectToTrack(
      points: pts,
      myLat: 30.5090,
      myLng: 114.4001,
      hintAlong: full.distanceFromStart - 40,
    )!;
    expect(hinted.distanceFromStart, closeTo(full.distanceFromStart, 1e-6));
    expect(hinted.offsetMeters, closeTo(full.offsetMeters, 1e-6));
  });

  test('投影 hintAlong 偏离过远时退回全量扫描', () {
    final pts = <TrackPoint>[
      for (var i = 0; i < 400; i++)
        TrackPoint(lat: 30.5 + i * 0.00005, lng: 114.4),
    ];
    // 起点附近但上次锚点错误地给在终点附近，且人离轨迹约 500 m 以上
    final full = projectToTrack(points: pts, myLat: 30.5002, myLng: 114.406)!;
    final hinted = projectToTrack(
      points: pts,
      myLat: 30.5002,
      myLng: 114.406,
      hintAlong: 900,
    )!;
    expect(hinted.distanceFromStart, closeTo(full.distanceFromStart, 1e-6));
    expect(hinted.offsetMeters, closeTo(full.offsetMeters, 1e-6));
  });

  List<TrackPoint> turnTrack({required bool left}) {
    final pts = <TrackPoint>[];
    for (var i = 0; i <= 10; i++) {
      pts.add(TrackPoint(lat: 30.5 + i * 0.00009, lng: 114.4)); // 向北约 100 m
    }
    final lngStep = left ? -0.000104 : 0.000104;
    for (var i = 1; i <= 10; i++) {
      pts.add(
        TrackPoint(lat: 30.5009, lng: 114.4 + i * lngStep),
      ); // 向东/西约 100 m
    }
    return pts;
  }

  test('拐点预告：直行不提示，前方直角转弯按左右给出距离', () {
    final straight = <TrackPoint>[
      for (var i = 0; i <= 20; i++)
        TrackPoint(lat: 30.5 + i * 0.00009, lng: 114.4),
    ];
    expect(nextTurnHint(straight, 0), isNull);

    final right = nextTurnHint(turnTrack(left: false), 0);
    expect(right, isNotNull);
    expect(right!.left, isFalse);
    expect(right.distanceMeters, closeTo(100, 4));

    final fromMid = nextTurnHint(turnTrack(left: false), 50);
    expect(fromMid, isNotNull);
    expect(fromMid!.distanceMeters, closeTo(50, 5));

    final left = nextTurnHint(turnTrack(left: true), 0);
    expect(left, isNotNull);
    expect(left!.left, isTrue);
    expect(left.distanceMeters, closeTo(100, 4));
  });

  test('拐点预告：转过拐点后、超出预告距离或已在终点都不再提示', () {
    final pts = turnTrack(left: false);
    expect(nextTurnHint(pts, 130), isNull);
    expect(nextTurnHint(pts, 0, lookAheadMeters: 60), isNull);
    expect(nextTurnHint(pts, trackDistanceMeters(pts)), isNull);
  });

  test('拐弯震动提醒：仅进入 40 m 内返回稳定标识，行进中同一拐点不变', () {
    final pts = turnTrack(left: false);
    expect(turnAlertKey(pts, 0), isNull);
    final k1 = turnAlertKey(pts, 70);
    final k2 = turnAlertKey(pts, 75);
    expect(k1, isNotNull);
    expect(k2, k1);
    expect(turnAlertKey(pts, 130), isNull);
  });

  test('偏航震动闸门：越阈值触发一次，回轨 60% 内重新布防', () {
    final gate = OffTrackAlertGate();
    expect(gate.update(10, 50), isFalse);
    expect(gate.update(60, 50), isTrue);
    expect(gate.update(80, 50), isFalse);
    expect(gate.update(40, 50), isFalse); // 滞回区不重新布防
    expect(gate.update(25, 50), isFalse);
    expect(gate.update(60, 50), isTrue);
  });

  group('定位面板重试入口', () {
    test('只有无定位、定位过期或存在错误时才展示重试入口', () {
      for (final hasLocation in [false, true]) {
        for (final stale in [false, true]) {
          for (final hasError in [false, true]) {
            final expected = !hasLocation || stale || hasError;
            expect(
              shouldShowLocationRetry(
                hasLocation: hasLocation,
                stale: stale,
                hasError: hasError,
              ),
              expected,
              reason:
                  'hasLocation=$hasLocation stale=$stale hasError=$hasError',
            );
          }
        }
      }
      // 已有新鲜定位时，后台刷新中的 locating 不应把“定位中…”挂回界面
      expect(
        shouldShowLocationRetry(
          hasLocation: true,
          stale: false,
          hasError: false,
        ),
        isFalse,
      );
    });

    test('重试文案区分定位中与可重新定位', () {
      expect(locationRetryLabel(true), '定位中…');
      expect(locationRetryLabel(false), '重新定位');
    });
  });

  group('LocationAttempt 状态机', () {
    test('首次开始；定位中重复开始被忽略', () {
      final a = LocationAttempt();
      expect(a.start(silent: false), 1);
      expect(a.locating, isTrue);
      expect(a.error, isNull);
      expect(a.start(silent: true), isNull);
      expect(a.start(silent: false), isNull);
      expect(a.generation, 1);
      expect(a.locating, isTrue);
    });

    test('非静默开始清旧错误；静默开始保留旧错误', () {
      final a = LocationAttempt();
      final g1 = a.start(silent: false)!;
      a.oneShotFailed(g1, '失败A', currentFresh: false);
      expect(a.error, '失败A');
      expect(a.locating, isFalse);

      final g2 = a.start(silent: true)!;
      expect(a.locating, isTrue);
      expect(a.error, '失败A');
      a.fixArrived(g2);
      expect(a.error, isNull);

      final g3 = a.start(silent: false)!;
      a.oneShotFailed(g3, '失败B', currentFresh: false);
      final g4 = a.start(silent: false)!;
      expect(a.error, isNull);
      expect(a.locating, isTrue);
      expect(a.isCurrent(g4), isTrue);
    });

    test('新鲜旧位置立即结束定位中；过期旧位置继续等待', () {
      final a = LocationAttempt();
      final g = a.start(silent: false)!;
      a.primeApplied(g, fresh: false);
      expect(a.locating, isTrue);
      expect(a.error, isNull);
      a.primeApplied(g, fresh: true);
      expect(a.locating, isFalse);
      expect(a.error, isNull);
    });

    test('新鲜旧位置垫底可清除静默开始保留的旧错误', () {
      final a = LocationAttempt();
      final g1 = a.start(silent: false)!;
      a.oneShotFailed(g1, '旧失败', currentFresh: false);
      final g2 = a.start(silent: true)!;
      expect(a.error, '旧失败');
      a.primeApplied(g2, fresh: true);
      expect(a.locating, isFalse);
      expect(a.error, isNull);
    });

    test('权限失败：非静默无定位给错误；无消息时使用兜底文案', () {
      final a = LocationAttempt();
      final g = a.start(silent: false)!;
      a.permissionFailed(g, null, silent: false, hasFix: false);
      expect(a.locating, isFalse);
      expect(a.error, '无法获取当前位置，请检查系统定位设置');
    });

    test('权限失败：静默且已有定位不报错；静默且无定位仍报错', () {
      final withFix = LocationAttempt();
      final gf = withFix.start(silent: true)!;
      withFix.permissionFailed(gf, '无权限', silent: true, hasFix: true);
      expect(withFix.locating, isFalse);
      expect(withFix.error, isNull);

      final noFix = LocationAttempt();
      final gn = noFix.start(silent: true)!;
      noFix.permissionFailed(gn, '无权限', silent: true, hasFix: false);
      expect(noFix.locating, isFalse);
      expect(noFix.error, '无权限');
    });

    test('持续定位报错收口并给原因；后续新点到达清除错误', () {
      final a = LocationAttempt();
      final g1 = a.start(silent: false)!;
      a.watchFailed(g1, '定位中断：请检查 GPS 是否开启、定位权限是否被收回');
      expect(a.locating, isFalse);
      expect(a.error, '定位中断：请检查 GPS 是否开启、定位权限是否被收回');

      final g2 = a.start(silent: false)!;
      expect(a.error, isNull);
      a.fixArrived(g2);
      expect(a.locating, isFalse);
      expect(a.error, isNull);
    });

    test('单点结果晚于当前实时点：新鲜时收口，不新鲜继续等', () {
      final a = LocationAttempt();
      final g = a.start(silent: false)!;
      a.oneShotSuperseded(g, currentFresh: false);
      expect(a.locating, isTrue);
      a.oneShotSuperseded(g, currentFresh: true);
      expect(a.locating, isFalse);
      expect(a.error, isNull);
    });

    test('单点失败：无新鲜定位必须结束并报错', () {
      final a = LocationAttempt();
      final g = a.start(silent: false)!;
      a.oneShotFailed(g, '定位失败：timeout', currentFresh: false);
      expect(a.locating, isFalse);
      expect(a.error, '定位失败：timeout');
    });

    test('单点失败且无消息时使用兜底文案', () {
      final a = LocationAttempt();
      final g = a.start(silent: false)!;
      a.oneShotFailed(g, null, currentFresh: false);
      expect(a.locating, isFalse);
      expect(a.error, '无法获取当前位置，请检查系统定位设置');
    });

    test('单点失败：已有新鲜定位只收口不报错', () {
      final a = LocationAttempt();
      final g = a.start(silent: false)!;
      a.oneShotFailed(g, '定位失败', currentFresh: true);
      expect(a.locating, isFalse);
      expect(a.error, isNull);
    });

    test('超时：无新鲜定位结束并报错；已结束后重复超时无副作用', () {
      final a = LocationAttempt();
      final g = a.start(silent: false)!;
      a.timedOut(g, '定位较慢：到开阔处或检查 GPS 后再试', currentFresh: false);
      expect(a.locating, isFalse);
      expect(a.error, '定位较慢：到开阔处或检查 GPS 后再试');
      a.timedOut(g, '另一个超时', currentFresh: false);
      expect(a.error, '定位较慢：到开阔处或检查 GPS 后再试');
    });

    test('超时：已有新鲜定位只清理定位中标记，不显示错误', () {
      final a = LocationAttempt();
      final g = a.start(silent: false)!;
      a.timedOut(g, '定位较慢', currentFresh: true);
      expect(a.locating, isFalse);
      expect(a.error, isNull);
    });

    test('旧 generation 的延迟回调不能污染新尝试', () {
      final a = LocationAttempt();
      final g1 = a.start(silent: false)!;
      a.primeApplied(g1, fresh: true);
      expect(a.locating, isFalse);
      final g2 = a.start(silent: false)!;
      expect(a.locating, isTrue);

      a.fixArrived(g1);
      a.watchFailed(g1, '旧错误');
      a.oneShotFailed(g1, '旧单点失败', currentFresh: false);
      a.timedOut(g1, '旧超时', currentFresh: false);
      a.primeApplied(g1, fresh: true);
      a.oneShotSuperseded(g1, currentFresh: true);

      expect(a.isCurrent(g1), isFalse);
      expect(a.isCurrent(g2), isTrue);
      expect(a.locating, isTrue);
      expect(a.error, isNull);
    });

    test('回归：旧位置先垫底后单点失败，定位中必须结束并有错误出口', () {
      final a = LocationAttempt();
      final g = a.start(silent: false)!;
      a.primeApplied(g, fresh: false);
      expect(a.locating, isTrue);
      a.oneShotFailed(g, '定位失败：timeout', currentFresh: false);
      expect(a.locating, isFalse);
      expect(a.error, '定位失败：timeout');
      expect(
        shouldShowLocationRetry(
          hasLocation: true,
          stale: true,
          hasError: a.error != null,
        ),
        isTrue,
      );
    });

    test('回归：新鲜旧位置垫底后后台刷新，不残留定位中入口', () {
      final a = LocationAttempt();
      final g = a.start(silent: false)!;
      a.primeApplied(g, fresh: true);
      expect(a.locating, isFalse);
      expect(
        shouldShowLocationRetry(
          hasLocation: true,
          stale: false,
          hasError: a.error != null,
        ),
        isFalse,
      );
    });

    test('回归：只有过期旧位置且无新点时，超时能收口到重试', () {
      final a = LocationAttempt();
      final g = a.start(silent: false)!;
      a.primeApplied(g, fresh: false);
      a.oneShotFailed(g, '无新点', currentFresh: false);
      a.timedOut(g, '定位较慢', currentFresh: false);
      expect(a.locating, isFalse);
      expect(a.error, '无新点');
      expect(
        shouldShowLocationRetry(
          hasLocation: true,
          stale: true,
          hasError: a.error != null,
        ),
        isTrue,
      );
    });

    test('回归：缓存旧点先上图时不提前结束定位中，避免停在不刷新状态', () {
      final a = LocationAttempt();
      final g = a.start(silent: false)!;
      final now = DateTime.now();
      final cachedOld = now.subtract(const Duration(minutes: 5));

      expect(a.settleOnFix(g, fixAt: cachedOld, now: now), isFalse);
      expect(a.locating, isTrue);
      expect(a.error, isNull);

      // 随后到达的新鲜定位才结束定位尝试
      expect(a.settleOnFix(g, fixAt: now, now: now), isTrue);
      expect(a.locating, isFalse);
      expect(a.error, isNull);
    });

    test('回归：旧 generation 的缓存点/新鲜点都不能结算新尝试', () {
      final a = LocationAttempt();
      final g1 = a.start(silent: false)!;
      a.watchFailed(g1, '旧错误');
      expect(a.start(silent: false), isNotNull);
      final now = DateTime.now();

      expect(a.settleOnFix(g1, fixAt: now, now: now), isFalse);
      expect(a.locating, isTrue);
      expect(a.error, isNull);
    });

    test('回归：已有错误时过期缓存点不清错，新鲜点才恢复', () {
      final a = LocationAttempt();
      final g = a.start(silent: false)!;
      a.watchFailed(g, '定位中断');
      final now = DateTime.now();
      final cachedOld = now.subtract(const Duration(minutes: 5));

      expect(a.settleOnFix(g, fixAt: cachedOld, now: now), isFalse);
      expect(a.error, '定位中断');

      expect(a.settleOnFix(g, fixAt: now, now: now), isTrue);
      expect(a.error, isNull);
      expect(a.locating, isFalse);
    });
  });

  group('顶部状态条：每个状态都有明确标签与说明', () {
    test('定位中与定位失败', () {
      final locating = trackStatusInfo(
        hasLocation: false,
        locating: true,
        locErr: null,
        stale: false,
        nearTrack: false,
        offTrack: false,
        onTrack: false,
        offsetMeters: null,
      );
      expect(locating.kind, TrackStatusKind.locating);
      expect(locating.label, '定位中');
      expect(locating.detail, '正在获取当前位置…');

      final failed = trackStatusInfo(
        hasLocation: false,
        locating: false,
        locErr: '定位服务响应超时，请重试。',
        stale: false,
        nearTrack: false,
        offTrack: false,
        onTrack: false,
        offsetMeters: null,
      );
      expect(failed.kind, TrackStatusKind.locFailed);
      expect(failed.label, '定位失败');
      expect(failed.detail, '定位服务响应超时，请重试。');
    });

    test('定位过期优先于轨迹距离状态', () {
      final info = trackStatusInfo(
        hasLocation: true,
        locating: false,
        locErr: null,
        stale: true,
        nearTrack: true,
        offTrack: true,
        onTrack: false,
        offsetMeters: 260,
        rejoinDirection: '东',
      );
      expect(info.kind, TrackStatusKind.stale);
      expect(info.label, '定位已过期');
      expect(info.detail, '位置可能已变化，请重新定位');
    });

    test('偏离轨迹给出距离和回轨迹方向', () {
      final info = trackStatusInfo(
        hasLocation: true,
        locating: false,
        locErr: null,
        stale: false,
        nearTrack: true,
        offTrack: true,
        onTrack: false,
        offsetMeters: 356.4,
        rejoinDirection: '东',
      );
      expect(info.kind, TrackStatusKind.offTrack);
      expect(info.label, '偏离轨迹');
      expect(info.detail, '距轨迹 356 m · 往东方向回轨迹');
    });

    test('在轨迹上区分贴合与轨迹范围内的横向偏差', () {
      final on = trackStatusInfo(
        hasLocation: true,
        locating: false,
        locErr: null,
        stale: false,
        nearTrack: true,
        offTrack: false,
        onTrack: true,
        offsetMeters: 12,
      );
      expect(on.kind, TrackStatusKind.onTrack);
      expect(on.label, '在轨迹上');
      expect(on.detail, isNull);

      final offset = trackStatusInfo(
        hasLocation: true,
        locating: false,
        locErr: null,
        stale: false,
        nearTrack: true,
        offTrack: false,
        onTrack: true,
        offsetMeters: 62.4,
      );
      expect(offset.kind, TrackStatusKind.onTrack);
      expect(offset.label, '在轨迹上');
      expect(offset.detail, '距轨迹 62 m');
    });

    test('轨迹附近与不在轨迹附近', () {
      final near = trackStatusInfo(
        hasLocation: true,
        locating: false,
        locErr: null,
        stale: false,
        nearTrack: true,
        offTrack: false,
        onTrack: false,
        offsetMeters: 1280,
      );
      expect(near.kind, TrackStatusKind.nearTrack);
      expect(near.label, '轨迹附近');
      expect(near.detail, '距轨迹 1.28 km');

      final away = trackStatusInfo(
        hasLocation: true,
        locating: false,
        locErr: null,
        stale: false,
        nearTrack: false,
        offTrack: false,
        onTrack: false,
        offsetMeters: 2300,
      );
      expect(away.kind, TrackStatusKind.away);
      expect(away.label, '不在轨迹附近');
      expect(away.detail, isNull);

      final far = trackStatusInfo(
        hasLocation: true,
        locating: false,
        locErr: null,
        stale: false,
        nearTrack: false,
        offTrack: false,
        onTrack: false,
        offsetMeters: 230000,
      );
      expect(far.label, '不在轨迹附近');
      expect(far.detail, isNull);
    });
  });
}
