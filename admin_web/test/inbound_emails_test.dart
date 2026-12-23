import 'dart:async';
import 'dart:convert';

import 'package:admin_web/data/admin_api.dart';
import 'package:admin_web/data/api_client.dart';
import 'package:admin_web/ui/inbound_emails_screen.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'fakes.dart';

/// Giữ lượt ghi ở trạng thái đang gửi, hoặc cho lượt tải danh sách kế tiếp lỗi.
class _InboundApi extends FakeAdminApi {
  Completer<void>? gate;
  ApiException? failList;
  bool failMailbox = false;

  @override
  Future<MailboxStatus> mailboxStatus() async {
    if (failMailbox) throw const ApiException('Hỏng mạng');
    return super.mailboxStatus();
  }

  @override
  Future<List<InboundEmail>> inboundEmails(InboundEmailStatus status) async {
    final error = failList;
    failList = null;
    if (error != null) throw error;
    return super.inboundEmails(status);
  }

  @override
  Future<void> handleInboundEmail(String id) async {
    await gate?.future;
    await super.handleInboundEmail(id);
  }
}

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
    final email = (await api.inboundEmails(InboundEmailStatus.needsManual))
        .single;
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

  _InboundApi oneEmail() => _InboundApi()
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

  testWidgets('đánh dấu xong mà tải lại lỗi thì thư vẫn rời danh sách', (
    tester,
  ) async {
    final api = oneEmail();
    await pump(tester, api);
    await tester.tap(handle);
    await tester.pumpAndSettle();
    final gate = api.gate = Completer<void>();
    await tester.tap(confirm);
    await tester.pump();
    // Lượt ghi đang chờ; lượt tải lại ngay sau đó sẽ lỗi.
    api.failList = const ApiException('Hỏng mạng');
    gate.complete();
    await tester.pumpAndSettle();
    expect(find.text('Hỏng mạng'), findsOneWidget);
    expect(card, findsNothing);
    expect(find.text('Không có thư nào cần xem.'), findsNothing);
  });

  testWidgets('đang gửi thì khoá nút và không đóng được hộp thoại', (
    tester,
  ) async {
    final api = oneEmail();
    await pump(tester, api);
    await tester.tap(handle);
    await tester.pumpAndSettle();
    final gate = api.gate = Completer<void>();
    await tester.tap(confirm);
    await tester.pump();

    final cancel = find.widgetWithText(TextButton, 'Huỷ');
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
    expect(tester.widget<TextButton>(cancel).onPressed, isNull);
    await tester.tapAt(const Offset(5, 5));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(HandleInboundDialog), findsOneWidget);

    gate.complete();
    await tester.pumpAndSettle();
    expect(find.byType(HandleInboundDialog), findsNothing);
    expect(card, findsNothing);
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

  testWidgets('thư không đọc được: giờ bỏ qua, không hiện mã thư', (
    tester,
  ) async {
    final api = FakeAdminApi()
      ..inboundList.add(
        InboundEmail(
          id: 'e1',
          receivedAt: DateTime(2026, 12, 23, 8, 5),
          sender: null,
          messageId: 'hash-0123abcd',
          reason: 'unreadable',
        ),
      );
    await pump(tester, api);
    Finder text(String value) => find.textContaining(value, findRichText: true);
    expect(text('Bỏ qua lúc 23/12/2026 08:05'), findsWidgets);
    expect(text('Nhận lúc'), findsNothing);
    expect(text('Mã thư:'), findsNothing);
    expect(text('hash-0123abcd'), findsNothing);

    await tester.tap(handle);
    await tester.pumpAndSettle();
    expect(find.byType(HandleInboundDialog), findsOneWidget);
    expect(text('hash-0123abcd'), findsNothing);
  });

  test('tình trạng hộp thư: đúng đường dẫn, đọc đúng trường', () async {
    late Uri url;
    final api = HttpAdminApi(
      ApiClient(
        Uri.parse('http://x/api/'),
        client: MockClient((request) async {
          url = request.url;
          return http.Response(
            '{"stuck":true,"lastReadAt":"2026-12-23T01:02:00.000Z",'
            '"misconfigured":false}',
            200,
          );
        }),
      ),
    );
    expect(await api.mailboxStatus(), (
      stuck: true,
      lastReadAt: DateTime.utc(2026, 12, 23, 1, 2),
      misconfigured: false,
    ));
    expect(url.path, '/api/platform/inbound-emails/mailbox');
  });

  testWidgets('hộp thư bị kẹt thì cảnh báo, đọc lại được thì hết', (
    tester,
  ) async {
    final banner = find.byKey(const ValueKey('mailboxStuck'));
    final reload = find.byKey(const ValueKey('reloadInbound'));
    final api = oneEmail()
      ..mailbox = (
        stuck: true,
        lastReadAt: DateTime(2026, 12, 23, 8, 5),
        misconfigured: false,
      );
    await pump(tester, api);
    expect(banner, findsOneWidget);
    expect(find.textContaining('gần nhất: 23/12/2026 08:05'), findsOneWidget);
    expect(card, findsOneWidget);

    api.mailbox = (stuck: true, lastReadAt: null, misconfigured: false);
    await tester.tap(reload);
    await tester.pumpAndSettle();
    expect(find.textContaining('Chưa đọc được lần nào'), findsOneWidget);

    api.mailbox = (
      stuck: false,
      lastReadAt: DateTime(2026, 12, 23, 9),
      misconfigured: false,
    );
    await tester.tap(reload);
    await tester.pumpAndSettle();
    expect(banner, findsNothing);
  });

  testWidgets('cấu hình hộp thư sai thì cảnh báo, sửa xong thì hết', (
    tester,
  ) async {
    final banner = find.byKey(const ValueKey('mailboxMisconfigured'));
    final api = oneEmail()
      ..mailbox = (stuck: false, lastReadAt: null, misconfigured: true);
    await pump(tester, api);
    expect(banner, findsOneWidget);
    expect(find.byKey(const ValueKey('mailboxStuck')), findsNothing);
    expect(card, findsOneWidget);

    api.mailbox = (stuck: false, lastReadAt: null, misconfigured: false);
    await tester.tap(find.byKey(const ValueKey('reloadInbound')));
    await tester.pumpAndSettle();
    expect(banner, findsNothing);
  });

  testWidgets('không hỏi được tình trạng hộp thư thì vẫn hiện danh sách', (
    tester,
  ) async {
    final api = oneEmail()..failMailbox = true;
    await pump(tester, api);
    expect(card, findsOneWidget);
    expect(find.textContaining('Không kiểm tra được'), findsOneWidget);
    expect(find.byKey(const ValueKey('mailboxStuck')), findsNothing);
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
