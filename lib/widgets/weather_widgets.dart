import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../services/weather_service.dart';
import '../theme.dart';
import '../utils/formatters.dart';
import 'alpine_motion.dart';
import 'outdoor_icons.dart';
import 'ui_kit.dart';

/// WMO 天气码 → 图标与颜色（与轨迹详情页天气卡片一致）。
({IconData icon, Color color}) weatherGlyph(int code) {
  if (code == 0 || code == 1) return (icon: AppIcons.sunny, color: AppColors.sun);
  if (code == 2) return (icon: AppIcons.partlyCloudy, color: AppColors.sun);
  if (code == 3) return (icon: AppIcons.cloudy, color: AppColors.inkSub);
  if (code == 45 || code == 48) return (icon: AppIcons.cloudy, color: AppColors.inkTertiary);
  if (code >= 51 && code <= 57) return (icon: AppIcons.drizzle, color: AppColors.blue);
  if (code >= 61 && code <= 67) return (icon: AppIcons.rain, color: AppColors.blue);
  if (code >= 71 && code <= 77) return (icon: AppIcons.snow, color: AppColors.blue);
  if (code >= 80 && code <= 82) return (icon: AppIcons.drizzle, color: AppColors.blue);
  if (code >= 85 && code <= 86) return (icon: AppIcons.snow, color: AppColors.blue);
  if (code >= 95) return (icon: AppIcons.thunder, color: AppColors.sun);
  return (icon: AppIcons.partlyCloudy, color: AppColors.inkSub);
}

/// 逐小时天气条：时间 / 图标 / 温度 / 降水概率（≥30% 才显示），等宽排列。
class HourlyWeatherStrip extends StatelessWidget {
  const HourlyWeatherStrip({
    super.key,
    required this.hours,
    this.textColor,
    this.subColor,
  });

  final List<HourWeather> hours;
  final Color? textColor;
  final Color? subColor;

  @override
  Widget build(BuildContext context) {
    if (hours.isEmpty) return const SizedBox.shrink();
    final fg = textColor ?? AppColors.ink;
    final sub = subColor ?? AppColors.inkSub;
    // 行高随系统字号放大，但默认字号下保持原尺寸不变
    final scaler = MediaQuery.textScalerOf(context);
    double lineH(double min, double size, double height) =>
        math.max(min, scaler.scale(size) * height);
    return Row(
      children: [
        for (var i = 0; i < hours.length; i++)
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  height: lineH(18, 13, 1.3),
                  child: Text(
                    i == 0 ? '现在' : hours[i].hourLabel,
                    maxLines: 1,
                    style: AppText.bodySmall.copyWith(color: sub, height: 1.3),
                  ),
                ),
                const SizedBox(height: 2),
                SizedBox(
                  height: 22,
                  child: Icon(
                    weatherGlyph(hours[i].code).icon,
                    size: 18,
                    color: weatherGlyph(hours[i].code).color,
                  ),
                ),
                const SizedBox(height: 1),
                SizedBox(
                  height: lineH(17, 13, 1.3),
                  child: Text(
                    '${hours[i].temp.round()}°',
                    style: AppText.label.copyWith(color: fg),
                  ),
                ),
                SizedBox(
                  height: lineH(18, 13, 1.3),
                  child: hours[i].precipProb >= 30
                      ? Text(
                          '${hours[i].precipProb}%',
                          style: AppText.bodySmall.copyWith(
                            color: AppColors.blue,
                            fontWeight: FontWeight.w500,
                            height: 1.3,
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// 搜索结果顶部的目的地天气：一句话结论 + 未来 7 天。
/// 弱网/离线时只展示已缓存内容，没有缓存则静默隐藏。
class DestinationWeatherCard extends StatefulWidget {
  const DestinationWeatherCard({super.key, required this.keyword});

  final String keyword;

  @override
  State<DestinationWeatherCard> createState() => _DestinationWeatherCardState();
}

class _DestinationWeatherCardState extends State<DestinationWeatherCard> {
  GeoPlace? _place;
  WeatherSnapshot? _snapshot;
  bool _started = false;
  int _token = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _load();
    }
  }

  @override
  void didUpdateWidget(covariant DestinationWeatherCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.keyword != widget.keyword) {
      setState(() {
        _place = null;
        _snapshot = null;
      });
      _load();
    }
  }

  Future<void> _load() async {
    final token = ++_token;
    final kw = widget.keyword.trim();
    if (kw.isEmpty || kw.contains('://') || kw.toLowerCase().contains('2bulu.com')) return;
    final place = await WeatherService.instance.geocode(kw);
    if (!mounted || token != _token || place == null) return;
    setState(() => _place = place);
    final cached = await WeatherService.instance.peek(place.lat, place.lng);
    if (!mounted || token != _token) return;
    if (cached != null && !cached.isEmpty) {
      setState(() => _snapshot = cached);
    }
    final fresh = await WeatherService.instance.refresh(place.lat, place.lng);
    if (!mounted || token != _token || fresh == null || fresh.isEmpty) return;
    setState(() => _snapshot = fresh);
  }

  @override
  Widget build(BuildContext context) {
    final place = _place;
    final snap = _snapshot;
    if (place == null || snap == null || snap.isEmpty) {
      return const SizedBox.shrink();
    }
    final days = snap.days.take(7).toList();
    final advice = snap.advice(hours: 6);
    return FadeSlideIn(
      key: ValueKey('wx-${widget.keyword}'),
      offset: 8,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: SectionCard(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      place.displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.label.copyWith(color: AppColors.ink),
                    ),
                  ),
                  Text(
                    '今天起 7 天',
                    style: AppText.bodySmall.copyWith(color: AppColors.inkSub),
                  ),
                ],
              ),
              if (advice.isNotEmpty) ...[
                const SizedBox(height: 7),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(AppIcons.partlyCloudy, size: 14, color: AppColors.sunrise),
                    const SizedBox(width: 5),
                    Expanded(
                      child: Text(
                        advice,
                        style: AppText.label.copyWith(color: AppColors.ink, height: 1.35),
                      ),
                    ),
                  ],
                ),
              ],
              if (days.isNotEmpty) ...[
                const SizedBox(height: 10),
                const Divider(height: 0.5, thickness: 0.5, color: AppColors.line),
                const SizedBox(height: 9),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (var i = 0; i < days.length; i++) ...[
                      if (i > 0)
                        Container(
                          width: 0.5,
                          height: 78 * MediaQuery.textScalerOf(context).scale(1),
                          color: AppColors.line,
                        ),
                      Expanded(child: _DayCell(d: days[i])),
                    ],
                  ],
                ),
                const SizedBox(height: 9),
                Text(
                  '未来 7 天预报 · 更新于 ${formatShortDateTime(snap.at)}',
                  style: AppText.bodySmall.copyWith(
                    color: AppColors.inkTertiary,
                    height: 1.35,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _DayCell extends StatelessWidget {
  const _DayCell({required this.d});

  final DayWeather d;

  @override
  Widget build(BuildContext context) {
    final g = weatherGlyph(d.code);
    final scaler = MediaQuery.textScalerOf(context);
    double lineH(double min, double size, double height) =>
        math.max(min, scaler.scale(size) * height);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          height: lineH(17, 13, 1.4),
          child: Text(
            d.weekday,
            style: AppText.bodySmall.copyWith(color: AppColors.inkSub),
          ),
        ),
        SizedBox(
          height: 25,
          child: Center(child: Icon(g.icon, size: 18, color: g.color)),
        ),
        SizedBox(
          height: lineH(17, 13, 1.3),
          child: Text(
            '${d.maxTemp.round()}°',
            style: AppText.label.copyWith(color: AppColors.ink),
          ),
        ),
        SizedBox(
          height: lineH(17, 13, 1.4),
          child: Text(
            '${d.minTemp.round()}°',
            style: AppText.bodySmall.copyWith(color: AppColors.inkSub),
          ),
        ),
      ],
    );
  }
}
