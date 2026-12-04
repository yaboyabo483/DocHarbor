import 'package:flutter/material.dart';

import '../core/config/config_model.dart';

/// 深/浅双主题：圆角 14–16、克制毛玻璃由组件自行叠加，这里只定色与字。
class DocTheme {
  DocTheme._();

  static const Color seed = Color(0xFF3B5BDB);

  static const List<String> _sansFallback = [
    'Microsoft YaHei UI',
    'Microsoft YaHei',
    'PingFang SC',
    'Noto Sans CJK SC',
    'Source Han Sans SC',
  ];

  static const List<String> _serifFallback = [
    'Songti SC',
    'SimSun',
    'Noto Serif CJK SC',
    'Source Han Serif SC',
  ];

  static ThemeMode modeOf(UiConfig ui) => switch (ui.theme) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        _ => ThemeMode.system,
      };

  static ThemeData build(Brightness brightness, UiConfig ui) {
    final scheme = ColorScheme.fromSeed(
      seedColor: seed,
      brightness: brightness,
      surface: brightness == Brightness.light ? const Color(0xFFFBFAF8) : const Color(0xFF121415),
    );

    final family = ui.fontFamily == 'serif' ? 'Songti SC' : null;
    final fallback = ui.fontFamily == 'serif' ? _serifFallback : _sansFallback;

    final base = ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      brightness: brightness,
      visualDensity: VisualDensity.standard,
      fontFamily: family,
      fontFamilyFallback: fallback,
    );

    final text = base.textTheme.apply(
      bodyColor: scheme.onSurface,
      displayColor: scheme.onSurface,
    );

    return base.copyWith(
      scaffoldBackgroundColor: scheme.surface,
      textTheme: text.copyWith(
        bodyLarge: text.bodyLarge?.copyWith(fontSize: ui.fontSize + 1, height: ui.lineHeight),
        bodyMedium: text.bodyMedium?.copyWith(fontSize: ui.fontSize, height: ui.lineHeight),
        bodySmall: text.bodySmall?.copyWith(fontSize: ui.fontSize - 2, height: 1.6),
        titleLarge: text.titleLarge?.copyWith(fontWeight: FontWeight.w700, letterSpacing: 0.2),
        titleMedium: text.titleMedium?.copyWith(fontWeight: FontWeight.w600),
      ),
      cardColor: scheme.surfaceContainerLow,
      dividerTheme: DividerThemeData(color: scheme.outlineVariant.withValues(alpha: 0.5), thickness: 0.6),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: scheme.surfaceContainerHighest.withValues(alpha: 0.4),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      ),
      chipTheme: base.chipTheme.copyWith(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        side: BorderSide.none,
      ),
      listTileTheme: const ListTileThemeData(shape: RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(12)))),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: scheme.surfaceContainerLow,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
        showDragHandle: true,
      ),
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.windows: FadeUpwardsPageTransitionsBuilder(),
          TargetPlatform.android: ZoomPageTransitionsBuilder(),
        },
      ),
      splashFactory: InkSparkle.splashFactory,
    );
  }

  /// 正文专用排版：720px 栏宽 + 1.75 行高，中英混排不挤。
  static TextStyle bodyReading(BuildContext context) {
    final base = Theme.of(context).textTheme.bodyLarge!;
    return base.copyWith(fontSize: 16.5, height: 1.78, letterSpacing: 0.15);
  }

  static const String monoFamily = 'JetBrains Mono';
  static const List<String> monoFallback = ['Cascadia Mono', 'Consolas', 'SF Mono', 'Menlo'];
}
