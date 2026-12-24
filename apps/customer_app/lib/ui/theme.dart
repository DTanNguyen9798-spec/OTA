import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'motion.dart';

/// Bo góc và vùng chạm dùng chung.
abstract final class Radii {
  static const double control = 12;
  static const double card = 12;
  static const double sheet = 20;
}

/// Vùng chạm nhỏ nhất.
const minTouchTarget = 48.0;

/// Bảng màu trong docs/thiet-ke-giao-dien.md mục 1.
/// primary: nút và giá; secondary: chữa lành (còn phòng, thành công);
/// tertiary: cần chú ý (sắp hết phòng, sắp hết giờ giữ).
const _light = ColorScheme(
  brightness: Brightness.light,
  primary: Color(0xFF8F3A5B),
  onPrimary: Color(0xFFFFFFFF),
  primaryContainer: Color(0xFFF9DFE7),
  onPrimaryContainer: Color(0xFF4A1229),
  secondary: Color(0xFF3F6B57),
  onSecondary: Color(0xFFFFFFFF),
  secondaryContainer: Color(0xFFDCEBE2),
  onSecondaryContainer: Color(0xFF14362A),
  tertiary: Color(0xFF8A4B1F),
  onTertiary: Color(0xFFFFFFFF),
  tertiaryContainer: Color(0xFFFBE6D3),
  onTertiaryContainer: Color(0xFF4E2708),
  error: Color(0xFFB3261E),
  onError: Color(0xFFFFFFFF),
  errorContainer: Color(0xFFF9DEDC),
  onErrorContainer: Color(0xFF410E0B),
  surface: Color(0xFFFFFFFF),
  onSurface: Color(0xFF2A1F24),
  onSurfaceVariant: Color(0xFF6A5A61),
  surfaceContainerLowest: Color(0xFFFFFFFF),
  surfaceContainerLow: Color(0xFFFFFFFF),
  surfaceContainer: Color(0xFFF8F1ED),
  surfaceContainerHigh: Color(0xFFF5ECE8),
  surfaceContainerHighest: Color(0xFFF2E8E4),
  outline: Color(0xFF8B7A81),
  outlineVariant: Color(0xFFE9DEDA),
  inverseSurface: Color(0xFF362A2F),
  onInverseSurface: Color(0xFFFBF1F3),
  inversePrimary: Color(0xFFF2AFC4),
);

const _dark = ColorScheme(
  brightness: Brightness.dark,
  primary: Color(0xFFF2AFC4),
  onPrimary: Color(0xFF4A1229),
  primaryContainer: Color(0xFF6B2743),
  onPrimaryContainer: Color(0xFFFFD9E4),
  secondary: Color(0xFFA9D3BE),
  onSecondary: Color(0xFF14362A),
  secondaryContainer: Color(0xFF264A3B),
  onSecondaryContainer: Color(0xFFDCEBE2),
  tertiary: Color(0xFFF0B98C),
  onTertiary: Color(0xFF3D1E08),
  tertiaryContainer: Color(0xFF5C3517),
  onTertiaryContainer: Color(0xFFFFE0C7),
  error: Color(0xFFFFB4AB),
  onError: Color(0xFF690005),
  errorContainer: Color(0xFF93000A),
  onErrorContainer: Color(0xFFFFDAD6),
  surface: Color(0xFF241B20),
  onSurface: Color(0xFFF1E6E9),
  onSurfaceVariant: Color(0xFFC4B3BA),
  surfaceContainerLowest: Color(0xFF181215),
  surfaceContainerLow: Color(0xFF211A1D),
  surfaceContainer: Color(0xFF241B20),
  surfaceContainerHigh: Color(0xFF30252B),
  surfaceContainerHighest: Color(0xFF3B2F35),
  outline: Color(0xFF9C8A92),
  outlineVariant: Color(0xFF45363E),
  inverseSurface: Color(0xFFF1E6E9),
  onInverseSurface: Color(0xFF362A2F),
  inversePrimary: Color(0xFF8F3A5B),
);

/// Cỡ chữ: thân 16, phụ không dưới 13, tiêu đề màn 22–24. Phông hệ thống.
const _textTheme = TextTheme(
  headlineSmall: TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
  titleLarge: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
  titleMedium: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
  titleSmall: TextStyle(fontSize: 14),
  bodyLarge: TextStyle(fontSize: 16),
  bodyMedium: TextStyle(fontSize: 16),
  bodySmall: TextStyle(fontSize: 13),
  labelLarge: TextStyle(fontSize: 14),
  labelMedium: TextStyle(fontSize: 13),
  labelSmall: TextStyle(fontSize: 13),
);

/// Tên khách sạn hoặc hạng phòng trên thẻ.
const cardTitleStyle = TextStyle(fontSize: 18, fontWeight: FontWeight.w700);

ThemeData buildTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final scheme = dark ? _dark : _light;
  final background = dark ? const Color(0xFF181215) : const Color(0xFFFBF6F2);
  final shape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(Radii.control),
  );

  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: background,
    splashFactory: InkRipple.splashFactory,
    textTheme: _textTheme,
    materialTapTargetSize: MaterialTapTargetSize.padded,
    pageTransitionsTheme: PageTransitionsTheme(
      builders: {
        for (final p in TargetPlatform.values)
          p: const FadeSlidePageTransitionsBuilder(),
      },
    ),
    appBarTheme: AppBarThemeData(
      backgroundColor: background,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      systemOverlayStyle: dark
          ? SystemUiOverlayStyle.light
          : SystemUiOverlayStyle.dark,
      titleTextStyle: TextStyle(
        color: scheme.onSurface,
        fontSize: 22,
        fontWeight: FontWeight.w700,
      ),
    ),
    cardTheme: CardThemeData(
      color: scheme.surface,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Radii.card),
        side: BorderSide(color: scheme.outlineVariant),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(54),
        shape: shape,
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size.fromHeight(54),
        shape: shape,
        side: BorderSide(color: scheme.outlineVariant),
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: const Size(minTouchTarget, minTouchTarget),
        shape: shape,
        textStyle: const TextStyle(fontWeight: FontWeight.w600),
      ),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: scheme.surfaceContainerHigh,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(Radii.control),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(Radii.control),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(Radii.control),
        borderSide: BorderSide(color: scheme.primary, width: 2),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(Radii.control),
        borderSide: BorderSide(color: scheme.error, width: 1.5),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(Radii.control),
        borderSide: BorderSide(color: scheme.error, width: 2),
      ),
    ),
    chipTheme: ChipThemeData(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Radii.control),
      ),
      side: WidgetStateBorderSide.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? BorderSide(color: scheme.primary, width: 1.5)
            : BorderSide(color: scheme.outlineVariant),
      ),
      backgroundColor: scheme.surface,
      selectedColor: scheme.primaryContainer,
      labelStyle: TextStyle(
        // Ô bị khoá phải mờ đi, khác ô bấm được.
        color: WidgetStateColor.resolveWith(
          (states) => states.contains(WidgetState.disabled)
              ? scheme.onSurface.withValues(alpha: 0.38)
              : scheme.onSurface,
        ),
        fontWeight: FontWeight.w600,
      ),
      // ChoiceChip lấy kiểu này khi đang chọn.
      secondaryLabelStyle: TextStyle(
        color: scheme.onPrimaryContainer,
        fontWeight: FontWeight.w700,
      ),
      showCheckmark: false,
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      indicatorColor: scheme.primaryContainer,
      height: 68,
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(
          color: states.contains(WidgetState.selected)
              ? scheme.onPrimaryContainer
              : scheme.onSurfaceVariant,
        ),
      ),
      labelTextStyle: WidgetStatePropertyAll(
        TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: scheme.onSurface,
        ),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Radii.sheet),
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(Radii.sheet)),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: shape,
    ),
    dividerTheme: DividerThemeData(color: scheme.outlineVariant, space: 1),
  );
}
