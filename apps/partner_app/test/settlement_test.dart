import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:partner_app/data/api_client.dart';
import 'package:partner_app/data/front_desk_store.dart';
import 'package:partner_app/data/session.dart';
import 'package:partner_app/data/settlements_api.dart';
import 'package:partner_app/ui/home_shell.dart';
import 'package:partner_app/ui/settlement_screen.dart';

import 'fake_api.dart';

Map<String, Object?> _line(
  String id, {
  String state = 'counted',
  String status = 'confirmed',
  bool inTotals = true,
  num? base = 500000.0,
  num? net = 415000.0,
  int banking = 0,
  num extra = 0,
}) => {
  'bookingId': id,
  'bookingCode': 'MA-$id',
  'externalCode': 'G-$id',
  'bookingStatus': status,
  'nonRefundable': false,
  'state': state,
  'settleOn': '2026-12-20',
  'commissionBaseVnd': base,
  'hotelCollectedVnd': 0.0,
  'extraCollectedVnd': extra,
  'commissionVnd': inTotals ? 75000.0 : null,
  'serviceFeeVnd': inTotals ? 10000.0 : null,
  'channelNetVnd': net,
  'debtVnd': inTotals ? 500000 : null,
  'bankingUnconfirmed': banking,
  'inTotals': inTotals,
};

Map<String, Object?> _report({
  String month = '2026-12',
  int half = 2,
  List<Map<String, Object?>>? lines,
  int net = 415000,
}) => {
  'channelCode': 'g2j',
  'period': {
    'month': month,
    'half': half,
    'from': half == 1 ? '$month-01' : '$month-16',
    'to': half == 1 ? '$month-15' : '$month-31',
  },
  'termsCycle': 'semi_monthly',
  'totals': {
    'bookings': 1,
    'commissionBaseVnd': 500000,
    'debtVnd': 500000,
    'commissionVnd': 75000,
    'serviceFeeVnd': 10000,
    'channelNetVnd': net,
  },
  'pending': {
    'needsReview': 1,
    'open': 1,
    'notCounted': 0,
    'extraNotCommissionedVnd': 0,
    'bookingsWithUnconfirmedBanking': 0,
  },
  'lines':
      lines ??
      [
        _line('a'),
        _line(
          'b',
          state: 'needs_review',
          status: 'cancelled',
          inTotals: false,
          net: null,
        ),
        _line('c', state: 'open', inTotals: false, base: null, net: null),
      ],
  'notes': ['Chưa chốt kỳ: số có thể đổi.'],
};

G2jLine _parsed(Map<String, Object?> json) => G2jLine.fromJson(json);

class _FakeSettlements implements SettlementsApi {
  _FakeSettlements(this.handler);

  Future<G2jReport> Function(String month, int half) handler;
  final calls = <String>[];

  @override
  Future<G2jReport> g2j({required String month, required int half}) {
    calls.add('$month/$half');
    return handler(month, half);
  }

  @override
  Future<ChannelReport> channels({required String from, required String to}) =>
      throw UnimplementedError();

  @override
  Future<List<SettlementPeriod>> periods({required String month}) =>
      throw UnimplementedError();

  @override
  Future<void> lockPeriod(SettlementPeriod period) =>
      throw UnimplementedError();

  @override
  Future<void> unlockPeriod(
    SettlementPeriod period, {
    required String reason,
  }) => throw UnimplementedError();
}

Future<void> _open(
  WidgetTester tester,
  SettlementsApi api, {
  bool settle = true,
}) async {
  tester.view
    ..physicalSize = const Size(800, 2400)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: SettlementScreen(api: api, now: DateTime.utc(2026, 12, 17)),
    ),
  );
  // Còn chờ máy chủ thì vòng xoay chạy mãi, không settle được.
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
}

String _text(WidgetTester tester, String key) =>
    tester.widget<Text>(find.byKey(ValueKey(key))).data!;

void main() {
  group('HttpSettlementsApi', () {
    test('gửi tháng, kỳ và đọc số kiểu float8', () async {
      Uri? asked;
      final api = HttpSettlementsApi(
        ApiClient(
          Uri.parse('https://api.example/'),
          client: MockClient((request) async {
            asked = request.url;
            return http.Response.bytes(utf8.encode(jsonEncode(_report())), 200);
          }),
        ),
      );
      final r = await api.g2j(month: '2026-12', half: 2);
      expect(asked!.path, '/settlements/g2j');
      expect(asked!.queryParameters, {'month': '2026-12', 'half': '2'});
      expect(r.totals.channelNetVnd, 415000);
      expect(r.lines.first.commissionBaseVnd, 500000);
      expect(r.lines[2].commissionBaseVnd, isNull);
      expect(r.notes, hasLength(1));
    });

    test('trạng thái lạ thì báo dữ liệu sai', () async {
      final api = HttpSettlementsApi(
        ApiClient(
          Uri.parse('https://api.example/'),
          client: MockClient(
            (_) async => http.Response.bytes(
              utf8.encode(
                jsonEncode(_report(lines: [_line('x', state: 'weird')])),
              ),
              200,
            ),
          ),
        ),
      );
      expect(
        api.g2j(month: '2026-12', half: 1),
        throwsA(
          isA<ApiException>().having(
            (e) => e.errorCode,
            'errorCode',
            ApiException.invalidResponseCode,
          ),
        ),
      );
    });
  });

  test('lý do chưa tính', () {
    expect(
      settlementReason(_parsed(_line('o', state: 'open', inTotals: false))),
      contains('Chưa trả phòng'),
    );
    expect(
      settlementReason(
        _parsed(_line('n', state: 'not_counted', inTotals: false)),
      ),
      contains('Huỷ đúng hạn'),
    );
    expect(
      settlementReason(
        _parsed(
          _line(
            'h',
            state: 'needs_review',
            status: 'cancelled',
            inTotals: false,
          ),
        ),
      ),
      contains('huỷ trễ'),
    );
    expect(
      settlementReason(
        _parsed(_line('p', state: 'needs_review', inTotals: false, base: null)),
      ),
      contains('thiếu giá'),
    );
    expect(
      settlementReason(_parsed(_line('t', inTotals: false, net: null))),
      contains('điều khoản'),
    );
  });

  group('màn đối soát', () {
    testWidgets('đơn chưa tính vẫn hiện khoản thu thêm, lý do thiếu giá', (
      tester,
    ) async {
      final line = {
        ..._line(
          'x',
          state: 'needs_review',
          status: 'cancelled',
          inTotals: false,
          base: null,
          net: null,
        ),
        'nonRefundable': true,
        'extraCollectedVnd': 100000.0,
      };
      final api = _FakeSettlements(
        (m, h) async =>
            G2jReport.fromJson(_report(month: m, half: h, lines: [line])),
      );
      await _open(tester, api);
      final reason = _text(tester, 'reason-x');
      expect(reason, contains('thiếu giá'));
      expect(_text(tester, 'extra-x'), '100.000 đ');
      expect(find.text('Thu thêm'), findsOneWidget);
    });

    testWidgets('mặc định kỳ chứa hôm nay; hiện tổng, đơn, nhóm chưa tính', (
      tester,
    ) async {
      final api = _FakeSettlements(
        (m, h) async => G2jReport.fromJson(_report(month: m, half: h)),
      );
      await _open(tester, api);
      expect(api.calls, ['2026-12/2']);
      expect(_text(tester, 'monthLabel'), 'Tháng 12/2026');
      expect(_text(tester, 'periodRange'), 'Kỳ 16/12/2026 – 31/12/2026');
      expect(_text(tester, 'totalNet'), '415.000 đ');
      expect(_text(tester, 'countedHeader'), 'Đã vào tổng (1)');
      expect(_text(tester, 'pendingHeader'), 'Chưa tính (2)');
      expect(_text(tester, 'reason-b'), contains('huỷ trễ'));
      expect(_text(tester, 'reason-c'), contains('Chưa trả phòng'));
      expect(find.textContaining('Chưa chốt kỳ'), findsOneWidget);
      // Chỉ đọc: chỉ có ô tìm mã đơn, không có ô nhập số.
      expect(find.byType(TextField), findsOneWidget);
      expect(find.byKey(const ValueKey('searchCode')), findsOneWidget);
    });

    testWidgets('đổi kỳ và tháng thì gọi lại đúng tham số', (tester) async {
      final api = _FakeSettlements(
        (m, h) async => G2jReport.fromJson(_report(month: m, half: h)),
      );
      await _open(tester, api);
      await tester.tap(find.byKey(const ValueKey('half-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('nextMonth')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('prevMonth')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('prevMonth')));
      await tester.pumpAndSettle();
      expect(api.calls, [
        '2026-12/2',
        '2026-12/1',
        '2027-01/1',
        '2026-12/1',
        '2026-11/1',
      ]);
      expect(_text(tester, 'monthLabel'), 'Tháng 11/2026');
    });

    testWidgets('phản hồi cũ về sau thì bỏ', (tester) async {
      final slow = Completer<G2jReport>();
      final api = _FakeSettlements((m, h) async {
        if (h == 2) return slow.future;
        return G2jReport.fromJson(_report(month: m, half: h, net: 111000));
      });
      await _open(tester, api, settle: false);
      await tester.tap(find.byKey(const ValueKey('half-1')));
      await tester.pumpAndSettle();
      expect(api.calls, ['2026-12/2', '2026-12/1']);
      slow.complete(G2jReport.fromJson(_report(net: 999000)));
      await tester.pumpAndSettle();
      expect(_text(tester, 'totalNet'), '111.000 đ');
    });

    testWidgets('đang tải kỳ khác thì bỏ số cũ', (tester) async {
      Completer<G2jReport>? gate;
      final api = _FakeSettlements(
        (m, h) async =>
            gate?.future ?? G2jReport.fromJson(_report(month: m, half: h)),
      );
      await _open(tester, api);
      for (final key in ['half-1', 'nextMonth']) {
        gate = Completer<G2jReport>();
        await tester.tap(find.byKey(ValueKey(key)));
        await tester.pump();
        expect(find.byKey(const ValueKey('totalNet')), findsNothing);
        gate.complete(G2jReport.fromJson(_report()));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('totalNet')), findsOneWidget);
      }
      // Bấm lại kỳ đang xem: không tải, giữ số.
      await tester.tap(find.byKey(const ValueKey('half-1')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('totalNet')), findsOneWidget);
    });

    testWidgets('tải lại sau khi đóng chi tiết đơn thì giữ số', (tester) async {
      Completer<G2jReport>? gate;
      final api = _FakeSettlements(
        (m, h) async => gate?.future ?? G2jReport.fromJson(_report()),
      );
      await tester.binding.setSurfaceSize(const Size(800, 2400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          home: SettlementScreen(
            api: api,
            now: DateTime.utc(2026, 12, 17),
            openLine: (_, _) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      gate = Completer<G2jReport>();
      await tester.tap(find.byKey(const ValueKey('line-a')));
      await tester.pump();
      expect(api.calls, hasLength(2));
      expect(find.byKey(const ValueKey('totalNet')), findsOneWidget);
      gate.complete(G2jReport.fromJson(_report()));
      await tester.pumpAndSettle();
    });

    testWidgets('lỗi thì báo, bỏ số cũ, thử lại được', (tester) async {
      var fail = false;
      final api = _FakeSettlements((m, h) async {
        if (fail) throw const ApiException('Mất mạng', statusCode: null);
        return G2jReport.fromJson(_report(month: m, half: h));
      });
      await _open(tester, api);
      fail = true;
      await tester.tap(find.byKey(const ValueKey('half-1')));
      await tester.pumpAndSettle();
      expect(_text(tester, 'settlementError'), 'Mất mạng');
      expect(find.byKey(const ValueKey('totalNet')), findsNothing);
      fail = false;
      await tester.tap(find.text('Thử lại'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('settlementError')), findsNothing);
      expect(_text(tester, 'totalNet'), '415.000 đ');
    });
  });

  group('nút trên màn chính', () {
    test('Chủ, Quản lý, Kế toán; không có Lễ tân', () {
      Staff s(String role) =>
          Staff(displayName: 'A', mustChangePassword: false, role: role);
      expect(s('owner').canViewSettlements, isTrue);
      expect(s('manager').canViewSettlements, isTrue);
      expect(s('accountant').canViewSettlements, isTrue);
      expect(s('receptionist').canViewSettlements, isFalse);
    });

    Future<void> openShell(WidgetTester tester, String role) async {
      final staff = {
        'id': 'me',
        'displayName': 'A',
        'mustChangePassword': false,
        'role': role,
        'permissions': <String>[],
      };
      final auth = AuthController(
        api: ApiClient(
          Uri.parse('https://api.example/'),
          client: MockClient((request) async {
            final body = request.url.path == '/auth/login'
                ? {
                    'token': 't',
                    'expiresAt': '2999-01-01T00:00:00Z',
                    'staff': staff,
                  }
                : staff;
            return http.Response.bytes(utf8.encode(jsonEncode(body)), 200);
          }),
        ),
        storage: MemoryStorage(),
      );
      await auth.login(hotelCode: 'H', staffCode: 'S', password: 'p');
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
            settlementsApi: _FakeSettlements(
              (m, h) async => G2jReport.fromJson(_report(month: m, half: h)),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
    }

    final button = find.byKey(const ValueKey('settlements'));

    testWidgets('Kế toán thấy và mở được màn đối soát', (tester) async {
      await openShell(tester, 'accountant');
      expect(button, findsOneWidget);
      // Không phải màn lễ tân báo lỗi quyền.
      expect(find.byKey(const ValueKey('accountantHome')), findsOneWidget);
      expect(find.text('Thử lại'), findsNothing);
      expect(find.byKey(const ValueKey('logout')), findsOneWidget);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.byType(SettlementScreen), findsOneWidget);
    });

    testWidgets('Lễ tân không thấy', (tester) async {
      await openShell(tester, 'receptionist');
      expect(button, findsNothing);
    });
  });
}
