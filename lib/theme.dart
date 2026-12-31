import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class AppColors {
  static const Color forestDeep = Color(0xFF0A3F31);
  static const Color forest = Color(0xFF0D6B52);
  static const Color forestMid = Color(0xFF128767);
  static const Color forestLight = Color(0xFF2F9C7D);
  static const Color moss = Color(0xFF4D7460);
  static const Color mossSoft = Color(0xFFC9DACD);

  static const Color paper = Color(0xFFF6F7F6);
  static const Color paperDeep = Color(0xFFECEFED);
  static const Color surface = Color(0xFFFFFFFF);
  static const Color surfaceAlt = Color(0xFFF2F4F3);
  static const Color snow = Color(0xFFFFFFFF);

  static const Color ink = Color(0xFF1C211E);
  static const Color inkSub = Color(0xFF56615B);
  static const Color inkTertiary = Color(0xFF65706A);

  static const Color sunrise = Color(0xFFE9763A);
  static const Color sunriseSoft = Color(0xFFFBE4D4);
  static const Color sunriseInk = Color(0xFFB5501A);

  static const Color offRoute = Color(0xFFB25E00);
  static const Color offRouteSoft = Color(0xFFFFF2DE);

  static const Color trackWalked = Color(0xFF7C6B55);

  static const Color contourIndex = Color(0x998A5A36);
  static const Color contourLine = Color(0x66A06B45);
  static const Color contourInk = Color(0xFF7A4A28);

  static const Color sky = Color(0xFF3D7696);

  static const Color blue = Color(0xFF1B6FBF);
  static const Color danger = Color(0xFFB23B2D);

  static const Color gradeEasy = forest;
  static const Color gradeModerate = Color(0xFF2C5F7A);
  static const Color gradeAdvanced = Color(0xFF8A5A00);
  static const Color gradeHard = danger;

  static const Color line = Color(0xFFE2E6E4);
  static const Color lineSoft = Color(0xFFECEFED);

  static const Color glassTint = Color(0xF2FFFFFF);
  static const Color glassBorder = Color(0xFFE2E6E4);

  static const Color sun = Color(0xFFF5A623);

  static const List<Color> radarRamp = [
    Color(0xFFB9F2FF),
    Color(0xFF7FD3F2),
    Color(0xFF3FA9D9),
    Color(0xFF0E7FB0),
    Color(0xFF005588),
  ];

  static const List<Color> elevationRamp = [
    Color(0xFF2F9C7D),
    Color(0xFF5C9E66),
    Color(0xFFCBA046),
    Color(0xFFE9763A),
  ];

  static const List<double> elevationStops = [0.0, 0.38, 0.72, 1.0];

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

  static const List<Color> slopeRamp = [
    gradeEasy,
    gradeModerate,
    gradeAdvanced,
    gradeHard,
  ];
}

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

  static Paint fill(Rect area) =>
      Paint()
        ..shader = ui.Gradient.linear(area.topCenter, area.bottomCenter, [
          for (var i = AppColors.elevationRamp.length - 1; i >= 0; i--)
            AppColors.elevationRamp[i].withValues(alpha: _fillAlphas[i]),
        ], _yStops);

  static Paint shadow({double strokeWidth = 6.5}) => Paint()
    ..color = AppColors.forestDeep.withValues(alpha: 0.09)
    ..style = PaintingStyle.stroke
    ..strokeWidth = strokeWidth
    ..strokeJoin = StrokeJoin.round
    ..strokeCap = StrokeCap.round;
}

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

class AppGradients {
  static const LinearGradient forest = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFF093B2E), Color(0xFF0D6350), Color(0xFF168067)],
  );
}

class AppShadows {
  static const List<BoxShadow> floating = [
    BoxShadow(color: Color(0x1217352A), blurRadius: 16, offset: Offset(0, 4)),
  ];

  static const List<BoxShadow> pill = [
    BoxShadow(color: Color(0x1A000000), blurRadius: 5, offset: Offset(0, 1.5)),
  ];

  static const List<BoxShadow> marker = [
    BoxShadow(color: Color(0x29000000), blurRadius: 3, offset: Offset(0, 1)),
  ];

  static const List<BoxShadow> tiny = [
    BoxShadow(color: Color(0x1F000000), blurRadius: 2, offset: Offset(0, 1)),
  ];

  static const List<BoxShadow> soft = [
    BoxShadow(color: Color(0x1017352A), blurRadius: 8, offset: Offset(0, 2)),
  ];

  static const Color canvasCasing = Color(0x40000000);
}

class AppRadius {
  static const double card = 14;
  static const double control = 10;
  static const double pill = 999;
}

class AppMotion {
  static const Duration press = Duration(milliseconds: 140);
  static const Duration fast = Duration(milliseconds: 220);
  static const Duration normal = Duration(milliseconds: 320);
  static const Duration sheet = Duration(milliseconds: 380);
  static const Curve easeOut = Cubic(0.22, 1, 0.36, 1);
  static const Curve standard = Cubic(0.32, 0.72, 0, 1);
}

class AppHaptics {
  static void selection() => HapticFeedback.selectionClick();
  static void light() => HapticFeedback.lightImpact();
  static void medium() => HapticFeedback.mediumImpact();
  static void success() => HapticFeedback.mediumImpact();
  static void warning() => HapticFeedback.selectionClick();
  static void error() => HapticFeedback.heavyImpact();
}

class AppText {
  static const double minFontSize = 12;

  static const TextStyle title = TextStyle(
    fontSize: 20,
    fontWeight: FontWeight.w700,
    color: AppColors.ink,
    height: 1.3,
  );

  static const TextStyle nav = TextStyle(
    fontSize: 17,
    fontWeight: FontWeight.w500,
    color: AppColors.ink,
    height: 1.3,
  );

  static const TextStyle headline = TextStyle(
    fontSize: 16,
    fontWeight: FontWeight.w500,
    color: AppColors.ink,
    height: 1.35,
  );

  static const TextStyle body = TextStyle(
    fontSize: 15,
    fontWeight: FontWeight.w400,
    color: AppColors.ink,
    height: 1.5,
  );

  static const TextStyle label = TextStyle(
    fontSize: 14,
    fontWeight: FontWeight.w500,
    color: AppColors.ink,
    height: 1.3,
  );

  static const TextStyle labelStrong = TextStyle(
    fontSize: 14,
    fontWeight: FontWeight.w500,
    color: AppColors.ink,
    height: 1.3,
  );

  static const TextStyle bodySmall = TextStyle(
    fontSize: 13,
    fontWeight: FontWeight.w400,
    color: AppColors.inkSub,
    height: 1.45,
  );

  static const TextStyle meta = TextStyle(
    fontSize: 14,
    fontWeight: FontWeight.w400,
    color: AppColors.inkSub,
    height: 1.35,
    fontFeatures: [FontFeature.tabularFigures()],
  );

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

  static const TextStyle metricHero = TextStyle(
    fontSize: 32,
    fontWeight: FontWeight.w700,
    height: 1.1,
    letterSpacing: -0.5,
    color: AppColors.ink,
    fontFeatures: [FontFeature.tabularFigures()],
  );

  static const TextStyle metric = TextStyle(
    fontSize: 22,
    fontWeight: FontWeight.w700,
    height: 1.15,
    color: AppColors.ink,
    fontFeatures: [FontFeature.tabularFigures()],
  );

  static const TextStyle metricMid = TextStyle(
    fontSize: 17,
    fontWeight: FontWeight.w700,
    height: 1.2,
    color: AppColors.ink,
    fontFeatures: [FontFeature.tabularFigures()],
  );

  static const TextStyle metricSmall = TextStyle(
    fontSize: 14,
    fontWeight: FontWeight.w500,
    height: 1.2,
    color: AppColors.ink,
    fontFeatures: [FontFeature.tabularFigures()],
  );

  static const TextStyle metricLabel = TextStyle(
    fontSize: 12,
    fontWeight: FontWeight.w400,
    color: AppColors.inkSub,
    fontFeatures: [FontFeature.tabularFigures()],
  );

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
  final scheme =
      ColorScheme.fromSeed(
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
    dividerTheme: const DividerThemeData(
      color: AppColors.line,
      thickness: 0.5,
      space: 0.5,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: AppColors.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      titleTextStyle: AppText.nav,
      contentTextStyle: AppText.body,
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: AppColors.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      modalElevation: 0,
      showDragHandle: false,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(AppRadius.card),
        ),
      ),
    ),
    cardTheme: CardThemeData(
      color: AppColors.surface,
      elevation: 0,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.card),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 48),
        backgroundColor: AppColors.forest,
        foregroundColor: AppColors.snow,
        disabledBackgroundColor: AppColors.forest.withValues(alpha: 0.35),
        disabledForegroundColor: AppColors.snow.withValues(alpha: 0.85),
        shape: const StadiumBorder(),
        textStyle: AppText.label,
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
      backgroundColor: AppColors.ink.withValues(alpha: 0.92),
      contentTextStyle: AppText.bodySmall.copyWith(color: AppColors.snow),
      elevation: 0,
      shape: const StadiumBorder(),
      insetPadding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
    ),
  );
}
