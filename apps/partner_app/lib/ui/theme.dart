import 'package:material_ui/material_ui.dart';

import '../data/front_desk_store.dart';

ThemeData buildTheme(Brightness brightness, {String? fontFamily}) => ThemeData(
  fontFamily: fontFamily,
  colorScheme: ColorScheme.fromSeed(
    seedColor: const Color(0xFF1F5E6B),
    brightness: brightness,
  ),
);

/// Màu chỉ hỗ trợ; trạng thái luôn có chữ đi kèm.
extension RoomStateStyle on RoomState {
  String get label => switch (this) {
    RoomState.free => 'Trống',
    RoomState.awaiting => 'Chờ khách',
    RoomState.occupied => 'Đang ở',
    RoomState.overdue => 'Quá giờ',
    RoomState.cleaning => 'Đang dọn',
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
