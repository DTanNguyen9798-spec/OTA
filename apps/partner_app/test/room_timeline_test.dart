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

  testWidgets('bấm thanh thì mở chi tiết đơn', (tester) async {
    await open(tester, [
      booking('a', [stay('a1', at(1), at(3), room: r101)]),
    ]);

    await tester.tap(bar('a1'));
    await tester.pumpAndSettle();

    expect(find.textContaining('MA-a'), findsWidgets);
  });
}
