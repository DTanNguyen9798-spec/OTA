import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'config.dart';
import 'data/admin_api.dart';
import 'data/api_client.dart';
import 'data/session.dart';
import 'ui/home_shell.dart';
import 'ui/login_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final baseUrl = resolveApiBaseUrl(
    apiBaseUrlSetting,
    web: kIsWeb,
    release: kReleaseMode,
    page: Uri.base,
  );
  if (baseUrl == null) {
    runApp(const MissingConfigApp());
    return;
  }
  final client = ApiClient(baseUrl);
  final auth = AuthController(api: client, storage: SecureSessionStorage());
  unawaited(auth.restore());
  runApp(AdminApp(auth: auth, api: HttpAdminApi(client)));
}

ThemeData buildTheme() => ThemeData(
  colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF3949AB)),
  fontFamily: 'Roboto',
);

class MissingConfigApp extends StatelessWidget {
  const MissingConfigApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    // Lịch, đồng hồ chọn giờ và chữ có sẵn của Material bằng tiếng Việt.
    locale: const Locale('vi'),
    supportedLocales: const [Locale('vi')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    title: 'Quản trị hệ thống',
    theme: buildTheme(),
    home: const Scaffold(
      body: Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'Chưa cấu hình địa chỉ máy chủ.\n'
            'Build lại với --dart-define=API_BASE_URL=https://...',
            textAlign: TextAlign.center,
          ),
        ),
      ),
    ),
  );
}

class AdminApp extends StatefulWidget {
  const AdminApp({super.key, required this.auth, required this.api});

  final AuthController auth;
  final AdminApi api;

  @override
  State<AdminApp> createState() => _AdminAppState();
}

class _AdminAppState extends State<AdminApp> {
  final _navigator = GlobalKey<NavigatorState>();

  @override
  void initState() {
    super.initState();
    widget.auth.addListener(_onAuthChanged);
  }

  @override
  void dispose() {
    widget.auth.removeListener(_onAuthChanged);
    super.dispose();
  }

  void _onAuthChanged() {
    // Hộp thoại đang mở của phiên cũ không được nằm lại trên màn đăng nhập.
    if (widget.auth.status != AuthStatus.signedIn) {
      _navigator.currentState?.popUntil((route) => route.isFirst);
    }
    setState(() {});
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    // Lịch, đồng hồ chọn giờ và chữ có sẵn của Material bằng tiếng Việt.
    locale: const Locale('vi'),
    supportedLocales: const [Locale('vi')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    title: 'Quản trị hệ thống',
    navigatorKey: _navigator,
    debugShowCheckedModeBanner: false,
    theme: buildTheme(),
    home: switch (widget.auth.status) {
      AuthStatus.starting => const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      ),
      AuthStatus.unreachable => UnreachableScreen(auth: widget.auth),
      AuthStatus.signedOut => LoginScreen(auth: widget.auth),
      AuthStatus.signedIn => HomeShell(auth: widget.auth, api: widget.api),
    },
  );
}
