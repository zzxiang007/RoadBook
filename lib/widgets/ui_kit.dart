import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../theme.dart';
import 'alpine_decor.dart';
import 'outdoor_icons.dart';
import 'outdoor_states.dart';

/// iOS 风格可按压容器：按下缩放 + 轻微变暗，松开回弹，无 Material 水波纹。
class AppPressable extends StatefulWidget {
  const AppPressable({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.borderRadius,
    this.pressedScale = 0.97,
    this.haptic = true,
    this.semanticLabel,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final BorderRadius? borderRadius;
  final double pressedScale;
  final bool haptic;
  final String? semanticLabel;

  @override
  State<AppPressable> createState() => _AppPressableState();
}

class _AppPressableState extends State<AppPressable>
    with SingleTickerProviderStateMixin {
  late final AnimationController _press;
  bool _down = false;

  @override
  void initState() {
    super.initState();
    _press = AnimationController(
      vsync: this,
      duration: AppMotion.press,
      animationBehavior: AnimationBehavior.preserve,
    );
  }

  @override
  void dispose() {
    _press.dispose();
    super.dispose();
  }

  void _setDown(bool v) {
    if (_down == v) return;
    _down = v;
    if (v) {
      _press.forward();
    } else {
      _press.reverse();
    }
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null || widget.onLongPress != null;
    return Semantics(
      button: enabled,
      label: widget.semanticLabel,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: enabled ? (_) => _setDown(true) : null,
        onTapUp: enabled ? (_) => _setDown(false) : null,
        onTapCancel: enabled ? () => _setDown(false) : null,
        onTap: enabled
            ? () {
                if (widget.haptic) AppHaptics.light();
                widget.onTap?.call();
              }
            : null,
        onLongPress: widget.onLongPress == null
            ? null
            : () {
                if (widget.haptic) AppHaptics.light();
                widget.onLongPress!.call();
              },
        child: AnimatedBuilder(
          animation: _press,
          child: widget.child,
          builder: (_, child) {
            final t = Curves.easeOut.transform(_press.value);
            final targetScale = _down && enabled ? widget.pressedScale : 1.0;
            final scale = 1.0 + (targetScale - 1.0) * t;
            final opacity = 1.0 - 0.08 * t;
            return Opacity(
              opacity: opacity,
              child: Transform.scale(scale: scale, child: child),
            );
          },
        ),
      ),
    );
  }
}

/// 玻璃材质表面（Liquid Glass 风格）：半透明 + 背景模糊 + 高光细边。
class GlassSurface extends StatelessWidget {
  const GlassSurface({
    super.key,
    required this.child,
    this.borderRadius = const BorderRadius.all(Radius.circular(AppRadius.pill)),
    this.padding = EdgeInsets.zero,
    this.blur = 24,
    this.tint = AppColors.glassTint,
    this.borderColor = AppColors.glassBorder,
    this.shadow = true,
  });

  final Widget child;
  final BorderRadius borderRadius;
  final EdgeInsetsGeometry padding;
  final double blur;
  final Color tint;
  final Color borderColor;
  final bool shadow;

  @override
  Widget build(BuildContext context) {
    final box = DecoratedBox(
      decoration: BoxDecoration(
        color: tint,
        borderRadius: borderRadius,
        border: Border.all(color: borderColor, width: 0.9),
        boxShadow: shadow ? AppShadows.floating : null,
      ),
      child: Padding(padding: padding, child: child),
    );
    // blur <= 0 时不套 BackdropFilter，避免叠在动态地图上反复做背景模糊
    if (blur <= 0) return box;
    return ClipRRect(
      borderRadius: borderRadius,
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur),
        child: box,
      ),
    );
  }
}

/// 玻璃圆形图标按钮（44×44，符合最小点击区域）。
class GlassIconButton extends StatelessWidget {
  const GlassIconButton({
    super.key,
    required this.icon,
    required this.onTap,
    this.tooltip,
    this.iconSize = 20,
    this.iconColor = AppColors.ink,
    this.size = 44,
    this.tint = AppColors.glassTint,
    this.borderColor = AppColors.glassBorder,
    this.shadow = true,
  });

  final IconData icon;
  final VoidCallback? onTap;
  final String? tooltip;
  final double iconSize;
  final Color iconColor;
  final double size;
  final Color tint;
  final Color borderColor;
  final bool shadow;

  @override
  Widget build(BuildContext context) {
    final btn = AppPressable(
      onTap: onTap,
      pressedScale: 0.92,
      semanticLabel: tooltip,
      borderRadius: BorderRadius.circular(size / 2),
      child: GlassSurface(
        borderRadius: BorderRadius.circular(size / 2),
        padding: EdgeInsets.zero,
        blur: 0,
        tint: tint,
        borderColor: borderColor,
        shadow: shadow,
        child: SizedBox(
          width: size,
          height: size,
          child: Center(
            child: Icon(icon, size: iconSize, color: iconColor),
          ),
        ),
      ),
    );
    return tooltip == null ? btn : Tooltip(message: tooltip!, child: btn);
  }
}

/// iOS 分组卡片容器。
class SectionCard extends StatelessWidget {
  const SectionCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.radius = AppRadius.card,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: padding,
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: AppColors.lineSoft, width: 0.5),
      ),
      child: child,
    );
  }
}

/// iOS 分组列表标题（小号次要文字）。
class SectionHeader extends StatelessWidget {
  const SectionHeader({super.key, required this.title, this.trailing});

  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
      child: Row(
        children: [
          const AlpineRidgeGlyph(size: 15),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              title,
              style: AppText.headline.copyWith(color: AppColors.forestDeep, letterSpacing: 0.2),
            ),
          ),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

/// iOS 导航栏返回按钮（chevron.left，44×44 点击区）。
class IosBackButton extends StatelessWidget {
  const IosBackButton({super.key, this.onTap, this.color = AppColors.forest, this.glass = false});

  final VoidCallback? onTap;
  final Color color;
  final bool glass;

  @override
  Widget build(BuildContext context) {
    final handle = onTap ??
        () {
          if (Navigator.of(context).canPop()) Navigator.of(context).pop();
        };
    final icon = Padding(
      padding: const EdgeInsets.only(right: 2),
      child: Icon(AppIcons.back, size: 24, color: color),
    );
    if (glass) {
      return GlassIconButton(icon: AppIcons.back, onTap: handle, tooltip: '返回');
    }
    return AppPressable(
      onTap: handle,
      semanticLabel: '返回',
      borderRadius: BorderRadius.circular(22),
      child: SizedBox(width: 44, height: 44, child: Center(child: icon)),
    );
  }
}

/// iOS 风格空态 / 错误 / 加载态：全屏与紧凑内嵌共用同一套字号、图标与操作按钮。
class IosStateView extends StatelessWidget {
  const IosStateView({
    super.key,
    this.loading = false,
    this.icon,
    this.iconColor = AppColors.inkSub,
    required this.title,
    this.message,
    this.actions = const [],
    this.scrollable = true,
    this.compact = false,
  });

  final bool loading;
  final IconData? icon;
  final Color iconColor;
  final String title;
  final String? message;
  final List<Widget> actions;
  final bool scrollable;

  /// 列表内嵌 / 卡片内使用的紧凑空态：不占整屏，仍保留统一图标、标题与操作。
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final Widget content;
    if (compact) {
      content = Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 22),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (loading)
              const AlpineLoader(size: 36)
            else if (icon != null)
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: AppColors.surfaceAlt,
                  shape: BoxShape.circle,
                  border: Border.all(color: AppColors.lineSoft, width: 0.8),
                ),
                child: Icon(icon, size: 25, color: iconColor),
              ),
            const SizedBox(height: 12),
            Text(
              title,
              textAlign: TextAlign.center,
              style: AppText.title.copyWith(color: AppColors.ink),
            ),
            if (message != null) ...[
              const SizedBox(height: 6),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 320),
                child: Text(
                  message!,
                  textAlign: TextAlign.center,
                  style: AppText.body.copyWith(
                    color: AppColors.inkSub,
                    height: 1.45,
                  ),
                ),
              ),
            ],
            if (actions.isNotEmpty) ...[
              const SizedBox(height: 16),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                alignment: WrapAlignment.center,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: actions,
              ),
            ],
          ],
        ),
      );
    } else {
      content = Padding(
        padding: const EdgeInsets.symmetric(horizontal: 36, vertical: 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (loading)
              const AlpineLoader(size: 64)
            else if (icon != null)
              AlpineEmblem(icon: icon, iconColor: iconColor),
            const SizedBox(height: 18),
            Text(
              title,
              textAlign: TextAlign.center,
              style: AppText.title.copyWith(color: AppColors.ink),
            ),
            if (message != null) ...[
              const SizedBox(height: 6),
              Text(
                message!,
                textAlign: TextAlign.center,
                style: AppText.body.copyWith(
                  color: AppColors.inkSub,
                  height: 1.45,
                ),
              ),
            ],
            if (actions.isNotEmpty) ...[
              const SizedBox(height: 20),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                alignment: WrapAlignment.center,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: actions,
              ),
            ],
          ],
        ),
      );
    }
    if (!scrollable) return Center(child: content);
    return Center(
      child: SingleChildScrollView(
        physics: const BouncingScrollPhysics(),
        child: content,
      ),
    );
  }
}

/// 空态 / 错误态里的统一操作按钮：主操作松林绿实色，次操作纸张描边，44 高触控区。
class AppStateButton extends StatelessWidget {
  const AppStateButton({
    super.key,
    required this.label,
    this.onPressed,
    this.primary = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    return Semantics(
      button: true,
      enabled: enabled,
      child: AppPressable(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(AppRadius.pill),
        pressedScale: 0.97,
        haptic: enabled,
        semanticLabel: label,
        child: AnimatedOpacity(
          duration: AppMotion.fast,
          opacity: enabled ? 1 : 0.45,
          child: Container(
            constraints: const BoxConstraints(minHeight: 44),
            padding: const EdgeInsets.symmetric(horizontal: 18),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: primary ? AppColors.forest : AppColors.surface,
              borderRadius: BorderRadius.circular(AppRadius.pill),
              border: Border.all(
                color: primary ? AppColors.forest : AppColors.lineSoft,
                width: 1,
              ),
            ),
            child: Text(
              label,
              style: AppText.label.copyWith(
                color: primary ? AppColors.snow : AppColors.forest,
                height: 1.2,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 内嵌提示的语义色：中性说明 / 离线与提示 / 警示 / 失败。
enum AppStateTone { neutral, info, warning, error }

/// 内嵌状态条：统一承载离线提示、局部错误、地图空结果与底图降级说明。
class AppStateNotice extends StatelessWidget {
  const AppStateNotice({
    super.key,
    required this.icon,
    required this.title,
    this.message,
    this.tone = AppStateTone.neutral,
    this.actionLabel,
    this.onAction,
    this.floating = false,
  });

  final IconData icon;
  final String title;
  final String? message;
  final AppStateTone tone;
  final String? actionLabel;
  final VoidCallback? onAction;

  /// 地图浮层使用玻璃表面，页面内嵌使用纸面浅底。
  final bool floating;

  Color get _iconColor => switch (tone) {
    AppStateTone.neutral => AppColors.inkSub,
    AppStateTone.info => AppColors.forest,
    AppStateTone.warning => AppColors.offRoute,
    AppStateTone.error => AppColors.danger,
  };

  Color get _titleColor => switch (tone) {
    AppStateTone.neutral => AppColors.ink,
    AppStateTone.info => AppColors.forestDeep,
    AppStateTone.warning => AppColors.offRoute,
    AppStateTone.error => AppColors.danger,
  };

  Color get _actionColor => switch (tone) {
    AppStateTone.warning => AppColors.offRoute,
    AppStateTone.error => AppColors.danger,
    AppStateTone.neutral || AppStateTone.info => AppColors.forest,
  };

  Color get _borderColor => switch (tone) {
    AppStateTone.neutral => AppColors.lineSoft,
    AppStateTone.info => AppColors.forest.withValues(alpha: 0.18),
    AppStateTone.warning => AppColors.offRoute.withValues(alpha: 0.24),
    AppStateTone.error => AppColors.danger.withValues(alpha: 0.22),
  };

  Color get _backgroundColor => switch (tone) {
    AppStateTone.neutral => AppColors.surface,
    AppStateTone.info => AppColors.forest.withValues(alpha: 0.08),
    AppStateTone.warning => AppColors.offRouteSoft,
    AppStateTone.error => AppColors.danger.withValues(alpha: 0.07),
  };

  @override
  Widget build(BuildContext context) {
    final hasAction = actionLabel != null;
    final row = Row(
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Icon(icon, size: 18, color: _iconColor),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                style: AppText.label.copyWith(color: _titleColor),
              ),
              if (message != null) ...[
                const SizedBox(height: 2),
                Text(
                  message!,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.bodySmall.copyWith(color: AppColors.inkSub),
                ),
              ],
            ],
          ),
        ),
        if (hasAction) ...[
          const SizedBox(width: 4),
          AppPressable(
            onTap: onAction,
            borderRadius: BorderRadius.circular(10),
            semanticLabel: actionLabel,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Center(
                  child: Text(
                    actionLabel!,
                    style: AppText.label.copyWith(
                      color: onAction == null
                          ? AppColors.inkTertiary
                          : _actionColor,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );

    if (floating) {
      return GlassSurface(
        borderRadius: BorderRadius.circular(18),
        blur: 10,
        tint: _backgroundColor.withValues(alpha: 0.94),
        borderColor: _borderColor,
        padding: EdgeInsets.fromLTRB(12, 8, hasAction ? 4 : 12, 8),
        child: row,
      );
    }
    return Container(
      padding: EdgeInsets.fromLTRB(12, 8, hasAction ? 4 : 12, 8),
      decoration: BoxDecoration(
        color: _backgroundColor,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _borderColor, width: 1),
      ),
      child: row,
    );
  }
}

/// 列表分页页脚：加载更多、加载中、失败重试、没有更多共用同一视觉与触控区。
class AppLoadMoreFooter extends StatelessWidget {
  const AppLoadMoreFooter({
    super.key,
    required this.hasMore,
    required this.loading,
    this.errorMessage,
    this.canRetry = true,
    this.showDone = true,
    required this.onLoadMore,
    required this.onRetry,
  });

  final bool hasMore;
  final bool loading;
  final String? errorMessage;
  final bool canRetry;
  final bool showDone;
  final VoidCallback onLoadMore;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    Widget content;
    if (loading) {
      content = const AlpineLoader(size: 20);
    } else if (errorMessage != null) {
      content = Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(AppIcons.warning, size: 15, color: AppColors.danger),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              errorMessage!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppText.bodySmall.copyWith(color: AppColors.inkSub),
            ),
          ),
          if (canRetry)
            AppPressable(
              onTap: onRetry,
              borderRadius: BorderRadius.circular(10),
              semanticLabel: '重试加载更多',
              child: ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Text(
                      '重试',
                      style: AppText.label.copyWith(color: AppColors.forest),
                    ),
                  ),
                ),
              ),
            ),
        ],
      );
    } else if (!hasMore) {
      content = showDone
          ? Text(
              '没有更多了',
              style: AppText.bodySmall.copyWith(color: AppColors.inkTertiary),
            )
          : const SizedBox.shrink();
    } else {
      content = AppPressable(
        onTap: onLoadMore,
        borderRadius: BorderRadius.circular(10),
        semanticLabel: '加载更多',
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Text(
                '加载更多',
                style: AppText.label.copyWith(color: AppColors.forest),
              ),
            ),
          ),
        ),
      );
    }
    return SizedBox(
      height: 48,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: content,
        ),
      ),
    );
  }
}

/// iOS 风格轻提示（悬浮胶囊）。[bottom] 可抬高到悬浮按钮上方，避免挡住按钮点击。
void showIosToast(BuildContext context, String text, {double bottom = 24}) {
  final messenger = ScaffoldMessenger.of(context);
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(
    SnackBar(
      content: Text(text, textAlign: TextAlign.center),
      duration: const Duration(milliseconds: 1800),
      margin: EdgeInsets.fromLTRB(40, 0, 40, bottom),
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
      behavior: SnackBarBehavior.floating,
      backgroundColor: AppColors.forestDeep.withValues(alpha: 0.95),
      elevation: 0,
      shape: const StadiumBorder(),
    ),
  );
}

/// 主操作按钮：松林绿实色胶囊（无渐变、无投影，靠色块本身成为页面唯一主行动）。
class AlpinePrimaryButton extends StatelessWidget {
  const AlpinePrimaryButton({
    super.key,
    required this.label,
    this.onPressed,
    this.busy = false,
    this.busyLabel,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool busy;
  final String? busyLabel;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null && !busy;
    return AppPressable(
      onTap: enabled ? onPressed : null,
      borderRadius: BorderRadius.circular(999),
      pressedScale: 0.98,
      child: AnimatedOpacity(
        duration: AppMotion.fast,
        opacity: enabled || busy ? 1 : 0.55,
        child: Container(
          height: 52,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: AppColors.forest,
            borderRadius: BorderRadius.circular(AppRadius.pill),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (busy) ...[
                const AlpineLoader(size: 20, onDark: true),
                const SizedBox(width: 10),
              ],
              Text(
                busy ? (busyLabel ?? label) : label,
                style: AppText.nav.copyWith(letterSpacing: 0.6, color: AppColors.snow),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
