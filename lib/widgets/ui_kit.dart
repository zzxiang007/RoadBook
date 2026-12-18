import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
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

class _AppPressableState extends State<AppPressable> {
  bool _down = false;

  void _setDown(bool v) {
    if (_down == v) return;
    setState(() => _down = v);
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
        child: AnimatedScale(
          scale: _down && enabled ? widget.pressedScale : 1.0,
          duration: AppMotion.press,
          curve: AppMotion.easeOut,
          child: AnimatedOpacity(
            opacity: _down && enabled ? 0.92 : 1.0,
            duration: AppMotion.press,
            curve: AppMotion.easeOut,
            child: widget.child,
          ),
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
        boxShadow: shadow ? AppShadows.glass : null,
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
    this.iconColor = AppColors.textMain,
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
        border: Border.all(color: AppColors.lineSoft, width: 1),
        boxShadow: AppShadows.card,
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
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: AppColors.forestDeep,
                letterSpacing: 0.2,
              ),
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
  const IosBackButton({super.key, this.onTap, this.color = AppColors.tint, this.glass = false});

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

/// iOS 风格空态 / 错误 / 加载态。
class IosStateView extends StatelessWidget {
  const IosStateView({
    super.key,
    this.loading = false,
    this.icon,
    this.iconColor = AppColors.textSub,
    required this.title,
    this.message,
    this.actions = const [],
    this.scrollable = true,
  });

  final bool loading;
  final IconData? icon;
  final Color iconColor;
  final String title;
  final String? message;
  final List<Widget> actions;
  final bool scrollable;

  @override
  Widget build(BuildContext context) {
    final content = Padding(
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
            style: const TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w600,
              color: AppColors.textMain,
            ),
          ),
          if (message != null) ...[
            const SizedBox(height: 6),
            Text(
              message!,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 14, color: AppColors.textSub, height: 1.45),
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
    if (!scrollable) return Center(child: content);
    return Center(
      child: SingleChildScrollView(
        physics: const BouncingScrollPhysics(),
        child: content,
      ),
    );
  }
}

/// iOS 风格轻提示（悬浮胶囊）。
void showIosToast(BuildContext context, String text) {
  final messenger = ScaffoldMessenger.of(context);
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(
    SnackBar(
      content: Text(text, textAlign: TextAlign.center),
      duration: const Duration(milliseconds: 1800),
      margin: const EdgeInsets.fromLTRB(40, 0, 40, 24),
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
      behavior: SnackBarBehavior.floating,
      backgroundColor: AppColors.forestDeep.withValues(alpha: 0.95),
      elevation: 0,
      shape: const StadiumBorder(),
    ),
  );
}

/// 主操作按钮：深林渐变胶囊，带轻微浮起阴影。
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
            gradient: AppGradients.forest,
            borderRadius: BorderRadius.circular(999),
            boxShadow: enabled ? AppShadows.floating : null,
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
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.6,
                  color: AppColors.snow,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
