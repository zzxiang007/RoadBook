import 'dart:math' as math;

import '../models/track_models.dart';
import 'geo.dart';
import 'hike_plan.dart';
import 'sun_times.dart';

/// 日落倒推的日落安全余量（分钟）。
const int departureSafetyMarginMinutes = 30;

const int _morningDepartMinutes = 8 * 60;

int _roundUp5(int minutes) => ((minutes + 4) ~/ 5) * 5;
DateTime _dateOnly(DateTime t) => DateTime(t.year, t.month, t.day);
int _minuteOfDay(DateTime t) => t.hour * 60 + t.minute;

/// 日落倒推的默认出发时刻：
/// 今天 08:00（已过 08:00 则取当前 +15 分钟向上取 5），今天已来不及在日落前走完时改为明天 08:00。
({DateTime day, int minutes}) defaultPlanDeparture({
  required List<TrackPoint> points,
  DateTime? now,
  double? speedKmh,
}) {
  final n = now ?? DateTime.now();
  final today = _dateOnly(n);
  final current = _minuteOfDay(n);
  final next = math.min(_roundUp5(current + 15), 23 * 60 + 55);
  var day = today;
  var minutes = current < _morningDepartMinutes ? _morningDepartMinutes : next;
  if (points.isNotEmpty) {
    final end = points.last;
    final sun = sunTimes(day: today, lat: end.lat, lng: end.lng);
    final milestones = hikeMilestones(
      points,
      speedKmh: speedKmh ?? defaultHikeSpeedKmh,
    );
    if (sun != null && milestones.isNotEmpty) {
      final latest = sun.sunset.subtract(
        Duration(
          minutes:
              departureSafetyMarginMinutes + milestones.last.elapsedMinutes,
        ),
      );
      if (n.isAfter(latest)) {
        day = DateTime(today.year, today.month, today.day + 1);
        minutes = _morningDepartMinutes;
      }
    }
  }
  return (day: day, minutes: minutes);
}
