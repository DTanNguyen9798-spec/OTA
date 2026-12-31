import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:partner_app/data/front_desk_store.dart';
import 'package:partner_app/data/models.dart';
import 'package:partner_app/ui/booking_list.dart';
import 'package:partner_app/ui/format.dart';
import 'package:partner_app/ui/room_board.dart';
import 'package:partner_app/ui/room_timeline.dart';

import 'fake_api.dart';

void main() {
  final now = DateTime.utc(2026, 12, 12, 15);
  DateTime at(int minutes) => now.add(Duration(minutes: minutes));
  Finder key(String value) => find.byKey(ValueKey(value));

  Stay typed(String id, StayType type, DateTime from, DateTime to) =>
      Stay(id: id, type: standard, stayType: type, startsAt: from, endsAt: to);

  Booking priced(
    String id,
    List<Stay> stays, {
    String channel = 'Zalo',
    int? price,
    bool nonRefundable = false,
    BookingStatus status = BookingStatus.confirmed,
    DateTime? waitingSince,
    String? nickname,
  }) => Booking(
    id: id,
    code: 'MA-$id',
    channel: channel,
    createdAt: stays.first.startsAt,
    stays: stays,
    status: status,
    quotedPriceVnd: price,
    nonRefundable: nonRefundable,
    waitingSince: waitingSince,
    nickname: nickname,
  );

  Future<void> open(
    WidgetTester tester,
    Widget Function(FrontDeskStore) screen, {
    List<Room>? rooms,
    List<Booking>? bookings,
    Size size = const Size(800, 1400),
    double textScale = 1,
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = FrontDeskStore(
      FakeApi(rooms: rooms, bookings: bookings),
      clock: () => now,
    );
    addTearDown(store.dispose);
    await store.refresh();
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: Scaffold(body: screen(store)),
      ),
    );
  }

  Widget list(FrontDeskStore store) => BookingList(store: store);
  Widget board(FrontDeskStore store) => RoomBoard(store: store);
  Widget timeline(FrontDeskStore store) => RoomTimeline(store: store);

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  test('describeStayTypes: theo giờ, qua đêm, theo ngày', () {
    String of(StayType type, DateTime from, DateTime to) =>
        describeStayTypes(priced('a', [typed('1', type, from, to)]));

    expect(of(StayType.hour, at(0), at(120)), 'Theo giờ · 2 giờ');
    expect(of(StayType.night, at(420), at(1260)), 'Qua đêm');
    expect(
      of(
        StayType.day,
        DateTime.utc(2026, 12, 12, 14),
        DateTime.utc(2026, 12, 15, 12),
      ),
      'Theo ngày · 3 đêm',
    );
  });

  testWidgets('dòng đơn: loại, kênh, giá canh phải, không hoàn tiền', (
    tester,
  ) async {
    await open(
      tester,
      list,
      bookings: [
        priced(
          'a',
          [stay('a1', at(60), at(180))],
          channel: 'G2J',
          price: 250000,
          nonRefundable: true,
        ),
        priced('b', [stay('b1', at(90), at(150))]),
      ],
    );

    expect(find.text('Theo giờ · 2 giờ · G2J'), findsOneWidget);
    expect(find.text('250.000 đ'), findsOneWidget);
    expect(find.text('Không hoàn tiền'), findsOneWidget);
    expect(key('booking-price-b'), findsNothing);
    // Giá sát mép phải của phần chữ, cùng dòng với loại đặt.
    final price = tester.getRect(find.text('250.000 đ'));
    expect(
      price.center.dy,
      closeTo(tester.getCenter(find.text('Theo giờ · 2 giờ · G2J')).dy, 1),
    );
    expect(price.right, greaterThan(700));
  });

  List<Booking> mixed() => [
    priced('den', [stay('d1', at(60), at(180))], channel: 'G2J'),
    priced('mai', [typed('m1', StayType.night, at(1500), at(2000))]),
    priced('tra', [
      stay('t1', at(-1500), at(60), room: r101, status: StayStatus.checkedIn),
    ]),
    priced('huy', [
      stay('h1', at(30), at(90), status: StayStatus.cancelled),
    ], status: BookingStatus.cancelled),
  ];

  testWidgets('Đã huỷ tách khỏi Đã xong', (tester) async {
    await open(tester, list, bookings: mixed());

    expect(find.text('Đã xong (0)'), findsOneWidget);
    await tap(tester, find.text('Đã huỷ (1)'));
    expect(find.textContaining('MA-huy'), findsOneWidget);
  });

  testWidgets('đến hôm nay, trả hôm nay là lát cắt; bỏ thì về nhóm cũ', (
    tester,
  ) async {
    await open(tester, list, bookings: mixed());

    await tap(tester, find.text('Đến hôm nay (1)'));
    expect(find.textContaining('MA-den'), findsOneWidget);
    expect(find.textContaining('MA-mai'), findsNothing);
    expect(find.textContaining('MA-huy'), findsNothing);

    await tap(tester, find.text('Trả hôm nay (2)'));
    expect(find.textContaining('MA-tra'), findsOneWidget);
    expect(find.textContaining('MA-den'), findsOneWidget);

    await tap(tester, find.text('Trả hôm nay (2)'));
    expect(find.textContaining('MA-mai'), findsOneWidget);
    expect(find.textContaining('MA-tra'), findsNothing);
  });

  testWidgets('lọc loại, kênh: chip khớp số dòng, đơn mới vẫn đứng đầu', (
    tester,
  ) async {
    await open(
      tester,
      list,
      bookings: [
        ...mixed(),
        priced('moi', [stay('n1', at(120), at(180))], waitingSince: at(-1)),
      ],
    );
    await tap(tester, key('booking-filter-more'));
    // Chỉ kênh, loại có trong dữ liệu.
    expect(key('booking-channel-G2J'), findsOneWidget);
    expect(key('booking-type-day'), findsNothing);

    await tap(tester, key('booking-channel-G2J'));
    // Chip và tiêu đề mục dưới đơn mới.
    expect(find.text('Sắp đến (1)'), findsNWidgets(2));
    expect(find.textContaining('MA-mai'), findsNothing);
    expect(find.textContaining('MA-moi'), findsOneWidget);
    expect(key('booking-active-channel'), findsOneWidget);

    await tap(tester, key('booking-type-night'));
    expect(find.text('Sắp đến (0)'), findsNWidgets(2));
    expect(find.textContaining('MA-moi'), findsOneWidget);
    await tap(tester, key('booking-filter-clear'));
    expect(key('booking-active-channel'), findsNothing);
    expect(find.textContaining('MA-den'), findsOneWidget);
    expect(find.textContaining('MA-mai'), findsOneWidget);
  });

  testWidgets('danh sách rỗng do lọc thì có nút Bỏ lọc', (tester) async {
    await open(tester, list, bookings: [mixed()[1]]);

    await tap(tester, find.text('Đến hôm nay (0)'));
    expect(find.text('Hôm nay không có khách đến'), findsOneWidget);
    await tap(tester, key('booking-filter-clear'));
    expect(find.textContaining('MA-mai'), findsOneWidget);
  });

  testWidgets('tìm theo mã phòng', (tester) async {
    await open(tester, list, bookings: mixed());
    await tester.enterText(find.byType(TextField), '101');
    await tester.pumpAndSettle();

    expect(find.textContaining('MA-tra'), findsOneWidget);
    expect(find.textContaining('MA-den'), findsNothing);
  });

  List<Booking> inRooms() => [
    priced('o', [
      stay('o1', at(-30), at(90), room: r101, status: StayStatus.checkedIn),
    ], nickname: 'Khách thử có biệt danh rất là dài'),
    priced('tre', [stay('t1', at(-10), at(110), room: r102)]),
    priced('sau', [stay('s1', at(120), at(240), room: r202)], nickname: 'Mưa'),
  ];

  testWidgets('ô phòng đang ở, chờ khách hiện tên theo guestLabel', (
    tester,
  ) async {
    await open(tester, board, bookings: inRooms());

    String? name(String code) => key('room-guest-$code').evaluate().isEmpty
        ? null
        : tester.widget<Text>(key('room-guest-$code')).data;
    expect(name('101'), 'Khách thử có biệt danh rất là dài · Deluxe');
    expect(name('102'), 'Khách ẩn danh · Standard');
    // Phòng còn trống thì không lộ tên khách đặt sau.
    expect(name('202'), isNull);
  });

  testWidgets('dòng Đang trống ghi số chưa dọn', (tester) async {
    await open(
      tester,
      board,
      rooms: [
        r101,
        Room(
          id: 'r102',
          code: '102',
          type: standard,
          cleaning: RoomCleaning(stayId: 'x', vacatedAt: at(-30)),
        ),
        r202,
      ],
    );

    expect(find.text('Standard 2/2 (1 chưa dọn)'), findsOneWidget);
    expect(find.text('Deluxe 1/1'), findsOneWidget);
  });

  testWidgets('sơ đồ giờ: khách trễ màu hổ phách, đơn sau màu dịu, có chữ', (
    tester,
  ) async {
    await open(tester, timeline, bookings: inRooms());

    Color? color(String id) => tester
        .widget<Material>(
          find
              .ancestor(
                of: key('timeline-$id'),
                matching: find.byType(Material),
              )
              .first,
        )
        .color;
    final scheme = Theme.of(tester.element(key('timeline-s1'))).colorScheme;
    expect(color('s1'), scheme.secondaryContainer);
    expect(color('t1'), const Color(0xFFFFE3A3));
    expect(find.textContaining('Khách trễ'), findsOneWidget);
    expect(find.textContaining('Đã đặt'), findsOneWidget);
  });

  testWidgets('sơ đồ giờ: nhóm theo hạng, hôm nay có số trống', (tester) async {
    await open(tester, timeline, bookings: inRooms());

    expect(find.text('Deluxe · Trống 0/1'), findsOneWidget);
    expect(find.text('Standard · Trống 1/2'), findsOneWidget);
    final heading = tester.getRect(find.text('Standard · Trống 1/2'));
    final row = tester.getRect(key('timelineRow-102'));
    expect(heading.bottom, lessThanOrEqualTo(row.top));

    await tap(tester, key('timelineNext'));
    expect(find.text('Standard'), findsOneWidget);
    expect(find.textContaining('Trống'), findsNothing);
  });

  for (final (name, screen) in <(String, Widget Function(FrontDeskStore))>[
    ('danh sách đơn', list),
    ('sơ đồ phòng', board),
    ('sơ đồ giờ', timeline),
  ]) {
    testWidgets('$name: rộng 320, chữ 1,3 không tràn', (tester) async {
      await open(
        tester,
        screen,
        size: const Size(320, 640),
        textScale: 1.3,
        bookings: [
          ...inRooms(),
          priced(
            'gia',
            [typed('g1', StayType.day, at(30), at(5000))],
            channel: 'Kênh có tên khá là dài để thử',
            price: 12500000,
            nonRefundable: true,
          ),
        ],
      );
      expect(tester.takeException(), isNull);
      if (key('booking-filter-more').evaluate().isNotEmpty) {
        await tap(tester, key('booking-filter-more'));
        await tap(tester, key('booking-type-day'));
        expect(tester.takeException(), isNull);
      }
      if (key('room-filter-more').evaluate().isNotEmpty) {
        await tap(tester, key('room-filter-more'));
        await tap(tester, key('cell-compact'));
        expect(tester.takeException(), isNull);
      }
    });
  }
}
