import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:partner_app/data/api_client.dart';
import 'package:partner_app/data/payments_api.dart';
import 'package:partner_app/ui/format.dart';
import 'package:partner_app/ui/payments_dialog.dart';

class _FakeApi implements PaymentsApi {
  final calls = <String>[];
  final requestIds = <String>[];

  /// Khác `null`: đơn thuộc kỳ đối soát đã qua, đòi xác nhận.
  String? endedPeriodMessage;

  void _checkPeriod(bool confirmed) {
    if (endedPeriodMessage case final message? when !confirmed) {
      throw ApiException(
        message,
        statusCode: 409,
        errorCode: 'settlement_period_ended',
      );
    }
  }

  ApiException? failRecord;

  /// Giữ lệnh ghi chưa xong tới khi test cho xong.
  Completer<void>? recordGate;
  ApiException? failList;
  int collected = 0;
  int listPrice = 500000;

  /// Giá người khác vừa ghi, máy chủ trả 409 cho lệnh dựa trên giá cũ.
  int? changedPrice;
  final expectedPrices = <int?>[];

  @override
  Future<BookingPayments> list(String bookingId) async {
    if (failList case final e?) throw e;
    return _list();
  }

  BookingPayments _list() => BookingPayments(
    price: BookingPrice(
      listPriceVnd: listPrice,
      hotelDiscountVnd: null,
      channelDiscountVnd: 0,
      guestTotalVnd: listPrice,
    ),
    payments: [
      if (collected > 0)
        PaymentRow(
          id: 'p1',
          kind: 'booking',
          method: 'cash',
          amountVnd: collected,
          correctsId: null,
          createdAt: DateTime.utc(2026, 12, 16),
        ),
    ],
    collectedBookingVnd: collected,
    collectedExtraVnd: 0,
  );

  @override
  Future<Object?> setPrice(
    String bookingId, {
    required int? listPriceVnd,
    required int? hotelDiscountVnd,
    required int? channelDiscountVnd,
    required BookingPrice expected,
    bool confirmEndedPeriod = false,
  }) async {
    expectedPrices.add(expected.listPriceVnd);
    if (changedPrice case final price? when expected.listPriceVnd != price) {
      listPrice = price;
      throw const ApiException(
        'Giá vừa được sửa từ nơi khác.',
        statusCode: 409,
        errorCode: 'price_changed',
      );
    }
    calls.add('price $listPriceVnd $hotelDiscountVnd $channelDiscountVnd');
    _checkPeriod(confirmEndedPeriod);
    return null;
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
    calls.add('record $kind $method $amountVnd');
    if (recordGate case final gate?) await gate.future;
    requestIds.add(requestId);
    _checkPeriod(confirmEndedPeriod);
    collected += amountVnd;
    if (failRecord case final e?) throw e;
    return null;
  }

  @override
  Future<Object?> correct(
    String bookingId, {
    required String requestId,
    required String correctsId,
    required String method,
    required int amountVnd,
    bool confirmEndedPeriod = false,
  }) async {
    calls.add('correct $correctsId $amountVnd');
    _checkPeriod(confirmEndedPeriod);
    return null;
  }
}

Future<void> _pump(
  WidgetTester tester,
  _FakeApi api,
  bool canRecord, {
  bool canEditLocked = false,
  bool cancelled = false,
  bool neverConfirmed = false,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: PaymentsPanel(
          api: api,
          bookingId: 'b1',
          canRecord: canRecord,
          canEditLockedPrice: canEditLocked,
          cancelled: cancelled,
          neverConfirmed: neverConfirmed,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

VoidCallback? _editPrice(WidgetTester tester) => tester
    .widget<OutlinedButton>(find.byKey(const ValueKey('edit-price')))
    .onPressed;

/// Mở như trong app (hộp thoại, chạm ngoài thì đóng).
Future<void> _open(WidgetTester tester, _FakeApi api) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => showPayments(
            context,
            api,
            'b1',
            canRecord: true,
            canEditLockedPrice: false,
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

/// Dòng [label] hiện đúng số [value].
void _expectMoney(String label, String value) => expect(
  find.byWidgetPredicate(
    (w) => w is MoneyRow && w.label == label && w.value == value,
  ),
  findsOneWidget,
);

void main() {
  test('quyền theo API: Kế toán chỉ xem', () {
    for (final r in ['owner', 'manager', 'receptionist']) {
      expect(canRecordPayments(r), isTrue);
      expect(canViewPayments(r), isTrue);
    }
    expect(canRecordPayments('accountant'), isFalse);
    expect(canViewPayments('accountant'), isTrue);
    expect(canViewPayments(null), isFalse);
    expect(canEditLockedPrice('owner'), isTrue);
    expect(canEditLockedPrice('manager'), isTrue);
    expect(canEditLockedPrice('receptionist'), isFalse);
    expect(canEditLockedPrice('accountant'), isFalse);
    expect(canEditLockedPrice(null), isFalse);
  });

  testWidgets('lễ tân: đơn đã có khoản thu thì khoá sửa giá, có giải thích', (
    tester,
  ) async {
    final api = _FakeApi()..collected = 100000;
    await _pump(tester, api, true);
    expect(_editPrice(tester), isNull);
    expect(find.text(priceLockedText), findsOneWidget);
    // Vẫn ghi thêm khoản thu được.
    final record = find.widgetWithText(FilledButton, 'Ghi khoản thu');
    expect(tester.widget<FilledButton>(record).onPressed, isNotNull);
  });

  testWidgets('lễ tân: đơn đã huỷ thì khoá sửa giá', (tester) async {
    await _pump(tester, _FakeApi(), true, cancelled: true);
    expect(_editPrice(tester), isNull);
    expect(find.text(priceLockedText), findsOneWidget);
  });

  testWidgets('đơn bị bỏ trước khi xác nhận: không có nút ghi', (tester) async {
    await _pump(
      tester,
      _FakeApi(),
      true,
      canEditLocked: true,
      cancelled: true,
      neverConfirmed: true,
    );
    expect(find.byKey(const ValueKey('edit-price')), findsNothing);
    expect(find.text('Ghi khoản thu'), findsNothing);
    expect(find.textContaining('bỏ trước khi xác nhận'), findsOneWidget);
  });

  testWidgets('lễ tân: ghi khoản đầu tiên xong thì nút sửa giá khoá', (
    tester,
  ) async {
    final api = _FakeApi();
    await _pump(tester, api, true);
    expect(_editPrice(tester), isNotNull);
    expect(find.text(priceLockedText), findsNothing);
    await tester.tap(find.text('Ghi khoản thu'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('payment-amount')),
      '50000',
    );
    await tester.tap(find.text('Lưu'));
    await tester.pumpAndSettle();
    expect(_editPrice(tester), isNull);
    expect(find.text(priceLockedText), findsOneWidget);
  });

  testWidgets('Chủ/Quản lý sửa giá đơn đã huỷ và đã có khoản thu', (
    tester,
  ) async {
    final api = _FakeApi()..collected = 100000;
    await _pump(tester, api, true, canEditLocked: true, cancelled: true);
    expect(_editPrice(tester), isNotNull);
    expect(find.text(priceLockedText), findsNothing);
    await tester.tap(find.byKey(const ValueKey('edit-price')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Lưu giá'));
    await tester.pumpAndSettle();
    expect(api.calls, ['price 500000 null 0']);
  });

  testWidgets('giá bị người khác sửa: tải lại, nhập lại theo giá mới', (
    tester,
  ) async {
    final api = _FakeApi()..changedPrice = 300000;
    await _pump(tester, api, true);
    Future<void> save() async {
      await tester.tap(find.byKey(const ValueKey('edit-price')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('price-hotel')),
        '10000',
      );
      await tester.tap(find.text('Lưu giá'));
      await tester.pumpAndSettle();
    }

    await save();
    expect(find.text('Giá vừa được sửa từ nơi khác.'), findsOneWidget);
    _expectMoney('Giá thật', '300.000 đ');
    expect(find.byKey(const ValueKey('resend-pending')), findsNothing);
    expect(api.calls, isEmpty);

    await save();
    expect(api.expectedPrices, [500000, 300000]);
    expect(api.calls, ['price 300000 10000 0']);
  });

  testWidgets('giá bị người khác sửa mà không tải lại được: khoá ghi', (
    tester,
  ) async {
    final api = _FakeApi()..changedPrice = 300000;
    await _pump(tester, api, true);
    api.failList = const ApiException('Mất mạng.');
    await tester.tap(find.byKey(const ValueKey('edit-price')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Lưu giá'));
    await tester.pumpAndSettle();
    expect(find.textContaining('CHƯA tải lại được'), findsOneWidget);
    expect(_editPrice(tester), isNull);
    expect(find.byKey(const ValueKey('reload')), findsOneWidget);
  });

  test('đọc số VND gõ tay', () {
    expect(parseVnd('500.000'), 500000);
    expect(parseVnd(' '), isNull);
    expect(parseVnd('1 500 000'), 1500000);
    expect(parseVnd('1,5'), -1);
    expect(parseVnd('1.5'), -1);
    expect(parseVnd('1.5000'), -1);
  });

  test('formatVnd đặt dấu nghìn đúng cho số âm', () {
    expect(formatVnd(-500000), '-500.000 đ');
    expect(formatVnd(-50000), '-50.000 đ');
    expect(formatVnd(-1000), '-1.000 đ');
    expect(formatVnd(1500000), '1.500.000 đ');
    expect(formatVnd(0), '0 đ');
  });

  testWidgets('Kế toán thấy giá, không có nút ghi', (tester) async {
    final api = _FakeApi()..collected = 100000;
    await _pump(tester, api, false);
    _expectMoney('Khách sạn giảm', 'Chưa biết');
    expect(find.text('Ghi khoản thu'), findsNothing);
    expect(find.text('Ghi giá thật'), findsNothing);
    expect(find.text('Hoàn/sửa'), findsNothing);
  });

  testWidgets('lễ tân ghi khoản thu và giá thật', (tester) async {
    final api = _FakeApi();
    await _pump(tester, api, true);
    // Giá ghi trước khoản thu: có khoản thu rồi thì lễ tân không sửa được giá.
    await tester.tap(find.text('Ghi giá thật'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('price-hotel')), '600000');
    await tester.tap(find.text('Lưu giá'));
    await tester.pumpAndSettle();
    expect(find.text('Tổng giảm không được lớn hơn giá thật'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('price-hotel')), '');
    await tester.tap(find.text('Lưu giá'));
    await tester.pumpAndSettle();
    expect(api.calls, ['price 500000 null 0']);

    await tester.tap(find.text('Ghi khoản thu'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('payment-amount')),
      '200.000',
    );
    await tester.tap(find.text('Lưu'));
    await tester.pumpAndSettle();
    expect(api.calls.last, 'record booking cash 200000');
    expect(find.text('Hoàn/sửa'), findsOneWidget);
  });

  testWidgets('kỳ đối soát đã qua: hỏi lại, đồng ý thì gửi cùng mã yêu cầu', (
    tester,
  ) async {
    final api = _FakeApi()
      ..endedPeriodMessage = 'Đơn thuộc kỳ đối soát 01/01–15/01/2026 đã qua.';
    await _pump(tester, api, true);
    Future<void> record() async {
      await tester.tap(find.text('Ghi khoản thu'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('payment-amount')),
        '50000',
      );
      await tester.tap(find.text('Lưu'));
      await tester.pumpAndSettle();
    }

    await record();
    expect(find.textContaining('01/01–15/01/2026'), findsOneWidget);
    await tester.tap(find.text('Quay lại'));
    await tester.pumpAndSettle();
    expect(api.collected, 0);

    await record();
    await tester.tap(find.byKey(const ValueKey('confirm')));
    await tester.pumpAndSettle();
    expect(api.collected, 50000);
    expect(api.requestIds, hasLength(3));
    expect(api.requestIds[1], api.requestIds[2]);

    // Mất mạng sau khi đã đồng ý: gửi lại không hỏi lần nữa.
    api.failRecord = const ApiException('Mất mạng.');
    await record();
    await tester.tap(find.byKey(const ValueKey('confirm')));
    await tester.pumpAndSettle();
    api.failRecord = null;
    await tester.tap(find.byKey(const ValueKey('resend-pending')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('confirm')), findsNothing);
    expect(api.requestIds.last, api.requestIds[api.requestIds.length - 2]);
  });

  testWidgets('lỗi không rõ kết quả: tải lại và báo kiểm tra', (tester) async {
    final api = _FakeApi()..failRecord = const ApiException('Mất mạng.');
    await _pump(tester, api, true);
    await tester.tap(find.text('Ghi khoản thu'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('payment-amount')),
      '50000',
    );
    await tester.tap(find.text('Lưu'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Chưa rõ máy chủ đã ghi hay chưa'),
      findsOneWidget,
    );
    // Máy chủ thực ra đã ghi: danh sách tải lại cho thấy khoản đó.
    expect(find.text('Đã thu tiền phòng'), findsOneWidget);
    expect(find.text('Hoàn/sửa'), findsOneWidget);
  });

  testWidgets('lệnh treo: gửi lại cùng requestId, khoá ghi mới', (
    tester,
  ) async {
    final api = _FakeApi()..failRecord = const ApiException('Mất mạng.');
    await _pump(tester, api, true);
    await tester.tap(find.text('Ghi khoản thu'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('payment-amount')),
      '50000',
    );
    await tester.tap(find.text('Lưu'));
    await tester.pumpAndSettle();
    final record = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Ghi khoản thu'),
    );
    expect(record.onPressed, isNull);
    api.failRecord = null;
    await tester.tap(find.byKey(const ValueKey('resend-pending')));
    await tester.pumpAndSettle();
    expect(api.requestIds, hasLength(2));
    expect(api.requestIds[0], api.requestIds[1]);
    expect(find.byKey(const ValueKey('resend-pending')), findsNothing);
  });

  testWidgets('đang gửi thì không đóng được; lệnh treo thì hỏi lại mới đóng', (
    tester,
  ) async {
    final api = _FakeApi()..recordGate = Completer<void>();
    await _open(tester, api);
    await tester.tap(find.text('Ghi khoản thu'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('payment-amount')),
      '50000',
    );
    await tester.tap(find.text('Lưu'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, 'Đóng'))
          .onPressed,
      isNull,
    );
    // Chạm ra ngoài hộp.
    await tester.tapAt(const Offset(5, 5));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(PaymentsPanel), findsOneWidget);

    api.failRecord = const ApiException('Mất mạng.');
    api.recordGate!.complete();
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.textContaining('chưa rõ đã ghi hay chưa?'), findsOneWidget);
    await tester.tap(find.text('Quay lại'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('resend-pending')), findsOneWidget);

    await tester.tap(find.text('Đóng'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm')));
    await tester.pumpAndSettle();
    expect(find.byType(PaymentsPanel), findsNothing);
  });

  testWidgets('gửi lại lệnh treo bị giới hạn tần suất: lệnh vẫn treo', (
    tester,
  ) async {
    final api = _FakeApi()..failRecord = const ApiException('Mất mạng.');
    await _pump(tester, api, true);
    await tester.tap(find.text('Ghi khoản thu'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('payment-amount')),
      '50000',
    );
    await tester.tap(find.text('Lưu'));
    await tester.pumpAndSettle();
    api.failRecord = const ApiException('Thao tác quá nhanh', statusCode: 429);
    await tester.tap(find.byKey(const ValueKey('resend-pending')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Thao tác quá nhanh'), findsOneWidget);
    expect(find.byKey(const ValueKey('resend-pending')), findsOneWidget);
  });

  group('gửi lại lệnh treo', () {
    /// Ghi khoản thu 50.000 đ, mất phản hồi: còn lệnh treo.
    Future<_FakeApi> pending(
      WidgetTester tester, [
      ApiException error = const ApiException('Mất mạng.'),
    ]) async {
      final api = _FakeApi()..failRecord = error;
      await _pump(tester, api, true);
      await tester.tap(find.text('Ghi khoản thu'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('payment-amount')),
        '50000',
      );
      await tester.tap(find.text('Lưu'));
      await tester.pumpAndSettle();
      return api;
    }

    Future<void> resend(WidgetTester tester) async {
      await tester.tap(find.byKey(const ValueKey('resend-pending')));
      await tester.pumpAndSettle();
    }

    VoidCallback? record(WidgetTester tester) => tester
        .widget<FilledButton>(
          find.widgetWithText(FilledButton, 'Ghi khoản thu'),
        )
        .onPressed;

    for (final status in [429, 500, 503]) {
      testWidgets('nhận $status: giữ lệnh, cùng mã', (tester) async {
        final api = await pending(tester);
        api.failRecord = ApiException('Máy chủ bận', statusCode: status);
        await resend(tester);
        expect(find.textContaining('Máy chủ bận'), findsOneWidget);
        expect(find.textContaining('Vẫn chưa rõ'), findsOneWidget);
        expect(record(tester), isNull);
        api.failRecord = null;
        await resend(tester);
        expect(api.requestIds, hasLength(3));
        expect(api.requestIds.toSet(), hasLength(1));
        expect(find.byKey(const ValueKey('resend-pending')), findsNothing);
        expect(record(tester), isNotNull);
      });
    }

    for (final status in [500, 502, 503, 504]) {
      testWidgets('lần đầu nhận $status: giữ lệnh, gửi lại cùng mã', (
        tester,
      ) async {
        final api = await pending(
          tester,
          ApiException('Máy chủ đang lỗi', statusCode: status),
        );
        expect(
          find.textContaining('Chưa rõ máy chủ đã ghi hay chưa'),
          findsOneWidget,
        );
        expect(record(tester), isNull);
        api.failRecord = null;
        await resend(tester);
        expect(api.requestIds, hasLength(2));
        expect(api.requestIds.toSet(), hasLength(1));
        expect(find.byKey(const ValueKey('resend-pending')), findsNothing);
        expect(record(tester), isNotNull);
      });
    }

    testWidgets('lần đầu nhận 503 có mã lỗi: chắc chắn chưa ghi, bỏ lệnh', (
      tester,
    ) async {
      await pending(
        tester,
        const ApiException('Tạm ngưng', statusCode: 503, errorCode: 'ma_loi'),
      );
      expect(find.text('Tạm ngưng'), findsOneWidget);
      expect(find.byKey(const ValueKey('resend-pending')), findsNothing);
      expect(record(tester), isNotNull);
    });

    testWidgets('bị từ chối: tải lại được mới bỏ lệnh', (tester) async {
      final api = await pending(tester);
      api
        ..failRecord = const ApiException('Bị từ chối', statusCode: 409)
        ..failList = const ApiException('Mất mạng.');
      await resend(tester);
      expect(find.textContaining('CHƯA tải lại được'), findsOneWidget);
      expect(find.byKey(const ValueKey('resend-pending')), findsOneWidget);
      api.failList = null;
      await tester.tap(find.byKey(const ValueKey('reload')));
      await tester.pumpAndSettle();
      await resend(tester);
      expect(find.byKey(const ValueKey('resend-pending')), findsNothing);
      expect(
        find.textContaining('Lần gửi trước có thể đã ghi'),
        findsOneWidget,
      );
      expect(record(tester), isNotNull);
    });
  });

  testWidgets('không tải lại được: báo rõ và khoá ghi', (tester) async {
    final api = _FakeApi()..failRecord = const ApiException('Mất mạng.');
    await _pump(tester, api, true);
    api.failList = const ApiException('Mất mạng.');
    await tester.tap(find.text('Ghi khoản thu'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('payment-amount')),
      '50000',
    );
    await tester.tap(find.text('Lưu'));
    await tester.pumpAndSettle();
    expect(find.textContaining('CHƯA tải lại được'), findsOneWidget);
    expect(find.textContaining('Danh sách đã được tải lại'), findsNothing);
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('resend-pending')))
          .onPressed,
      isNull,
    );
    expect(find.byKey(const ValueKey('reload')), findsOneWidget);
  });

  testWidgets('bấm Lưu hai lần chỉ ghi một lần', (tester) async {
    final api = _FakeApi();
    await _pump(tester, api, true);
    await tester.tap(find.text('Ghi khoản thu'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('payment-amount')),
      '50000',
    );
    await tester.tap(find.text('Lưu'));
    await tester.tap(find.text('Lưu'), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(api.calls, ['record booking cash 50000']);
    expect(find.byType(PaymentsPanel), findsOneWidget);
  });
}
