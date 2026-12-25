import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:partner_app/data/api_client.dart';
import 'package:partner_app/data/front_desk_store.dart';
import 'package:partner_app/data/guest_lookup_api.dart';
import 'package:partner_app/data/session.dart';
import 'package:partner_app/data/stay_guest_api.dart';
import 'package:partner_app/ui/audit_log_screen.dart';
import 'package:partner_app/ui/guest_lookup_screen.dart';
import 'package:partner_app/ui/home_shell.dart';

import 'fake_api.dart';
import 'stay_guests_test.dart' show FakeStayGuestApi;

class FakeGuestLookupApi implements GuestLookupApi {
  FakeGuestLookupApi(this.reply);

  GuestLookupResult Function(String query) reply;
  ApiException? error;
  final List<String> queries = [];

  @override
  Future<GuestLookupResult> search(String query) async {
    queries.add(query);
    if (error case final e?) throw e;
    return reply(query);
  }
}

GuestLookupHit hit(
  String id, {
  String? nickname,
  String? fullName,
  bool anonymous = true,
}) => GuestLookupHit(
  bookingId: id,
  bookingCode: 'MA$id',
  guestNickname: nickname,
  guestFullName: fullName,
  guestAnonymous: anonymous,
  lastStayAt: DateTime.utc(2025, 3, 4, 21, 5),
  roomCode: '102',
  matchedBy: const ['document'],
);

void main() {
  Finder key(String value) => find.byKey(ValueKey(value));

  Future<FakeGuestLookupApi> open(
    WidgetTester tester,
    GuestLookupResult Function(String) reply,
  ) async {
    final api = FakeGuestLookupApi(reply);
    await tester.pumpWidget(MaterialApp(home: GuestLookupScreen(api: api)));
    return api;
  }

  Future<void> search(WidgetTester tester, String text) async {
    await tester.enterText(key('guest-lookup-query'), text);
    await tester.tap(key('guest-lookup-submit'));
    await tester.pumpAndSettle();
  }

  testWidgets('ẩn danh: chỉ hiện biệt danh, mã đơn, phòng, lần ở', (
    tester,
  ) async {
    final api = await open(
      tester,
      (_) => GuestLookupResult(
        results: [
          hit('1', nickname: 'Gấu Trúc'),
          hit('2'),
        ],
        truncated: false,
      ),
    );
    await search(tester, '  079090001234 ');
    expect(api.queries, ['079090001234']);
    expect(find.text('Gấu Trúc'), findsOneWidget);
    expect(find.text('Khách ẩn danh'), findsOneWidget);
    expect(find.textContaining('Đơn MA1 · phòng 102'), findsOneWidget);
    expect(find.textContaining('21:05 04/03/2025'), findsWidgets);
    expect(find.textContaining('Khớp: Giấy tờ'), findsWidgets);
    expect(key('guest-lookup-truncated'), findsNothing);
  });

  testWidgets('không ẩn danh, không biệt danh thì hiện họ tên', (tester) async {
    await open(
      tester,
      (_) => GuestLookupResult(
        results: [hit('1', fullName: 'Nguyễn Văn A', anonymous: false)],
        truncated: true,
      ),
    );
    await search(tester, 'Gau Truc');
    expect(find.text('Nguyễn Văn A'), findsOneWidget);
    expect(key('guest-lookup-truncated'), findsOneWidget);
  });

  testWidgets('không có kết quả; gõ quá ngắn thì không gọi máy chủ', (
    tester,
  ) async {
    final api = await open(
      tester,
      (_) => const GuestLookupResult(results: [], truncated: false),
    );
    await search(tester, 'a');
    expect(api.queries, isEmpty);
    expect(key('guest-lookup-error'), findsOneWidget);

    await search(tester, 'Gau Truc');
    expect(find.text('Không thấy khách cũ khớp.'), findsOneWidget);
    expect(
      find.text('Khách cũ của đơn đang ẩn danh chỉ tìm được theo biệt danh.'),
      findsOneWidget,
    );
    expect(key('guest-lookup-error'), findsNothing);
  });

  testWidgets('máy chủ từ chối thì báo lỗi, bỏ kết quả cũ', (tester) async {
    final api = await open(
      tester,
      (_) => GuestLookupResult(
        results: [hit('1', nickname: 'Bin')],
        truncated: false,
      ),
    );
    await search(tester, 'Bin1');
    expect(find.text('Bin'), findsOneWidget);
    api.error = const ApiException('Không có quyền', statusCode: 403);
    await search(tester, 'Bin2');
    expect(find.text('Không có quyền'), findsOneWidget);
    expect(find.text('Bin'), findsNothing);
  });

  group('mở hồ sơ', () {
    Future<FakeStayGuestApi> openWith(
      WidgetTester tester,
      List<String> ids, {
      bool anonymous = false,
    }) async {
      final stay = FakeStayGuestApi()
        ..saved['g1'] = {
          for (final f in stayGuestFields) f: null,
          'fullName': 'Nguyễn Văn A',
          'gender': 'male',
        };
      final found = GuestLookupHit(
        bookingId: '1',
        bookingCode: 'MA1',
        guestNickname: 'Bin',
        guestFullName: null,
        guestAnonymous: anonymous,
        lastStayAt: DateTime.utc(2025, 3, 4, 21, 5),
        roomCode: '102',
        matchedBy: const ['document'],
        stayGuestIds: ids,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: GuestLookupScreen(
            api: FakeGuestLookupApi(
              (_) => GuestLookupResult(results: [found], truncated: false),
            ),
            stayGuests: stay,
          ),
        ),
      );
      await search(tester, 'Bin1');
      return stay;
    }

    testWidgets('bấm mở hồ sơ thì tải đúng id, hiện chỉ đọc', (tester) async {
      final semantics = tester.ensureSemantics();
      final stay = await openWith(tester, ['g1']);
      expect(
        tester.getSemantics(find.text('Bin')),
        isSemantics(
          isButton: true,
          hasTapAction: true,
          hint: 'Mở hồ sơ lưu trú',
        ),
      );
      semantics.dispose();
      await tester.tap(key('guest-lookup-hit-1'));
      await tester.pumpAndSettle();
      expect(stay.calls, ['view g1']);
      expect(key('guest-lookup-profile-g1'), findsOneWidget);
      expect(find.text('Nguyễn Văn A'), findsOneWidget);
      expect(find.text('Nam'), findsOneWidget);
      expect(find.byType(TextField), findsOneWidget); // chỉ ô tra
    });

    testWidgets('lỗi tải hồ sơ thì báo, giữ kết quả tra', (tester) async {
      final stay = await openWith(tester, ['g1']);
      stay.viewError = const ApiException('Không có quyền', statusCode: 403);
      await tester.tap(key('guest-lookup-hit-1'));
      await tester.pumpAndSettle();
      expect(find.text('Không có quyền'), findsOneWidget);
      expect(find.text('Bin'), findsOneWidget);
    });

    testWidgets('nhiều hồ sơ thì giữ nút từng hồ sơ, dòng không bấm được', (
      tester,
    ) async {
      final stay = await openWith(tester, ['g1', 'g2']);
      expect(tester.widget<ListTile>(key('guest-lookup-hit-1')).onTap, isNull);
      expect(key('guest-lookup-open-g2'), findsOneWidget);
      await tester.tap(key('guest-lookup-open-g1'));
      await tester.pumpAndSettle();
      expect(stay.calls, ['view g1']);
    });

    testWidgets('không có id thì không có nút', (tester) async {
      await openWith(tester, const []);
      expect(tester.widget<ListTile>(key('guest-lookup-hit-1')).onTap, isNull);
      expect(find.textContaining('Mở hồ sơ'), findsNothing);
    });

    testWidgets('đơn ẩn danh thì không có nút, không gọi xem hồ sơ', (
      tester,
    ) async {
      final stay = await openWith(tester, ['g1'], anonymous: true);
      expect(find.text('Bin'), findsOneWidget);
      expect(tester.widget<ListTile>(key('guest-lookup-hit-1')).onTap, isNull);
      expect(find.byIcon(Icons.chevron_right), findsNothing);
      expect(find.textContaining('Mở hồ sơ'), findsNothing);
      expect(stay.calls, isEmpty);
    });
  });

  group('HttpGuestLookupApi', () {
    (GuestLookupApi, List<http.Request>) server(Object? body) {
      final sent = <http.Request>[];
      final client = ApiClient(
        Uri.parse('https://api.example/'),
        client: MockClient((request) async {
          sent.add(request);
          return http.Response.bytes(
            utf8.encode(jsonEncode(body)),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      return (HttpGuestLookupApi(client), sent);
    }

    const good = {
      'bookingId': 'b1',
      'bookingCode': 'MA1',
      'channelCode': 'zalo',
      'guestNickname': null,
      'guestFullName': null,
      'guestAnonymous': true,
      'lastStayAt': '2025-03-04T14:05:00.000Z',
      'roomCode': null,
      'matchedBy': ['phone', 'nickname'],
      'stayGuestIds': ['g1'],
    };

    test('chuỗi gõ đi trong body POST, không lên URL', () async {
      final (api, sent) = server({
        'results': [good],
        'truncated': false,
      });
      final result = await api.search('0901234567');
      expect(sent.single.method, 'POST');
      expect(sent.single.url.path, '/guest-lookup');
      expect(sent.single.url.query, isEmpty);
      expect(sent.single.url.toString(), isNot(contains('0901234567')));
      expect(jsonDecode(sent.single.body), {'query': '0901234567'});
      expect(result.results.single.matchedBy, ['phone', 'nickname']);
      expect(result.results.single.stayGuestIds, ['g1']);
      expect(result.results.single.displayName, 'Khách ẩn danh');
    });

    test('phản hồi sai dạng thì ném ApiException', () async {
      for (final body in <Object?>[
        null,
        {'results': 'x', 'truncated': false},
        {'results': [], 'truncated': 'x'},
        {
          'results': [
            {
              ...good,
              'matchedBy': ['name'],
            },
          ],
          'truncated': false,
        },
        {
          'results': [
            {...good, 'lastStayAt': 'hôm qua'},
          ],
          'truncated': false,
        },
      ]) {
        final (api, _) = server(body);
        await expectLater(
          api.search('Bin1'),
          throwsA(
            isA<ApiException>().having(
              (e) => e.isInvalidResponse,
              'invalid',
              isTrue,
            ),
          ),
          reason: jsonEncode(body),
        );
      }
    });
  });

  group('nút ở màn chính', () {
    Future<void> openShell(WidgetTester tester, String role) async {
      final auth = AuthController(
        api: ApiClient(
          Uri.parse('https://api.example/'),
          client: MockClient(
            (_) async => http.Response(
              jsonEncode({
                'id': 'me',
                'displayName': 'A',
                'mustChangePassword': false,
                'role': role,
              }),
              200,
              headers: {'content-type': 'application/json'},
            ),
          ),
        ),
        storage: MemoryStorage(
          jsonEncode({'token': 't', 'expiresAt': '2999-01-01T00:00:00Z'}),
        ),
      );
      await auth.restore();
      final store = FrontDeskStore(
        FakeApi(),
        clock: () => DateTime.utc(2026, 12, 15),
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
            guestLookupApi: FakeGuestLookupApi(
              (_) => const GuestLookupResult(results: [], truncated: false),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('lễ tân, kế toán không thấy nút', (tester) async {
      for (final role in ['receptionist', 'accountant']) {
        await openShell(tester, role);
        expect(key('guestLookup'), findsNothing, reason: role);
      }
    });

    testWidgets('chủ, quản lý thấy và mở được', (tester) async {
      for (final role in ['owner', 'manager']) {
        await openShell(tester, role);
        expect(key('guestLookup'), findsOneWidget, reason: role);
      }
      await tester.tap(key('guestLookup'));
      await tester.pumpAndSettle();
      expect(find.byType(GuestLookupScreen), findsOneWidget);
    });
  });

  test('nhật ký có tên tiếng Việt cho lần tra', () {
    expect(auditActionLabels['guest_lookup.searched'], 'Tra khách cũ');
  });
}
