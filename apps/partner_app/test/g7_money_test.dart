import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:partner_app/data/front_desk_store.dart';
import 'package:partner_app/data/models.dart';
import 'package:partner_app/data/payment_reviews_api.dart';
import 'package:partner_app/data/payments_api.dart';
import 'package:partner_app/data/settlements_api.dart';
import 'package:partner_app/ui/booking_detail.dart';
import 'package:partner_app/ui/channel_report_screen.dart';
import 'package:partner_app/ui/payment_review_screen.dart';
import 'package:partner_app/ui/payments_dialog.dart';
import 'package:partner_app/ui/settlement_locks_screen.dart';
import 'package:partner_app/ui/settlement_screen.dart';

import 'fake_api.dart';
import 'menu_helpers.dart';

/// Số lớn nhất hay gặp, để thử chỗ chật.
const _big = 987654321;
const _bigText = '987.654.321 đ';

Finder _key(String k) => find.byKey(ValueKey(k));

/// Màn rộng 320, chữ phóng 1,3 lần.
Future<void> _pump(WidgetTester tester, Widget home) async {
  tester.view
    ..physicalSize = const Size(320, 640)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: const TextScaler.linear(1.3)),
        child: child!,
      ),
      home: home,
    ),
  );
  await tester.pumpAndSettle();
}

Widget _opener(void Function(BuildContext) open) => Builder(
  builder: (context) =>
      TextButton(onPressed: () => open(context), child: const Text('mở')),
);

/// Cuộn hết danh sách dọc để mọi dòng đều được dựng và đo.
Future<void> _scrollThrough(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.drag(find.byType(ListView).first, const Offset(0, -400));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }
}

/// Số tiền canh phải, chữ số đều cột.
void _expectAligned(WidgetTester tester, String value) {
  final text = tester.widget<Text>(find.text(value).first);
  expect(text.textAlign, TextAlign.end);
  expect(text.style?.fontFeatures, [const FontFeature.tabularFigures()]);
}

/// Máy chủ trả lời chậm: lần bấm thứ hai tới khi lần đầu còn đang gửi.
class _SlowApi extends FakeApi {
  _SlowApi(List<Booking> bookings) : super(bookings: bookings);

  final gate = Completer<void>();
  var acknowledged = 0;

  @override
  Future<void> acknowledge(String bookingId) {
    acknowledged++;
    return gate.future;
  }
}

class _Payments implements PaymentsApi {
  final records = <int>[];
  final gate = Completer<void>();

  @override
  Future<BookingPayments> list(String bookingId) async => BookingPayments(
    price: const BookingPrice(
      listPriceVnd: _big,
      hotelDiscountVnd: null,
      channelDiscountVnd: 0,
      guestTotalVnd: _big,
    ),
    payments: [
      PaymentRow(
        id: 'p1',
        kind: 'booking',
        method: 'cash',
        amountVnd: _big,
        correctsId: null,
        createdAt: DateTime.utc(2026, 12, 12),
      ),
    ],
    collectedBookingVnd: _big,
    collectedExtraVnd: 0,
  );

  @override
  Future<Object?> record(
    String bookingId, {
    required String requestId,
    required String kind,
    required String method,
    required int amountVnd,
    bool confirmEndedPeriod = false,
  }) async {
    records.add(amountVnd);
    await gate.future;
    return null;
  }

  @override
  Future<Object?> setPrice(
    String bookingId, {
    required int? listPriceVnd,
    required int? hotelDiscountVnd,
    required int? channelDiscountVnd,
    required BookingPrice expected,
    bool confirmEndedPeriod = false,
  }) async => null;

  @override
  Future<Object?> correct(
    String bookingId, {
    required String requestId,
    required String correctsId,
    required String method,
    required int amountVnd,
    bool confirmEndedPeriod = false,
  }) async => null;
}

class _Reviews implements PaymentReviewsApi {
  var approvals = 0;

  @override
  Future<ReviewQueue> queue({String? status}) async => (
    items: [
      ReviewQueueItem(
        paymentId: 'p1',
        bookingId: 'b1',
        bookingCode: 'MA-123456',
        channelCode: 'g2j',
        externalCode: 'G2J-123456789',
        kind: 'booking',
        status: 're_review',
        amountVnd: _big - 1,
        expectedVnd: _big,
        recordedAt: DateTime.utc(2026, 12, 12, 9),
        outcome: 'mismatched',
        receivedVnd: _big - 2,
        reviewedAt: DateTime.utc(2026, 12, 12, 10),
      ),
    ],
    truncated: true,
  );

  @override
  Future<Object?> approve({
    required String requestId,
    required List<ReviewDecision> items,
  }) async {
    approvals++;
    return null;
  }
}

class _Settlements implements SettlementsApi {
  @override
  Future<G2jReport> g2j({required String month, required int half}) async =>
      G2jReport(
        period: G2jPeriod(
          month: month,
          half: half,
          from: '$month-16',
          to: '$month-31',
        ),
        termsCycle: 'semi_monthly',
        totals: const G2jTotals(
          bookings: 1,
          commissionBaseVnd: _big,
          debtVnd: _big,
          commissionVnd: _big,
          serviceFeeVnd: _big,
          channelNetVnd: -_big,
        ),
        pending: const G2jPending(
          needsReview: 1,
          open: 0,
          notCounted: 0,
          extraNotCommissionedVnd: _big,
          bookingsWithUnconfirmedBanking: 1,
        ),
        lines: [
          for (final counted in [true, false])
            G2jLine(
              bookingId: counted ? 'a' : 'b',
              bookingCode: 'MA-123456',
              externalCode: 'G2J-123456789',
              bookingStatus: 'confirmed',
              nonRefundable: true,
              state: counted ? 'counted' : 'needs_review',
              settleOn: '$month-20',
              commissionBaseVnd: _big,
              hotelCollectedVnd: _big,
              extraCollectedVnd: _big,
              commissionVnd: _big,
              serviceFeeVnd: _big,
              channelNetVnd: _big,
              debtVnd: _big,
              bankingUnconfirmed: 1,
              inTotals: counted,
            ),
        ],
        notes: const ['Chưa chốt kỳ: số có thể đổi.'],
      );

  @override
  Future<ChannelReport> channels({
    required String from,
    required String to,
  }) async => ChannelReport.fromJson({
    'totals': _recorded,
    'channels': [
      {
        'channelCode': 'g2j',
        'channelName': 'Go2Joy',
        'recorded': _recorded,
        'settled': {
          'bookings': 2,
          'commissionVnd': _big,
          'serviceFeeVnd': _big,
          'channelNetVnd': -_big,
          'missingTerms': 1,
          'open': 1,
          'needsReview': 1,
          'bookingsWithUnconfirmedBanking': 1,
        },
      },
    ],
  });

  static const _recorded = {
    'bookings': 3,
    'valueVnd': _big,
    'hotelCollectedVnd': _big,
    'extraCollectedVnd': _big,
    'open': 1,
    'notCounted': 1,
    'needsReview': 1,
    'bookingsWithUnconfirmedBanking': 1,
  };

  @override
  Future<List<SettlementPeriod>> periods({required String month}) async => [
    for (final locked in [true, false])
      SettlementPeriod(
        channelCode: locked ? 'g2j' : 'agoda',
        channelName: 'Agoda qua EZCloud',
        from: '2026-12-01',
        to: '2026-12-15',
        ended: true,
        open: 0,
        counted: 12,
        needsReview: 3,
        missingTerms: 2,
        lockedAt: locked ? DateTime.utc(2026, 12, 16) : null,
        lockedBy: locked ? 'Kế toán trưởng' : null,
      ),
  ];

  @override
  Future<void> lockPeriod(SettlementPeriod period) async {}

  @override
  Future<void> unlockPeriod(
    SettlementPeriod period, {
    required String reason,
  }) async {}
}

void main() {
  final now = DateTime.utc(2026, 12, 12, 15);

  Future<FakeApi> openDetail(
    WidgetTester tester,
    Booking value, {
    String Function()? role,
    PaymentsApi? payments,
    FakeApi? server,
  }) async {
    final api = server ?? FakeApi(bookings: [value]);
    final store = FrontDeskStore(
      api,
      clock: () => now,
      role: role,
      payments: payments,
    );
    addTearDown(store.dispose);
    await store.refresh();
    await _pump(
      tester,
      _opener((context) => showBookingDetail(context, store, value.id)),
    );
    await tester.tap(find.text('mở'));
    await tester.pumpAndSettle();
    return api;
  }

  Stay inHouse() => stay(
    'a1',
    now.subtract(const Duration(hours: 3)),
    now.subtract(const Duration(hours: 1)),
    room: r101,
    status: StayStatus.checkedIn,
  );

  testWidgets('chi tiết đơn 320: một nút chính, Huỷ đứng riêng, việc phụ '
      'trong menu', (tester) async {
    final soon = now.add(const Duration(hours: 1));
    await openDetail(
      tester,
      booking(
        'a',
        [
          stay('a1', soon, soon.add(const Duration(hours: 2)), room: r101),
          stay('a2', soon, soon.add(const Duration(hours: 2))),
        ],
        channelCode: 'g2j',
        waitingSince: now,
      ),
      payments: _Payments(),
      role: () => 'owner',
    );
    expect(tester.takeException(), isNull);
    expect(
      find.byWidgetPredicate((w) => w is FilledButton && w.onPressed != null),
      findsNWidgets(3), // Nhận đơn + hai nút Check-in dạng nhạt (tonal).
    );
    expect(find.widgetWithText(FilledButton, 'Nhận đơn'), findsOneWidget);
    expect(_key('cancel-booking'), findsOneWidget);
    expect(find.text('Xếp phòng'), findsNothing);
    expect(find.text('Giá và khoản thu'), findsNothing);

    await tester.ensureVisible(_key('booking-menu'));
    await tester.tap(_key('booking-menu'));
    await tester.pumpAndSettle();
    expect(find.text('Giá và khoản thu'), findsOneWidget);
    expect(find.text('Huỷ đơn'), findsOneWidget); // chỉ nút riêng cuối hộp
    expect(tester.takeException(), isNull);
  });

  testWidgets('menu đang mở mà mất quyền: chọn mục cũng không chạy', (
    tester,
  ) async {
    var role = 'owner';
    await openDetail(
      tester,
      booking('a', [inHouse()]),
      payments: _Payments(),
      role: () => role,
    );
    final item = _key('payments-a');
    expect(await revealInMenu(tester, item), isTrue);
    role = 'housekeeping';
    await tester.tap(item);
    await tester.pumpAndSettle();
    expect(find.byType(PaymentsPanel), findsNothing);
  });

  testWidgets('bấm Nhận đơn hai lần chỉ gửi một', (tester) async {
    final value = booking('a', [
      stay('a1', now, now.add(const Duration(hours: 2))),
    ], waitingSince: now);
    final api = _SlowApi([value]);
    await openDetail(tester, value, server: api);
    final button = find.widgetWithText(FilledButton, 'Nhận đơn');
    await tester.tap(button);
    await tester.tap(button, warnIfMissed: false);
    await tester.pump();
    api.gate.complete();
    await tester.pumpAndSettle();
    expect(api.acknowledged, 1);
  });

  testWidgets('giá và khoản thu 320: số canh phải, Lưu hai lần chỉ ghi một', (
    tester,
  ) async {
    final api = _Payments();
    await _pump(
      tester,
      _opener(
        (context) => showPayments(
          context,
          api,
          'b1',
          canRecord: true,
          canEditLockedPrice: true,
          cancelled: false,
        ),
      ),
    );
    await tester.tap(find.text('mở'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    _expectAligned(tester, _bigText);

    await tester.ensureVisible(find.text('Ghi khoản thu'));
    await tester.tap(find.text('Ghi khoản thu'));
    await tester.pumpAndSettle();
    await tester.enterText(_key('payment-amount'), '50000');
    final save = find.text('Lưu');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.tap(save, warnIfMissed: false);
    await tester.pump();
    expect(tester.takeException(), isNull);
    api.gate.complete();
    await tester.pumpAndSettle();
    expect(api.records, [50000]);
  });

  testWidgets('duyệt chuyển khoản 320: không tràn, duyệt hai lần gửi một', (
    tester,
  ) async {
    final api = _Reviews();
    await _pump(tester, PaymentReviewScreen(api: api));
    expect(tester.takeException(), isNull);
    _expectAligned(tester, _bigText);

    await tester.ensureVisible(_key('full-p1'));
    await tester.pumpAndSettle();
    await tester.tap(_key('full-p1'));
    await tester.pumpAndSettle();
    await tester.tap(_key('approve'));
    await tester.tap(_key('approve'), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(_key('confirm'));
    await tester.pumpAndSettle();
    expect(api.approvals, 1);
  });

  testWidgets('đối soát G2J 320: không tràn, số canh phải', (tester) async {
    await _pump(tester, SettlementScreen(api: _Settlements(), now: now));
    expect(tester.takeException(), isNull);
    expect(_key('channelReport').hitTestable(), findsOneWidget);
    expect(_key('settlementLocks').hitTestable(), findsOneWidget);
    await tester.drag(find.byType(ListView), const Offset(0, -200));
    await tester.pumpAndSettle();
    _expectAligned(tester, _bigText);
    await _scrollThrough(tester);
  });

  testWidgets('khoá kỳ 320: không tràn', (tester) async {
    await _pump(
      tester,
      SettlementLocksScreen(
        api: _Settlements(),
        canLock: true,
        canUnlock: true,
        year: 2026,
        month: 12,
      ),
    );
    expect(tester.takeException(), isNull);
    await _scrollThrough(tester);
  });

  testWidgets('báo cáo kênh 320: không tràn, số canh phải', (tester) async {
    await _pump(tester, ChannelReportScreen(api: _Settlements(), now: now));
    expect(tester.takeException(), isNull);
    _expectAligned(tester, _bigText);
    await _scrollThrough(tester);
  });
}
