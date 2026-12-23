import 'package:flutter/material.dart';

import '../models/track_models.dart';
import '../theme.dart';

/// 轨迹强度徽标：首页卡片与路网列表共用同一套取数、文案和配色。
/// 优先使用站点难度，没有时按距离与爬升推导强度；文案只保留等级本身，不加前缀。
class TrackGradeBadge extends StatelessWidget {
  const TrackGradeBadge({
    super.key,
    required this.label,
    required this.color,
  });

  final String label;
  final Color color;

  static ({String label, Color color})? resolve({
    String? difficultyName,
    double? distanceKm,
    double? ascentMeters,
  }) {
    final native = (difficultyName ?? '').trim();
    final label = native.isNotEmpty
        ? native
        : intensityLabelOf(
            distanceKm: distanceKm,
            ascentMeters: ascentMeters,
          );
    if (label == null || label.isEmpty) return null;
    return (label: label, color: _colorOf(label));
  }

  static Color _colorOf(String label) {
    if (label.contains('入门') ||
        label.contains('轻松') ||
        label.contains('休闲') ||
        label.contains('简单') ||
        label.contains('新手')) {
      return AppColors.gradeEasy;
    }
    if (label.contains('适中') ||
        label.contains('标准') ||
        label.contains('常规') ||
        label.contains('普通')) {
      return AppColors.gradeModerate;
    }
    if (label.contains('进阶') || label.contains('较难')) {
      return AppColors.gradeAdvanced;
    }
    if (label.contains('困难') ||
        label.contains('挑战') ||
        label.contains('高危') ||
        label.contains('极限')) {
      return AppColors.gradeHard;
    }
    return AppColors.inkSub;
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(AppRadius.pill),
      ),
      child: Text(
        label,
        maxLines: 1,
        style: AppText.captionStrong.copyWith(color: color, height: 1.2),
      ),
    );
  }
}