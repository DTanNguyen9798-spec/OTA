import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:partner_app/data/api_client.dart';
import 'package:partner_app/data/front_desk_store.dart';
import 'package:partner_app/data/models.dart';
import 'package:partner_app/data/payments_api.dart';
import 'package:partner_app/ui/booking_detail.dart';

import 'fake_api.dart';
import 'menu_helpers.dart';

/// Chỉ để mục "Giá và khoản thu" hiện trong menu; không test nào gọi vào.
class _FakePayments extends Fake implements PaymentsApi {}

void main() {
  final now = DateTime.utc(2026, 12, 12, 15);
  late FakeApi api;
  DateTime at(int minutes) => now.add(Duration(minutes: minutes));
  Finder key(String value) => find.byKey(ValueKey(value));

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await revealInMenu(tester, finder);
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  /// Mở chi tiết đơn [id] của [fake].
  Future<void> open(
    WidgetTester tester,
    List<Booking> bookings, {
    PaymentsApi? payments,
    String id = 'a',
    String? role,
    DateTime Function()? clock,
  }) async {
    tester.view
      ..physicalSize = const Size(800, 1400)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    api = FakeApi(bookings: bookings);
    final store = FrontDeskStore(
      api,
      clock: clock ?? () => now,
      role: role == null ? null : () => role,
      payments: payments,
    );
    addTearDown(store.dispose);
    await store.refresh();
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            key: const ValueKey('open'),
            onPressed: () => showBookingDetail(context, store, id),
            child: const Text('mở'),
          ),
        ),
      ),
    );
    await tester.tap(key('open'));
    await tester.pumpAndSettle();
  }

  Stay inHouse({int from = -60, int to = 30, Room room = r101}) =>
      stay('a1', at(from), at(to), room: room, status: StayStatus.checkedIn);

  testWidgets('huỷ đơn: hỏi lại, đồng ý mới gửi', (tester) async {
    await open(tester, [
      booking('a', [stay('a1', at(60), at(180))]),
    ]);

    await tap(tester, find.text('Huỷ đơn'));
    expect(find.text('Huỷ đơn MA-a?'), findsOneWidget);
    await tap(tester, find.text('Quay lại'));
    expect(api.calls, isEmpty);

    await tap(tester, find.text('Huỷ đơn'));
    await tap(tester, key('confirm'));
    expect(api.calls, ['cancel a']);
  });

  testWidgets('huỷ đơn kênh: hỏi ai huỷ rồi gửi kèm', (tester) async {
    await open(tester, [
      booking('a', [stay('a1', at(60), at(180))], channelCode: 'g2j'),
    ]);
    await tap(tester, find.text('Huỷ đơn'));
    await tap(tester, find.text('Quay lại'));
    expect(api.calls, isEmpty);
    await tap(tester, find.text('Huỷ đơn'));
    await tap(tester, key('cancelled-by-hotel'));
    expect(api.calls, ['cancel a hotel']);
  });

  testWidgets('huỷ đơn không đến của kỳ đã qua: hỏi lại', (tester) async {
    await open(tester, [
      booking('a', [
        stay('a1', at(-180), at(-60), status: StayStatus.noShow),
      ], channelCode: 'g2j'),
    ]);
    api.endedPeriodMessage = 'Đơn thuộc kỳ đã qua';
    await tap(tester, find.text('Huỷ đơn'));
    await tap(tester, key('cancelled-by-hotel'));
    await tap(tester, key('confirm'));
    expect(api.calls, ['cancel a hotel', 'cancel a hotel ended']);
  });

  testWidgets('huỷ đơn app Khách: không hỏi ai huỷ', (tester) async {
    await open(tester, [
      booking('a', [stay('a1', at(60), at(180))], channelCode: 'direct'),
    ]);
    await tap(tester, find.text('Huỷ đơn'));
    await tap(tester, key('confirm'));
    expect(api.calls, ['cancel a']);
  });

  group('sửa bên huỷ', () {
    Booking cancelled({DateTime? confirmedAt, CancelledBy? by}) => Booking(
      id: 'a',
      code: 'MA-a',
      channel: 'G2J',
      channelCode: 'g2j',
      createdAt: at(0),
      status: BookingStatus.cancelled,
      confirmedAt: confirmedAt,
      cancelledBy: by,
      stays: [stay('a1', at(30), at(90), status: StayStatus.cancelled)],
    );

    testWidgets('kỳ đã qua thì hỏi lại rồi gửi kèm xác nhận', (tester) async {
      await open(tester, [
        cancelled(confirmedAt: at(0), by: CancelledBy.guest),
      ], role: 'receptionist');
      expect(find.text('Đã huỷ (khách huỷ)'), findsOneWidget);
      api.endedPeriodMessage = 'Đơn thuộc kỳ đã qua';
      await tap(tester, key('edit-cancelled-by'));
      await tap(tester, key('cancelled-by-hotel'));
      await tap(tester, key('confirm'));
      expect(api.calls, ['cancelled-by a hotel', 'cancelled-by a hotel ended']);
    });

    testWidgets('chọn lại đúng bên cũ thì không gửi', (tester) async {
      await open(tester, [
        cancelled(confirmedAt: at(0), by: CancelledBy.guest),
      ], role: 'owner');
      await tap(tester, key('edit-cancelled-by'));
      await tap(tester, key('cancelled-by-guest'));
      expect(api.calls, isEmpty);
    });

    testWidgets('kế toán, đơn chưa từng xác nhận: không có nút', (
      tester,
    ) async {
      await open(tester, [cancelled(confirmedAt: at(0))], role: 'accountant');
      await expectInMenu(tester, key('edit-cancelled-by'), findsNothing);
      await tap(tester, find.byTooltip('Đóng'));
      await open(tester, [cancelled()], role: 'owner');
      await expectInMenu(tester, key('edit-cancelled-by'), findsNothing);
    });
  });

  testWidgets('đã nhận phòng thì không huỷ đơn được', (tester) async {
    await open(tester, [
      booking('a', [inHouse()]),
    ]);
    expect(find.text('Huỷ đơn'), findsNothing);
    expect(find.text('Trả phòng'), findsOneWidget);
  });

  testWidgets('đơn huỷ: ẩn mã check-in cũ và các nút thao tác', (tester) async {
    await open(tester, [
      booking(
        'a',
        [stay('a1', at(60), at(180), status: StayStatus.cancelled)],
        status: BookingStatus.cancelled,
        checkinCode: '123456',
      ),
    ]);

    expect(find.textContaining('Mã check-in'), findsNothing);
    expect(find.text('Huỷ đơn'), findsNothing);
    expect(find.text('Check-in'), findsNothing);
    expect(find.text('Đã huỷ'), findsWidgets);
  });

  testWidgets('đơn giữ chỗ: hiện mã kênh nhập vào, bỏ khoảng trắng thừa', (
    tester,
  ) async {
    await open(tester, [
      booking('a', [stay('a1', at(30), at(90))], status: BookingStatus.held),
    ]);
    expect(find.text('Đang giữ chỗ, chờ xác nhận'), findsOneWidget);

    await tap(tester, find.text('Xác nhận đơn'));
    await tester.enterText(key('external-code'), '  G2J-9 ');
    await tap(tester, key('confirm'));

    expect(api.calls, ['confirm a G2J-9']);
  });

  for (final (name, opener, field) in [
    ('xác nhận đơn', 'Xác nhận đơn', 'external-code'),
    ('sửa giờ', 'amend-a1', 'amend-reason'),
    ('khách đã ở xong', 'stayed-a1', 'stayed-reason'),
  ]) {
    testWidgets('điện thoại ngang mở bàn phím: hộp $name không tràn', (
      tester,
    ) async {
      await open(tester, [
        switch (field) {
          'external-code' => booking('a', [
            stay('a1', at(30), at(90)),
          ], status: BookingStatus.held),
          'amend-reason' => booking('a', [
            stay(
              'a1',
              at(-60),
              at(30),
              room: r101,
              status: StayStatus.checkedIn,
            ),
          ]),
          _ => booking('a', [
            stay('a1', at(-180), at(-60)),
          ], channelCode: 'g2j'),
        },
      ], role: 'owner');
      await tap(
        tester,
        field == 'external-code' ? find.text(opener) : key(opener),
      );
      tester.view
        ..physicalSize = const Size(740, 360)
        ..devicePixelRatio = 1
        ..viewInsets = const FakeViewPadding(bottom: 200);
      addTearDown(tester.view.reset);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(key(field));
      await tester.enterText(key(field), 'G2J-1');
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(key(field).hitTestable(), findsOneWidget);
    });
  }

  testWidgets('kênh có mã đơn (theo máy chủ): hỏi mã, ghi tên kênh', (
    tester,
  ) async {
    await open(tester, [
      booking(
        'a',
        [stay('a1', at(30), at(90))],
        status: BookingStatus.held,
        channel: 'G2J',
        channelCode: 'g2j',
      ),
    ]);
    await tap(tester, find.text('Xác nhận đơn'));
    expect(find.text('Mã đơn kênh G2J cấp'), findsOneWidget);
    await tester.enterText(key('external-code'), 'G2J-1');
    await tap(tester, key('confirm'));
    expect(api.calls, ['confirm a G2J-1']);
  });

  testWidgets('kênh không cấp mã: không hỏi mã, chỉ xác nhận', (tester) async {
    await open(tester, [
      booking(
        'a',
        [stay('a1', at(30), at(90))],
        status: BookingStatus.held,
        channelCode: 'zalo',
      ),
    ]);
    await tap(tester, find.text('Xác nhận đơn'));
    expect(key('external-code'), findsNothing);
    expect(find.text('Kênh Zalo không cấp mã đơn.'), findsOneWidget);
    await tap(tester, key('confirm'));
    expect(api.calls, ['confirm a null']);
  });

  testWidgets(
    'kênh đã tắt hoặc chưa tải được danh sách kênh: vẫn xác nhận được, có ô mã',
    (tester) async {
      await open(tester, [
        booking(
          'a',
          [stay('a1', at(30), at(90))],
          status: BookingStatus.held,
          channel: 'KYNP',
          channelCode: 'kynp',
        ),
      ]);
      await tap(tester, find.text('Xác nhận đơn'));
      expect(find.text('Chỉ nhập nếu kênh có cấp mã đơn'), findsOneWidget);
      await tap(tester, key('confirm'));
      expect(api.calls, ['confirm a null']);
    },
  );

  testWidgets('đơn đã xác nhận quên mã: bổ sung mã, hỏi lại trước khi lưu', (
    tester,
  ) async {
    await open(tester, [
      booking(
        'a',
        [stay('a1', at(30), at(90))],
        channel: 'G2J',
        channelCode: 'g2j',
      ),
    ]);
    expect(find.text('Bổ sung mã'), findsOneWidget);
    // Ô trống thì nút tắt.
    await tap(tester, find.text('Bổ sung mã'));
    expect(api.calls, isEmpty);

    await tester.enterText(key('add-external-code'), '  G2J-5 ');
    await tester.pump();
    await tap(tester, find.text('Bổ sung mã'));
    expect(find.text('Lưu mã G2J-5?'), findsOneWidget);
    await tap(tester, find.text('Quay lại'));
    expect(api.calls, isEmpty);

    await tap(tester, find.text('Bổ sung mã'));
    await tap(tester, key('confirm'));
    expect(api.calls, ['external-code a G2J-5']);
    expect(find.text('Mã của kênh: G2J-5'), findsOneWidget);
    expect(key('add-external-code'), findsNothing);
  });

  testWidgets(
    'không hiện ô bổ sung mã: đơn đang giữ, đã huỷ, kênh không cấp mã, kênh chưa rõ',
    (tester) async {
      for (final (status, code) in [
        (BookingStatus.held, 'g2j'),
        (BookingStatus.cancelled, 'g2j'),
        (BookingStatus.confirmed, 'zalo'),
        (BookingStatus.confirmed, 'kynp'),
      ]) {
        await open(tester, [
          booking(
            'a',
            [stay('a1', at(30), at(90))],
            status: status,
            channelCode: code,
          ),
        ]);
        expect(key('add-external-code'), findsNothing, reason: '$status $code');
        await tap(tester, find.byTooltip('Đóng'));
      }
    },
  );

  testWidgets(
    'lễ tân đánh dấu rồi bỏ đánh dấu không hoàn tiền, hỏi lại trước',
    (tester) async {
      await open(tester, [
        booking(
          'a',
          [stay('a1', at(30), at(90))],
          channel: 'G2J',
          channelCode: 'g2j',
        ),
      ], role: 'receptionist');
      expect(key('non-refundable'), findsNothing);

      await tap(tester, find.text('Đánh dấu không hoàn tiền'));
      expect(find.text('Đơn MA-a không hoàn tiền?'), findsOneWidget);
      await tap(tester, find.text('Quay lại'));
      expect(api.calls, isEmpty);

      await tap(tester, find.text('Đánh dấu không hoàn tiền'));
      await tap(tester, key('confirm'));
      expect(api.calls, ['non-refundable a true']);
      expect(key('non-refundable'), findsOneWidget);

      await tap(tester, find.text('Bỏ đánh dấu không hoàn tiền'));
      await tap(tester, key('confirm'));
      expect(api.calls.last, 'non-refundable a false');
      expect(key('non-refundable'), findsNothing);
      await expectInMenu(
        tester,
        find.text('Đánh dấu không hoàn tiền'),
        findsOneWidget,
      );
    },
  );

  testWidgets('lễ tân đánh dấu được; kỳ đối soát đã qua thì cảnh báo trước', (
    tester,
  ) async {
    await open(tester, [
      booking('a', [stay('a1', at(30), at(90))], channelCode: 'g2j'),
    ], role: 'receptionist');
    api.endedPeriodMessage = 'Đơn thuộc kỳ đối soát 01/01–15/01/2026 đã qua.';
    await tap(tester, find.text('Đánh dấu không hoàn tiền'));
    await tap(tester, key('confirm'));
    expect(find.text('Kỳ đối soát đã qua'), findsOneWidget);
    expect(find.textContaining('01/01–15/01/2026'), findsOneWidget);
    await tap(tester, find.text('Quay lại'));
    expect(api.calls, ['non-refundable a true']);
    expect(key('non-refundable'), findsNothing);

    await tap(tester, find.text('Đánh dấu không hoàn tiền'));
    await tap(tester, key('confirm'));
    await tap(tester, key('confirm'));
    expect(api.calls.last, 'non-refundable a true ended');
    expect(key('non-refundable'), findsOneWidget);
  });

  testWidgets(
    'kênh nhắn tin theo cờ máy chủ gửi; máy chủ cũ không gửi thì theo mã Zalo, Facebook',
    (tester) async {
      const paysHotel =
          'Không hoàn tiền: đã thu tiền thì huỷ hay không đến vẫn tính doanh thu';
      const debt = 'Không hoàn tiền: huỷ hay không đến vẫn tính công nợ';
      final cases = <(String, bool?, String)>[
        ('tiktok', true, paysHotel),
        ('zalo', null, paysHotel),
        ('facebook', null, paysHotel),
        ('zalo', false, debt),
        ('tiktok', null, debt),
        ('g2j', false, debt),
      ];
      for (final (code, flag, text) in cases) {
        await open(tester, [
          Booking(
            id: 'a',
            code: 'MA-a',
            channel: code,
            channelCode: code,
            channelIsMessaging: flag,
            createdAt: at(0),
            nonRefundable: true,
            confirmedAt: at(-60),
            stays: [stay('a1', at(30), at(90))],
          ),
        ], role: 'owner');
        expect(find.text(text), findsOneWidget, reason: '$code $flag');
        await tap(tester, find.byTooltip('Đóng'));
      }
    },
  );

  testWidgets('đánh dấu đơn kênh nhắn tin mới: hỏi theo luật kênh nhắn tin', (
    tester,
  ) async {
    await open(tester, [
      booking(
        'a',
        [stay('a1', at(30), at(90))],
        channel: 'TikTok',
        channelCode: 'tiktok',
        channelIsMessaging: true,
      ),
    ], role: 'owner');
    await tap(tester, find.text('Đánh dấu không hoàn tiền'));
    expect(
      find.textContaining('Đơn TikTok đã thu tiền thì khách huỷ'),
      findsOneWidget,
    );
    await tap(tester, key('confirm'));
    expect(
      find.text(
        'Không hoàn tiền: đã thu tiền thì huỷ hay không đến vẫn tính doanh thu',
      ),
      findsOneWidget,
    );
  });

  testWidgets('đơn đã huỷ sau khi xác nhận vẫn đánh dấu được', (tester) async {
    await open(tester, [
      Booking(
        id: 'a',
        code: 'MA-a',
        channel: 'G2J',
        channelCode: 'g2j',
        createdAt: at(0),
        status: BookingStatus.cancelled,
        confirmedAt: at(-60),
        stays: [stay('a1', at(30), at(90), status: StayStatus.cancelled)],
      ),
    ], role: 'owner');
    await tap(tester, find.text('Đánh dấu không hoàn tiền'));
    await tap(tester, key('confirm'));
    expect(api.calls, ['non-refundable a true']);
  });

  testWidgets(
    'không hiện nút không hoàn tiền: kế toán, chưa rõ vai trò, đơn giữ chỗ, '
    'đơn huỷ chưa từng xác nhận, app Khách, khách tại quầy',
    (tester) async {
      final cases = <(String?, BookingStatus, String, DateTime?)>[
        ('accountant', BookingStatus.confirmed, 'g2j', null),
        (null, BookingStatus.confirmed, 'g2j', null),
        ('owner', BookingStatus.held, 'g2j', null),
        ('owner', BookingStatus.cancelled, 'g2j', null),
        ('owner', BookingStatus.confirmed, 'direct', null),
        ('owner', BookingStatus.confirmed, 'walk_in', null),
      ];
      for (final (role, status, code, confirmedAt) in cases) {
        await open(tester, [
          Booking(
            id: 'a',
            code: 'MA-a',
            channel: code,
            channelCode: code,
            createdAt: at(0),
            status: status,
            confirmedAt: confirmedAt,
            stays: [stay('a1', at(30), at(90))],
          ),
        ], role: role);
        await expectInMenu(tester, key('toggle-non-refundable'), findsNothing);
        await tap(tester, find.byTooltip('Đóng'));
      }
    },
  );

  testWidgets('hiện mã của kênh và mã check-in', (tester) async {
    await open(tester, [
      Booking(
        id: 'a',
        code: 'MA-a',
        channel: 'G2J',
        createdAt: at(0),
        stays: [stay('a1', at(30), at(90))],
        externalCode: 'G2J-77',
        checkinCode: '012345',
      ),
    ]);

    expect(find.text('MA-a · G2J'), findsOneWidget);
    expect(find.text('Mã của kênh: G2J-77'), findsOneWidget);
    expect(find.text('Mã check-in: 012345'), findsOneWidget);
    // Đơn không qua app Khách: không có giá đã báo.
    expect(find.textContaining('Giá đã báo'), findsNothing);
  });

  testWidgets('đơn app Khách: hiện giá đã báo khách', (tester) async {
    await open(tester, [
      Booking(
        id: 'a',
        code: 'MA-a',
        channel: 'App',
        createdAt: at(0),
        stays: [stay('a1', at(30), at(90))],
        checkinCode: '012345',
        quotedPriceVnd: 130000,
      ),
    ]);

    expect(find.text('Giá đã báo khách'), findsOneWidget);
    expect(find.text('130.000 đ'), findsOneWidget);
  });

  testWidgets('khách trễ: hiện thời gian trễ, bấm Không đến sau khi xác nhận', (
    tester,
  ) async {
    await open(tester, [
      booking('a', [stay('a1', at(-30), at(90))]),
    ]);
    expect(find.text('Trễ 30 phút'), findsOneWidget);

    await tap(tester, find.text('Không đến'));
    expect(find.text('Khách không đến?'), findsOneWidget);
    expect(api.calls, isEmpty);
    await tap(tester, key('confirm'));
    expect(api.calls, ['noShow a1']);
  });

  testWidgets('khách chưa tới giờ: chưa có nút Không đến', (tester) async {
    await open(tester, [
      booking('a', [stay('a1', at(30), at(90))]),
    ]);
    expect(find.text('Chưa đến'), findsOneWidget);
    await expectInMenu(tester, find.text('Không đến'), findsNothing);
    await expectInMenu(tester, find.text('Xếp phòng'), findsOneWidget);
  });

  testWidgets('thêm giờ: chốt giờ ra mới rồi gửi đúng giờ đó', (tester) async {
    await open(tester, [
      booking('a', [inHouse(to: 30)]),
    ]);
    expect(find.text('Đang ở, vào lúc 14:00'), findsOneWidget);

    await tap(tester, find.text('Thêm giờ'));
    expect(find.text('Thêm 1 giờ cho phòng 101?'), findsOneWidget);
    expect(find.text('Giờ ra mới: 16:30.'), findsOneWidget);
    await tap(tester, key('confirm'));

    expect(api.calls, [
      'extend a1 ${DateTime.utc(2026, 12, 12, 16, 30).toIso8601String()}',
    ]);
  });

  testWidgets('quá giờ: báo đỏ và thêm đủ số giờ để vượt bây giờ', (
    tester,
  ) async {
    await open(tester, [
      booking('a', [inHouse(from: -180, to: -90)]),
    ]);
    expect(find.text('Quá giờ 1 giờ 30'), findsOneWidget);

    await tap(tester, find.text('Thêm giờ'));
    expect(find.text('Thêm 2 giờ cho phòng 101?'), findsOneWidget);
    expect(find.text('Giờ ra mới: 15:30.'), findsOneWidget);
  });

  testWidgets('chuyển phòng: chọn phòng trống rồi gửi', (tester) async {
    await open(tester, [
      booking('a', [inHouse()]),
    ]);

    await tap(tester, find.text('Chuyển phòng'));
    expect(find.text('Chuyển sang phòng nào?'), findsOneWidget);
    await tap(tester, key('pick-202'));
    await tap(tester, key('pick-room'));

    expect(api.calls, ['move a1 r202']);
  });

  group('quá giờ thì chưa chuyển phòng được', () {
    final move = key('move-a1');
    bool enabled(WidgetTester tester) =>
        tester.widget<PopupMenuItem<String>>(move).enabled;

    testWidgets('lượt theo giờ: gợi ý thêm giờ hoặc sửa giờ', (tester) async {
      await open(tester, [
        booking('a', [inHouse(from: -180, to: -1)]),
      ]);

      await revealInMenu(tester, move);
      expect(enabled(tester), isFalse);
      expect(
        find.text(
          'Muốn chuyển phòng thì bấm "Thêm giờ" hoặc "Sửa giờ" '
          'để dời giờ ra trước.',
        ),
        findsOneWidget,
      );
      await tester.tap(move, warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(find.text('Chuyển sang phòng nào?'), findsNothing);
      expect(api.calls, isEmpty);
    });

    testWidgets('lượt qua đêm: chỉ gợi ý sửa giờ', (tester) async {
      await open(tester, [
        booking('a', [
          Stay(
            id: 'a1',
            type: standard,
            stayType: StayType.night,
            startsAt: at(-720),
            endsAt: at(-1),
            roomId: r101.id,
            roomCode: r101.code,
            status: StayStatus.checkedIn,
            checkedInAt: at(-720),
          ),
        ]),
      ]);

      await expectInMenu(tester, find.text('Thêm giờ'), findsNothing);
      await revealInMenu(tester, move);
      expect(enabled(tester), isFalse);
      expect(
        find.text('Muốn chuyển phòng thì bấm "Sửa giờ" để dời giờ ra trước.'),
        findsOneWidget,
      );
    });

    testWidgets('hộp mở trước giờ ra, quá giờ mới bấm: báo cách làm', (
      tester,
    ) async {
      var time = now;
      await open(tester, [
        booking('a', [inHouse(to: 1)]),
      ], clock: () => time);
      // Đồng hồ chạy qua giờ ra khi menu đang mở, mục còn bấm được.
      await revealInMenu(tester, move);
      time = at(2);
      expect(enabled(tester), isTrue);

      await tap(tester, move);

      expect(find.text('Chưa thực hiện được'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.textContaining('Muốn chuyển phòng thì bấm'),
        ),
        findsOneWidget,
      );
      expect(find.text('Chuyển sang phòng nào?'), findsNothing);
      expect(api.calls, isEmpty);
    });

    testWidgets('đúng giờ ra thì chưa quá giờ, không gợi ý', (tester) async {
      await open(tester, [
        booking('a', [inHouse(to: 0)]),
      ]);

      await revealInMenu(tester, move);
      expect(enabled(tester), isTrue);
      expect(key('move-overdue-a1'), findsNothing);
    });
  });

  testWidgets('xếp phòng cho lượt chưa có phòng', (tester) async {
    await open(tester, [
      booking('a', [stay('a1', at(60), at(180))]),
    ]);
    expect(find.text('Standard · chưa xếp phòng'), findsOneWidget);

    await tap(tester, find.text('Xếp phòng'));
    await tap(tester, key('pick-102'));
    await tap(tester, key('pick-room'));

    expect(api.calls, ['assign a1 r102']);
  });

  testWidgets('đã xếp phòng thì nút ghi Đổi phòng', (tester) async {
    await open(tester, [
      booking('a', [stay('a1', at(60), at(180), room: r102)]),
    ]);
    expect(find.text('Phòng 102 · đặt hạng Standard'), findsOneWidget);
    await expectInMenu(tester, find.text('Đổi phòng'), findsOneWidget);
  });

  testWidgets('đơn nhiều phòng: mỗi lượt một khối riêng', (tester) async {
    await open(tester, [
      booking('a', [
        stay('a1', at(60), at(180), room: r102),
        stay('a2', at(60), at(180), room: r202),
      ]),
    ]);
    expect(find.text('Phòng 102 · đặt hạng Standard'), findsOneWidget);
    expect(find.text('Phòng 202 · đặt hạng Standard'), findsOneWidget);
    expect(find.text('Chưa đến'), findsNWidgets(2));
  });

  testWidgets('trả phòng lỗi: hiện lời báo của máy chủ', (tester) async {
    await open(tester, [
      booking('a', [inHouse()]),
    ]);
    api.actionFailure = const ApiException('Phòng đã trả rồi', statusCode: 409);

    await tap(tester, find.text('Trả phòng'));
    expect(find.text('Trả phòng 101?'), findsOneWidget);
    await tap(tester, key('confirm'));

    expect(find.text('Chưa thực hiện được'), findsOneWidget);
    expect(find.text('Phòng đã trả rồi'), findsOneWidget);
  });

  testWidgets('đơn không còn ở danh sách lẫn máy chủ: báo và đóng được', (
    tester,
  ) async {
    await open(tester, [
      booking('a', [stay('a1', at(60), at(180))]),
    ], id: 'khong-co');
    expect(find.text('Không tìm thấy đơn này trên máy chủ.'), findsOneWidget);

    await tap(tester, find.text('Đóng'));
    expect(find.text('Không tìm thấy đơn này trên máy chủ.'), findsNothing);
  });

  group('sửa giờ lượt đã chốt', () {
    FilledButton saveButton(WidgetTester tester) =>
        tester.widget<FilledButton>(key('amend-save'));

    /// Đổi ngày ra sang 13/12 qua bộ chọn ngày.
    Future<void> endOn13th(WidgetTester tester) async {
      await tap(tester, key('amend-end-date'));
      await tap(tester, find.text('13'));
      await tap(tester, find.text('OK'));
    }

    testWidgets('chỉ hiện cho lượt đã chốt', (tester) async {
      for (final (status, shown) in [
        (StayStatus.reserved, false),
        (StayStatus.cancelled, false),
        (StayStatus.checkedIn, true),
        (StayStatus.checkedOut, true),
        (StayStatus.noShow, true),
      ]) {
        await open(tester, [
          booking('a', [
            stay('a1', at(-60), at(30), room: r101, status: status),
          ]),
        ]);
        await expectInMenu(
          tester,
          key('amend-a1'),
          shown ? findsOneWidget : findsNothing,
        );
        await tap(tester, find.byTooltip('Đóng'));
      }
    });

    testWidgets('phải đổi giờ và ghi lý do mới lưu được; gửi giờ ra mới', (
      tester,
    ) async {
      await open(tester, [
        booking('a', [inHouse()]),
      ]);
      await tap(tester, key('amend-a1'));
      expect(find.text('Sửa giờ phòng 101'), findsOneWidget);
      expect(saveButton(tester).onPressed, isNull);

      await endOn13th(tester);
      expect(find.text('13/12/2026'), findsOneWidget);
      expect(saveButton(tester).onPressed, isNull);

      await tester.enterText(key('amend-reason'), '  Khách ở thêm đêm ');
      await tester.pump();
      await tap(tester, key('amend-save'));

      expect(api.calls, [
        'amend a1 Khách ở thêm đêm null '
            '${DateTime.utc(2026, 12, 13, 15, 30).toIso8601String()}',
      ]);
      expect(key('amend-save'), findsNothing);
    });

    testWidgets('máy chủ từ chối: báo trong hộp, giữ lý do, sửa lại được', (
      tester,
    ) async {
      await open(tester, [
        booking('a', [inHouse()]),
      ]);
      api.actionFailure = const ApiException(
        'Phòng đã có khách khác trong giờ này',
        statusCode: 409,
      );
      await tap(tester, key('amend-a1'));
      await endOn13th(tester);
      await tester.enterText(key('amend-reason'), 'Ở thêm');
      await tester.pump();
      await tap(tester, key('amend-save'));

      expect(find.text('Phòng đã có khách khác trong giờ này'), findsOneWidget);
      expect(find.text('Ở thêm'), findsOneWidget);
      expect(saveButton(tester).onPressed, isNotNull);

      api.actionFailure = null;
      await tap(tester, key('amend-save'));
      expect(api.calls, hasLength(2));
      expect(key('amend-save'), findsNothing);
    });

    testWidgets('kỳ đối soát đã qua: hỏi lại, đồng ý mới ghi', (tester) async {
      await open(tester, [
        booking('a', [inHouse()]),
      ]);
      api.endedPeriodMessage = 'Đơn thuộc kỳ đối soát 01/01–15/01/2026 đã qua.';
      await tap(tester, key('amend-a1'));
      await endOn13th(tester);
      await tester.enterText(key('amend-reason'), 'Ở thêm');
      await tester.pump();
      await tap(tester, key('amend-save'));
      expect(find.text('Kỳ đối soát đã qua'), findsOneWidget);
      await tap(tester, find.text('Quay lại'));
      expect(api.calls, hasLength(1));
      expect(saveButton(tester).onPressed, isNotNull);

      await tap(tester, key('amend-save'));
      await tap(tester, key('confirm'));
      expect(api.calls.last, endsWith(' ended'));
      expect(key('amend-save'), findsNothing);
    });

    testWidgets('mất mạng: báo chưa rõ, khoá Lưu, đóng ra thấy giờ đang có', (
      tester,
    ) async {
      await open(tester, [
        booking('a', [inHouse()]),
      ]);
      api
        ..actionFailure = const ApiException('Không kết nối được')
        ..failAfterWrite = true;
      await tap(tester, key('amend-a1'));
      await endOn13th(tester);
      await tester.enterText(key('amend-reason'), 'Ở thêm');
      await tester.pump();
      await tap(tester, key('amend-save'));

      expect(find.textContaining('Chưa rõ thao tác'), findsOneWidget);
      expect(saveButton(tester).onPressed, isNull);
      expect(api.calls, hasLength(1));

      await tap(tester, find.text('Đóng').last);
      expect(key('amend-save'), findsNothing);
      // Máy chủ đã ghi: chi tiết đơn tải lại thấy giờ ra mới.
      expect(find.textContaining('15:30 13/12'), findsOneWidget);
    });
  });
  group('khách đã ở xong (câu 98)', () {
    FilledButton saveButton(WidgetTester tester) =>
        tester.widget<FilledButton>(key('stayed-save'));

    Booking missed({StayStatus status = StayStatus.reserved, Room? room}) =>
        booking('a', [
          stay('a1', at(-180), at(-60), status: status, room: room),
        ], channelCode: 'g2j');

    testWidgets('chỉ chủ, quản lý thấy, và chỉ khi giờ ra đã qua', (
      tester,
    ) async {
      for (final (role, b, shown) in [
        ('owner', missed(), true),
        ('manager', missed(), true),
        ('receptionist', missed(), false),
        (null, missed(), false),
        ('owner', missed(status: StayStatus.noShow), false),
        (
          'owner',
          booking('a', [stay('a1', at(-30), at(60))], channelCode: 'g2j'),
          false,
        ),
        (
          'owner',
          booking('a', [
            stay('a1', at(-180), at(-60)),
          ], status: BookingStatus.cancelled),
          false,
        ),
      ]) {
        await open(tester, [b], role: role);
        expect(key('stayed-a1'), shown ? findsOneWidget : findsNothing);
        await tap(tester, find.byTooltip('Đóng'));
      }
    });

    testWidgets('chọn phòng và ghi lý do mới gửi; giờ theo đơn', (
      tester,
    ) async {
      await open(tester, [missed()], role: 'manager');
      await tap(tester, key('stayed-a1'));
      expect(find.text('Khách đã ở xong?'), findsOneWidget);
      expect(saveButton(tester).onPressed, isNull);
      await tap(tester, key('stayed-room-102'));
      expect(saveButton(tester).onPressed, isNull);
      await tester.enterText(key('stayed-reason'), '  Quầy quên nhận phòng ');
      await tester.pump();
      expect(find.text('Ghi đã ở phòng 102'), findsOneWidget);
      await tap(tester, key('stayed-save'));
      expect(api.calls, ['stayed a1 r102 Quầy quên nhận phòng']);
      expect(key('stayed-save'), findsNothing);
      // Tải lại: lượt đã trả phòng, nút không còn.
      expect(key('stayed-a1'), findsNothing);
    });

    testWidgets('chốt xong đơn rời danh sách: đơn vẫn mở để ghi thu', (
      tester,
    ) async {
      await open(
        tester,
        [missed(room: r102)],
        role: 'owner',
        payments: _FakePayments(),
      );
      final code = api.bookingList.single.code;
      await tap(tester, key('stayed-a1'));
      await tester.enterText(key('stayed-reason'), 'Quên nhận');
      await tester.pump();
      // Đơn ra quá 24 giờ: máy chủ vẫn có nhưng danh sách không trả nữa.
      api.oldBookings['a'] = booking('a', [
        stay(
          'a1',
          at(-2000),
          at(-1900),
          room: r102,
          status: StayStatus.checkedOut,
        ),
      ]);
      api.bookingList.clear();
      await tap(tester, key('stayed-save'));
      expect(key('stayed-save'), findsNothing);
      expect(key('stayed-a1'), findsNothing);
      expect(find.textContaining(code), findsWidgets);
      expect(find.textContaining('Đã trả'), findsWidgets);
      await revealInMenu(tester, key('payments-a'));
      expect(key('payments-a'), findsOneWidget);
    });

    testWidgets('kỳ đối soát đã qua: hỏi lại rồi gửi kèm xác nhận', (
      tester,
    ) async {
      await open(tester, [missed(room: r102)], role: 'owner');
      api.endedPeriodMessage = 'Đơn thuộc kỳ đối soát đã qua';
      await tap(tester, key('stayed-a1'));
      // Phòng đã xếp được chọn sẵn.
      expect(find.text('Ghi đã ở phòng 102'), findsOneWidget);
      await tester.enterText(key('stayed-reason'), 'Nhập bù');
      await tester.pump();
      await tap(tester, key('stayed-save'));
      expect(find.text('Kỳ đối soát đã qua'), findsOneWidget);
      await tap(tester, key('confirm'));
      expect(api.calls, [
        'stayed a1 r102 Nhập bù',
        'stayed a1 r102 Nhập bù ended',
      ]);
    });

    testWidgets('lỗi máy chủ hiện trong hộp, giữ lý do đã gõ', (tester) async {
      await open(tester, [missed()], role: 'owner');
      api.actionFailure = const ApiException(
        'Phòng này có khách khác ở trong giờ của đơn, hãy chọn phòng khác',
        statusCode: 409,
      );
      await tap(tester, key('stayed-a1'));
      await tap(tester, key('stayed-room-202'));
      await tester.enterText(key('stayed-reason'), 'Quên nhận');
      await tester.pump();
      await tap(tester, key('stayed-save'));
      expect(key('stayed-error'), findsOneWidget);
      expect(find.text('Quên nhận'), findsOneWidget);
    });

    testWidgets('không gợi ý phòng có khách khác ở trùng giờ, kể cả ra muộn', (
      tester,
    ) async {
      // Khách ở 202 hẹn ra trước giờ vào của đơn nhưng trả phòng muộn hơn.
      final late = Stay(
        id: 'b1',
        type: standard,
        stayType: StayType.hour,
        startsAt: at(-300),
        endsAt: at(-200),
        roomId: r202.id,
        roomCode: r202.code,
        status: StayStatus.checkedOut,
        checkedInAt: at(-300),
        checkedOutAt: at(-150),
      );
      await open(tester, [
        missed(),
        booking('b', [late]),
        booking('c', [
          stay(
            'c1',
            at(-100),
            at(-80),
            room: r102,
            status: StayStatus.checkedOut,
          ),
        ]),
      ], role: 'owner');
      await tap(tester, key('stayed-a1'));
      expect(key('stayed-room-102'), findsNothing);
      expect(key('stayed-room-202'), findsNothing);
      expect(key('stayed-room-101'), findsOneWidget);
      expect(find.text('Khác hạng đã đặt'), findsOneWidget);
    });
  });
}
