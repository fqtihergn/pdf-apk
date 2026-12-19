import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

/// Uygulamanin tek tasarim dili: renkler, kose yaricaplari, tema.
const Color kAccent = Color(0xFF4C8DF6);
const double kRadius = 20;

Color bgFor(Brightness b) =>
    b == Brightness.dark ? const Color(0xFF0E0F12) : const Color(0xFFF3F4F7);

Color surfaceFor(Brightness b) =>
    b == Brightness.dark ? const Color(0xFF1A1C21) : Colors.white;

Color surface2For(Brightness b) =>
    b == Brightness.dark ? const Color(0xFF24272D) : const Color(0xFFE8EAEE);

Color mutedFor(Brightness b) =>
    b == Brightness.dark ? const Color(0xFF9AA0AA) : const Color(0xFF6B7280);

ThemeData buildTheme(Brightness b) {
  final dark = b == Brightness.dark;
  final base = ColorScheme.fromSeed(seedColor: kAccent, brightness: b);
  final cs = base.copyWith(
    primary: dark ? const Color(0xFF8AB4FF) : const Color(0xFF2F6FE0),
    onPrimary: dark ? const Color(0xFF0B1B3A) : Colors.white,
    primaryContainer: dark ? const Color(0xFF1F2F4F) : const Color(0xFFDCE8FF),
    onPrimaryContainer: dark ? const Color(0xFFD6E4FF) : const Color(0xFF0B2A66),
    surface: surfaceFor(b),
    onSurface: dark ? const Color(0xFFECEEF2) : const Color(0xFF15171C),
    surfaceContainerHighest: surface2For(b),
    outlineVariant: dark ? const Color(0xFF2E3138) : const Color(0xFFDDE0E6),
  );
  final shape20 = RoundedRectangleBorder(borderRadius: BorderRadius.circular(kRadius));
  return ThemeData(
    useMaterial3: true,
    brightness: b,
    colorScheme: cs,
    scaffoldBackgroundColor: bgFor(b),
    splashFactory: InkSparkle.splashFactory,
    appBarTheme: AppBarTheme(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: true,
      titleTextStyle: TextStyle(
        fontSize: 17,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.2,
        color: cs.onSurface,
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: surfaceFor(b),
      surfaceTintColor: Colors.transparent,
      clipBehavior: Clip.antiAlias,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: dark ? const Color(0xFF2B2E35) : const Color(0xFF22252B),
      contentTextStyle: const TextStyle(color: Colors.white, fontSize: 14),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: surfaceFor(b),
      surfaceTintColor: Colors.transparent,
      elevation: 8,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        shape: const StadiumBorder(),
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
        textStyle: const TextStyle(fontWeight: FontWeight.w600),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        shape: const StadiumBorder(),
        textStyle: const TextStyle(fontWeight: FontWeight.w600),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(shape: const StadiumBorder()),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: cs.primary,
      foregroundColor: cs.onPrimary,
      elevation: 3,
      highlightElevation: 4,
      extendedTextStyle:
          const TextStyle(fontWeight: FontWeight.w600, letterSpacing: 0.1),
      shape: const StadiumBorder(),
    ),
    chipTheme: ChipThemeData(
      shape: const StadiumBorder(),
      side: BorderSide.none,
      backgroundColor: surface2For(b),
    ),
    listTileTheme: ListTileThemeData(shape: shape20),
    sliderTheme: SliderThemeData(
      trackHeight: 4,
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
      overlayShape: const RoundSliderOverlayShape(overlayRadius: 18),
    ),
    dividerTheme: DividerThemeData(color: cs.outlineVariant, space: 1),
  );
}

/// Yari saydam, yuvarlak, golgeli yuzey. [blur] 0 ise bulaniklik yok (ucuz).
class Glass extends StatelessWidget {
  const Glass({
    super.key,
    required this.child,
    this.radius = 28,
    this.blur = 0,
    this.opacity = 0.94,
    this.padding,
    this.shadow = true,
  });

  final Widget child;
  final double radius;
  final double blur;
  final double opacity;
  final EdgeInsetsGeometry? padding;
  final bool shadow;

  @override
  Widget build(BuildContext context) {
    final b = Theme.of(context).brightness;
    final dark = b == Brightness.dark;
    final r = BorderRadius.circular(radius);
    Widget inner = Container(
      padding: padding,
      decoration: BoxDecoration(
        color: surfaceFor(b).withOpacity(opacity),
        borderRadius: r,
        border: Border.all(
          color: dark ? const Color(0x14FFFFFF) : const Color(0x0F000000),
        ),
      ),
      child: child,
    );
    if (blur > 0) {
      inner = BackdropFilter(
        filter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
        child: inner,
      );
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: r,
        boxShadow: shadow
            ? [
                BoxShadow(
                  color: Color(dark ? 0x66000000 : 0x26000000),
                  blurRadius: 24,
                  offset: const Offset(0, 8),
                ),
              ]
            : null,
      ),
      child: ClipRRect(borderRadius: r, child: inner),
    );
  }
}

/// Yuvarlak, hafif zeminli ikon dugmesi (kitaplik ust cubugu vb.).
class RoundBtn extends StatelessWidget {
  const RoundBtn({super.key, required this.icon, required this.onTap, this.tooltip});

  final IconData icon;
  final VoidCallback onTap;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final b = Theme.of(context).brightness;
    return Padding(
      padding: const EdgeInsets.only(left: 8),
      child: Material(
        color: surfaceFor(b),
        shape: CircleBorder(
          side: BorderSide(
            color: b == Brightness.dark
                ? const Color(0x14FFFFFF)
                : const Color(0x0F000000),
          ),
        ),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: Tooltip(
            message: tooltip ?? '',
            child: SizedBox(
              width: 44,
              height: 44,
              child: Icon(icon, size: 22),
            ),
          ),
        ),
      ),
    );
  }
}
