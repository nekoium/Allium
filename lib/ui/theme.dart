import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

const plum = Color(0xFF543675);
const lilac = Color(0xFF8D6AB3);
const aubergine = Color(0xFF311B4A);
const paper = Color(0xFFF8F7FA);
const ink = Color(0xFF211B29);
const secondary = Color(0xFF665E72);
const outline = Color(0xFFDDD6E6);
const searchSurface = Color(0xFFEFEBF4);

ThemeData alliumTheme() => ThemeData(
  useMaterial3: true,
  colorScheme:
      ColorScheme.fromSeed(
        seedColor: plum,
        brightness: Brightness.light,
      ).copyWith(
        primary: plum,
        secondary: lilac,
        surface: paper,
        onSurface: ink,
        onSurfaceVariant: secondary,
        primaryContainer: const Color(0xFFEAE0F7),
        onPrimaryContainer: aubergine,
        outline: outline,
      ),
  scaffoldBackgroundColor: paper,
  fontFamily: 'Roboto',
  textTheme: const TextTheme(
    bodyMedium: TextStyle(fontSize: 15, height: 23 / 15, color: ink),
  ),
  iconTheme: const IconThemeData(color: secondary, size: 22),
  iconButtonTheme: IconButtonThemeData(
    style: IconButton.styleFrom(
      foregroundColor: secondary,
      minimumSize:
          defaultTargetPlatform == TargetPlatform.android ||
              defaultTargetPlatform == TargetPlatform.iOS
          ? const Size.square(48)
          : const Size.square(40),
      padding: const EdgeInsets.all(8),
    ),
  ),
  snackBarTheme: const SnackBarThemeData(
    backgroundColor: aubergine,
    actionTextColor: Color(0xFFEAE0F7),
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.all(Radius.circular(12)),
    ),
    behavior: SnackBarBehavior.floating,
  ),
);
