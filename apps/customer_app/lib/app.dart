import 'package:material_ui/material_ui.dart';

import 'core/clock.dart';
import 'data/booking_repository.dart';
import 'screens/shell_screen.dart';
import 'ui/app_scope.dart';
import 'ui/theme.dart';

/// Tên hiển thị trung tính của app.
const appName = 'Ngơi';

class CustomerApp extends StatefulWidget {
  const CustomerApp({
    super.key,
    required this.repository,
    required this.clock,
    this.clockChanges,
  });

  final BookingRepository repository;
  final Clock clock;

  /// Báo khi [clock] được chỉnh theo giờ máy chủ.
  final Listenable? clockChanges;

  @override
  State<CustomerApp> createState() => _CustomerAppState();
}

class _CustomerAppState extends State<CustomerApp> {
  late final AppServices _services = AppServices(
    repository: widget.repository,
    clock: widget.clock,
    clockChanges: widget.clockChanges,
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
