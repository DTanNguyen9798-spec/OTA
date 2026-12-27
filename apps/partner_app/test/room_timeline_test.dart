import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:partner_app/data/api_client.dart';
import 'package:partner_app/data/front_desk_store.dart';
import 'package:partner_app/data/models.dart';
import 'package:partner_app/ui/room_timeline.dart';

import 'fake_api.dart';
import 'menu_helpers.dart';

void main() {
  final now = DateTime.utc(2026, 12, 12, 15);
  DateTime at(int hours) => now.add(Duration(hours: hours));
  Finder bar(String stayId) => find.byKey(ValueKey('timeline-$stayId'));

  Future<void> open(
    WidgetTester tester,
    List<Booking> bookings, {
    void Function(DateTime, String)? onNew,
    DateTime? clock,
  }) async {
    tester.view
      ..physicalSize = const Size(1600, 900)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = FrontDeskStore(
      FakeApi(bookings: bookings),
      clock: () => clock ?? now,
    );
    addTearDown(store.dispose);
    await store.refresh();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RoomTimeline(
            store: store,
            lockedRoomCodes: const {'202'},
            onNewChannelBooking: onNew,
          ),
        ),
      ),
    );
  }

  /// Chạm hàng phòng ở giữa khối bắt đầu lúc [hour] giờ (một giờ rộng 56).
  Future<void> tapAt(WidgetTester tester, String room, double hour) async {
    final row = find.byKey(ValueKey('timelineRow-$room'));
    await tester.tapAt(tester.getTopLeft(row) + Offset(hour * 56 + 14, 10));
    await tester.pumpAndSettle();
  }

  testWidgets('chạm ô trống: bây giờ là vãng lai, sau này là đơn kênh', (
    tester,
  ) async {
    final asked = <(DateTime, String)>[];
    await open(tester, [
      booking('a', [stay('a1', at(2), at(4), room: r101)]),
    ], onNew: (start, code) => asked.add((start, code)));
    expect(find.byKey(const ValueKey('timelineLocked-202')), findsOneWidget);
    expect(find.byKey(const ValueKey('timelineLocked-101')), findsNothing);

    // Khối đã qua: không làm gì.
    await tapAt(tester, '101', 13);
    expect(asked, isEmpty);
    expect(find.byKey(const ValueKey('walk-in')), findsNothing);

    await tapAt(tester, '101', 20.5);
    expect(asked.single, (DateTime.utc(2026, 12, 12, 20, 30), r101.type.code));

    await tapAt(tester, '101', 15);
    expect(find.byKey(const ValueKey('walk-in')), findsOneWidget);
    expect(find.textContaining('Khách vãng lai · 101'), findsOneWidget);
  });

  testWidgets('trình đọc màn hình: hàng phòng có tên, không phải nút', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await open(tester, const []);
    expect(
      tester.getSemantics(find.bySemanticsLabel('Phòng 101, hàng giờ')),
      isSemantics(label: 'Phòng 101, hàng giờ', hasTapAction: false),
    );
    semantics.dispose();
  });

  testWidgets('vẽ lượt ở theo giờ, kể cả đơn chưa xếp phòng', (tester) async {
    await open(tester, [
      booking('a', [
        stay('a1', at(-1), at(2), room: r101, status: StayStatus.checkedIn),
      ]),
      booking('b', [stay('b1', at(1), at(3))], status: BookingStatus.held),
      booking('c', [
        stay('c1', at(1), at(3), room: r102, status: StayStatus.cancelled),
      ]),
    ]);

    expect(bar('a1'), findsOneWidget);
    expect(bar('b1'), findsOneWidget);
    expect(bar('c1'), findsNothing);
    expect(find.text('Chưa xếp'), findsOneWidget);
    expect(find.byIcon(Icons.lock), findsOneWidget);
    // Một giờ rộng 56: lượt 3 giờ dài gấp rưỡi lượt 2 giờ.
    expect(tester.getSize(bar('a1')).width, 168);
    expect(tester.getSize(bar('b1')).width, 112);
  });

  testWidgets('khách quá giờ kéo thanh tới bây giờ', (tester) async {
    await open(tester, [
      booking('a', [
        stay('a1', at(-3), at(-1), room: r101, status: StayStatus.checkedIn),
      ]),
    ]);

    expect(tester.getSize(bar('a1')).width, 168);
    expect(find.textContaining('Quá giờ'), findsOneWidget);
  });

  testWidgets('khách chuyển phòng: phòng cũ vẫn hiện đoạn đã ở', (
    tester,
  ) async {
    await open(tester, [
      Booking(
        id: 'a',
        code: 'MA-a',
        channel: 'direct',
        createdAt: at(-3),
        status: BookingStatus.confirmed,
        stays: [
          stay('moi', at(-1), at(2), room: r102, status: StayStatus.checkedIn),
        ],
        vacated: [
          Stay(
            id: 'cu',
            type: standard,
            stayType: StayType.hour,
            startsAt: at(-3),
            endsAt: at(2),
            roomId: r101.id,
            roomCode: r101.code,
            status: StayStatus.checkedOut,
            checkedInAt: at(-3),
            checkedOutAt: at(-1),
          ),
        ],
      ),
    ]);

    expect(bar('moi'), findsOneWidget);
    expect(bar('cu'), findsOneWidget);
    expect(tester.getSize(bar('cu')).width, 112);
    expect(
      tester.getTopLeft(bar('cu')).dy,
      isNot(tester.getTopLeft(bar('moi')).dy),
    );
    expect(find.textContaining('Đã chuyển phòng'), findsOneWidget);
    expect(find.textContaining('12:00 – 14:00'), findsOneWidget);
    expect(find.textContaining('Đã trả'), findsNothing);
  });

  testWidgets('đến sớm rồi chuyển phòng trước giờ hẹn: nhãn không ngược giờ', (
    tester,
  ) async {
    await open(tester, [
      Booking(
        id: 'a',
        code: 'MA-a',
        channel: 'direct',
        createdAt: at(-3),
        status: BookingStatus.confirmed,
        stays: [
          stay('moi', at(-1), at(2), room: r102, status: StayStatus.checkedIn),
        ],
        vacated: [
          Stay(
            id: 'cu',
            type: standard,
            stayType: StayType.hour,
            startsAt: at(0),
            endsAt: at(2),
            roomId: r101.id,
            roomCode: r101.code,
            status: StayStatus.checkedOut,
            checkedInAt: at(-3),
            checkedOutAt: at(-1),
          ),
        ],
      ),
    ]);

    expect(find.textContaining('12:00 – 14:00'), findsOneWidget);
  });

  testWidgets('phòng vừa trống giữa khối hiện tại thì nhận được vãng lai', (
    tester,
  ) async {
    final left = now.add(const Duration(minutes: 5));
    await open(tester, [
      booking('a', [
        Stay(
          id: 'a1',
          type: standard,
          stayType: StayType.hour,
          startsAt: at(-2),
          endsAt: left,
          roomId: r101.id,
          roomCode: r101.code,
          status: StayStatus.checkedOut,
          checkedInAt: at(-2),
          checkedOutAt: left,
        ),
      ]),
    ], clock: now.add(const Duration(minutes: 10)));

    await tapAt(tester, '101', 15);
    expect(find.byKey(const ValueKey('walk-in')), findsOneWidget);
  });

  testWidgets('đổi ngày chỉ hiện lượt của ngày đó', (tester) async {
    await open(tester, [
      booking('a', [stay('a1', at(24), at(26), room: r101)]),
    ]);
    expect(bar('a1'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('timelineNext')));
    await tester.pump();

    expect(bar('a1'), findsOneWidget);
  });

  testWidgets('ngày đã qua: lượt đã trả tô xám, chạm ô trống không tạo đơn', (
    tester,
  ) async {
    final out = Stay(
      id: 'a1',
      type: standard,
      stayType: StayType.hour,
      startsAt: at(-24),
      endsAt: at(-22),
      roomId: r101.id,
      roomCode: r101.code,
      status: StayStatus.checkedOut,
      checkedInAt: at(-24),
      checkedOutAt: at(-22),
    );
    await open(tester, [
      booking('a', [out]),
    ]);
    expect(bar('a1'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('timelinePrevious')));
    await tester.pumpAndSettle();

    expect(find.textContaining('· Đã qua'), findsOneWidget);
    expect(bar('a1'), findsOneWidget);
    expect(find.textContaining('Đã trả'), findsOneWidget);
    final scheme = Theme.of(tester.element(bar('a1'))).colorScheme;
    final material = tester.widget<Material>(
      find.ancestor(of: bar('a1'), matching: find.byType(Material)).first,
    );
    expect(material.color, scheme.surfaceContainerHighest);
    expect(find.byKey(const ValueKey('timelineRow-101')), findsNothing);
  });

  testWidgets('ngày đã qua: chạm lượt mở đơn cũ, đóng thì tải lại sơ đồ', (
    tester,
  ) async {
    Booking old(Room room) => booking('a', [
      stay('a1', at(-48), at(-46), room: room, status: StayStatus.checkedOut),
    ]);
    final api = FakeApi(bookings: [old(r101)]);
    api.oldBookings['a'] = old(r101);
    final store = FrontDeskStore(api, clock: () => now, role: () => 'manager');
    addTearDown(store.dispose);
    // Danh sách của quầy không còn đơn này; chỉ lần tải theo ngày mới trả.
    api.bookingList.clear();
    await store.refresh();
    api.bookingList.add(old(r101));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: RoomTimeline(store: store)),
      ),
    );
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.byKey(const ValueKey('timelinePrevious')));
      await tester.pumpAndSettle();
    }
    expect(store.booking('a'), isNull);

    await tester.tap(bar('a1'));
    await tester.pumpAndSettle();
    expect(api.bookingAsked, ['a']);
    expect(find.textContaining('MA-a'), findsWidgets);
    await expectInMenu(
      tester,
      find.byKey(const ValueKey('amend-a1')),
      findsOneWidget,
    );

    // Giờ, phòng đã sửa: đóng hộp thì sơ đồ ngày đó tải lại.
    api.bookingList[0] = old(r102);
    final before = tester.getTopLeft(bar('a1')).dy;
    await tester.tap(find.byTooltip('Đóng'));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(bar('a1')).dy, greaterThan(before));

    // Về hôm nay rồi mở lại: tải mới, không dùng bản đã xem.
    await tester.tap(find.byKey(const ValueKey('timelineNow')));
    await tester.pumpAndSettle();
    api.bookingList[0] = old(r101);
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.byKey(const ValueKey('timelinePrevious')));
      await tester.pumpAndSettle();
    }
    expect(tester.getTopLeft(bar('a1')).dy, before);
    expect(store.booking('a'), isNull);
  });

  testWidgets('ngày đã qua: khách sạn bật ẩn danh thì tên khách ẩn theo', (
    tester,
  ) async {
    Booking old(String? name) => booking('a', [
      stay('a1', at(-24), at(-22), room: r101, status: StayStatus.checkedOut),
    ], nickname: name);
    final api = FakeApi(bookings: [old('Mây')]);
    var clock = now;
    final store = FrontDeskStore(api, clock: () => clock);
    addTearDown(store.dispose);
    await store.refresh();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListenableBuilder(
            listenable: store,
            builder: (_, _) => RoomTimeline(store: store),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('timelinePrevious')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Mây'), findsOneWidget);

    api.bookingList[0] = old(null);
    clock = clock.add(const Duration(seconds: 20));
    await store.refresh();
    await tester.pumpAndSettle();
    expect(bar('a1'), findsOneWidget);
    expect(find.textContaining('Mây'), findsNothing);
  });

  testWidgets('ngày đã qua tải hỏng thì báo và cho thử lại', (tester) async {
    final api = FakeApi(
      bookings: [
        booking('a', [stay('a1', at(-24), at(-22), room: r101)]),
      ],
    );
    final store = FrontDeskStore(api, clock: () => now);
    addTearDown(store.dispose);
    await store.refresh();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: RoomTimeline(store: store)),
      ),
    );
    api.loadFailure = const ApiException('Máy chủ lỗi');

    await tester.tap(find.byKey(const ValueKey('timelinePrevious')));
    await tester.pumpAndSettle();
    expect(find.text('Máy chủ lỗi'), findsOneWidget);

    api.loadFailure = null;
    await tester.tap(find.text('Thử lại'));
    await tester.pumpAndSettle();
    expect(bar('a1'), findsOneWidget);

    // Đóng đơn đúng lúc rớt mạng: sơ đồ cũ còn đó nhưng phải báo lỗi.
    api.oldBookings['a'] = api.bookingList.first;
    await tester.tap(bar('a1'));
    await tester.pumpAndSettle();
    api.loadFailure = const ApiException('Máy chủ lỗi');
    await tester.tap(find.byTooltip('Đóng'));
    await tester.pumpAndSettle();
    expect(bar('a1'), findsOneWidget);
    expect(find.text('Máy chủ lỗi'), findsOneWidget);

    api.loadFailure = null;
    await tester.tap(find.text('Thử lại'));
    await tester.pumpAndSettle();
    expect(find.text('Máy chủ lỗi'), findsNothing);
  });

  Finder cleaning(String stayId) =>
      find.byKey(ValueKey('timeline-clean-$stayId'));

  testWidgets('vẽ phút dọn ngay sau giờ ra', (tester) async {
    final until = at(3).add(const Duration(minutes: 30));
    await open(tester, [
      booking('a', [
        stay('a1', at(1), at(3), room: r101, occupiedUntil: until),
      ]),
      booking('b', [
        stay('b1', at(1), at(3), room: r102, occupiedUntil: at(3)),
      ]),
      booking('c', [stay('c1', at(1), at(3), room: r202)]),
    ]);

    expect(tester.getSize(bar('a1')).width, 112);
    expect(tester.getSize(cleaning('a1')).width, 28);
    expect(
      tester.getTopLeft(cleaning('a1')).dx,
      tester.getTopRight(bar('a1')).dx,
    );
    // Không có phút dọn, hoặc máy chủ chưa trả khoảng chiếm.
    expect(cleaning('b1'), findsNothing);
    expect(cleaning('c1'), findsNothing);
  });

  testWidgets('trả phòng sớm thì phút dọn tính từ lúc trả', (tester) async {
    final out = Stay(
      id: 'a1',
      type: standard,
      stayType: StayType.hour,
      startsAt: at(-3),
      endsAt: at(1),
      roomId: r101.id,
      roomCode: r101.code,
      status: StayStatus.checkedOut,
      checkedInAt: at(-3),
      checkedOutAt: at(-2),
      occupiedUntil: at(-2).add(const Duration(minutes: 30)),
    );
    await open(tester, [
      booking('a', [out]),
    ]);

    expect(tester.getSize(bar('a1')).width, 56);
    expect(tester.getSize(cleaning('a1')).width, 28);
    expect(
      tester.getTopLeft(cleaning('a1')).dx,
      tester.getTopRight(bar('a1')).dx,
    );
  });

  testWidgets('đơn đã huỷ không vẽ, kể cả phút dọn', (tester) async {
    await open(tester, [
      booking('a', [
        stay('a1', at(1), at(3), room: r101, occupiedUntil: at(4)),
      ], status: BookingStatus.cancelled),
      booking('b', [
        stay(
          'b1',
          at(1),
          at(3),
          room: r102,
          status: StayStatus.cancelled,
          occupiedUntil: at(4),
        ),
      ]),
    ]);

    expect(bar('a1'), findsNothing);
    expect(cleaning('a1'), findsNothing);
    expect(bar('b1'), findsNothing);
    expect(cleaning('b1'), findsNothing);
  });

  testWidgets('đơn chưa xếp: phút dọn không đè lên lượt sau', (tester) async {
    await open(tester, [
      booking('a', [
        stay(
          'a1',
          at(1),
          at(3),
          occupiedUntil: at(3).add(const Duration(minutes: 30)),
        ),
      ]),
      booking('b', [stay('b1', at(3), at(5))]),
    ]);

    expect(
      tester.getTopLeft(bar('a1')).dy,
      isNot(tester.getTopLeft(bar('b1')).dy),
    );
  });

  testWidgets('bấm thanh thì mở chi tiết đơn', (tester) async {
    await open(tester, [
      booking('a', [stay('a1', at(1), at(3), room: r101)]),
    ]);

    await tester.tap(bar('a1'));
    await tester.pumpAndSettle();

    expect(find.textContaining('MA-a'), findsWidgets);
  });
}
