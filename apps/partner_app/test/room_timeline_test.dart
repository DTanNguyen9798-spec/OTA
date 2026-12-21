import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:partner_app/data/front_desk_store.dart';
import 'package:partner_app/data/models.dart';
import 'package:partner_app/ui/room_timeline.dart';

import 'fake_api.dart';

void main() {
  final now = DateTime(2026, 12, 12, 15);
  DateTime at(int hours) => now.add(Duration(hours: hours));
  Finder bar(String stayId) => find.byKey(ValueKey('timeline-$stayId'));

  Future<void> open(WidgetTester tester, List<Booking> bookings) async {
    tester.view
      ..physicalSize = const Size(1600, 900)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = FrontDeskStore(FakeApi(bookings: bookings), clock: () => now);
    addTearDown(store.dispose);
    await store.refresh();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RoomTimeline(store: store, lockedRoomCodes: const {'202'}),
        ),
      ),
    );
  }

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

  testWidgets('đổi ngày chỉ hiện lượt của ngày đó', (tester) async {
    await open(tester, [
      booking('a', [stay('a1', at(24), at(26), room: r101)]),
    ]);
    expect(bar('a1'), findsNothing);
    final previous = tester.widget<IconButton>(
      find.byKey(const ValueKey('timelinePrevious')),
    );
    expect(previous.onPressed, isNull);

    await tester.tap(find.byKey(const ValueKey('timelineNext')));
    await tester.pump();

    expect(bar('a1'), findsOneWidget);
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
