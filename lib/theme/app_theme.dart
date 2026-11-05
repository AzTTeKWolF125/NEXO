import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../config/device_mode.dart';

class AppColors {
  static const bg = Color(0xFF050B21);
  static const surface = Color(0xFF0E152A);
  static const card = Color(0xFF151D32);
  static const cardHover = Color(0xFF1E2436);
  static const border = Color(0xFF252D42);
  static const accent = Color(0xFF00E5FF);
  static const accentDim = Color(0xFF0086A8);
  static const accentGlow = Color(0x2200E5FF);
  static const accentBg = Color(0xFF0D1E2D);
  static const textPrimary = Color(0xFFEFF2FF);
  static const textSecondary = Color(0xFF8A96B8);
  static const textHint = Color(0xFF4A5470);
  static const success = Color(0xFF00E5A0);
  static const successBg = Color(0xFF0D2620);
  static const warning = Color(0xFFFFB020);
  static const error = Color(0xFFFF4D6A);
  static const live = Color(0xFFFF2D55);
  static const gradient1 = Color(0xFF00E5FF);
  static const gradient2 = Color(0xFF2C83FF);
}

class AppTheme {
  static ThemeData get dark {
    final lightweight =
        DeviceMode.isLowResourceDevice || DeviceMode.hasTvHardwareHint;
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      scaffoldBackgroundColor: AppColors.bg,
      splashFactory:
          lightweight ? NoSplash.splashFactory : InkSparkle.splashFactory,
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: NexoPageTransitionsBuilder(),
          TargetPlatform.windows: NexoPageTransitionsBuilder(),
          TargetPlatform.linux: NexoPageTransitionsBuilder(),
          TargetPlatform.macOS: NexoPageTransitionsBuilder(),
          TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
        },
      ),
      colorScheme: const ColorScheme.dark(
        primary: AppColors.accent,
        secondary: AppColors.gradient2,
        surface: AppColors.surface,
        error: AppColors.error,
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: AppColors.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        systemOverlayStyle: SystemUiOverlayStyle(
          statusBarIconBrightness: Brightness.light,
          statusBarBrightness: Brightness.dark,
        ),
        titleTextStyle: TextStyle(
          color: AppColors.textPrimary,
          fontSize: 18,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.3,
        ),
        iconTheme: IconThemeData(color: AppColors.textPrimary),
      ),
      tabBarTheme: const TabBarThemeData(
        labelColor: AppColors.accent,
        unselectedLabelColor: AppColors.textSecondary,
        indicatorColor: AppColors.accent,
        dividerColor: AppColors.border,
        labelStyle: TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
        unselectedLabelStyle: TextStyle(
          fontWeight: FontWeight.w400,
          fontSize: 14,
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: AppColors.card,
        selectedColor: AppColors.accentBg,
        labelStyle: const TextStyle(
          color: AppColors.textSecondary,
          fontSize: 13,
        ),
        secondaryLabelStyle: const TextStyle(
          color: AppColors.accent,
          fontSize: 13,
        ),
        side: const BorderSide(color: AppColors.border, width: 0.5),
        selectedShadowColor: Colors.transparent,
        showCheckmark: false,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: AppColors.card,
        labelStyle: const TextStyle(color: AppColors.textSecondary),
        hintStyle: const TextStyle(color: AppColors.textHint),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: AppColors.border, width: 0.5),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: AppColors.border, width: 0.5),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: AppColors.accent, width: 1),
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 14,
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: AppColors.accent,
          foregroundColor: Colors.black,
          elevation: 0,
          shadowColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
        ),
      ),
      cardTheme: CardThemeData(
        color: AppColors.card,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: AppColors.border, width: 0.5),
        ),
        margin: EdgeInsets.zero,
      ),
      snackBarTheme: const SnackBarThemeData(
        backgroundColor: AppColors.card,
        contentTextStyle: TextStyle(color: AppColors.textPrimary),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(10)),
        ),
        behavior: SnackBarBehavior.floating,
      ),
      dividerTheme: const DividerThemeData(
        color: AppColors.border,
        thickness: 0.5,
      ),
      fontFamily: 'Roboto',
    );
  }
}

class NexoPageTransitionsBuilder extends PageTransitionsBuilder {
  const NexoPageTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (DeviceMode.isDesktopPlatform &&
        (MediaQuery.disableAnimationsOf(context) ||
            MediaQuery.accessibleNavigationOf(context))) {
      return child;
    }
    if (DeviceMode.isLowResourceDevice || DeviceMode.hasTvHardwareHint) {
      return child;
    }
    return const FadeUpwardsPageTransitionsBuilder().buildTransitions(
      route,
      context,
      animation,
      secondaryAnimation,
      child,
    );
  }
}

// Gradiente del acento principal
LinearGradient get accentGradient => const LinearGradient(
      colors: [AppColors.gradient1, AppColors.gradient2],
      begin: Alignment.centerLeft,
      end: Alignment.centerRight,
    );
