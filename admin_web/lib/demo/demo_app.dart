/// Ghép [AdminApp] thật với máy chủ giả và phiên giả.
library;

import 'dart:async';
import 'dart:convert';

import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import '../data/admin_api.dart';
import '../data/api_client.dart';
import '../data/session.dart';
import '../main.dart';
import 'demo_backend.dart';

const demoBannerText = 'Bản xem thử, dữ liệu mẫu';

/// Mã cần gõ ở các màn Điều khoản kênh, Hạng phòng kênh, Mở chặn.
const demoHintText = 'Mã khách sạn: MAU, MAY · Mã đơn để thử Mở chặn: MAU234';

const _demoToken = 'pa_xem_thu';

/// Test truyền [backend] để soi.
Widget createDemoApp({DemoBackend? backend}) =>
    DemoApp(backend ?? DemoBackend());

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
  late final HttpAdminApi _api = HttpAdminApi(_client);

  @override
  void initState() {
    super.initState();
    _auth.addListener(_stayIn);
    unawaited(_auth.restore());
  }

  /// Không có token thật để gõ lại: đăng xuất xong thì tự vào lại.
  void _stayIn() {
    if (_auth.status != AuthStatus.signedOut) return;
    scheduleMicrotask(() {
      if (mounted) unawaited(_auth.login(_demoToken));
    });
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
              padding: EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              child: Text(
                '$demoBannerText\n$demoHintText',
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
              child: AdminApp(auth: _auth, api: _api),
            ),
          ),
        ),
      ],
    ),
  );
}

/// Đã có sẵn phiên: mở là vào thẳng.
class _MemorySession implements SessionStorage {
  String? _value = jsonEncode({
    'token': _demoToken,
    'expiresAt': '2999-01-01T00:00:00Z',
  });

  @override
  Future<String?> read() async => _value;

  @override
  Future<void> write(String value) async => _value = value;

  @override
  Future<void> delete() async => _value = null;
}
