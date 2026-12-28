import 'dart:ui' as ui;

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

  // 强度标识色阶（入门 → 挑战）：松绿 / 岩蓝 / 赭金 / 砖红，浅底深字。
  static const Color gradeEasy = forest;
  static const Color gradeModerate = Color(0xFF2C5F7A);
  static const Color gradeAdvanced = Color(0xFF8A5A00);
  static const Color gradeHard = danger;

  static const Color line = Color(0xFFD8CFBB);
  static const Color lineSoft = Color(0xFFE6DECC);

  // 玻璃材质（暖纸玻璃，用于地图浮层）：高不透明度 + 实体边线，保证浅底图上边界清晰
  static const Color glassTint = Color(0xF5FCFAF4);
  static const Color glassBorder = Color(0xFFD8CFBB);

  /// 天气图标（晴 / 多云 / 雷雨）的暖阳黄，只用于天气图标。
  static const Color sun = Color(0xFFF5A623);

  /// 降水雷达回波色阶（弱 → 强）。
  static const List<Color> radarRamp = [
    Color(0xFFB9F2FF),
    Color(0xFF7FD3F2),
    Color(0xFF3FA9D9),
    Color(0xFF0E7FB0),
    Color(0xFF005588),
  ];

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

  /// 坡度色阶（缓坡 → 极陡），与强度色阶同色系，只用于坡度着色与图例。
  static const List<Color> slopeRamp = [
    gradeEasy,
    gradeModerate,
    gradeAdvanced,
    gradeHard,
  ];
}

/// 海拔剖面统一画法：轨迹详情页完整剖面与徒步详情页紧凑剖面共用同一色阶与线型。
/// 渐变沿纵向与海拔一一对应：顶部高处日出暖橙、底部低处松林绿。
class AppElevationPaint {
  static const List<double> _fillAlphas = [0.03, 0.15, 0.24, 0.32];

  static List<double> get _yStops => [
        for (var i = AppColors.elevationStops.length - 1; i >= 0; i--)
          1.0 - AppColors.elevationStops[i],
      ];

  static List<Color> get _colors => [
        for (var i = AppColors.elevationRamp.length - 1; i >= 0; i--)
          AppColors.elevationRamp[i],
      ];

  /// 剖面折线描边。
  static Paint line(Rect area, {double strokeWidth = 2.6}) => Paint()
    ..shader = ui.Gradient.linear(
      area.topCenter,
      area.bottomCenter,
      _colors,
      _yStops,
    )
    ..style = PaintingStyle.stroke
    ..strokeWidth = strokeWidth
    ..strokeJoin = StrokeJoin.round
    ..strokeCap = StrokeCap.round;

  /// 剖面下方填充（同色阶、低不透明度）。
  static Paint fill(Rect area) => Paint()
    ..shader = ui.Gradient.linear(
      area.topCenter,
      area.bottomCenter,
      [
        for (var i = AppColors.elevationRamp.length - 1; i >= 0; i--)
          AppColors.elevationRamp[i].withValues(alpha: _fillAlphas[i]),
      ],
      _yStops,
    );

  /// 剖面线软阴影。
  static Paint shadow({double strokeWidth = 6.5}) => Paint()
    ..color = AppColors.forestDeep.withValues(alpha: 0.09)
    ..style = PaintingStyle.stroke
    ..strokeWidth = strokeWidth
    ..strokeJoin = StrokeJoin.round
    ..strokeCap = StrokeCap.round;
}

/// 插画色板：只给山野装饰画（头图山脊、空状态、登录页）使用，不参与界面语义。
class AppArt {
  static const Color mist = Color(0xFFDCEBE1);
  static const Color mistDeep = Color(0xFFBEDBCE);
  static const Color ridgeFar = Color(0xFF93BFA8);
  static const Color ridgeNear = Color(0xFF5F927A);
  static const Color ridgeShade = Color(0x6B3A9A7F);
  static const Color ridgeMid = Color(0xD10A5544);
  static const Color ridgeDark = Color(0xF2062F26);
  static const Color sunCore = Color(0xFFFFE3BC);
  static const Color sunGlow = Color(0xFFF59B52);
  static const Color sunHalo = Color(0xFFFFB877);
  static const Color dust = Color(0xFFFFD9A8);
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
  /// 浮层一档影：只给盖在内容之上的东西（地图浮件、底部面板、toast）。纸卡无影。
  static const List<BoxShadow> floating = [
    BoxShadow(color: Color(0x2B0A3F31), blurRadius: 26, offset: Offset(0, 9)),
  ];

  /// 小浮件（胶囊按钮、选中态分段控件）。
  static const List<BoxShadow> pill = [
    BoxShadow(color: Color(0x55000000), blurRadius: 6, offset: Offset(0, 2)),
  ];

  /// 地图标记与徽标：小半径贴地影。
  static const List<BoxShadow> marker = [
    BoxShadow(color: Color(0x40000000), blurRadius: 4, offset: Offset(0, 1)),
  ];

  /// 轻影（小圆点、浮钮、角标）。
  static const List<BoxShadow> tiny = [
    BoxShadow(color: Color(0x33000000), blurRadius: 3, offset: Offset(0, 1)),
  ];

  /// 柔和品牌影（圆形图标底座）。
  static const List<BoxShadow> soft = [
    BoxShadow(color: Color(0x330A3F31), blurRadius: 10, offset: Offset(0, 3)),
  ];

  /// 画布路径硬影（折线抬升）。
  static const Color canvasCasing = Color(0x40000000);
}

/// 圆角只留三档：卡片 20、控件 14、胶囊全圆。
class AppRadius {
  static const double card = 20;
  static const double control = 14;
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

/// 文字层级标准（全应用唯一来源，页面与组件不手写 fontSize，也不新增字号档位）：
/// 1. 标题类（700）：页面/大区块 [title] 20、导航栏/弹窗 [nav] 17、卡片/列表项 [headline] 16。
/// 2. 正文类（400）：正文 [body] 15、次级说明 [bodySmall] 13、元信息/概览 [meta] 14（等宽数字）。
/// 3. 操作/标签类：[label] 14/500 用于按钮、筛选、短标签；[labelStrong] 14/700 用于提示条标题、行内小标题。
/// 4. 脚注/徽标：[caption] 12/400、[captionStrong] 12/500；12 仅限徽标、角标与地图标注。
/// 5. 读数类：metricHero 36 / metric 22 / metricMid 18 / metricSmall 14 / metricLabel 12 / metricCaption 13。
/// 字重只用 400 / 500 / 700，避免中文合成半粗发糊；标题与关键数值 700，正文与说明 400，按钮短标签 500。
/// 链接类操作使用 [label] + 强调色，不得用 [headline]；禁止用 FittedBox / Transform 缩放把文字压到 12 以下。
class AppText {
  /// 全应用字号下限。
  static const double minFontSize = 12;

  /// 页面 / 大区块标题：20 / 700。
  static const TextStyle title = TextStyle(
    fontSize: 20,
    fontWeight: FontWeight.w700,
    color: AppColors.ink,
    height: 1.3,
  );

  /// 导航栏标题、弹窗标题：17 / 700。
  static const TextStyle nav = TextStyle(
    fontSize: 17,
    fontWeight: FontWeight.w700,
    color: AppColors.ink,
    height: 1.3,
  );

  /// 卡片标题、列表项标题、弹窗区块标题：16 / 700。
  static const TextStyle headline = TextStyle(
    fontSize: 16,
    fontWeight: FontWeight.w700,
    color: AppColors.ink,
    height: 1.35,
  );
  static const TextStyle body = TextStyle(
    fontSize: 15,
    fontWeight: FontWeight.w400,
    color: AppColors.ink,
    height: 1.5,
  );

  /// 小号强调（按钮、筛选、短标签）：14 / 500。
  static const TextStyle label = TextStyle(
    fontSize: 14,
    fontWeight: FontWeight.w500,
    color: AppColors.ink,
    height: 1.3,
  );

  /// 行内小标题（提示条标题、对照表头）：14 / 700。
  static const TextStyle labelStrong = TextStyle(
    fontSize: 14,
    fontWeight: FontWeight.w700,
    color: AppColors.ink,
    height: 1.3,
  );

  /// 次级说明：13 / 400，默认用次级墨色。
  static const TextStyle bodySmall = TextStyle(
    fontSize: 13,
    fontWeight: FontWeight.w400,
    color: AppColors.inkSub,
    height: 1.45,
  );

  /// 列表元信息（距离、爬升、用时、人数）：14 / 400，等宽数字，弱于正文与 [metricSmall]。
  static const TextStyle meta = TextStyle(
    fontSize: 14,
    fontWeight: FontWeight.w400,
    color: AppColors.inkSub,
    height: 1.35,
    fontFeatures: [FontFeature.tabularFigures()],
  );

  /// 徽标 / 角标：12 / 500（仅徽标、角标、地图标注允许 12）。
  static const TextStyle captionStrong = TextStyle(
    fontSize: 12,
    fontWeight: FontWeight.w500,
    color: AppColors.ink,
    height: 1.3,
  );
  static const TextStyle caption = TextStyle(
    fontSize: 12,
    fontWeight: FontWeight.w400,
    color: AppColors.inkTertiary,
    height: 1.3,
  );

  /// 核心读数（详情主距离）：36 / 700。
  static const TextStyle metricHero = TextStyle(
    fontSize: 36,
    fontWeight: FontWeight.w700,
    height: 1.1,
    letterSpacing: -0.5,
    color: AppColors.ink,
    fontFeatures: [FontFeature.tabularFigures()],
  );

  /// 次级读数（行进主指标、汇总数字）：22 / 700。
  static const TextStyle metric = TextStyle(
    fontSize: 22,
    fontWeight: FontWeight.w700,
    height: 1.15,
    color: AppColors.ink,
    fontFeatures: [FontFeature.tabularFigures()],
  );

  /// 紧凑读数（行进指标、收起态关键数据）：18 / 700。
  static const TextStyle metricMid = TextStyle(
    fontSize: 18,
    fontWeight: FontWeight.w700,
    height: 1.2,
    color: AppColors.ink,
    fontFeatures: [FontFeature.tabularFigures()],
  );

  /// 行内读数（卡片距离、列表数值、对照表数值）：14 / 700。
  static const TextStyle metricSmall = TextStyle(
    fontSize: 14,
    fontWeight: FontWeight.w700,
    height: 1.2,
    color: AppColors.ink,
    fontFeatures: [FontFeature.tabularFigures()],
  );

  /// 图表刻度与单位：12 / 400。
  static const TextStyle metricLabel = TextStyle(
    fontSize: 12,
    fontWeight: FontWeight.w400,
    color: AppColors.inkSub,
    fontFeatures: [FontFeature.tabularFigures()],
  );

  /// 图表强调读数：13 / 500。
  static const TextStyle metricCaption = TextStyle(
    fontSize: 13,
    fontWeight: FontWeight.w500,
    color: AppColors.forest,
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
      textStyle: TextStyle(fontSize: 17, color: AppColors.ink, height: 1.35),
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
    appBarTheme: AppBarTheme(
      backgroundColor: AppColors.paper,
      foregroundColor: AppColors.ink,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: true,
      toolbarHeight: 44,
      titleTextStyle: AppText.nav,
      iconTheme: const IconThemeData(color: AppColors.ink, size: 22),
      actionsIconTheme: const IconThemeData(color: AppColors.ink, size: 22),
      systemOverlayStyle: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.dark,
        statusBarBrightness: Brightness.light,
        systemNavigationBarColor: AppColors.paper,
        systemNavigationBarIconBrightness: Brightness.dark,
      ),
    ),
    textTheme: const TextTheme(
      bodyMedium: AppText.body,
      bodySmall: AppText.bodySmall,
      titleMedium: AppText.nav,
      titleLarge: AppText.title,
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
      titleTextStyle: AppText.nav,
      contentTextStyle: AppText.body,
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
        textStyle: AppText.headline,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 44),
        side: const BorderSide(color: AppColors.line, width: 1),
        foregroundColor: AppColors.forest,
        backgroundColor: AppColors.surface,
        shape: const StadiumBorder(),
        textStyle: AppText.label,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: AppColors.forest,
        minimumSize: const Size(44, 44),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        textStyle: AppText.label,
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: AppColors.forestDeep.withValues(alpha: 0.94),
      contentTextStyle: AppText.bodySmall.copyWith(color: AppColors.snow),
      elevation: 0,
      shape: const StadiumBorder(),
      insetPadding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
    ),
  );
}
