import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'alarm/alarm.dart';
import 'config.dart';
import 'data/api_client.dart';
import 'data/front_desk_api.dart';
import 'data/front_desk_channel.dart';
import 'data/front_desk_store.dart';
import 'data/hotel_time.dart';
import 'data/session.dart';
import 'data/payments_api.dart';
import 'data/stay_guest_api.dart';
import 'push/firebase_push.dart';
import 'push/push_service.dart';
import 'ui/home_shell.dart';
import 'ui/login_screen.dart';
import 'ui/password_screen.dart';
import 'ui/theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final baseUrl = resolveApiBaseUrl(
    apiBaseUrlSetting,
    web: kIsWeb,
    release: kReleaseMode,
    page: Uri.base,
  );
  final frontDeskUrl = baseUrl == null
      ? null
      : resolveFrontDeskUrl(
          frontDeskUrlSetting,
          api: baseUrl,
          release: kReleaseMode,
        );
  if (baseUrl == null || frontDeskUrl == null) {
    runApp(const MissingConfigApp());
    return;
  }
  final client = ApiClient(baseUrl, onServerTime: observeServerTime);
  final auth = AuthController(api: client, storage: SecureSessionStorage());
  // Thông báo đẩy chỉ có trên điện thoại. Chưa có google-services.json thì tự tắt.
  final mobile =
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);
  final push = PushService(
    api: client,
    platform: mobile ? FirebasePushPlatform() : null,
    platformName: defaultTargetPlatform == TargetPlatform.iOS
        ? 'ios'
        : 'android',
  );
  auth.beforeLogout = push.unregister;
  unawaited(auth.restore());
  runApp(
    PartnerApp(
      auth: auth,
      push: push,
      createDesk: () => FrontDeskStore(
        HttpFrontDeskApi(client),
        stayGuests: HttpStayGuestApi(client),
        payments: HttpPaymentsApi(client),
        role: () => auth.staff?.role,
      ),
      createChannel: (desk) => FrontDeskChannel(
        url: frontDeskUrl,
        token: () => client.token,
        onChange: desk.refresh,
        onSessionEnded: auth.expireSession,
      ),
    ),
  );
}

class MissingConfigApp extends StatelessWidget {
  const MissingConfigApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    // Lịch, đồng hồ chọn giờ và chữ có sẵn của Material bằng tiếng Việt.
    locale: const Locale('vi'),
    supportedLocales: const [Locale('vi')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    title: 'Lễ tân',
    theme: buildTheme(Brightness.light),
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

class PartnerApp extends StatefulWidget {
  const PartnerApp({
    super.key,
    required this.auth,
    required this.createDesk,
    this.createChannel,
    this.ring = playAlarm,
    this.push,
    this.fontFamily,
  });

  final AuthController auth;

  /// Thông báo đẩy (FCM) khi app đóng. `null` thì không dùng.
  final PushService? push;

  /// Mỗi phiên đăng nhập một kho dữ liệu riêng, đăng xuất là bỏ.
  final FrontDeskStore Function() createDesk;
  final void Function() ring;

  /// Chỉ bản xem thử đặt; `null` giữ phông mặc định.
  final String? fontFamily;

  /// Kênh báo đơn của phiên đăng nhập, sống cùng kho dữ liệu.
  final FrontDeskChannel Function(FrontDeskStore desk)? createChannel;

  @override
  State<PartnerApp> createState() => _PartnerAppState();
}

class _PartnerAppState extends State<PartnerApp> {
  final _navigator = GlobalKey<NavigatorState>();
  FrontDeskStore? _desk;
  FrontDeskChannel? _channel;

  @override
  void initState() {
    super.initState();
    widget.auth.addListener(_onAuthChanged);
    _syncDesk();
    unawaited(widget.push?.init(onMessage: () => _desk?.refresh()));
  }

  @override
  void dispose() {
    widget.auth.removeListener(_onAuthChanged);
    _channel?.dispose();
    _desk?.dispose();
    super.dispose();
  }

  void _onAuthChanged() {
    // Hộp thoại đang mở của phiên cũ không được nằm lại trên màn đăng nhập.
    if (widget.auth.status != AuthStatus.signedIn) {
      _navigator.currentState?.popUntil((route) => route.isFirst);
    }
    setState(_syncDesk);
  }

  void _syncDesk() {
    final signedIn = widget.auth.status == AuthStatus.signedIn;
    if (signedIn && _desk == null) {
      _desk = widget.createDesk();
      // Kế toán: máy chủ từ chối cả phòng, đơn và kênh báo đơn, gọi chỉ ra lỗi.
      if (!(widget.auth.staff?.isAccountant ?? false)) {
        unawaited(_desk!.refresh());
        _channel = widget.createChannel?.call(_desk!)?..start();
      }
      if (widget.auth.staff?.receivesBookings ?? false) {
        unawaited(widget.push?.register());
      }
    } else if (!signedIn && _desk != null) {
      final old = _desk!;
      _desk = null;
      _channel?.dispose();
      _channel = null;
      // Bỏ sau khi màn hình cũ đã gỡ khỏi cây.
      WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    }
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    // Lịch, đồng hồ chọn giờ và chữ có sẵn của Material bằng tiếng Việt.
    locale: const Locale('vi'),
    supportedLocales: const [Locale('vi')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    title: 'Lễ tân',
    navigatorKey: _navigator,
    debugShowCheckedModeBanner: false,
    theme: buildTheme(Brightness.light, fontFamily: widget.fontFamily),
    darkTheme: buildTheme(Brightness.dark, fontFamily: widget.fontFamily),
    home: switch (widget.auth.status) {
      AuthStatus.starting => const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      ),
      AuthStatus.unreachable => UnreachableScreen(auth: widget.auth),
      AuthStatus.signedOut => LoginScreen(auth: widget.auth, ring: widget.ring),
      AuthStatus.passwordChange => PasswordScreen(auth: widget.auth),
      AuthStatus.signedIn => HomeShell(
        store: _desk!,
        auth: widget.auth,
        ring: widget.ring,
        push: widget.push,
      ),
    },
  );
}
