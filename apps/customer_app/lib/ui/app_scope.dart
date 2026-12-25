import 'package:material_ui/material_ui.dart';

import '../core/clock.dart';
import '../data/api/device_key.dart';
import '../data/booking_repository.dart';
import 'open_external.dart';

/// Những thứ dùng chung toàn app: repository, đồng hồ, tab đang mở.
class AppServices {
  AppServices({
    required this.repository,
    required this.clock,
    this.clockChanges,
    this.openUrl = openExternal,
    this.introStore,
  }) : tabIndex = ValueNotifier<int>(0);

  final BookingRepository repository;
  final Clock clock;
  final Listenable? clockChanges;

  /// Mở liên kết ngoài app (bản đồ). `false`: không mở được.
  final Future<bool> Function(Uri url) openUrl;
  final ValueNotifier<int> tabIndex;

  /// Kho cờ giới thiệu lần đầu; `null` thì không hiện.
  final SecretStore? introStore;
}

class AppScope extends InheritedWidget {
  const AppScope({super.key, required this.services, required super.child});

  final AppServices services;

  static AppServices of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<AppScope>();
    assert(scope != null, 'Thiếu AppScope');
    return scope!.services;
  }

  @override
  bool updateShouldNotify(AppScope oldWidget) => services != oldWidget.services;
}
