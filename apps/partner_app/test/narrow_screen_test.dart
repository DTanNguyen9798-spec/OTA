import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:partner_app/data/api_client.dart';
import 'package:partner_app/data/front_desk_store.dart';
import 'package:partner_app/data/models.dart';
import 'package:partner_app/data/payments_api.dart';
import 'package:partner_app/data/session.dart';
import 'package:partner_app/ui/home_shell.dart';
import 'package:partner_app/ui/payments_dialog.dart';

import 'fake_api.dart';

/// Màn điện thoại, điện thoại xoay ngang, bàn phím đang mở: không được tràn, nút
/// phải còn bấm được.
const _offline = ApiException(
  'Không kết nối được máy chủ. Kiểm tra mạng rồi thử lại.',
);

void _view(WidgetTester tester, Size size) {
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

AuthController _auth() => AuthController(
  api: ApiClient(
    Uri.parse('https://api.example/'),
    client: MockClient(
      (_) async => http.Response(jsonEncode(const <Object>[]), 200),
    ),
  ),
  storage: MemoryStorage(),
);

class _Payments implements PaymentsApi {
  /// Lỗi của lệnh ghi khoản thu kế tiếp.
  ApiException failRecord = _offline;

  @override
  Future<BookingPayments> list(String bookingId) async => BookingPayments(
    price: const BookingPrice(
      listPriceVnd: 500000,
      hotelDiscountVnd: null,
      channelDiscountVnd: 0,
      guestTotalVnd: 500000,
    ),
    payments: [
      PaymentRow(
        id: 'p1',
        kind: 'booking',
        method: 'cash',
        amountVnd: 100000,
        correctsId: null,
        createdAt: DateTime.utc(2026, 12, 12),
      ),
    ],
    collectedBookingVnd: 100000,
    collectedExtraVnd: 0,
  );

  /// Mất mạng: lệnh ghi không rõ kết quả.
  @override
  Future<Object?> record(
    String bookingId, {
    required String requestId,
    required String kind,
    required String method,
    required int amountVnd,
    bool confirmEndedPeriod = false,
  }) async => throw failRecord;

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

Future<void> _openPayments(WidgetTester tester, [_Payments? api]) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => showPayments(
            context,
            api ?? _Payments(),
            'b1',
            canRecord: true,
            canEditLockedPrice: true,
            cancelled: false,
          ),
          child: const Text('mở'),
        ),
      ),
    ),
  );
  await tester.tap(find.text('mở'));
  await tester.pumpAndSettle();
}

Future<void> _tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  for (final size in [const Size(360, 640), const Size(800, 360)]) {
    testWidgets('màn chính $size: mất mạng, nhiều thông báo vẫn không tràn', (
      tester,
    ) async {
      _view(tester, size);
      final now = DateTime.utc(2026, 12, 12, 15);
      final api = FakeApi(
        bookings: [
          booking('new', [
            stay('s1', now, now.add(const Duration(hours: 2))),
          ], waitingSince: now),
          booking('in', [
            stay(
              's2',
              now.subtract(const Duration(hours: 2)),
              now.add(const Duration(minutes: 10)),
              room: r101,
              status: StayStatus.checkedIn,
            ),
          ]),
        ],
      )..limitReached = true;
      final store = FrontDeskStore(api, clock: () => now);
      await store.refresh();
      api.loadFailure = _offline;
      await store.refresh();
      await tester.pumpWidget(
        MaterialApp(
          home: HomeShell(store: store, auth: _auth(), ring: () {}),
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      // Đơn mới phải thấy ngay, không phải cuộn.
      expect(
        find.byKey(const ValueKey('acknowledge')).hitTestable(),
        findsOneWidget,
      );
    });
  }

  for (final size in [const Size(360, 592), const Size(740, 360)]) {
    testWidgets('giá và khoản thu $size: mất mạng vẫn gửi lại được', (
      tester,
    ) async {
      _view(tester, size);
      await _openPayments(tester);
      expect(tester.takeException(), isNull);

      await _tapVisible(tester, find.text('Ghi khoản thu'));
      await tester.enterText(
        find.byKey(const ValueKey('payment-amount')),
        '50000',
      );
      await _tapVisible(tester, find.text('Lưu'));

      expect(tester.takeException(), isNull);
      final resend = find.byKey(const ValueKey('resend-pending'));
      await tester.ensureVisible(resend);
      await tester.pumpAndSettle();
      expect(resend.hitTestable(), findsOneWidget);
    });
  }

  testWidgets('gửi lại bị từ chối: thấy ngay câu lỗi trên màn thấp', (
    tester,
  ) async {
    _view(tester, const Size(740, 360));
    final api = _Payments();
    await _openPayments(tester, api);
    await _tapVisible(tester, find.text('Ghi khoản thu'));
    await tester.enterText(
      find.byKey(const ValueKey('payment-amount')),
      '50000',
    );
    await _tapVisible(tester, find.text('Lưu'));

    api.failRecord = const ApiException('Đơn đã khoá.', statusCode: 409);
    await _tapVisible(tester, find.byKey(const ValueKey('resend-pending')));

    expect(tester.takeException(), isNull);
    expect(
      find.textContaining('Lần gửi trước có thể đã ghi').hitTestable(),
      findsOneWidget,
    );
  });

  testWidgets('đang cuộn thông báo, có đơn mới thì về đầu', (tester) async {
    _view(tester, const Size(360, 640));
    final now = DateTime.utc(2026, 12, 12, 15);
    final api = FakeApi(
      bookings: [
        booking('in', [
          stay(
            's2',
            now.subtract(const Duration(hours: 2)),
            now.add(const Duration(minutes: 10)),
            room: r101,
            status: StayStatus.checkedIn,
          ),
        ]),
      ],
    )..limitReached = true;
    final store = FrontDeskStore(api, clock: () => now);
    await store.refresh();
    api.loadFailure = _offline;
    await store.refresh();
    await tester.pumpWidget(
      MaterialApp(
        home: HomeShell(store: store, auth: _auth(), ring: () {}),
      ),
    );
    await tester.pump();

    final notices = find.byKey(const ValueKey('notices'));
    await tester.drag(notices, const Offset(0, -500));
    await tester.pumpAndSettle();
    final scroll = tester.widget<SingleChildScrollView>(notices).controller!;
    expect(scroll.offset, greaterThan(0));

    api
      ..loadFailure = null
      ..bookingList.add(
        booking('new', [
          stay('s1', now, now.add(const Duration(hours: 2))),
        ], waitingSince: now),
      );
    await store.refresh();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();

    expect(
      find.byKey(const ValueKey('acknowledge')).hitTestable(),
      findsOneWidget,
    );
  });

  for (final (open, save) in [
    ('Ghi giá thật', 'Lưu giá'),
    ('Ghi khoản thu', 'Lưu'),
  ]) {
    testWidgets('form "$open": bàn phím mở không tràn', (tester) async {
      _view(tester, const Size(360, 640));
      await _openPayments(tester);
      await _tapVisible(tester, find.text(open));
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text(save).hitTestable(), findsOneWidget);
    });
  }
}
