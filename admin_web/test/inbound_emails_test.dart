import 'dart:convert';

import 'package:admin_web/data/admin_api.dart';
import 'package:admin_web/data/api_client.dart';
import 'package:admin_web/ui/inbound_emails_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'fakes.dart';

Future<void> pump(WidgetTester tester, AdminApi api) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(body: InboundEmailsScreen(api: api)),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  test('gọi đúng đường dẫn và đọc đúng trường', () async {
    late Uri url;
    final api = HttpAdminApi(
      ApiClient(
        Uri.parse('http://x/api/'),
        client: MockClient((request) async {
          url = request.url;
          return http.Response(
            jsonEncode([
              {
                'id': 'e1',
                'receivedAt': '2026-12-23T01:02:00.000Z',
                'sender': null,
                'messageId': '<m1@example.test>',
                'status': 'needs_manual',
                'reason': 'no_hotel_code',
                'handledAt': null,
              },
            ]),
            200,
          );
        }),
      ),
    );
    final email = (await api.inboundEmails(
      InboundEmailStatus.needsManual,
    )).single;
    expect(url.path, '/api/platform/inbound-emails');
    expect(url.queryParameters, {'status': 'needs_manual'});
    expect(email.handledAt, isNull);
    expect(email.sender, isNull);
    expect(email.receivedAt, DateTime.utc(2026, 12, 23, 1, 2));
    expect(email.reason, 'no_hotel_code');
  });

  test('đánh dấu đã xử lý: POST đúng đường dẫn', () async {
    late http.Request sent;
    final api = HttpAdminApi(
      ApiClient(
        Uri.parse('http://x/api/'),
        client: MockClient((request) async {
          sent = request;
          return http.Response('{}', 200);
        }),
      ),
    );
    await api.handleInboundEmail('e1');
    expect(sent.method, 'POST');
    expect(sent.url.path, '/api/platform/inbound-emails/e1/handled');
  });

  FakeAdminApi oneEmail() => FakeAdminApi()
    ..inboundList.add(
      InboundEmail(
        id: 'e1',
        receivedAt: DateTime(2026, 12, 23, 8, 5),
        sender: null,
        messageId: '<m1@example.test>',
        reason: 'no_hotel_code',
      ),
    );
  final card = find.byKey(const ValueKey('inbound-e1'));
  final handle = find.byKey(const ValueKey('handle-e1'));
  final confirm = find.byKey(const ValueKey('confirmHandleInbound'));

  testWidgets('xác nhận rồi thư chuyển sang bộ lọc đã xử lý', (tester) async {
    final api = oneEmail();
    await pump(tester, api);
    await tester.tap(handle);
    await tester.pumpAndSettle();
    expect(api.calls, isNot(contains('handle inbound e1')));
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(api.calls, contains('handle inbound e1'));
    expect(card, findsNothing);

    await tester.tap(find.text('Thư đã xử lý'));
    await tester.pumpAndSettle();
    expect(api.calls.last, 'list inbound handled');
    expect(card, findsOneWidget);
    expect(handle, findsNothing);
    expect(
      find.textContaining('Xử lý lúc 23/12/2026 09:30', findRichText: true),
      findsWidgets,
    );
  });

  testWidgets('bấm Huỷ thì không gọi máy chủ', (tester) async {
    final api = oneEmail();
    await pump(tester, api);
    await tester.tap(handle);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Huỷ'));
    await tester.pumpAndSettle();
    expect(api.calls, ['list inbound needs_manual']);
    expect(card, findsOneWidget);
  });

  testWidgets('mất mạng sau khi ghi: đóng hộp thoại thì tải lại', (
    tester,
  ) async {
    final api = oneEmail();
    await pump(tester, api);
    await tester.tap(handle);
    await tester.pumpAndSettle();
    api
      ..failNext = const ApiException('Hỏng mạng')
      ..failAfterWrite = true;
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('handleInboundError')), findsOneWidget);
    await tester.tap(find.text('Huỷ'));
    await tester.pumpAndSettle();
    expect(card, findsNothing);
  });

  testWidgets('đổi bộ lọc mà lỗi thì không giữ danh sách cũ', (tester) async {
    final api = oneEmail();
    await pump(tester, api);
    api.failNext = const ApiException('Hỏng mạng');
    await tester.tap(find.text('Thư đã xử lý'));
    await tester.pumpAndSettle();
    expect(find.text('Hỏng mạng'), findsOneWidget);
    expect(card, findsNothing);
  });

  testWidgets('hiện danh sách và lý do', (tester) async {
    final api = FakeAdminApi()
      ..inboundList.add(
        InboundEmail(
          id: 'e1',
          receivedAt: DateTime(2026, 12, 23, 8, 5),
          sender: 'kenh@example.test',
          messageId: '<m1@example.test>',
          reason: 'unknown_hotel_code',
        ),
      );
    await pump(tester, api);
    expect(find.text('Mã khách sạn không tồn tại'), findsOneWidget);
    expect(
      find.textContaining('23/12/2026 08:05', findRichText: true),
      findsWidgets,
    );
  });

  testWidgets('lỗi thì báo, tải lại được', (tester) async {
    final api = FakeAdminApi()..failNext = const ApiException('Hỏng mạng');
    await pump(tester, api);
    expect(find.text('Hỏng mạng'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('reloadInbound')));
    await tester.pumpAndSettle();
    expect(find.text('Hỏng mạng'), findsNothing);
    expect(find.text('Không có thư nào cần xem.'), findsOneWidget);
  });
}
