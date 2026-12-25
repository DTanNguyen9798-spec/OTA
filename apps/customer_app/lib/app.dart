import 'package:material_ui/material_ui.dart';

import 'core/clock.dart';
import 'data/api/device_key.dart';
import 'data/booking_repository.dart';
import 'screens/shell_screen.dart';
import 'ui/app_scope.dart';
import 'ui/open_external.dart';
import 'ui/theme.dart';

/// Tên hiển thị trung tính của app.
const appName = 'Ngơi';

class CustomerApp extends StatefulWidget {
  const CustomerApp({
    super.key,
    required this.repository,
    required this.clock,
    this.clockChanges,
    this.openUrl = openExternal,
    this.introStore,
  });

  final BookingRepository repository;
  final Clock clock;

  /// Báo khi [clock] được chỉnh theo giờ máy chủ.
  final Listenable? clockChanges;

  final Future<bool> Function(Uri url) openUrl;

  /// Kho giữ cờ "đã xem giới thiệu". `null`: không hiện giới thiệu.
  final SecretStore? introStore;

  @override
  State<CustomerApp> createState() => _CustomerAppState();
}

class _CustomerAppState extends State<CustomerApp> {
  late final AppServices _services = AppServices(
    repository: widget.repository,
    clock: widget.clock,
    clockChanges: widget.clockChanges,
    openUrl: widget.openUrl,
    introStore: widget.introStore,
  );

  @override
  Widget build(BuildContext context) {
    return AppScope(
      services: _services,
      child: MaterialApp(
        title: appName,
        debugShowCheckedModeBanner: false,
        theme: buildTheme(Brightness.light),
        darkTheme: buildTheme(Brightness.dark),
        themeMode: ThemeMode.system,
        locale: const Locale('vi'),
        supportedLocales: const [Locale('vi')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: const ShellScreen(),
      ),
    );
  }
}
