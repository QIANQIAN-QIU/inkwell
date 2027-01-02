import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/material.dart';

/// 应用整体视觉：克制的纸墨感，避免任何"廉价网文站"的味道。
class AppColors {
  static const ink = Color(0xFF2A2723);
  static const inkSoft = Color(0xFF5A544B);
  static const paper = Color(0xFFFBF8F1);
  static const surface = Color(0xFFFFFFFF);
  static const line = Color(0xFFE7E1D5);
  static const accent = Color(0xFF8A5A3B);
  static const accentSoft = Color(0xFFF0E4D8);
  static const danger = Color(0xFFB3453C);
  static const ok = Color(0xFF4C7A5A);
}

/// 编辑器配色（四种写作底色）。
class EditorPalette {
  final String id;
  final String label;
  final Color bg;
  final Color text;
  final Color faint;
  final Color caret;
  final Color uiBar;
  final Color divider;
  final Brightness brightness;

  const EditorPalette({
    required this.id,
    required this.label,
    required this.bg,
    required this.text,
    required this.faint,
    required this.caret,
    required this.uiBar,
    required this.divider,
    required this.brightness,
  });

  static const paper = EditorPalette(
    id: 'paper',
    label: '米黄',
    bg: Color(0xFFF6F0E1),
    text: Color(0xFF2E2A24),
    faint: Color(0xFF9A9082),
    caret: Color(0xFF8A5A3B),
    uiBar: Color(0xFFF1E9D8),
    divider: Color(0xFFE0D6C2),
    brightness: Brightness.light,
  );

  static const white = EditorPalette(
    id: 'white',
    label: '素白',
    bg: Color(0xFFFDFDFD),
    text: Color(0xFF232323),
    faint: Color(0xFF9B9B9B),
    caret: Color(0xFF3F6BD6),
    uiBar: Color(0xFFF6F7F9),
    divider: Color(0xFFE6E8EC),
    brightness: Brightness.light,
  );

  static const green = EditorPalette(
    id: 'green',
    label: '护眼',
    bg: Color(0xFFDCE8D6),
    text: Color(0xFF22301F),
    faint: Color(0xFF6C7F66),
    caret: Color(0xFF3F6B3A),
    uiBar: Color(0xFFD2E0CB),
    divider: Color(0xFFC3D3BB),
    brightness: Brightness.light,
  );

  static const night = EditorPalette(
    id: 'night',
    label: '夜间',
    bg: Color(0xFF17181A),
    text: Color(0xFFC9C6BF),
    faint: Color(0xFF6C6A66),
    caret: Color(0xFFC8A57A),
    uiBar: Color(0xFF1F2023),
    divider: Color(0xFF2C2E31),
    brightness: Brightness.dark,
  );

  static const all = [paper, white, green, night];

  static EditorPalette byId(String id) => all.firstWhere((e) => e.id == id, orElse: () => paper);
}

/// 夜间按钮在米黄与夜间之间切换，避免 UI 里再写死主题 id。
String nextThemeId(String current) =>
    current == EditorPalette.night.id ? EditorPalette.paper.id : EditorPalette.night.id;

/// 大屏界面放大系数。
///
/// 手机（短边 ≤ 460dp）保持原样；安卓 / iOS 平板按短边放大，最大 1.5 倍，
/// 补偿平板 dp 物理尺寸偏小导致字号、按钮、正文栏都显小的问题。
/// 桌面端显示器 dp 物理尺寸本身够大且窗口可调，不参与缩放。
double uiScaleFor(Size screen) {
  if (defaultTargetPlatform != TargetPlatform.android &&
      defaultTargetPlatform != TargetPlatform.iOS) {
    return 1.0;
  }
  final shortest = screen.shortestSide;
  if (shortest <= 460) return 1.0;
  return (shortest / 460).clamp(1.0, 1.5);
}


/// 可选正文字体。Windows 上宋体/楷体通常存在，Android 会回落到默认字体。
class EditorFonts {
  static const options = <MapEntry<String, String>>[
    MapEntry('PuHuiTi', '普惠体'),
    MapEntry('', '系统默认'),
    MapEntry('SimSun', '宋体'),
    MapEntry('KaiTi', '楷体'),
    MapEntry('Microsoft YaHei', '雅黑'),
    MapEntry('FangSong', '仿宋'),
  ];
}

ThemeData buildAppTheme() {
  final base = ThemeData(
    useMaterial3: true,
    colorScheme: ColorScheme.fromSeed(
      seedColor: AppColors.accent,
      brightness: Brightness.light,
    ).copyWith(
      primary: AppColors.accent,
      surface: AppColors.surface,
      onSurface: AppColors.ink,
    ),
    scaffoldBackgroundColor: AppColors.paper,
  );

  return base.copyWith(
    textTheme: base.textTheme.apply(
      fontFamily: 'PuHuiTi',
      bodyColor: AppColors.ink,
      displayColor: AppColors.ink,
    ),
    primaryTextTheme: base.primaryTextTheme.apply(fontFamily: 'PuHuiTi'),
    appBarTheme: const AppBarTheme(
      backgroundColor: AppColors.paper,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(
        color: AppColors.ink,
        fontSize: 18,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.4,
      ),
      iconTheme: IconThemeData(color: AppColors.ink),
    ),
    dividerTheme: const DividerThemeData(color: AppColors.line, thickness: 0.7, space: 0.7),
    cardTheme: CardThemeData(
      color: AppColors.surface,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: AppColors.line, width: 0.7),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: AppColors.surface,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: AppColors.line),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: AppColors.line),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: AppColors.accent, width: 1.4),
      ),
      hintStyle: const TextStyle(color: Color(0xFF9C9488), fontSize: 14),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: AppColors.accent,
        foregroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
        textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: AppColors.accent),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: AppColors.paper,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: AppColors.paper,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      titleTextStyle: const TextStyle(color: AppColors.ink, fontSize: 17, fontWeight: FontWeight.w600),
      contentTextStyle: const TextStyle(color: AppColors.inkSoft, fontSize: 14, height: 1.6),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: AppColors.ink,
      contentTextStyle: const TextStyle(color: Colors.white, fontSize: 13.5),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    ),
    chipTheme: base.chipTheme.copyWith(
      backgroundColor: AppColors.surface,
      side: const BorderSide(color: AppColors.line),
      labelStyle: const TextStyle(fontSize: 12.5, color: AppColors.inkSoft),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    ),
  );
}
