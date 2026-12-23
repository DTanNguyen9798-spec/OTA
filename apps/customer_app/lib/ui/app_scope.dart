import 'package:material_ui/material_ui.dart';

import '../core/clock.dart';
import '../data/booking_repository.dart';

/// Những thứ dùng chung toàn app: repository, đồng hồ, tab đang mở.
class AppServices {
  AppServices({
    required this.repository,
    required this.clock,
    this.clockChanges,
  }) : tabIndex = ValueNotifier<int>(0);

  final BookingRepository repository;
  final Clock clock;
  final Listenable? clockChanges;
  final ValueNotifier<int> tabIndex;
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
