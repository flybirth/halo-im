import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Android already ships a Chinese font. The bundled Noto file is left out of
/// release APKs, so Android must not ask for that family.
List<String> get linkxHanFallback => !kIsWeb && Platform.isAndroid
    ? const <String>[]
    : const <String>['Noto Sans SC'];

class LinkxTheme {
  static const blue = Color(0xFF0090FC);
  static const ink = Color(0xFF142033);
  static const muted = Color(0xFF7A8699);
  static const canvas = Color(0xFFF5F7FB);
  static const line = Color(0xFFE8ECF2);
  static final display = TextStyle(
    fontFamily: 'Chakra Petch',
    fontFamilyFallback: linkxHanFallback,
    fontWeight: FontWeight.w500,
  );
  static final ThemeData light = ThemeData(
    useMaterial3: true,
    fontFamily: 'Geist Sans',
    fontFamilyFallback: linkxHanFallback,
    colorScheme: ColorScheme.fromSeed(
      seedColor: blue,
      primary: blue,
      primaryContainer: const Color(0xFFE5F4FF),
      secondary: blue,
      onSecondary: Colors.white,
      secondaryContainer: const Color(0xFFEAF6FF),
      onSecondaryContainer: blue,
      surface: Colors.white,
      onSurface: ink,
      onSurfaceVariant: muted,
      outline: const Color(0xFFD7DEEA),
      outlineVariant: line,
    ),
    scaffoldBackgroundColor: canvas,
    textTheme: const TextTheme(
      headlineLarge: TextStyle(
        fontSize: 32,
        fontWeight: FontWeight.w600,
        height: 1.3,
        letterSpacing: -0.8,
      ),
      headlineMedium: TextStyle(
        fontSize: 28,
        fontWeight: FontWeight.w600,
        height: 1.3,
        letterSpacing: -0.6,
      ),
      titleLarge: TextStyle(
        fontSize: 20,
        fontWeight: FontWeight.w600,
        height: 1.35,
      ),
      titleMedium: TextStyle(
        fontSize: 16,
        fontWeight: FontWeight.w600,
        height: 1.4,
      ),
      titleSmall: TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w500,
        height: 1.4,
      ),
      bodyLarge: TextStyle(fontSize: 16, height: 1.5),
      bodyMedium: TextStyle(fontSize: 14, height: 1.5),
      bodySmall: TextStyle(fontSize: 12, height: 1.45, color: muted),
      labelLarge: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
      labelMedium: TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
    ),
    appBarTheme: AppBarTheme(
      centerTitle: false,
      titleTextStyle: TextStyle(
        fontFamily: 'Chakra Petch',
        fontFamilyFallback: linkxHanFallback,
        fontWeight: FontWeight.w500,
        fontSize: 20,
        color: ink,
      ),
      backgroundColor: Colors.white,
      foregroundColor: ink,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      elevation: 0,
      toolbarHeight: 60,
      systemOverlayStyle: SystemUiOverlayStyle.dark,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: const Color(0xFFF3F5F9),
      hintStyle: const TextStyle(color: muted, fontSize: 14),
      labelStyle: const TextStyle(color: muted, fontSize: 14),
      prefixIconColor: muted,
      suffixIconColor: muted,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: Colors.transparent),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: Colors.transparent),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: blue, width: 1.5),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(64, 56),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        backgroundColor: blue,
        foregroundColor: Colors.white,
        elevation: 0,
        textStyle: TextStyle(
          fontFamily: 'Geist Sans',
          fontFamilyFallback: linkxHanFallback,
          fontSize: 16,
          fontWeight: FontWeight.w600,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(64, 56),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        side: const BorderSide(color: line),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: const Size(64, 36),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        padding: const EdgeInsets.symmetric(horizontal: 14),
      ),
    ),
    cardTheme: CardThemeData(
      color: Colors.white,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
    ),
    listTileTheme: const ListTileThemeData(
      iconColor: ink,
      contentPadding: EdgeInsets.symmetric(horizontal: 20, vertical: 2),
      minVerticalPadding: 12,
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: ink,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: Colors.white,
      surfaceTintColor: Colors.transparent,
      elevation: 4,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
    ),
    navigationBarTheme: NavigationBarThemeData(
      height: 72,
      backgroundColor: Colors.white,
      indicatorColor: Colors.transparent,
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(
          size: 24,
          color: states.contains(WidgetState.selected) ? blue : muted,
        ),
      ),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => display.copyWith(
          fontSize: 11,
          color: states.contains(WidgetState.selected) ? blue : muted,
        ),
      ),
    ),
    switchTheme: SwitchThemeData(
      materialTapTargetSize: MaterialTapTargetSize.padded,
      thumbColor: const WidgetStatePropertyAll(Colors.white),
      // A blank native thumb icon keeps the off/on thumb at the same diameter.
      // Material 3 otherwise shrinks the off thumb to a small grey dot.
      thumbIcon: const WidgetStatePropertyAll(Icon(null)),
      trackColor: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        if (states.contains(WidgetState.disabled)) {
          return selected ? const Color(0xFFB7DCFF) : const Color(0xFFE7EBF1);
        }
        return selected ? blue : const Color(0xFFCBD3DF);
      }),
      trackOutlineColor: WidgetStateProperty.resolveWith((states) {
        return !states.contains(WidgetState.disabled) &&
                states.contains(WidgetState.focused)
            ? blue
            : Colors.transparent;
      }),
      trackOutlineWidth: WidgetStateProperty.resolveWith((states) {
        return !states.contains(WidgetState.disabled) &&
                states.contains(WidgetState.focused)
            ? 2.0
            : 0.0;
      }),
      overlayColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.disabled)) return Colors.transparent;
        if (states.contains(WidgetState.focused)) {
          return blue.withValues(alpha: 0.12);
        }
        if (states.contains(WidgetState.pressed)) {
          return blue.withValues(alpha: 0.10);
        }
        if (states.contains(WidgetState.hovered)) {
          return blue.withValues(alpha: 0.06);
        }
        return Colors.transparent;
      }),
    ),
    dividerTheme: const DividerThemeData(color: line, thickness: 1, space: 1),
    dividerColor: line,
  );
}
