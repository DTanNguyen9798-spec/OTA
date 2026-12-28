import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:partner_app/data/front_desk_store.dart';
import 'package:partner_app/data/models.dart';
import 'package:partner_app/ui/booking_list.dart';

import 'fake_api.dart';

void main() {
  final now = DateTime.utc(2026, 12, 12, 15);
  DateTime at(int minutes) => now.add(Duration(minutes: minutes));

  Future<void> open(WidgetTester tester, List<Booking> bookings) async {
    tester.view
      ..physicalSize = const Size(800, 1400)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = FrontDeskStore(FakeApi(bookings: bookings), clock: () => now);
    addTearDown(store.dispose);
    await store.refresh();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: BookingList(store: store)),
      ),
    );
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  final arriving = booking('den', [stay('d1', at(60), at(180))]);
  final staying = booking('o', [
    stay('o1', at(-60), at(60), room: r101, status: StayStatus.checkedIn),
  ], nickname: 'Gió');
  final done = booking('xong', [
    stay('x1', at(-300), at(-200), status: StayStatus.checkedOut),
  ]);

  test('BookingFilter.of: đơn nhiều phòng nằm ở nhóm còn việc', () {
    expect(
      BookingFilter.of(
        booking('m', [
          stay('1', at(0), at(60), status: StayStatus.checkedIn),
          stay('2', at(0), at(60)),
        ]),
        now,
      ),
      BookingFilter.arriving,
    );
    expect(
      BookingFilter.of(
        booking('m', [
          stay('1', at(0), at(60), status: StayStatus.checkedIn),
          stay('2', at(0), at(60), status: StayStatus.checkedOut),
        ]),
        now,
      ),
      BookingFilter.inHouse,
    );
    expect(
      BookingFilter.of(
        booking('m', [stay('1', at(0), at(60), status: StayStatus.noShow)]),
        now,
      ),
      BookingFilter.done,
    );
  });

  test('BookingFilter.of: hết giờ mà chưa nhận hoặc chưa trả là Chưa chốt', () {
    BookingFilter of(List<Stay> stays) =>
        BookingFilter.of(booking('m', stays), now);

    for (final status in [StayStatus.reserved, StayStatus.checkedIn]) {
      expect(
        of([stay('1', at(-120), at(-1), status: status)]),
        BookingFilter.unsettled,
      );
    }
    // Đúng giờ ra thì chưa quá giờ, cùng cách tính với sơ đồ phòng.
    expect(of([stay('1', at(-60), now)]), BookingFilter.arriving);
    // Tới trễ nhưng còn trong giờ.
    expect(of([stay('1', at(-5), at(60))]), BookingFilter.arriving);
    // Lượt đã chốt thì hết giờ cũng không tính.
    for (final status in [
      StayStatus.checkedOut,
      StayStatus.cancelled,
      StayStatus.noShow,
    ]) {
      expect(
        of([stay('1', at(-120), at(-1), status: status)]),
        BookingFilter.done,
      );
    }
    // Đơn nhiều phòng: một lượt quá giờ là đủ.
    expect(
      of([stay('1', at(-120), at(-1)), stay('2', at(60), at(120))]),
      BookingFilter.unsettled,
    );
  });

  test('describeTypes và describeRooms gom theo hạng', () {
    final multi = booking('m', [
      stay('1', at(0), at(60), room: r102),
      stay('2', at(0), at(60), room: r202),
      Stay(
        id: '3',
        type: deluxe,
        stayType: StayType.hour,
        startsAt: at(0),
        endsAt: at(60),
      ),
    ]);
    expect(describeTypes(multi), '2 Standard, 1 Deluxe');
    expect(describeRooms(multi), '2 Standard, 1 Deluxe · phòng 102, 202');
    expect(
      describeRooms(booking('n', [stay('1', at(0), at(60))])),
      '1 Standard · chưa xếp phòng',
    );
  });

  testWidgets('chip đếm số đơn, mặc định chỉ hiện nhóm Sắp đến', (
    tester,
  ) async {
    await open(tester, [arriving, staying, done]);

    expect(find.text('Sắp đến (1)'), findsOneWidget);
    expect(find.text('Đang ở (1)'), findsOneWidget);
    expect(find.text('Đã xong (1)'), findsOneWidget);
    expect(find.textContaining('MA-den'), findsOneWidget);
    expect(find.textContaining('MA-o'), findsNothing);
    expect(find.textContaining('MA-xong'), findsNothing);
  });

  testWidgets('nhóm Chưa chốt đếm và hiện đơn quá giờ', (tester) async {
    final missed = booking('tre', [stay('t1', at(-120), at(-60))]);
    final overstay = booking('lo', [
      stay('l1', at(-180), at(-10), room: r101, status: StayStatus.checkedIn),
    ]);
    await open(tester, [arriving, staying, missed, overstay]);

    expect(find.text('Sắp đến (1)'), findsOneWidget);
    expect(find.text('Đang ở (1)'), findsOneWidget);
    expect(find.textContaining('MA-tre'), findsNothing);

    await tap(tester, find.text('Chưa chốt (2)'));
    expect(find.textContaining('MA-tre'), findsOneWidget);
    expect(find.textContaining('MA-lo'), findsOneWidget);
    expect(find.textContaining('MA-den'), findsNothing);
  });

  testWidgets('đổi nhóm thì danh sách đổi theo', (tester) async {
    await open(tester, [arriving, staying, done]);

    await tap(tester, find.text('Đang ở (1)'));
    expect(find.text('Gió · MA-o'), findsOneWidget);
    expect(find.textContaining('MA-den'), findsNothing);
    expect(find.text('14:00 – 16:00\n1 Standard · phòng 101'), findsOneWidget);

    await tap(tester, find.text('Đã xong (1)'));
    expect(find.textContaining('MA-xong'), findsOneWidget);
  });

  testWidgets('nhóm rỗng hiện câu riêng của nhóm', (tester) async {
    await open(tester, [arriving]);

    await tap(tester, find.text('Chưa chốt (0)'));
    expect(find.text('Không có đơn quá giờ chưa chốt'), findsOneWidget);
    await tap(tester, find.text('Đang ở (0)'));
    expect(find.text('Không có khách đang ở'), findsOneWidget);
    await tap(tester, find.text('Đã xong (0)'));
    expect(find.text('Chưa có đơn nào hoàn tất'), findsOneWidget);
  });

  testWidgets('sắp theo giờ đến sớm nhất', (tester) async {
    await open(tester, [
      booking('muon', [stay('m1', at(120), at(240))]),
      booking('som', [stay('s1', at(10), at(70))]),
    ]);

    final early = tester.getTopLeft(find.textContaining('MA-som')).dy;
    final late = tester.getTopLeft(find.textContaining('MA-muon')).dy;
    expect(early, lessThan(late));
  });

  testWidgets('tìm kiếm quét mọi nhóm, ẩn chip, không phân biệt hoa thường', (
    tester,
  ) async {
    await open(tester, [arriving, staying, done]);

    await tester.enterText(find.byType(TextField), 'GIÓ');
    await tester.pumpAndSettle();

    expect(find.text('Gió · MA-o'), findsOneWidget);
    expect(find.textContaining('MA-den'), findsNothing);
    expect(find.text('Sắp đến (1)'), findsNothing);
  });

  testWidgets('tìm theo mã kênh', (tester) async {
    await open(tester, [
      Booking(
        id: 'k',
        code: 'MA-k',
        channel: 'G2J',
        createdAt: at(0),
        stays: [stay('k1', at(30), at(90))],
        externalCode: 'G2J-555',
      ),
      arriving,
    ]);
    await tester.enterText(find.byType(TextField), 'g2j-555');
    await tester.pumpAndSettle();

    expect(find.textContaining('MA-k'), findsOneWidget);
    expect(find.textContaining('MA-den'), findsNothing);
  });

  testWidgets('không có kết quả: báo kèm từ khoá đã cắt khoảng trắng', (
    tester,
  ) async {
    await open(tester, [arriving]);
    await tester.enterText(find.byType(TextField), '  zzz ');
    await tester.pumpAndSettle();

    expect(find.text('Không tìm thấy đơn "zzz"'), findsOneWidget);
  });

  testWidgets('nhãn bên phải theo trạng thái đơn', (tester) async {
    await open(tester, [
      booking('g', [stay('g1', at(30), at(90))], status: BookingStatus.held),
      booking('h', [
        stay('h1', at(40), at(90), status: StayStatus.cancelled),
      ], status: BookingStatus.cancelled),
      booking('e', [stay('e1', at(50), at(90))], status: BookingStatus.expired),
      booking('m', [stay('m1', at(60), at(90))], waitingSince: at(-1)),
      arriving,
    ]);
    await tester.enterText(find.byType(TextField), 'MA-');
    await tester.pumpAndSettle();

    expect(find.text('Chờ xác nhận'), findsOneWidget);
    expect(find.text('Đã huỷ'), findsOneWidget);
    expect(find.text('Hết hạn'), findsOneWidget);
    expect(find.text('Đơn mới'), findsOneWidget);
    // Dòng nào cũng có mũi tên, để cột giá thẳng hàng.
    expect(find.byIcon(Icons.chevron_right), findsNWidgets(5));
  });

  test('đơn chờ nhận đã quá giờ đứng sau đơn còn hạn', () async {
    final store = FrontDeskStore(
      FakeApi(
        bookings: [
          booking('cu', [
            stay('c1', at(-300), at(-200)),
          ], waitingSince: at(-500)),
          booking('moi', [stay('m1', at(60), at(90))], waitingSince: at(-1)),
          booking('huy', [
            stay('h1', at(-300), at(-200)),
            stay('h2', at(60), at(90), status: StayStatus.cancelled),
          ], waitingSince: at(-400)),
          booking('dang', [stay('n1', at(-30), at(30))], waitingSince: at(-10)),
        ],
      ),
      clock: () => now,
    );
    addTearDown(store.dispose);
    await store.refresh();

    expect(store.newBookings.map((b) => b.id), ['dang', 'moi', 'cu', 'huy']);
  });

  testWidgets('chạm vào dòng mở chi tiết đơn', (tester) async {
    await open(tester, [arriving]);
    await tap(tester, find.textContaining('MA-den'));

    expect(find.text('MA-den · Zalo'), findsOneWidget);
    expect(find.text('Khách ẩn danh'), findsOneWidget);
  });
}
