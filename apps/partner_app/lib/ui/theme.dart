import 'package:material_ui/material_ui.dart';

import '../data/front_desk_store.dart';

ThemeData buildTheme(Brightness brightness, {String? fontFamily}) {
  final scheme = ColorScheme.fromSeed(
    seedColor: const Color(0xFF1F5E6B),
    brightness: brightness,
  );
  final corners = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(12),
  );
  return ThemeData(
    fontFamily: fontFamily,
    colorScheme: scheme,
    cardTheme: CardThemeData(shape: corners),
    // Vùng chạm từ 48, kể cả trên web nơi mật độ mặc định bị thu gọn.
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(minimumSize: const Size(64, 48)),
    ),
    dividerTheme: DividerThemeData(color: scheme.outlineVariant),
    // Dòng gợi ý dưới ô nhập xuống dòng trong hộp thoại hẹp, không cắt "…".
    inputDecorationTheme: const InputDecorationThemeData(helperMaxLines: 3),
  );
}

/// Màu chỉ hỗ trợ; trạng thái luôn có chữ đi kèm.
extension RoomStateStyle on RoomState {
  String get label => switch (this) {
    RoomState.free => 'Trống',
    RoomState.awaiting => 'Chờ khách',
    RoomState.occupied => 'Đang ở',
    RoomState.overdue => 'Quá giờ',
    RoomState.uncleaned => 'Chưa dọn',
    // Còn trong phút dọn máy chủ giữ, chưa bán lại (đã bấm "Đã dọn xong" sớm, hoặc lượt trả
    // trước câu 101).
    RoomState.cleaning => 'Giữ giờ dọn',
    RoomState.inactive => 'Ngừng dùng',
  };

  (Color background, Color foreground) colors(ColorScheme scheme) {
    final dark = scheme.brightness == Brightness.dark;
    return switch (this) {
      RoomState.free => (scheme.surface, scheme.onSurface),
      RoomState.awaiting =>
        dark
            ? (const Color(0xFF5A4300), const Color(0xFFFFE1A0))
            : (const Color(0xFFFFE3A3), const Color(0xFF3D2C00)),
      RoomState.occupied =>
        dark
            ? (scheme.primaryContainer, scheme.onPrimaryContainer)
            : (scheme.primary, scheme.onPrimary),
      RoomState.overdue => (scheme.error, scheme.onError),
      RoomState.uncleaned => (
        scheme.tertiaryContainer,
        scheme.onTertiaryContainer,
      ),
      RoomState.cleaning => (
        scheme.secondaryContainer,
        scheme.onSecondaryContainer,
      ),
      RoomState.inactive => (
        scheme.surfaceContainerHighest,
        scheme.onSurfaceVariant,
      ),
    };
  }
}
