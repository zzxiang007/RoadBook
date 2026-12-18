import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// 设计系统：「山野手记」——保留 iOS 式的克制与手感，
/// 把品牌 logo 里的高山、森林、日出与等高线纸感延伸到整个应用。
/// - 底色：等高线地图纸（暖米白），不再是系统冷灰
/// - 主色：松林绿（来自 logo 山体），深松绿用于头图与核心数据卡
/// - 点缀：日出橙（logo 太阳）、苔藓灰绿作为次级文字
class AppColors {
  // 森林色阶（来自 logo）
  static const Color forestDeep = Color(0xFF0A3F31);
  static const Color forest = Color(0xFF0D6B52);
  static const Color forestMid = Color(0xFF128767);
  static const Color forestLight = Color(0xFF2F9C7D);
  static const Color moss = Color(0xFF4D7460);
  static const Color mossSoft = Color(0xFFC9DACD);

  // 纸张与卡片（暖米白，带一点等高线图纸的暖调）
  static const Color paper = Color(0xFFF3F0E6);
  static const Color paperDeep = Color(0xFFE9E4D4);
  static const Color surface = Color(0xFFFCFAF4);
  static const Color surfaceAlt = Color(0xFFEFEBDD);
  static const Color snow = Color(0xFFFFFDF7);

  // 松烟墨文字（次级文字保证在纸底上对比度 ≥ 4.5:1）
  static const Color ink = Color(0xFF14291F);
  static const Color inkSub = Color(0xFF405448);
  static const Color inkTertiary = Color(0xFF5C6E62);

  // 日出橙（logo 太阳）
  static const Color sunrise = Color(0xFFE9763A);
  static const Color sunriseSoft = Color(0xFFFBE4D4);

  // 天空与水域
  static const Color sky = Color(0xFF3D7696);
  static const Color blue = Color(0xFF1B6FBF);
  static const Color danger = Color(0xFFB23B2D);

  static const Color line = Color(0xFFD8CFBB);
  static const Color lineSoft = Color(0xFFE6DECC);

  // 玻璃材质（暖纸玻璃，用于地图浮层）：高不透明度 + 实体边线，保证浅底图上边界清晰
  static const Color glassTint = Color(0xF5FCFAF4);
  static const Color glassBorder = Color(0xFFD8CFBB);

  // 兼容旧命名
  static const Color tint = forest;
  static const Color tintDark = forestDeep;
  static const Color accent = sunrise;
  static const Color background = paper;
  static const Color fill = surfaceAlt;
  static const Color fillStrong = paperDeep;
  static const Color textMain = ink;
  static const Color textSub = inkSub;
  static const Color textTertiary = inkTertiary;
  static const Color mapCasing = surface;
}

class AppGradients {
  /// 深林渐变：头图、核心数据卡
  static const LinearGradient forest = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFF093B2E), Color(0xFF0D6350), Color(0xFF168067)],
  );

  /// 浅林渐变：图标底、小面积强调
  static const LinearGradient forestSoft = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFF17745B), Color(0xFF2C967A)],
  );

  /// 日出橙渐变：热门入口
  static const LinearGradient sunrise = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFFF08A4B), Color(0xFFE4652D)],
  );

  /// 纸张底纹：页面极浅的上下明暗过渡
  static const LinearGradient paper = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [Color(0xFFF6F3EA), Color(0xFFF1EEE2)],
  );
}

class AppShadows {
  static const List<BoxShadow> card = [
    BoxShadow(color: Color(0x1A0A3F31), blurRadius: 18, offset: Offset(0, 6)),
  ];
  static const List<BoxShadow> floating = [
    BoxShadow(color: Color(0x2B0A3F31), blurRadius: 26, offset: Offset(0, 9)),
  ];
  static const List<BoxShadow> glass = [
    BoxShadow(color: Color(0x2E0A3F31), blurRadius: 18, offset: Offset(0, 5)),
  ];
}

class AppRadius {
  static const double card = 20;
  static const double control = 14;
  static const double sheet = 26;
  static const double thumb = 14;
  static const double pill = 999;
}

/// iOS 风格动效：短促、可打断、带轻微弹性。
class AppMotion {
  static const Duration press = Duration(milliseconds: 140);
  static const Duration fast = Duration(milliseconds: 220);
  static const Duration normal = Duration(milliseconds: 320);
  static const Duration sheet = Duration(milliseconds: 380);
  static const Curve easeOut = Cubic(0.22, 1, 0.36, 1);
  static const Curve standard = Cubic(0.32, 0.72, 0, 1);
}

/// 触感反馈：与 iOS HIG 对齐。
class AppHaptics {
  static void selection() => HapticFeedback.selectionClick();
  static void light() => HapticFeedback.lightImpact();
  static void medium() => HapticFeedback.mediumImpact();
  static void success() => HapticFeedback.mediumImpact();
  static void warning() => HapticFeedback.selectionClick();
  static void error() => HapticFeedback.heavyImpact();
}

class AppText {
  static const TextStyle largeTitle = TextStyle(
    fontSize: 34,
    fontWeight: FontWeight.w700,
    letterSpacing: -0.4,
    color: AppColors.textMain,
    height: 1.15,
  );
  static const TextStyle title = TextStyle(
    fontSize: 22,
    fontWeight: FontWeight.w700,
    letterSpacing: -0.2,
    color: AppColors.textMain,
    height: 1.25,
  );
  static const TextStyle headline = TextStyle(
    fontSize: 17,
    fontWeight: FontWeight.w600,
    color: AppColors.textMain,
    height: 1.3,
  );
  static const TextStyle body = TextStyle(
    fontSize: 17,
    fontWeight: FontWeight.w400,
    color: AppColors.textMain,
    height: 1.35,
  );
  static const TextStyle callout = TextStyle(
    fontSize: 16,
    fontWeight: FontWeight.w400,
    color: AppColors.textMain,
    height: 1.35,
  );
  static const TextStyle subhead = TextStyle(
    fontSize: 15,
    fontWeight: FontWeight.w400,
    color: AppColors.textMain,
    height: 1.35,
  );
  static const TextStyle footnote = TextStyle(
    fontSize: 13,
    fontWeight: FontWeight.w400,
    color: AppColors.textSub,
    height: 1.35,
  );
  static const TextStyle caption = TextStyle(
    fontSize: 12,
    fontWeight: FontWeight.w400,
    color: AppColors.textSub,
    height: 1.3,
  );
  static const TextStyle caption2 = TextStyle(
    fontSize: 11,
    fontWeight: FontWeight.w400,
    color: AppColors.textSub,
    height: 1.25,
  );
}

CupertinoThemeData buildCupertinoTheme() {
  return const CupertinoThemeData(
    brightness: Brightness.light,
    primaryColor: AppColors.forest,
    primaryContrastingColor: AppColors.snow,
    scaffoldBackgroundColor: AppColors.paper,
    barBackgroundColor: AppColors.paper,
    textTheme: CupertinoTextThemeData(
      primaryColor: AppColors.forest,
      textStyle: TextStyle(fontSize: 17, color: AppColors.textMain, height: 1.35),
    ),
  );
}

ThemeData buildAppTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: AppColors.forest,
    primary: AppColors.forest,
    secondary: AppColors.sunrise,
    surface: AppColors.surface,
    brightness: Brightness.light,
  ).copyWith(
    surface: AppColors.surface,
    onSurface: AppColors.ink,
    error: AppColors.danger,
  );

  final transitions = PageTransitionsTheme(
    builders: {
      TargetPlatform.android: const CupertinoPageTransitionsBuilder(),
      TargetPlatform.iOS: const CupertinoPageTransitionsBuilder(),
      TargetPlatform.macOS: const CupertinoPageTransitionsBuilder(),
      TargetPlatform.windows: const CupertinoPageTransitionsBuilder(),
      TargetPlatform.linux: const CupertinoPageTransitionsBuilder(),
      TargetPlatform.fuchsia: const CupertinoPageTransitionsBuilder(),
    },
  );

  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: AppColors.paper,
    pageTransitionsTheme: transitions,
    platform: TargetPlatform.iOS,
    splashFactory: NoSplash.splashFactory,
    highlightColor: Colors.transparent,
    hoverColor: Colors.transparent,
    appBarTheme: const AppBarTheme(
      backgroundColor: AppColors.paper,
      foregroundColor: AppColors.ink,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: true,
      toolbarHeight: 44,
      titleTextStyle: TextStyle(
        color: AppColors.ink,
        fontSize: 17,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.2,
      ),
      iconTheme: IconThemeData(color: AppColors.ink, size: 22),
      actionsIconTheme: IconThemeData(color: AppColors.ink, size: 22),
      systemOverlayStyle: SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.dark,
        statusBarBrightness: Brightness.light,
        systemNavigationBarColor: AppColors.paper,
        systemNavigationBarIconBrightness: Brightness.dark,
      ),
    ),
    textTheme: const TextTheme(
      bodyMedium: TextStyle(color: AppColors.ink, fontSize: 16, height: 1.35),
      bodySmall: TextStyle(color: AppColors.inkSub, fontSize: 13, height: 1.35),
      titleMedium: TextStyle(color: AppColors.ink, fontSize: 17, fontWeight: FontWeight.w600),
      titleLarge: TextStyle(color: AppColors.ink, fontSize: 22, fontWeight: FontWeight.w700),
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: AppColors.forest,
      selectionColor: AppColors.forest.withValues(alpha: 0.20),
      selectionHandleColor: AppColors.forest,
    ),
    dividerTheme: const DividerThemeData(color: AppColors.line, thickness: 0.5, space: 0.5),
    dialogTheme: DialogThemeData(
      backgroundColor: AppColors.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: const BorderSide(color: AppColors.lineSoft, width: 1),
      ),
      titleTextStyle: const TextStyle(
        fontSize: 17,
        fontWeight: FontWeight.w700,
        color: AppColors.ink,
      ),
      contentTextStyle: const TextStyle(fontSize: 13, color: AppColors.inkSub, height: 1.4),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: AppColors.paper,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      modalElevation: 0,
      showDragHandle: false,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.sheet)),
      ),
    ),
    cardTheme: CardThemeData(
      color: AppColors.surface,
      elevation: 0,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.card),
        side: const BorderSide(color: AppColors.lineSoft, width: 1),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 50),
        backgroundColor: AppColors.forest,
        foregroundColor: AppColors.snow,
        disabledBackgroundColor: AppColors.forest.withValues(alpha: 0.35),
        disabledForegroundColor: AppColors.snow.withValues(alpha: 0.85),
        shape: const StadiumBorder(),
        textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, letterSpacing: 0.3),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 44),
        side: const BorderSide(color: AppColors.line, width: 1),
        foregroundColor: AppColors.forest,
        backgroundColor: AppColors.surface,
        shape: const StadiumBorder(),
        textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: AppColors.forest,
        minimumSize: const Size(44, 44),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w500),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: AppColors.forestDeep.withValues(alpha: 0.94),
      contentTextStyle: const TextStyle(fontSize: 14, color: AppColors.snow),
      elevation: 0,
      shape: const StadiumBorder(),
      insetPadding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
    ),
  );
}
