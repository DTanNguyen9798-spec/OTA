import 'package:material_ui/material_ui.dart';

/// Cùng màu xanh ngọc với app Đối tác, nền trung tính.
ThemeData buildTheme() {
  final scheme = ColorScheme.fromSeed(seedColor: const Color(0xFF1F5E6B));
  const radius = BorderRadius.all(Radius.circular(12));
  return ThemeData(
    colorScheme: scheme,
    fontFamily: 'Roboto',
    cardTheme: CardThemeData(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(color: scheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
    ),
    inputDecorationTheme: const InputDecorationThemeData(
      border: OutlineInputBorder(),
      // Mặc định một dòng: trên điện thoại chữ hướng dẫn bị cắt "...".
      helperMaxLines: 4,
      errorMaxLines: 4,
    ),
    // Lề mặc định 40 px mỗi bên làm nhãn ô nhập bị cắt trên điện thoại.
    dialogTheme: const DialogThemeData(
      insetPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 24),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(minimumSize: const Size(64, 48)),
    ),
  );
}
