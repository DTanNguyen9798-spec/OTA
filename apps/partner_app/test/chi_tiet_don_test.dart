import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:partner_app/data/api_client.dart';
import 'package:partner_app/data/front_desk_store.dart';
import 'package:partner_app/data/models.dart';
import 'package:partner_app/data/payments_api.dart';
import 'package:partner_app/ui/booking_detail.dart';
import 'package:partner_app/ui/payments_dialog.dart';

import 'fake_api.dart';
import 'menu_helpers.dart';

final _now = DateTime.utc(2026, 12, 12, 15);
DateTime _at(int minutes) => _now.add(Duration(minutes: minutes));
Finder _key(String k) => find.byKey(ValueKey(k));

/// Dòng [label] hiện đúng [value].
Finder _money(String label, String value) => find.byWidgetPredicate(
  (w) => w is MoneyRow && w.label == label && w.value == value,
);

PaymentRow _paid(
  int amount, {
  String kind = 'booking',
  String method = 'cash',
  DateTime? at,
}) => PaymentRow(
  id: 'p$amount$kind$method',
  kind: kind,
  method: method,
  amountVnd: amount,
  correctsId: amount < 0 ? 'p0' : null,
  createdAt: at ?? _now,
);

BookingPayments _payments({
  int? list = 300000,
  int? total = 300000,
  List<PaymentRow> rows = const [],
}) {
  int sum(String kind) => rows
      .where((p) => p.kind == kind)
      .fold(0, (total, p) => total + p.amountVnd);
  return BookingPayments(
    price: BookingPrice(
      listPriceVnd: list,
      hotelDiscountVnd: total == null ? null : 0,
      channelDiscountVnd: total == null ? null : 0,
      guestTotalVnd: total,
    ),
    payments: rows,
    collectedBookingVnd: sum('booking'),
    collectedExtraVnd: sum('extra'),
  );
}

class _Api implements PaymentsApi {
  _Api([BookingPayments? data]) : data = data ?? _payments();

  BookingPayments data;
  ApiException? failure;
  Completer<void>? gate;
  var loads = 0;
  final records = <String>[];

  @override
  Future<BookingPayments> list(String bookingId) async {
    loads++;
    if (gate case final gate?) await gate.future;
    if (failure case final failure?) throw failure;
    return data;
  }

  @override
  Future<Object?> record(
    String bookingId, {
    required String requestId,
    required String kind,
    required String method,
    required int amountVnd,
    bool confirmEndedPeriod = false,
  }) async {
    records.add('$kind $method $amountVnd');
    data = _payments(
      rows: [
        ...data.payments,
        _paid(amountVnd, kind: kind, method: method),
      ],
    );
    return null;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Máy chủ trả phòng chậm.
class _SlowCheckOut extends FakeApi {
  _SlowCheckOut(List<Booking> bookings) : super(bookings: bookings);

  final gate = Completer<void>();
  var sent = 0;

  @override
  Future<bool> checkOut(String stayId) async {
    sent++;
    await gate.future;
    return false;
  }
}

Booking _booking(
  List<Stay> stays, {
  String channelCode = 'walk_in',
  BookingStatus status = BookingStatus.confirmed,
  DateTime? confirmedAt,
  DateTime? waitingSince,
  int? quoted,
  List<Stay> vacated = const [],
}) => Booking(
  id: 'a',
  code: 'MA-a',
  channel: channelCode == 'g2j' ? 'G2J' : 'Khách tại quầy',
  channelCode: channelCode,
  createdAt: _at(-120),
  confirmedAt: confirmedAt,
  waitingSince: waitingSince,
  quotedPriceVnd: quoted,
  status: status,
  stays: stays,
  vacated: vacated,
);

Stay _inHouse([String id = 'a1', Room room = r101]) =>
    stay(id, _at(-60), _at(60), room: room, status: StayStatus.checkedIn);

void main() {
  Future<FakeApi> open(
    WidgetTester tester,
    Booking value, {
    PaymentsApi? payments,
    String role = 'receptionist',
    FakeApi? server,
    Size size = const Size(800, 1400),
    double scale = 1,
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = server ?? FakeApi(bookings: [value]);
    final store = FrontDeskStore(
      api,
      clock: () => _now,
      role: () => role,
      payments: payments,
    );
    addTearDown(store.dispose);
    await store.refresh();
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showBookingDetail(context, store, value.id),
            child: const Text('mở'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('mở'));
    await tester.pumpAndSettle();
    return api;
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Finder inCard(String text) =>
      find.descendant(of: _key('booking-summary'), matching: find.text(text));

  group('thẻ tóm tắt', () {
    testWidgets('giờ, thời lượng, loại đặt, số phòng, hạng, kênh, giá', (
      tester,
    ) async {
      await open(
        tester,
        _booking([
          stay('a1', _at(60), _at(180)),
          stay('a2', _at(60), _at(180)),
        ], quoted: 260000),
      );
      expect(inCard('MA-a · Khách tại quầy'), findsOneWidget);
      expect(inCard('16:00 – 18:00 · 2 giờ'), findsOneWidget);
      expect(inCard('Theo giờ · 2 phòng Standard'), findsOneWidget);
      expect(_money('Giá đã báo khách', '260.000 đ'), findsOneWidget);
      // Các phòng cùng giờ: không lặp lại ở từng phòng.
      expect(find.text('Theo giờ · 16:00 – 18:00'), findsNothing);
    });

    testWidgets('các phòng khác giờ: giờ ghi ở từng phòng', (tester) async {
      await open(
        tester,
        _booking([
          stay('a1', _at(60), _at(180)),
          stay('a2', _at(60), _at(240)),
        ]),
      );
      expect(
        inCard('16:00 – 19:00 · giờ từng phòng khác nhau'),
        findsOneWidget,
      );
      expect(find.text('Theo giờ · 16:00 – 18:00'), findsOneWidget);
      expect(find.text('Theo giờ · 16:00 – 19:00'), findsOneWidget);
    });

    for (final size in const [Size(360, 640), Size(320, 640)]) {
      testWidgets('đơn mới ${size.width}: "Nhận đơn" thấy ngay, dưới thẻ', (
        tester,
      ) async {
        await open(
          tester,
          _booking(
            [stay('a1', _at(60), _at(180))],
            channelCode: 'g2j',
            waitingSince: _now,
            confirmedAt: _at(-120),
            quoted: 260000,
          ),
          payments: _Api(),
          size: size,
          scale: size.width == 320 ? 1.3 : 1,
        );
        expect(tester.takeException(), isNull);
        final button = find.widgetWithText(FilledButton, 'Nhận đơn');
        expect(button.hitTestable(), findsOneWidget);
        expect(tester.getBottomLeft(button).dy, lessThan(640 - 24));
        expect(
          tester.getTopLeft(button).dy,
          greaterThan(tester.getBottomLeft(_key('booking-summary')).dy),
        );
      });
    }
  });

  group('dòng thời gian', () {
    List<String> steps(WidgetTester tester) => [
      for (final t in tester.widgetList<Text>(
        find.descendant(of: _key('booking-steps'), matching: find.byType(Text)),
      ))
        t.data!,
    ];

    testWidgets('đang ở: có giờ tới bước nhận phòng', (tester) async {
      await open(tester, _booking([_inHouse()], confirmedAt: _at(-100)));
      expect(steps(tester), [
        'Tạo · 13:00',
        'Xác nhận · 13:20',
        'Nhận phòng · 14:00',
        'Trả phòng · chưa',
      ]);
    });

    testWidgets('đã chuyển phòng: giờ nhận là lúc khách tới', (tester) async {
      await open(
        tester,
        _booking(
          [
            stay(
              'a2',
              _at(-30),
              _at(60),
              room: r102,
              status: StayStatus.checkedIn,
            ),
          ],
          vacated: [
            Stay(
              id: 'a1',
              type: standard,
              stayType: StayType.hour,
              startsAt: _at(-90),
              endsAt: _at(-30),
              status: StayStatus.checkedOut,
              checkedInAt: _at(-90),
              checkedOutAt: _at(-30),
            ),
          ],
        ),
      );
      expect(steps(tester), [
        'Tạo · 13:00',
        'Xác nhận · không rõ giờ',
        'Nhận phòng · 13:30',
        'Trả phòng · chưa',
      ]);
    });

    testWidgets('đơn huỷ: dừng ở huỷ, không ghi giờ huỷ', (tester) async {
      await open(
        tester,
        _booking(
          [stay('a1', _at(60), _at(180), status: StayStatus.cancelled)],
          status: BookingStatus.cancelled,
          confirmedAt: _at(-100),
        ),
      );
      expect(steps(tester), ['Tạo · 13:00', 'Xác nhận · 13:20', 'Đơn đã huỷ']);
    });

    testWidgets('không đến và đang giữ chỗ', (tester) async {
      await open(
        tester,
        _booking([
          stay('a1', _at(-60), _at(60), status: StayStatus.noShow),
        ], confirmedAt: _at(-100)),
      );
      expect(steps(tester).last, 'Đơn không đến');
      await tester.pumpWidget(const SizedBox());

      await open(
        tester,
        _booking([stay('a1', _at(60), _at(180))], status: BookingStatus.held),
      );
      expect(steps(tester), [
        'Tạo · 13:00',
        'Xác nhận · chưa',
        'Nhận phòng · chưa',
        'Trả phòng · chưa',
      ]);
    });

    testWidgets('nhiều phòng: đếm phòng', (tester) async {
      await open(
        tester,
        _booking([
          _inHouse(),
          stay('a2', _at(-60), _at(60)),
          stay('a3', _at(-60), _at(60), status: StayStatus.noShow),
        ], confirmedAt: _at(-100)),
      );
      expect(steps(tester).skip(2), [
        'Nhận phòng · 1/2 phòng',
        'Trả phòng · 0/2 phòng',
        '1 phòng không đến',
      ]);
    });
  });

  group('nút Giá và khoản thu', () {
    testWidgets('thấy ngay, bấm mở hộp khoản thu', (tester) async {
      await open(tester, _booking([_inHouse()]), payments: _Api());
      expect(_key('payments-a').hitTestable(), findsOneWidget);
      await tap(tester, _key('payments-a'));
      expect(find.byType(PaymentsPanel), findsOneWidget);
    });

    testWidgets('vai trò không được xem tiền: không có, cả trong menu', (
      tester,
    ) async {
      await open(
        tester,
        _booking([_inHouse()]),
        payments: _Api(),
        role: 'housekeeping',
      );
      await expectInMenu(tester, find.text('Giá và khoản thu'), findsNothing);
    });
  });

  group('trả phòng', () {
    Future<void> ask(WidgetTester tester) =>
        tap(tester, find.widgetWithText(FilledButton, 'Trả phòng'));

    testWidgets('hiện Giá, Đã thu, Còn lại; hoàn và thu thêm ghi riêng', (
      tester,
    ) async {
      await open(
        tester,
        _booking([_inHouse()]),
        payments: _Api(
          _payments(
            rows: [
              _paid(100000),
              _paid(-20000),
              _paid(50000, kind: 'extra'),
            ],
          ),
        ),
      );
      await ask(tester);
      expect(_money('Giá', '300.000 đ'), findsOneWidget);
      expect(_money('Đã thu', '80.000 đ'), findsOneWidget);
      expect(_money('Đã trừ hoàn/sửa bớt', '-20.000 đ'), findsOneWidget);
      expect(_money('Thu thêm (tính riêng)', '50.000 đ'), findsOneWidget);
      expect(_money('Còn lại', '220.000 đ'), findsOneWidget);
    });

    testWidgets('giá chưa biết: không có Còn lại', (tester) async {
      await open(
        tester,
        _booking([_inHouse()]),
        payments: _Api(_payments(total: null)),
      );
      await ask(tester);
      expect(_money('Giá', 'Chưa biết'), findsOneWidget);
      expect(_money('Giá thật (chưa trừ giảm)', '300.000 đ'), findsOneWidget);
      expect(_money('Đã thu', '0 đ'), findsOneWidget);
      expect(_key('checkout-remaining'), findsNothing);
    });

    testWidgets('đơn kênh thu hộ: số gốc, nhắc kiểm tra, không Còn lại', (
      tester,
    ) async {
      await open(
        tester,
        _booking([_inHouse()], channelCode: 'g2j'),
        payments: _Api(),
      );
      await ask(tester);
      expect(_money('Giá', '300.000 đ'), findsOneWidget);
      expect(find.textContaining('có thể đã trả qua kênh'), findsOneWidget);
      expect(_key('checkout-remaining'), findsNothing);
    });

    testWidgets('đang tải vẫn trả phòng được ngay', (tester) async {
      final payments = _Api()..gate = Completer<void>();
      final api = await open(
        tester,
        _booking([_inHouse()]),
        payments: payments,
      );
      await ask(tester);
      expect(_money('Giá', 'Đang tải…'), findsOneWidget);
      await tap(tester, _key('confirm'));
      expect(api.calls, ['checkOut a1']);
      payments.gate!.complete();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('tải lỗi: tải lại được, vẫn trả phòng được', (tester) async {
      final payments = _Api()
        ..failure = const ApiException('Mất mạng', statusCode: null);
      final api = await open(
        tester,
        _booking([_inHouse()]),
        payments: payments,
      );
      await ask(tester);
      expect(_money('Giá', 'Chưa tải được'), findsOneWidget);
      expect(_key('checkout-remaining'), findsNothing);
      payments.failure = null;
      await tap(tester, _key('checkout-money-reload'));
      expect(_money('Còn lại', '300.000 đ'), findsOneWidget);
      payments.failure = const ApiException('Mất mạng', statusCode: null);
      await tap(tester, _key('confirm'));
      expect(api.calls, ['checkOut a1']);
    });

    testWidgets('không quyền xem tiền: không gọi, không hiện', (tester) async {
      final payments = _Api();
      final api = await open(
        tester,
        _booking([_inHouse()]),
        payments: payments,
        role: 'housekeeping',
      );
      await ask(tester);
      expect(find.byType(MoneyRow), findsNothing);
      expect(_key('checkout-collect'), findsNothing);
      await tap(tester, _key('confirm'));
      expect(payments.loads, 0);
      expect(api.calls, ['checkOut a1']);
    });

    testWidgets('Thu tiền: mở khoản thu, ghi xong về lại thấy số mới', (
      tester,
    ) async {
      final payments = _Api();
      final api = await open(
        tester,
        _booking([_inHouse()]),
        payments: payments,
      );
      await ask(tester);
      await tap(tester, _key('checkout-collect'));
      expect(find.byType(PaymentsPanel), findsOneWidget);
      expect(payments.records, isEmpty);

      await tap(tester, find.text('Ghi khoản thu'));
      final field = tester.widget<TextField>(_key('payment-amount'));
      expect(field.controller!.text, isEmpty); // Không điền sẵn.
      await tap(tester, _key('fill-remaining'));
      expect(field.controller!.text, '300000');
      expect(payments.records, isEmpty); // Bấm gợi ý chỉ điền, không gửi.
      await tap(tester, find.text('Lưu'));
      expect(payments.records, ['booking cash 300000']);

      await tap(tester, find.text('Đóng'));
      expect(_money('Đã thu', '300.000 đ'), findsOneWidget);
      expect(_money('Còn lại', '0 đ'), findsOneWidget);
      expect(api.calls, isEmpty); // Thu tiền không tự trả phòng.
    });

    testWidgets('bấm hai lần chỉ gửi một, hộp chi tiết còn mở', (tester) async {
      final value = _booking([_inHouse()]);
      final server = _SlowCheckOut([value]);
      await open(tester, value, server: server, payments: _Api());
      await ask(tester);
      await tester.tap(_key('confirm'));
      await tester.tap(_key('confirm'), warnIfMissed: false);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(_key('booking-summary'), findsOneWidget);
      await tester.tap(
        find.widgetWithText(FilledButton, 'Trả phòng'),
        warnIfMissed: false,
      );
      await tester.pump(const Duration(milliseconds: 500));
      expect(_key('confirm'), findsNothing);
      server.gate.complete();
      await tester.pumpAndSettle();
      expect(server.sent, 1);
    });

    testWidgets('màn 320, chữ 1,3: không tràn', (tester) async {
      await open(
        tester,
        _booking([_inHouse(), _inHouse('a2', r102)], quoted: 987654321),
        payments: _Api(
          _payments(
            total: 987654321,
            rows: [
              _paid(987654),
              _paid(-1000),
              _paid(5000, kind: 'extra'),
            ],
          ),
        ),
        size: const Size(320, 640),
        scale: 1.3,
      );
      expect(tester.takeException(), isNull);
      await tap(tester, find.widgetWithText(FilledButton, 'Trả phòng').first);
      expect(_key('checkout-remaining'), findsOneWidget);
      expect(find.textContaining('của cả đơn'), findsOneWidget);
      await tap(tester, _key('checkout-collect'));
      await tap(tester, find.text('Ghi khoản thu'));
      expect(_key('fill-remaining'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('gợi ý còn lại: quầy khác vừa thu thì lấy số mới', (
    tester,
  ) async {
    final payments = _Api();
    await open(tester, _booking([_inHouse()]), payments: payments);
    await tap(tester, _key('payments-a'));
    payments.data = _payments(rows: [_paid(200000)]);
    await tap(tester, find.text('Ghi khoản thu'));
    expect(find.text('Còn lại 100.000 đ'), findsOneWidget);
  });

  testWidgets('tải lại hỏng: không mở form với số cũ', (tester) async {
    final payments = _Api();
    await open(tester, _booking([_inHouse()]), payments: payments);
    await tap(tester, _key('payments-a'));
    payments.failure = const ApiException('Mất mạng');
    await tap(tester, find.text('Ghi khoản thu'));
    expect(_key('payment-amount'), findsNothing);
    expect(find.textContaining('Chưa tải được danh sách'), findsOneWidget);
  });

  testWidgets('gợi ý còn lại: không có cho khoản thu thêm', (tester) async {
    await open(tester, _booking([_inHouse()]), payments: _Api());
    await tap(tester, _key('payments-a'));
    await tap(tester, find.text('Ghi khoản thu'));
    expect(find.text('Còn lại 300.000 đ'), findsOneWidget);
    await tap(tester, find.text('Thu thêm'));
    expect(_key('fill-remaining'), findsNothing);
  });

  group('remainingToCollect', () {
    test(
      'chuyển khoản trước khi nhận phòng: có thể chưa duyệt, không tính',
      () {
        final value = _booking([_inHouse()]);
        BookingPayments banking(int minutes) => _payments(
          rows: [_paid(100000, method: 'banking', at: _at(minutes))],
        );
        final before = remainingToCollect(value, banking(-90));
        expect(before.vnd, isNull);
        expect(before.why, contains('có thể chưa duyệt'));
        expect(remainingToCollect(value, banking(-30)).vnd, 200000);

        // "Khách đã ở xong": giờ nhận là giờ đặt, không phải giờ quầy bấm.
        final completed = _booking([
          stay('a1', _at(-60), _at(-10), status: StayStatus.checkedOut),
        ]);
        expect(remainingToCollect(completed, banking(-30)).vnd, isNull);
      },
    );

    test('thu quá giá, đơn huỷ, có phòng không đến: không tính', () {
      final over = _payments(rows: [_paid(400000)]);
      expect(remainingToCollect(_booking([_inHouse()]), over).vnd, isNull);
      expect(
        remainingToCollect(
          _booking([_inHouse()], status: BookingStatus.cancelled),
          _payments(),
        ).vnd,
        isNull,
      );
      expect(
        remainingToCollect(
          _booking([
            _inHouse(),
            stay('a2', _at(-60), _at(60), status: StayStatus.noShow),
          ]),
          _payments(),
        ).vnd,
        isNull,
      );
    });
  });
}
