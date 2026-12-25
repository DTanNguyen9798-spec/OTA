import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:partner_app/data/api_client.dart';
import 'package:partner_app/data/front_desk_store.dart';
import 'package:partner_app/data/inbound_emails_api.dart';
import 'package:partner_app/data/session.dart';
import 'package:partner_app/ui/home_shell.dart';
import 'package:partner_app/ui/inbound_emails_screen.dart';

import 'fake_api.dart';

InboundEmail _email(String id, {DateTime? handledAt}) => InboundEmail(
  id: id,
  receivedAt: DateTime.utc(2026, 12, 23, 9),
  sender: 'kenh@example.test',
  messageId: '$id@example.test',
  reason: 'not_parsed',
  handledAt: handledAt,
);

class _FakeEmails implements InboundEmailsApi {
  List<InboundEmail> items = [_email('e1')];
  final queries = <bool>[];
  final marked = <String>[];
  ApiException? failMark;

  ApiException? failList;
  final rawCalls = <String>[];
  Future<RawInboundEmail> Function()? onRaw;

  @override
  Future<RawInboundEmail> raw(String id) {
    rawCalls.add(id);
    return onRaw!();
  }

  @override
  Future<InboundEmailList> list({bool handled = false}) async {
    queries.add(handled);
    if (failList case final e?) throw e;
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

/// Giữ mọi lượt tải tới khi test cho về.
class _SlowEmails extends _FakeEmails {
  final pending = <Completer<InboundEmailList>>[];

  @override
  Future<InboundEmailList> list({bool handled = false}) {
    pending.add(Completer());
    return pending.last.future;
  }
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
          calls.add(
            '${request.method} ${request.url.path}?${request.url.query}',
          );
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

  test('đọc thư gốc: đúng đường dẫn, phản hồi sai dạng thì báo lỗi', () async {
    Object? body = {
      'id': 'e1',
      'content': 'Chào <b>',
      'truncated': true,
      'expiresAt': '2026-12-23T02:00:00.000Z',
    };
    final paths = <String>[];
    final api = HttpInboundEmailsApi(
      ApiClient(
        Uri.parse('http://test/'),
        client: MockClient((request) async {
          paths.add('${request.method} ${request.url.path}');
          return http.Response.bytes(utf8.encode(jsonEncode(body)), 200);
        }),
      ),
    );
    final raw = await api.raw('e1');
    expect(paths, ['GET /inbound-emails/e1/raw']);
    expect(raw.content, 'Chào <b>');
    expect(raw.truncated, isTrue);
    expect(raw.expiresAt, DateTime.utc(2026, 12, 23, 9));
    body = {'id': 'e1'};
    await expectLater(api.raw('e1'), throwsA(isA<ApiException>()));
  });

  test('chỉ Chủ đọc thư gốc, quyền cấp riêng không mở', () {
    bool can(String role) => Staff(
      displayName: 'A',
      mustChangePassword: false,
      role: role,
      permissions: const ['approve_channel_bookings'],
    ).canViewRawEmails;
    expect(can('owner'), isTrue);
    for (final role in ['manager', 'receptionist', 'accountant']) {
      expect(can(role), isFalse, reason: role);
    }
  });

  testWidgets('không phải Chủ thì không có nút đọc thư gốc', (tester) async {
    await _open(tester, _FakeEmails());
    expect(find.byKey(const ValueKey('email-e1')), findsOneWidget);
    expect(find.byKey(const ValueKey('raw-e1')), findsNothing);
  });

  testWidgets('đọc thư gốc: chờ, lỗi, thử lại, hiện nguyên chữ HTML', (
    tester,
  ) async {
    var answer = Completer<RawInboundEmail>();
    final api = _FakeEmails()..onRaw = () => answer.future;
    await tester.pumpWidget(
      MaterialApp(home: InboundEmailsScreen(api: api, canViewRaw: true)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('raw-e1')));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    answer.completeError(const ApiException('Mất mạng'));
    await tester.pumpAndSettle();
    expect(find.text('Mất mạng'), findsOneWidget);

    answer = Completer();
    await tester.tap(find.byKey(const ValueKey('rawRetry')));
    await tester.pump();
    expect(find.text('Mất mạng'), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    const content = '<h1>Đơn mới</h1><a href="https://x.test">bấm</a>';
    answer.complete(
      RawInboundEmail(
        content: content,
        truncated: true,
        expiresAt: DateTime.utc(2027, 1, 22, 9),
      ),
    );
    await tester.pumpAndSettle();
    final text = tester.widget<SelectableText>(
      find.byKey(const ValueKey('rawContent')),
    );
    expect(text.data, content);
    expect(find.byKey(const ValueKey('rawTruncated')), findsOneWidget);
    expect(api.rawCalls, ['e1', 'e1']);
  });

  testWidgets('thư đã xử lý chỉ còn việc đọc: chạm cả ô là mở', (tester) async {
    final semantics = tester.ensureSemantics();
    final api = _FakeEmails()
      ..onRaw = (() async => RawInboundEmail(
        content: 'x',
        truncated: false,
        expiresAt: DateTime.utc(2027, 1, 22, 9),
      ))
      ..items = [_email('e1', handledAt: DateTime.utc(2026, 12, 23, 1))];
    // Danh sách giả lọc "đã xử lý" trả rỗng, nên để thư ở danh sách đang mở.
    await tester.pumpWidget(
      MaterialApp(home: InboundEmailsScreen(api: api, canViewRaw: true)),
    );
    await tester.pumpAndSettle();
    expect(find.text('Đọc thư gốc'), findsNothing);
    expect(
      tester.getSemantics(find.text('Chưa tự đọc được nội dung thư')),
      isSemantics(isButton: true, hasTapAction: true, hint: 'Đọc thư gốc'),
    );
    for (final target in [
      find.textContaining('Đã xử lý lúc'),
      find.textContaining('rfc822msgid:'),
    ]) {
      await tester.tap(target);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('rawContent')), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
    }
    expect(api.rawCalls, ['e1', 'e1']);
    semantics.dispose();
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

  Future<void> openShell(
    WidgetTester tester,
    _FakeEmails api, {
    String role = 'owner',
  }) async {
    final auth = AuthController(
      api: ApiClient(
        Uri.parse('https://api.example/'),
        client: MockClient(
          (_) async => http.Response(
            jsonEncode({
              'token': 't',
              'expiresAt': '2999-01-01T00:00:00Z',
              'staff': {
                'id': 's',
                'displayName': 'NV',
                'mustChangePassword': false,
                'role': role,
                'permissions': <String>[],
              },
            }),
            200,
          ),
        ),
      ),
      storage: MemoryStorage(),
    );
    await auth.login(hotelCode: 'H', staffCode: 'S', password: 'p');
    final store = FrontDeskStore(
      FakeApi(),
      clock: () => DateTime.utc(2026, 12, 23),
    );
    await store.refresh();
    tester.view
      ..physicalSize = const Size(1600, 900)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: HomeShell(
          store: store,
          auth: auth,
          ring: () {},
          inboundEmailsApi: api,
        ),
      ),
    );
    await tester.pump();
  }

  final notice = find.byKey(const ValueKey('waitingEmails'));

  testWidgets('màn chính nhắc số thư chờ, đóng hết thì bỏ nhắc', (
    tester,
  ) async {
    final api = _FakeEmails()..items = [];
    await openShell(tester, api);
    expect(notice, findsNothing);

    // Thư về giữa ca: nhịp tự tải lại thấy được.
    api.items = [_email('e1'), _email('e2')];
    await tester.pump(refreshEvery);
    await tester.pump();
    expect(find.text('2 thư kênh cần xem tay'), findsOneWidget);

    // Mạng lỗi thì giữ số cũ.
    api.failList = const ApiException('Mất mạng');
    await tester.pump(refreshEvery);
    await tester.pump();
    expect(notice, findsOneWidget);

    api
      ..failList = null
      ..items = [];
    await tester.tap(notice);
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(notice, findsNothing);
  });

  testWidgets('lượt đếm cũ về muộn không ghi đè lượt mới', (tester) async {
    final api = _SlowEmails();
    await openShell(tester, api);
    await tester.pump(refreshEvery);
    expect(api.pending, hasLength(2));

    api.pending[1].complete((items: <InboundEmail>[], truncated: false));
    await tester.pump();
    api.pending[0].complete((items: [_email('e1')], truncated: false));
    await tester.pump();
    expect(notice, findsNothing);
  });

  testWidgets('Chủ mở từ màn chính thì có nút đọc thư gốc', (tester) async {
    await openShell(tester, _FakeEmails());
    await tester.pump();
    await tester.tap(notice);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('raw-e1')), findsOneWidget);
  });

  testWidgets('không có quyền thì không tải thư', (tester) async {
    final api = _FakeEmails();
    await openShell(tester, api, role: 'receptionist');
    await tester.pump(refreshEvery);
    expect(api.queries, isEmpty);
    expect(notice, findsNothing);
  });
}
