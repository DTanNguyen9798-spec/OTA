import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:partner_app/data/demo_data.dart';
import 'package:partner_app/data/front_desk_store.dart';
import 'package:partner_app/data/models.dart';
import 'package:partner_app/main.dart';

void main() {
  late DateTime now;
  late FrontDeskStore store;
  late int rings;

  Future<void> open(WidgetTester tester, Size size) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    now = DateTime(2026, 12, 12, 15);
    store = FrontDeskStore(
      rooms: demoRooms,
      bookings: demoBookings(now),
      clock: () => now,
    );
    rings = 0;
    await tester.pumpWidget(PartnerApp(store: store, ring: () => rings++));
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Finder key(String value) => find.byKey(ValueKey(value));

  for (final (name, size) in [
    ('điện thoại', const Size(360, 740)),
    ('tablet', const Size(1180, 820)),
  ]) {
    testWidgets('$name: nhận đơn, check-in rồi trả phòng', (tester) async {
      await open(tester, size);
      await tap(tester, key('demo-booking'));
      final booking = store.newBookings.single;
      expect(find.text('Đã chờ 00:00'), findsOneWidget);

      now = now.add(const Duration(seconds: 61));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Đã chờ 01:01'), findsOneWidget);

      await tap(tester, key('acknowledge'));
      expect(key('acknowledge'), findsNothing);

      await tap(tester, find.text('Đơn'));
      await tap(tester, find.textContaining(booking.code));
      await tap(tester, find.text('Check-in'));
      final room = store.roomsFor(booking.stays.single, forCheckIn: true).first;
      await tap(tester, key('pick-${room.code}'));
      await tap(tester, key('pick-room'));
      expect(store.stateOf(room), RoomState.occupied);

      await tap(tester, find.text('Trả phòng'));
      await tap(tester, key('confirm'));
      expect(booking.stays.single.status, StayStatus.checkedOut);
    });
  }

  testWidgets('tìm theo mã check-in trong mọi nhóm', (tester) async {
    await open(tester, const Size(360, 740));
    await tap(tester, find.text('Đơn'));
    await tester.enterText(find.byType(TextField), '7730');
    await tester.pumpAndSettle();
    expect(find.textContaining('OTA-1029'), findsOneWidget);
    expect(find.byType(ListTile), findsOneWidget);
  });

  testWidgets('chạm phòng trống để nhận khách vãng lai', (tester) async {
    await open(tester, const Size(360, 740));
    await tap(tester, key('room-602'));
    await tester.enterText(key('nickname'), 'Na');
    await tap(tester, key('walk-in'));
    expect(store.bookings.last.nickname, 'Na');
    expect(find.text('Đang ở'), findsWidgets);
  });

  testWidgets('chuông kêu tới khi nhận đơn', (tester) async {
    await open(tester, const Size(360, 740));
    await tester.pump(const Duration(seconds: 4));
    expect(rings, 0);

    await tap(tester, key('demo-booking'));
    await tester.pump(const Duration(seconds: 7));
    expect(rings, greaterThanOrEqualTo(2));

    await tap(tester, key('acknowledge'));
    final before = rings;
    await tester.pump(const Duration(seconds: 7));
    expect(rings, before);
  });
}
