import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:partner_app/data/api_client.dart';
import 'package:partner_app/data/front_desk_api.dart';
import 'package:partner_app/data/front_desk_store.dart';
import 'package:partner_app/data/models.dart';
import 'package:partner_app/data/payments_api.dart';
import 'package:partner_app/data/session.dart';
import 'package:partner_app/data/settlements_api.dart';
import 'package:partner_app/main.dart';
import 'package:partner_app/ui/home_shell.dart';
import 'package:partner_app/ui/settlement_screen.dart';

import 'fake_api.dart';
import 'menu_helpers.dart';

final _now = DateTime.utc(2026, 12, 20, 15);

/// Đơn G2J trả phòng năm ngày trước [_now].
Booking _old({
  bool nonRefundable = false,
  DateTime? waitingSince,
  String? nickname = 'Mèo',
}) => Booking(
  id: 'cu',
  code: 'MA-cu',
  channel: 'G2J',
  channelCode: 'g2j',
  createdAt: DateTime.utc(2026, 12, 15, 10),
  confirmedAt: DateTime.utc(2026, 12, 15, 10),
  nickname: nickname,
  nonRefundable: nonRefundable,
  waitingSince: waitingSince,
  stays: [
    stay(
      'cu1',
      DateTime.utc(2026, 12, 15, 10),
      DateTime.utc(2026, 12, 15, 12),
      room: r101,
      status: StayStatus.checkedOut,
    ),
  ],
);

/// Máy chủ giả ghi thật vào đơn cũ khi đánh dấu không hoàn tiền.
class _Api extends FakeApi {
  _Api({Booking? old}) {
    oldBookings['cu'] = old ?? _old();
  }

  Completer<void>? writeGate;

  @override
  Future<void> setNonRefundable(
    String bookingId,
    bool nonRefundable, {
    bool confirmEndedPeriod = false,
  }) async {
    if (writeGate case final gate?) await gate.future;
    await super.setNonRefundable(
      bookingId,
      nonRefundable,
      confirmEndedPeriod: confirmEndedPeriod,
    );
    oldBookings['cu'] = _old(nonRefundable: nonRefundable);
  }
}

class _Settlements implements SettlementsApi {
  int loads = 0;

  @override
  Future<G2jReport> g2j({required String month, required int half}) async {
    loads++;
    return G2jReport(
      period: G2jPeriod(month: month, half: half, from: '', to: ''),
      termsCycle: 'semi_monthly',
      totals: G2jTotals(
        bookings: loads,
        commissionBaseVnd: 0,
        debtVnd: 0,
        commissionVnd: 0,
        serviceFeeVnd: 0,
        channelNetVnd: loads * 1000,
      ),
      pending: const G2jPending(
        needsReview: 1,
        open: 0,
        notCounted: 0,
        extraNotCommissionedVnd: 0,
        bookingsWithUnconfirmedBanking: 0,
      ),
      lines: const [
        G2jLine(
          bookingId: 'cu',
          bookingCode: 'MA-cu',
          externalCode: null,
          bookingStatus: 'confirmed',
          nonRefundable: false,
          state: 'needs_review',
          settleOn: '2026-12-15',
          commissionBaseVnd: null,
          hotelCollectedVnd: 0,
          extraCollectedVnd: 0,
          commissionVnd: null,
          serviceFeeVnd: null,
          channelNetVnd: null,
          debtVnd: null,
          bankingUnconfirmed: 0,
          inTotals: false,
        ),
      ],
      notes: const [],
    );
  }

  @override
  Object? noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _Payments implements PaymentsApi {
  final asked = <String>[];

  @override
  Future<BookingPayments> list(String bookingId) async {
    asked.add(bookingId);
    return const BookingPayments(
      price: BookingPrice(
        listPriceVnd: null,
        hotelDiscountVnd: null,
        channelDiscountVnd: null,
        guestTotalVnd: null,
      ),
      payments: [],
      collectedBookingVnd: 0,
      collectedExtraVnd: 0,
    );
  }

  @override
  Object? noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

void main() {
  Finder key(String value) => find.byKey(ValueKey(value));
  final line = key('line-cu');

  group('FrontDeskStore.openBooking', () {
    late _Api api;
    late FrontDeskStore store;

    setUp(() async {
      api = _Api(old: _old(waitingSince: DateTime.utc(2026, 12, 15)));
      store = FrontDeskStore(api, clock: () => _now);
      await store.refresh();
    });
    tearDown(() => store.dispose());

    test('không lọt vào danh sách, chuông, sơ đồ; làm mới không mất', () async {
      final opened = store.openBooking('cu');
      expect(opened.loading, isTrue);
      await pumpEventQueue();
      expect(opened.booking!.code, 'MA-cu');

      await store.refresh();
      expect(api.bookingAsked, hasLength(2));
      expect(store.booking('cu'), isNotNull);
      expect(store.bookings, isEmpty);
      expect(store.newBookings, isEmpty);
      expect(store.currentStay(r101), isNull);
      expect(store.cleaningStay(r101), isNull);

      store.closeBooking(opened);
      expect(store.booking('cu'), isNull);
      await store.refresh();
      expect(api.bookingAsked, hasLength(2));
    });

    test('mất mạng giữ bản cũ; 403, 404 thì bỏ', () async {
      final opened = store.openBooking('cu');
      await pumpEventQueue();
      api.bookingFailure = const ApiException('Mất mạng');
      await store.refresh();
      expect(opened.booking, isNotNull);
      expect(opened.error, 'Mất mạng');

      api.bookingFailure = null;
      await store.refresh();
      expect(opened.error, isNull);

      api.bookingFailure = const ApiException('Cấm', statusCode: 403);
      await store.refresh();
      expect(opened.booking, isNull);
      expect(opened.notFound, isFalse);

      api.bookingFailure = const ApiException('Không có', statusCode: 404);
      await store.refresh();
      expect(opened.notFound, isTrue);
    });

    test('hộp cũ đóng sau không làm mất đơn vừa mở lại', () async {
      final first = store.openBooking('cu');
      final second = store.openBooking('cu');
      await pumpEventQueue();
      store.closeBooking(first);
      expect(store.booking('cu'), same(second.booking));
    });
  });

  group('từ màn đối soát', () {
    late _Api api;
    late FrontDeskStore store;
    late _Settlements settlements;
    late _Payments payments;

    Future<void> openSettlements(
      WidgetTester tester,
      String role, {
      bool withPayments = true,
    }) async {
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
          client: MockClient(
            (request) async => http.Response(
              jsonEncode(
                request.url.path == '/auth/login'
                    ? {
                        'token': 't',
                        'expiresAt': '2999-01-01T00:00:00Z',
                        'staff': staff,
                      }
                    : staff,
              ),
              200,
            ),
          ),
        ),
        storage: MemoryStorage(),
      );
      await auth.login(hotelCode: 'H', staffCode: 'S', password: 'p');
      api = _Api();
      settlements = _Settlements();
      payments = _Payments();
      store = FrontDeskStore(
        api,
        clock: () => _now,
        role: () => role,
        payments: withPayments ? payments : null,
      );
      if (role != 'accountant') await store.refresh();
      tester.view
        ..physicalSize = const Size(1600, 1400)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: HomeShell(
            store: store,
            auth: auth,
            ring: () {},
            settlementsApi: settlements,
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      await tester.tap(key('settlements'));
      await tester.pumpAndSettle();
      expect(settlements.loads, 1);
    }

    testWidgets('mở đơn cũ, sửa xong thì chi tiết và số đối soát đổi', (
      tester,
    ) async {
      await openSettlements(tester, 'manager');
      await tester.tap(line);
      await tester.pumpAndSettle();
      expect(find.text('Mèo'), findsOneWidget);
      expect(key('non-refundable'), findsNothing);

      // Vòng làm mới chạy khi hộp đang mở.
      await store.refresh();
      await tester.pumpAndSettle();
      expect(find.text('Mèo'), findsOneWidget);

      await revealInMenu(tester, key('toggle-non-refundable'));
      await tester.tap(key('toggle-non-refundable'));
      await tester.pumpAndSettle();
      await tester.tap(key('confirm'));
      await tester.pumpAndSettle();
      expect(api.calls, ['non-refundable cu true']);
      expect(key('non-refundable'), findsOneWidget);

      // Các việc khác của đơn cũ đều có.
      await expectInMenu(tester, key('payments-cu'), findsOneWidget);
      await expectInMenu(tester, key('amend-cu1'), findsOneWidget);

      await tester.tap(find.byTooltip('Đóng'));
      await tester.pumpAndSettle();
      expect(settlements.loads, 2);
      expect(tester.widget<Text>(key('totalNet')).data, '2.000 đ');
      expect(store.booking('cu'), isNull);
    });

    testWidgets('đóng hộp khi đang gửi: ghi xong mới tải lại số', (
      tester,
    ) async {
      await openSettlements(tester, 'owner');
      await tester.tap(line);
      await tester.pumpAndSettle();
      api.writeGate = Completer();
      await revealInMenu(tester, key('toggle-non-refundable'));
      await tester.tap(key('toggle-non-refundable'));
      await tester.pumpAndSettle();
      await tester.tap(key('confirm'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Đóng'));
      await tester.pumpAndSettle();
      expect(settlements.loads, 1);
      api.writeGate!.complete();
      await tester.pumpAndSettle();
      expect(settlements.loads, 2);
    });

    for (final agree in [true, false]) {
      testWidgets('đóng hộp khi đang gửi, máy chủ đòi xác nhận kỳ đã qua: '
          '${agree ? 'đồng ý' : 'từ chối'} xong mới tải lại số', (
        tester,
      ) async {
        await openSettlements(tester, 'owner');
        await tester.tap(line);
        await tester.pumpAndSettle();
        api
          ..endedPeriodMessage = 'Đơn thuộc kỳ đã qua'
          ..writeGate = Completer();
        await revealInMenu(tester, key('toggle-non-refundable'));
        await tester.tap(key('toggle-non-refundable'));
        await tester.pumpAndSettle();
        await tester.tap(key('confirm'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Đóng'));
        await tester.pumpAndSettle();
        api.writeGate!.complete();
        await tester.pumpAndSettle();
        expect(find.text('Kỳ đối soát đã qua'), findsOneWidget);
        expect(settlements.loads, 1);

        // Lần gửi lại cũng chậm: vẫn chưa tải số.
        api.writeGate = Completer();
        await tester.tap(find.text(agree ? 'Vẫn đổi' : 'Quay lại'));
        await tester.pumpAndSettle();
        expect(settlements.loads, agree ? 1 : 2);
        api.writeGate!.complete();
        await tester.pumpAndSettle();
        expect(settlements.loads, 2);
        expect(api.calls, [
          'non-refundable cu true',
          if (agree) 'non-refundable cu true ended',
        ]);
      });
    }

    testWidgets('đang tải, lỗi mạng rồi thử lại', (tester) async {
      await openSettlements(tester, 'owner');
      final gate = Completer<void>();
      api
        ..bookingGate = gate.future
        ..bookingFailure = const ApiException('Mất mạng');
      await tester.tap(line);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(key('booking-loading'), findsOneWidget);
      gate.complete();
      await tester.pumpAndSettle();
      expect(find.text('Mất mạng'), findsOneWidget);

      api.bookingFailure = null;
      await tester.tap(key('booking-reload'));
      await tester.pumpAndSettle();
      expect(find.text('Mèo'), findsOneWidget);
      expect(key('booking-load-error'), findsNothing);
    });

    testWidgets('404: báo không tìm thấy, không có Thử lại', (tester) async {
      await openSettlements(tester, 'owner');
      api.oldBookings.clear();
      await tester.tap(line);
      await tester.pumpAndSettle();
      expect(find.textContaining('Không tìm thấy đơn này'), findsOneWidget);
      expect(key('booking-reload'), findsNothing);
      await tester.tap(find.text('Đóng'));
      await tester.pumpAndSettle();
      expect(line, findsOneWidget);
    });

    testWidgets('không có biệt danh, họ tên thì hiện Khách ẩn danh', (
      tester,
    ) async {
      await openSettlements(tester, 'owner');
      api.oldBookings['cu'] = _old(nickname: null);
      await tester.tap(line);
      await tester.pumpAndSettle();
      expect(find.text('Khách ẩn danh'), findsOneWidget);
    });

    testWidgets('Kế toán chỉ mở phần khoản thu, chỉ đọc', (tester) async {
      await openSettlements(tester, 'accountant');
      await tester.tap(line);
      await tester.pumpAndSettle();
      expect(payments.asked, ['cu']);
      expect(api.bookingAsked, isEmpty);
      expect(find.text('Giá và khoản thu'), findsOneWidget);
      expect(find.text('Ghi khoản thu'), findsNothing);
      expect(key('edit-price'), findsNothing);
    });

    testWidgets('Kế toán, không có API khoản thu: dòng không bấm được', (
      tester,
    ) async {
      await openSettlements(tester, 'accountant', withPayments: false);
      expect(tester.widget<InkWell>(line).onTap, isNull);
      expect(find.byIcon(Icons.chevron_right), findsOneWidget); // Tháng sau.
    });
  });

  testWidgets('hết phiên khi mở đơn cũ: về màn đăng nhập', (tester) async {
    tester.view
      ..physicalSize = const Size(1600, 1400)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Object? body(http.Request request) => switch (request.url.path) {
      '/auth/me' => {
        'id': 'me',
        'displayName': 'A',
        'mustChangePassword': false,
        'role': 'owner',
        'permissions': <String>[],
      },
      '/hotel/alert-settings' => {'limitReached': false},
      '/settlements/g2j' => {
        'period': {
          'month': request.url.queryParameters['month'],
          'half': 1,
          'from': '2026-12-01',
          'to': '2026-12-15',
        },
        'termsCycle': null,
        'totals': {
          for (final k in const [
            'bookings',
            'commissionBaseVnd',
            'debtVnd',
            'commissionVnd',
            'serviceFeeVnd',
            'channelNetVnd',
          ])
            k: 0,
        },
        'pending': {
          for (final k in const [
            'needsReview',
            'open',
            'notCounted',
            'extraNotCommissionedVnd',
            'bookingsWithUnconfirmedBanking',
          ])
            k: 0,
        },
        'lines': [
          {
            'bookingId': 'cu',
            'bookingCode': 'MA-cu',
            'externalCode': null,
            'bookingStatus': 'confirmed',
            'nonRefundable': false,
            'state': 'needs_review',
            'settleOn': '2026-12-15',
            'commissionBaseVnd': null,
            'hotelCollectedVnd': 0,
            'extraCollectedVnd': 0,
            'commissionVnd': null,
            'serviceFeeVnd': null,
            'channelNetVnd': null,
            'debtVnd': null,
            'bankingUnconfirmed': 0,
            'inTotals': false,
          },
        ],
        'notes': <String>[],
      },
      _ => <Object>[],
    };
    final client = ApiClient(
      Uri.parse('https://api.example/'),
      client: MockClient(
        (request) async => request.url.path == '/bookings/cu'
            ? http.Response('{"statusCode":401,"message":"het phien"}', 401)
            : http.Response(jsonEncode(body(request)), 200),
      ),
    );
    final auth = AuthController(
      api: client,
      storage: MemoryStorage(
        jsonEncode({'token': 't', 'expiresAt': '2999-01-01T00:00:00Z'}),
      ),
    );
    unawaited(auth.restore());
    await tester.pumpWidget(
      PartnerApp(
        auth: auth,
        ring: () {},
        createDesk: () => FrontDeskStore(
          HttpFrontDeskApi(client),
          role: () => auth.staff?.role,
        ),
      ),
    );
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.tap(key('settlements'));
    await tester.pumpAndSettle();
    expect(find.byType(SettlementScreen), findsOneWidget);
    await tester.tap(line);
    await tester.pumpAndSettle();
    expect(auth.status, AuthStatus.signedOut);
    expect(find.byType(SettlementScreen), findsNothing);
    expect(find.byType(Dialog), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
