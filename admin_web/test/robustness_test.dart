import 'dart:async';
import 'dart:convert';

import 'package:admin_web/data/admin_api.dart';
import 'package:admin_web/data/api_client.dart';
import 'package:admin_web/data/session.dart';
import 'package:admin_web/main.dart';
import 'package:admin_web/ui/channels_screen.dart';
import 'package:admin_web/ui/hotels_screen.dart';
import 'package:admin_web/ui/inbound_emails_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'fakes.dart';

Finder key(String k) => find.byKey(ValueKey(k));

Future<void> pump(WidgetTester tester, Widget screen) async {
  await tester.pumpWidget(MaterialApp(home: Scaffold(body: screen)));
  await tester.pumpAndSettle();
}

/// Đăng nhập xong; `POST /platform/logout` chờ tới khi [logout] hoàn thành.
Future<AuthController> signedIn(
  List<String> requests,
  Completer<void> logout,
) async {
  final client = ApiClient(
    Uri.parse('https://api.example/'),
    client: MockClient((request) async {
      requests.add(request.url.path);
      if (request.url.path == '/platform/logout') await logout.future;
      return http.Response(
        jsonEncode({
          'code': 'QT',
          'displayName': 'Admin',
          'expiresAt': '2099-01-01T00:00:00.000Z',
        }),
        200,
      );
    }),
  );
  final auth = AuthController(api: client, storage: MemoryStorage());
  await auth.restore();
  await auth.login('pa_dung');
  return auth;
}

void main() {
  testWidgets('ô tìm giữ con trỏ khi dòng tải lại, dòng lỗi hiện rồi ẩn', (
    tester,
  ) async {
    final api = FakeAdminApi()
      ..channelList.add(
        const Channel(
          code: 'ez',
          name: 'EZ',
          hasExternalCode: true,
          isActive: true,
          system: false,
        ),
      );
    await pump(tester, ChannelsScreen(api: api));
    await tester.enterText(key('search'), 'e');
    await tester.pump();
    final state = tester.state<EditableTextState>(find.byType(EditableText));
    expect(state.widget.focusNode.hasFocus, isTrue);
    void expectKept() {
      expect(
        tester.state<EditableTextState>(find.byType(EditableText)),
        same(state),
      );
      expect(state.widget.focusNode.hasFocus, isTrue);
    }

    api
      ..hold = Completer<void>()
      ..failNext = const ApiException('Hỏng mạng');
    await tester.tap(find.byTooltip('Tải lại'));
    await tester.pump();
    expect(find.text('Đang tải lại…'), findsOneWidget);
    expectKept();
    api.hold!.complete();
    await tester.pumpAndSettle();
    expect(find.text('Hỏng mạng'), findsOneWidget);
    expectKept();
  });

  testWidgets('nhiều khách sạn: chỉ dựng dòng đang thấy', (tester) async {
    final api = FakeAdminApi()
      ..hotelList.addAll([
        for (var i = 0; i < 300; i++)
          HotelLocation(code: 'KS$i', name: 'Khách sạn $i', areaName: null),
      ]);
    await pump(tester, HotelsScreen(api: api));
    expect(key('hotel-KS0'), findsOneWidget);
    expect(
      find.byType(ListTile, skipOffstage: false).evaluate().length,
      lessThan(40),
    );
  });

  testWidgets('kiểm tra hộp thư lỗi khi tải lại: giữ cảnh báo đang hiện', (
    tester,
  ) async {
    final api = _FlakyMailbox()
      ..mailbox = (stuck: true, lastReadAt: null, misconfigured: false);
    await pump(tester, InboundEmailsScreen(api: api));
    expect(key('mailboxStuck'), findsOneWidget);
    api.broken = true;
    await tester.tap(key('reloadInbound'));
    await tester.pumpAndSettle();
    expect(key('mailboxStuck'), findsOneWidget);
    expect(
      find.text('Không kiểm tra được tình trạng đọc hộp thư.'),
      findsOneWidget,
    );
  });

  testWidgets('giảm chuyển động: không vòng quay, menu hẹp hiện ngay', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(500, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final auth = await signedIn([], Completer<void>());
    final api = FakeAdminApi()..hold = Completer<void>();
    await tester.pumpWidget(AdminApp(auth: auth, api: api));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('Đang tải…'), findsOneWidget);
    api.hold!.complete();
    await tester.pumpAndSettle();

    await tester.tap(key('stillMenu'));
    await tester.pump();
    // Một khung hình là đã ở đúng chỗ, không trượt.
    expect(tester.getTopLeft(find.byType(Drawer)).dx, 0);
    await tester.tap(find.text('Khu vực'));
    await tester.pumpAndSettle();
    expect(find.byType(Drawer), findsNothing);
    expect(find.text('Chưa có khu vực nào.'), findsOneWidget);
  });

  testWidgets('đang đăng xuất: bấm nữa không gửi lần hai', (tester) async {
    final requests = <String>[];
    final logout = Completer<void>();
    final auth = await signedIn(requests, logout);
    await tester.pumpWidget(AdminApp(auth: auth, api: FakeAdminApi()));
    await tester.pumpAndSettle();
    await tester.tap(key('logout'));
    await tester.pumpAndSettle();
    await tester.tap(key('confirmLogout'));
    await tester.pumpAndSettle();
    await tester.tap(key('logout'));
    await tester.pumpAndSettle();
    expect(key('confirmLogout'), findsNothing);
    logout.complete();
    await tester.pumpAndSettle();
    expect(requests.where((p) => p == '/platform/logout'), hasLength(1));
    expect(auth.status, AuthStatus.signedOut);
  });
}

class _FlakyMailbox extends FakeAdminApi {
  bool broken = false;

  @override
  Future<MailboxStatus> mailboxStatus() async {
    if (broken) throw const ApiException('Hỏng mạng');
    return mailbox;
  }
}
