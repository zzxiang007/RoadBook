import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// 设计系统：「山野手记」——纸、墨、松、日出（一本被太阳晒着的山野路书）。
/// - 纸：暖米白等高线图纸，只做底与面；纸卡靠 0.5px 边线分层，不靠投影
/// - 墨：松烟墨文字与线性图标，承载所有读数与说明
/// - 松：主操作、选中态、未走轨迹
/// - 日出橙：唯一信号色（当前状态 / 主 CTA / 关键读数），一屏只出现一处
///
/// 纪律：状态色（偏航琥珀 / 危险砖红 / 定位湖蓝）只表达状态，不做装饰；
/// 海拔色阶只给海拔数据（轨迹着色、剖面曲线），不参与按钮与强调。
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

  /// 日出橙（logo 太阳）：唯一信号色——当前状态、主 CTA、关键读数，一屏只出现一处。
  static const Color sunrise = Color(0xFFE9763A);
  static const Color sunriseSoft = Color(0xFFFBE4D4);

  /// 日出橙在纸底上的文字版（对比度 ≥ 4.5:1）。
  static const Color sunriseInk = Color(0xFFB5501A);

  // 状态色：只表达状态，不做装饰
  /// 偏航 / 定位过期 / 警示（纸底文字与图标）。
  static const Color offRoute = Color(0xFFB25E00);
  /// 偏航警示底色。
  static const Color offRouteSoft = Color(0xFFFFF2DE);

  // 轨迹与等高线语义色（与地图配色共用）
  /// 已走轨迹：暖灰棕。
  static const Color trackWalked = Color(0xFF7C6B55);
  /// 等高线：计曲线 / 首曲线 / 海拔标注（棕墨）。
  static const Color contourIndex = Color(0x998A5A36);
  static const Color contourLine = Color(0x66A06B45);
  static const Color contourInk = Color(0xFF7A4A28);

  // 天空与水域
  static const Color sky = Color(0xFF3D7696);
  /// 定位湖蓝：只用于「我」/ 我的位置。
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

  /// 海拔色阶（低 → 高）：轨迹线与海拔剖面共用，低处松林绿、高处日出暖橙。
  static const List<Color> elevationRamp = [
    Color(0xFF2F9C7D),
    Color(0xFF5C9E66),
    Color(0xFFCBA046),
    Color(0xFFE9763A),
  ];

  /// [elevationRamp] 对应的归一化海拔位置（0~1）。
  static const List<double> elevationStops = [0.0, 0.38, 0.72, 1.0];

  /// 归一化海拔（0~1）映射到色阶颜色。
  static Color elevationColor(double t) {
    final v = t.clamp(0.0, 1.0);
    for (var i = 1; i < elevationStops.length; i++) {
      if (v <= elevationStops[i]) {
        final span = elevationStops[i] - elevationStops[i - 1];
        final f = span <= 0 ? 0.0 : (v - elevationStops[i - 1]) / span;
        return Color.lerp(elevationRamp[i - 1], elevationRamp[i], f)!;
      }
    }
    return elevationRamp.last;
  }
}

/// 渐变只保留一处：头图与详情核心数据卡共用的深林渐变。其余一律用实色。
class AppGradients {
  /// 深林渐变：头图、核心数据卡
  static const LinearGradient forest = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFF093B2E), Color(0xFF0D6350), Color(0xFF168067)],
  );
}

/// 浮层一档影：只给盖在内容之上的东西（地图浮件、底部面板、toast）。纸卡无影。
class AppShadows {
  static const List<BoxShadow> floating = [
    BoxShadow(color: Color(0x2B0A3F31), blurRadius: 26, offset: Offset(0, 9)),
  ];
}

/// 圆角只留三档：卡片 20、控件 14、胶囊全圆。
class AppRadius {
  static const double card = 20;
  static const double control = 14;
  static const double pill = 999;
}

/// 字体：中文走系统黑体（由设备提供最佳字形），数字与拉丁读数用凝缩仪表体，
/// 靠「凝缩体 + 等宽数字」与中文拉开强对比（Barlow Condensed，SIL OFL 1.1）。
class AppFonts {
  static const String numeric = 'BarlowCondensed';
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

/// 字号阶梯只取四档：34 / 22 / 15 / 11；字重取两端 400 / 700 / 800。
/// 数字读数统一用 [metricHero] / [metric] / [metricSmall]（凝缩体 + 等宽数字）。
class AppText {
  static const TextStyle largeTitle = TextStyle(
    fontSize: 34,
    fontWeight: FontWeight.w800,
    letterSpacing: -0.5,
    color: AppColors.textMain,
    height: 1.12,
  );
  static const TextStyle title = TextStyle(
    fontSize: 22,
    fontWeight: FontWeight.w800,
    letterSpacing: -0.3,
    color: AppColors.textMain,
    height: 1.2,
  );
  static const TextStyle headline = TextStyle(
    fontSize: 15,
    fontWeight: FontWeight.w700,
    color: AppColors.textMain,
    height: 1.3,
  );
  static const TextStyle body = TextStyle(
    fontSize: 15,
    fontWeight: FontWeight.w400,
    color: AppColors.textMain,
    height: 1.45,
  );
  static const TextStyle caption = TextStyle(
    fontSize: 11,
    fontWeight: FontWeight.w500,
    letterSpacing: 0.2,
    color: AppColors.textTertiary,
    height: 1.3,
  );

  /// 核心读数（详情主距离）：42 / 800。
  static const TextStyle metricHero = TextStyle(
    fontFamily: AppFonts.numeric,
    fontSize: 42,
    fontWeight: FontWeight.w800,
    height: 1.0,
    letterSpacing: -0.5,
    color: AppColors.textMain,
    fontFeatures: [FontFeature.tabularFigures()],
  );

  /// 次级读数（行进主指标、汇总数字）：22 / 800。
  static const TextStyle metric = TextStyle(
    fontFamily: AppFonts.numeric,
    fontSize: 22,
    fontWeight: FontWeight.w800,
    height: 1.1,
    color: AppColors.textMain,
    fontFeatures: [FontFeature.tabularFigures()],
  );

  /// 行内读数（卡片距离、列表数值）：15 / 700。
  static const TextStyle metricSmall = TextStyle(
    fontFamily: AppFonts.numeric,
    fontSize: 15,
    fontWeight: FontWeight.w700,
    height: 1.15,
    color: AppColors.textMain,
    fontFeatures: [FontFeature.tabularFigures()],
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
      bodyMedium: TextStyle(color: AppColors.ink, fontSize: 15, height: 1.35),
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
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.card)),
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
