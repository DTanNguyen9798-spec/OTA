import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:partner_app/data/api_client.dart';
import 'package:partner_app/data/front_desk_store.dart';
import 'package:partner_app/data/models.dart';
import 'package:partner_app/ui/booking_detail.dart';

import 'fake_api.dart';

void main() {
  final now = DateTime(2026, 12, 12, 15);
  late FakeApi api;
  DateTime at(int minutes) => now.add(Duration(minutes: minutes));
  Finder key(String value) => find.byKey(ValueKey(value));

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  /// Mở chi tiết đơn [id] của [fake].
  Future<void> open(
    WidgetTester tester,
    List<Booking> bookings, {
    String id = 'a',
  }) async {
    tester.view
      ..physicalSize = const Size(800, 1400)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    api = FakeApi(bookings: bookings);
    final store = FrontDeskStore(api, clock: () => now);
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

    expect(find.text('Giá đã báo khách: 130.000 đ'), findsOneWidget);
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
    expect(find.text('Không đến'), findsNothing);
    expect(find.text('Xếp phòng'), findsOneWidget);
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
      'extend a1 ${DateTime(2026, 12, 12, 16, 30).toIso8601String()}',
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
    expect(find.text('Đổi phòng'), findsOneWidget);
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

  testWidgets('đơn không còn trong danh sách: báo và đóng được', (
    tester,
  ) async {
    await open(tester, [
      booking('a', [stay('a1', at(60), at(180))]),
    ], id: 'khong-co');
    expect(find.text('Đơn này không còn trong danh sách.'), findsOneWidget);

    await tap(tester, find.text('Đóng'));
    expect(find.text('Đơn này không còn trong danh sách.'), findsNothing);
  });
}
