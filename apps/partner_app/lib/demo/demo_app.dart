/// Ghép [PartnerApp] thật với máy chủ giả, phiên giả và kênh báo đơn giả.
library;

import 'dart:async';
import 'dart:convert';

import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import '../data/api_client.dart';
import '../data/front_desk_api.dart';
import '../data/front_desk_channel.dart';
import '../data/front_desk_store.dart';
import '../data/payments_api.dart';
import '../data/session.dart';
import '../data/stay_guest_api.dart';
import '../main.dart';
import 'demo_backend.dart';

const demoBannerText = 'Bản xem thử, dữ liệu mẫu';

/// [data] là nội dung `assets/demo/demo_data.json`. Test truyền [backend] để soi.
Widget createDemoApp(String data, {DemoBackend? backend}) =>
    DemoApp(backend ?? DemoBackend(jsonDecode(data) as Map<String, Object?>));

class DemoApp extends StatefulWidget {
  const DemoApp(this.backend, {super.key});

  final DemoBackend backend;

  @override
  State<DemoApp> createState() => _DemoAppState();
}

class _DemoAppState extends State<DemoApp> {
  late final ApiClient _client = ApiClient(
    Uri.parse('https://demo.invalid/'),
    client: MockClient(widget.backend.handle),
  );
  late final AuthController _auth = AuthController(
    api: _client,
    storage: _MemorySession(),
  );

  @override
  void initState() {
    super.initState();
    unawaited(_auth.restore());
  }

  @override
  void dispose() {
    _auth.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.ltr,
    child: Column(
      children: [
        // Dải nằm trên app, không đè lên nút nào.
        Container(
          width: double.infinity,
          color: const Color(0xFFFFE3A3),
          child: const SafeArea(
            bottom: false,
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: 3),
              child: Text(
                demoBannerText,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: 'Roboto',
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: Color(0xFF3D2C00),
                  decoration: TextDecoration.none,
                ),
              ),
            ),
          ),
        ),
        Expanded(
          child: Builder(
            builder: (context) => MediaQuery.removePadding(
              context: context,
              removeTop: true,
              child: PartnerApp(
                auth: _auth,
                fontFamily: 'Roboto',
                createDesk: () => FrontDeskStore(
                  HttpFrontDeskApi(_client),
                  stayGuests: HttpStayGuestApi(_client),
                  payments: HttpPaymentsApi(_client),
                  role: () => _auth.staff?.role,
                ),
                createChannel: (desk) => FrontDeskChannel(
                  url: Uri.parse('wss://demo.invalid/front-desk'),
                  token: () => _client.token,
                  onChange: desk.refresh,
                  onSessionEnded: _auth.expireSession,
                  connect: (_) => _DemoLink(),
                ),
              ),
            ),
          ),
        ),
      ],
    ),
  );
}

/// Đã có sẵn phiên của Chủ: mở là vào thẳng, không gõ mật khẩu.
class _MemorySession implements SessionStorage {
  String? _value = jsonEncode({
    'token': 'demo',
    'expiresAt': '2999-01-01T00:00:00Z',
  });

  @override
  Future<String?> read() async => _value;

  @override
  Future<void> write(String value) async => _value = value;

  @override
  Future<void> delete() async => _value = null;
}

/// Kênh báo đơn không dùng mạng: chỉ trả `ready` để app không nối lại liên tục.
class _DemoLink implements FrontDeskLink {
  final _incoming = StreamController<Object?>();

  @override
  Stream<Object?> get messages => _incoming.stream;

  @override
  int? get closeCode => null;

  @override
  String? get closeReason => null;

  @override
  void send(String text) => _incoming.add(
    jsonEncode({
      'event': 'ready',
      'data': {'heartbeatSeconds': 86400},
    }),
  );

  @override
  void close() => unawaited(_incoming.close());
}
