import 'package:flutter/material.dart';

/// Foliate GNOME / Libadwaita color palette replicated directly from
/// the desktop Foliate Linux application screenshots.
class AdwaitaColors {
  AdwaitaColors._();

  // --- Dark Mode (Pure Black & Stitch Midnight Replicated) ---
  /// Main application background (pure black)
  static const Color darkWindowBg = Color(0xFF000000);

  /// Header bar / Title bar surface
  static const Color darkHeaderBar = Color(0xFF000000);

  /// Sidebar / Navigation list background
  static const Color darkSidebarBg = Color(0xFF000000);

  /// Elevated card / popover surface (Stitch midnight #181B25)
  static const Color darkSurfaceCard = Color(0xFF181B25);

  /// Inner input background (recessed ultra-dark #0A0E17)
  static const Color darkInputBg = Color(0xFF0A0E17);

  /// Selected / Active pill background (e.g. "All Books", active filter)
  static const Color darkActivePill = Color(0xFF222938);

  /// Hover pill background
  static const Color darkHoverPill = Color(0xFF1E2433);

  /// Subtle borders and dividers (Stitch border-slate-800)
  static const Color darkBorder = Color(0xFF1E293B);
  static const Color darkDivider = Color(0xFF151C28);

  /// Typography (crisp high-contrast off-white and cool slate)
  static const Color darkTextPrimary = Color(0xFFF8FAFC);
  static const Color darkTextSecondary = Color(0xFF94A3B8);
  static const Color darkTextMuted = Color(0xFF64748B);

  // --- Light Mode ---
  static const Color lightWindowBg = Color(0xFFFAFAFA);
  static const Color lightHeaderBar = Color(0xFFF2F2F2);
  static const Color lightSidebarBg = Color(0xFFF6F6F6);
  static const Color lightSurfaceCard = Color(0xFFFFFFFF);
  static const Color lightInputBg = Color(0xFFF0F0F0);
  static const Color lightActivePill = Color(0xFFE2DDD8);
  static const Color lightHoverPill = Color(0xFFEFECE9);
  static const Color lightBorder = Color(0xFFE0DBD6);
  static const Color lightDivider = Color(0xFFE8E4DF);
  static const Color lightTextPrimary = Color(0xFF1C1C1E);
  static const Color lightTextSecondary = Color(0xFF6B6864);
  static const Color lightTextMuted = Color(0xFF9E9A95);

  // --- Foliate & Libadwaita Accents ---
  /// Foliate Leaf green accent
  static const Color foliateGreen = Color(0xFF3DB88F);

  /// Libadwaita default blue accent
  static const Color libadwaitaBlue = Color(0xFF3584E4);

  /// Libadwaita destructive red
  static const Color libadwaitaRed = Color(0xFFE01B24);

  /// Libadwaita warning orange
  static const Color libadwaitaOrange = Color(0xFFFF7800);

  /// Warm Muted Terracotta primary editorial accent
  static const Color terracottaAccent = Color(0xFFA8542C);

  /// Calm desaturated Terracotta for Dark mode (WCAG AA >= 4.5:1 on slate/black)
  static const Color terracottaDark = Color(0xFFD67D4F);

  /// Warm muted Terracotta for Light mode (WCAG AA >= 4.5:1 on white/light bg)
  static const Color terracottaLight = Color(0xFFA8542C);

  /// Warm Terracotta / Warm Paper tone
  static const Color warmTerracotta = Color(0xFFB56E39);

  /// Softened Amber for streak flame and habit progress ring
  static const Color amberStreak = Color(0xFFC98236);

  // --- Reader Background Themes ---
  /// Day Theme (Light)
  static const Color readerDayBg = Color(0xFFFFFFFF);
  static const Color readerDayText = Color(0xFF1C1C1E);
  static const Color readerDaySurface = Color(0xFFF4F4F6);

  /// Sepia Theme (Warm Paper)
  static const Color readerSepiaBg = Color(0xFFF8F1E5);
  static const Color readerSepiaText = Color(0xFF4A3B32);
  static const Color readerSepiaSurface = Color(0xFFEDE3D2);

  /// Night Theme (Dark Slate)
  static const Color readerNightBg = Color(0xFF1E1D1B);
  static const Color readerNightText = Color(0xFFE5E5EA);
  static const Color readerNightSurface = Color(0xFF282523);

  /// Black Theme (AMOLED Pitch Black)
  static const Color readerBlackBg = Color(0xFF000000);
  static const Color readerBlackText = Color(0xFFD1D1D6);
  static const Color readerBlackSurface = Color(0xFF161616);

  // --- 4 Curated Reading Surfaces (WCAG AA >= 4.5:1 text & link contrast) ---
  static const List<FoliateThemePreset> foliateThemes = [
    FoliateThemePreset(
      id: 'day',
      label: 'Paper Light',
      lightBg: readerDayBg,
      lightText: Color(0xFF1A1A1A),
      darkBg: readerDayBg,
      darkText: Color(0xFF1A1A1A),
    ),
    FoliateThemePreset(
      id: 'sepia',
      label: 'Warm Sepia',
      lightBg: readerSepiaBg,
      lightText: Color(0xFF4D3826),
      darkBg: readerSepiaBg,
      darkText: Color(0xFF4D3826),
    ),
    FoliateThemePreset(
      id: 'night',
      label: 'Slate Dark',
      lightBg: readerNightBg,
      lightText: Color(0xFFEDEDED),
      darkBg: readerNightBg,
      darkText: Color(0xFFEDEDED),
    ),
    FoliateThemePreset(
      id: 'black',
      label: 'True AMOLED',
      lightBg: readerBlackBg,
      lightText: readerBlackText,
      darkBg: readerBlackBg,
      darkText: readerBlackText,
    ),
  ];

  /// Maps legacy theme IDs onto one of the 4 curated surfaces.
  static String _normalizeThemeId(String themeId, bool isDarkMode) {
    switch (themeId.toLowerCase()) {
      case 'day':
      case 'light':
        return 'day';
      case 'sepia':
      case 'warm':
      case 'solarized':
        return 'sepia';
      case 'black':
      case 'contrast':
        return 'black';
      case 'night':
      case 'gray':
      case 'grey':
      case 'gruvbox':
      case 'nord':
        return 'night';
      case 'default':
      case 'defaulttheme':
      default:
        return isDarkMode ? 'night' : 'day';
    }
  }

  /// Returns the theme-specific accent color for the reader HUD and controls,
  /// tuned so inline links and accents maintain WCAG AA (>= 4.5:1) contrast on
  /// every reading surface while preserving the warm editorial aesthetic.
  static Color getThemeAccent(String themeId, bool isDarkMode) {
    switch (_normalizeThemeId(themeId, isDarkMode)) {
      case 'sepia':
        return const Color(0xFF9A4D16);
      case 'black':
        return amberStreak;
      case 'night':
        return terracottaDark;
      case 'day':
      default:
        return terracottaLight;
    }
  }

  /// Returns the background color for a given theme preset
  static Color getReaderBgColor(String themeId, bool isDarkMode) {
    final normalized = _normalizeThemeId(themeId, isDarkMode);
    for (final theme in foliateThemes) {
      if (theme.id == normalized) {
        return theme.bg(isDarkMode);
      }
    }
    return isDarkMode ? darkWindowBg : lightWindowBg;
  }

  /// Returns the foreground text color for a given theme preset
  static Color getReaderFgColor(String themeId, bool isDarkMode) {
    final normalized = _normalizeThemeId(themeId, isDarkMode);
    for (final theme in foliateThemes) {
      if (theme.id == normalized) {
        return theme.text(isDarkMode);
      }
    }
    return isDarkMode ? darkTextPrimary : lightTextPrimary;
  }
}

/// Representation of a Foliate theme with light and dark mode color pairs
class FoliateThemePreset {
  final String id;
  final String label;
  final Color lightBg;
  final Color lightText;
  final Color darkBg;
  final Color darkText;

  const FoliateThemePreset({
    required this.id,
    required this.label,
    required this.lightBg,
    required this.lightText,
    required this.darkBg,
    required this.darkText,
  });

  Color bg(bool isDark) => isDark ? darkBg : lightBg;
  Color text(bool isDark) => isDark ? darkText : lightText;
}
