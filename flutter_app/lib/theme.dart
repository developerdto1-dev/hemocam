import 'package:flutter/material.dart';

/// HeimaoCam visual identity.
///
/// A "control-room" aesthetic for a live camera tool: deep graphite surfaces,
/// hairline rules, monospaced telemetry readouts, and a single warm signal
/// accent. Live state is a tally red, health is green, danger is the same red
/// so there is only ever one destructive color on screen.
class HcColors {
  HcColors._();

  static const Color bg = Color(0xFF0D1017);
  static const Color surface = Color(0xFF151A24);
  static const Color surfaceAlt = Color(0xFF1C232F);
  static const Color hairline = Color(0xFF28313F);

  static const Color text = Color(0xFFEAF0F7);
  static const Color muted = Color(0xFF8B96A8);
  static const Color faint = Color(0xFF5B6675);

  static const Color accent = Color(0xFFFFB02E); // signal amber
  static const Color accentDeep = Color(0xFFB87A10);

  static const Color live = Color(0xFFFF5A5F); // tally red
  static const Color ok = Color(0xFF34D399); // green
  static const Color warn = Color(0xFFF5A623);

  static const Color onAccent = Color(0xFF1A1204);

  // Preview stage: slightly cooler/darker than panels so the frame pops.
  static const Color previewBg = Color(0xFF090C12);
  static const Color panel = Color(0xFF111723);
}

class HcTheme {
  HcTheme._();

  static ThemeData dark() {
    const scheme = ColorScheme.dark(
      primary: HcColors.accent,
      onPrimary: HcColors.onAccent,
      secondary: HcColors.accentDeep,
      surface: HcColors.surface,
      onSurface: HcColors.text,
      error: HcColors.live,
      onError: Colors.white,
      outline: HcColors.hairline,
      surfaceContainerHighest: HcColors.surfaceAlt,
    );

    final base = ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      brightness: Brightness.dark,
      scaffoldBackgroundColor: HcColors.bg,
      visualDensity: VisualDensity.standard,
    );

    final body = base.textTheme.apply(
      bodyColor: HcColors.text,
      displayColor: HcColors.text,
    );

    return base.copyWith(
      textTheme: body.copyWith(
        headlineSmall: body.headlineSmall?.copyWith(
          fontWeight: FontWeight.w700,
          letterSpacing: -0.4,
        ),
        titleMedium: body.titleMedium?.copyWith(
          fontWeight: FontWeight.w600,
          letterSpacing: 0.2,
        ),
        titleSmall: body.titleSmall?.copyWith(
          fontWeight: FontWeight.w600,
          letterSpacing: 0.2,
        ),
        bodySmall: body.bodySmall?.copyWith(color: HcColors.muted),
        labelLarge: body.labelLarge?.copyWith(
          fontWeight: FontWeight.w600,
          letterSpacing: 0.3,
        ),
      ),
      dividerColor: HcColors.hairline,
      dividerTheme: const DividerThemeData(
        color: HcColors.hairline,
        thickness: 1,
        space: 1,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: HcColors.surfaceAlt,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: HcColors.hairline),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: HcColors.hairline),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: HcColors.accent),
        ),
        labelStyle: const TextStyle(color: HcColors.muted),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: HcColors.accent,
          foregroundColor: HcColors.onAccent,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
          textStyle: const TextStyle(fontWeight: FontWeight.w600, letterSpacing: 0.3),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: HcColors.text,
          side: const BorderSide(color: HcColors.hairline),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 14),
        ),
      ),
      chipTheme: base.chipTheme.copyWith(
        backgroundColor: HcColors.surfaceAlt,
        side: const BorderSide(color: HcColors.hairline),
        labelStyle: const TextStyle(color: HcColors.muted, fontSize: 12),
      ),
      sliderTheme: base.sliderTheme.copyWith(
        activeTrackColor: HcColors.accent,
        thumbColor: HcColors.accent,
        inactiveTrackColor: HcColors.hairline,
        overlayColor: HcColors.accent.withValues(alpha: 0.15),
      ),
      switchTheme: base.switchTheme.copyWith(
        trackColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? HcColors.accent : HcColors.surfaceAlt,
        ),
        thumbColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? HcColors.text : HcColors.muted,
        ),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: HcColors.surfaceAlt,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: HcColors.hairline),
        ),
        textStyle: const TextStyle(color: HcColors.text, fontSize: 12),
      ),
    );
  }
}

/// Monospaced, tabular-figured text used for telemetry readouts (FPS, ms,
/// resolution) so numbers line up and change width predictably.
TextStyle telemetryStyle({double size = 12, Color? color}) {
  return TextStyle(
    fontFamily: 'monospace',
    fontSize: size,
    color: color ?? HcColors.muted,
    fontFeatures: const [FontFeature.tabularFigures()],
  );
}
