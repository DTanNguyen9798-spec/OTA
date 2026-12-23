import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:partner_app/data/api_client.dart';
import 'package:partner_app/data/inbound_emails_api.dart';
import 'package:partner_app/data/session.dart';
import 'package:partner_app/ui/inbound_emails_screen.dart';

InboundEmail _email(String id) => InboundEmail(
  id: id,
  receivedAt: DateTime.utc(2026, 12, 23, 9),
  sender: 'kenh@example.test',
  messageId: '$id@example.test',
  reason: 'not_parsed',
  handledAt: null,
);

class _FakeEmails implements InboundEmailsApi {
  List<InboundEmail> items = [_email('e1')];
  final queries = <bool>[];
  final marked = <String>[];
  ApiException? failMark;

  @override
  Future<InboundEmailList> list({bool handled = false}) async {
    queries.add(handled);
    return (items: handled ? <InboundEmail>[] : items, truncated: false);
  }

  @override
  Future<void> markHandled(String id) async {
    if (failMark case final e?) throw e;
    marked.add(id);
    items = [
      for (final e in items)
        if (e.id != id) e,
    ];
  }
}

Future<void> _open(WidgetTester tester, _FakeEmails api) async {
  await tester.pumpWidget(MaterialApp(home: InboundEmailsScreen(api: api)));
  await tester.pumpAndSettle();
}

Future<void> _confirm(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('handled-e1')));
  await tester.pumpAndSettle();
  // Nút "Đã xử lý" trong hộp xác nhận (trên chip lọc và nút của thư).
  await tester.tap(find.text('Đã xử lý').last);
  await tester.pumpAndSettle();
}

void main() {
  test('chỉ Chủ hoặc người được cấp quyền mới thấy', () {
    bool can(String role, [List<String> permissions = const []]) => Staff(
      displayName: 'A',
      mustChangePassword: false,
      role: role,
      permissions: permissions,
    ).canApproveChannelBookings;

    expect(can('owner'), isTrue);
    expect(can('manager'), isFalse);
    expect(can('receptionist', ['approve_channel_bookings']), isTrue);
    expect(can('receptionist', ['approve_payments']), isFalse);
  });

  test('gọi đúng endpoint và đọc phản hồi', () async {
    final calls = <String>[];
    final api = HttpInboundEmailsApi(
      ApiClient(
        Uri.parse('http://test/'),
        client: MockClient((request) async {
          calls.add('${request.method} ${request.url.path}?${request.url.query}');
          final row = {
            'id': 'e1',
            'receivedAt': '2026-12-23T02:00:00.000Z',
            'sender': null,
            'messageId': 'm1',
            'status': 'needs_manual',
            'reason': 'not_parsed',
            'handledAt': null,
          };
          return http.Response(
            jsonEncode(request.method == 'GET' ? [row] : row),
            200,
            headers: {'x-truncated': 'true'},
          );
        }),
      ),
    );

    final list = await api.list();
    await api.list(handled: true);
    await api.markHandled('e1');

    expect(list.truncated, isTrue);
    expect(list.items.single.receivedAt, DateTime.utc(2026, 12, 23, 9));
    expect(calls, [
      'GET /inbound-emails?',
      'GET /inbound-emails?status=handled',
      'POST /inbound-emails/e1/handled?',
    ]);
  });

  testWidgets('hiện lý do, đánh dấu đã xử lý sau khi xác nhận', (tester) async {
    final api = _FakeEmails();
    await _open(tester, api);
    expect(find.text('Chưa tự đọc được nội dung thư'), findsOneWidget);
    expect(find.byKey(const ValueKey('enterChannelBooking')), findsNothing);

    await _confirm(tester);

    expect(api.marked, ['e1']);
    expect(find.text('Không có thư nào cần xem tay.'), findsOneWidget);
  });

  testWidgets('đánh dấu lỗi thì báo lỗi, thư còn đó', (tester) async {
    final api = _FakeEmails()
      ..failMark = const ApiException('Không tìm thấy thư', statusCode: 404);
    await _open(tester, api);

    await _confirm(tester);

    expect(find.text('Không tìm thấy thư'), findsOneWidget);
    expect(find.byKey(const ValueKey('email-e1')), findsOneWidget);
    expect(api.queries, [false, false]);
  });

  testWidgets('lọc đã xử lý', (tester) async {
    final api = _FakeEmails();
    await _open(tester, api);

    await tester.tap(find.byKey(const ValueKey('filter-handled')));
    await tester.pumpAndSettle();

    expect(api.queries, [false, true]);
    expect(find.text('Chưa có thư nào đã xử lý.'), findsOneWidget);
  });
}
