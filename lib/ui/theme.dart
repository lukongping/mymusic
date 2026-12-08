import 'package:material_ui/material_ui.dart';

/// 现代、克制的主题：清晰对比、明确层级、单一强调色、中文排版优先。
/// 设计原则见 .impeccable.md：可读优先于「柔和」，避免大面积低透明淡字造成视觉疲劳。
class AppTheme {
  // 更沉稳的靛蓝，降低高亮刺眼感，同时保持足够对比度。
  static const Color _seed = Color(0xFF3F5AA6);

  static ThemeData get light => ThemeData(
    useMaterial3: true,
    colorScheme: ColorScheme.fromSeed(
      seedColor: _seed,
      brightness: Brightness.light,
    ),
    scaffoldBackgroundColor: const Color(0xFFF7F8FA),
    cardTheme: CardThemeData(
      elevation: 0,
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: Color(0xFFE8EAF0)),
      ),
    ),
    listTileTheme: const ListTileThemeData(
      contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 4),
    ),
    sliderTheme: SliderThemeData(
      trackHeight: 4,
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
      overlayShape: SliderComponentShape.noOverlay,
    ),
    dividerTheme: const DividerThemeData(space: 1, thickness: 1),
    visualDensity: VisualDensity.comfortable,
    fontFamily: 'Noto Sans SC',
    textTheme: _textTheme(Brightness.light),
  );

  static ThemeData get dark => ThemeData(
    useMaterial3: true,
    colorScheme: ColorScheme.fromSeed(
      seedColor: _seed,
      brightness: Brightness.dark,
    ),
    scaffoldBackgroundColor: const Color(0xFF121317),
    cardTheme: CardThemeData(
      elevation: 0,
      color: const Color(0xFF1E2026),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: Color(0xFF2E313A)),
      ),
    ),
    listTileTheme: const ListTileThemeData(
      contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 4),
    ),
    sliderTheme: SliderThemeData(
      trackHeight: 4,
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
      overlayShape: SliderComponentShape.noOverlay,
    ),
    dividerTheme: const DividerThemeData(space: 1, thickness: 1),
    visualDensity: VisualDensity.comfortable,
    fontFamily: 'Noto Sans SC',
    textTheme: _textTheme(Brightness.dark),
  );

  /// 明确的字号/字重层级 + 更高对比的正文色。
  /// 大量 alpha 0.4~0.6 的淡字是「看着累」的主因，这里统一抬高正文对比度。
  static TextTheme _textTheme(Brightness brightness) {
    final body = brightness == Brightness.light
        ? const Color(0xFF1F2430)
        : const Color(0xFFECEEF5);
    final muted = brightness == Brightness.light
        ? const Color(0xFF525A6B)
        : const Color(0xFFAFB6C8);
    return TypographicScale.txt
        .copyWith(
          bodyLarge: TextStyle(fontSize: 16, height: 1.45, color: body),
          bodyMedium: TextStyle(fontSize: 14, height: 1.45, color: body),
          bodySmall: TextStyle(fontSize: 12.5, height: 1.4, color: muted),
          titleLarge: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w700,
            height: 1.25,
            color: body,
            letterSpacing: -0.2,
          ),
          titleMedium: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            height: 1.3,
            color: body,
          ),
          titleSmall: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: body,
          ),
          labelLarge: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: body,
          ),
          labelMedium: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: muted,
          ),
          labelSmall: TextStyle(fontSize: 11.5, color: muted),
        );
  }
}

/// 基准字阶，仅作为 copyWith 的载体。
class TypographicScale {
  static const txt = TextTheme();
}
