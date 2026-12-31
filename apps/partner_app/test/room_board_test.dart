import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:partner_app/data/front_desk_store.dart';
import 'package:partner_app/data/models.dart';
import 'package:partner_app/ui/room_board.dart';

import 'fake_api.dart';

void main() {
  final now = DateTime.utc(2026, 12, 12, 15);
  DateTime at(int minutes) => now.add(Duration(minutes: minutes));
  Finder key(String value) => find.byKey(ValueKey(value));

  Future<void> open(
    WidgetTester tester, {
    List<Room>? rooms,
    List<Booking>? bookings,
    Set<String> locked = const {},
    Size size = const Size(800, 1400),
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
        home: Scaffold(
          body: RoomBoard(store: store, lockedRoomCodes: locked),
        ),
      ),
    );
  }

  /// Chữ nằm trong ô của phòng [code].
  Finder inTile(String code, String text) =>
      find.descendant(of: key('room-$code'), matching: find.text(text));

  testWidgets('mỗi phòng một trạng thái, kèm giờ còn lại', (tester) async {
    const off = Room(id: 'r303', code: '303', type: standard, active: false);
    await open(
      tester,
      rooms: [r101, r102, r202, off],
      bookings: [
        // 101: đang ở, còn 1 giờ 30.
        booking('a', [
          stay('a1', at(-30), at(90), room: r101, status: StayStatus.checkedIn),
        ]),
        // 102: quá giờ 20 phút.
        booking('b', [
          stay(
            'b1',
            at(-120),
            at(-20),
            room: r102,
            status: StayStatus.checkedIn,
          ),
        ]),
        // 202: khách hẹn 10 phút trước mà chưa tới.
        booking('c', [stay('c1', at(-10), at(110), room: r202)]),
      ],
    );

    expect(inTile('101', 'Đang ở'), findsOneWidget);
    expect(inTile('101', 'Còn 1\u00a0giờ\u00a030'), findsOneWidget);
    expect(inTile('102', 'Quá giờ'), findsOneWidget);
    expect(inTile('102', '20\u00a0phút'), findsOneWidget);
    expect(inTile('202', 'Chờ khách'), findsOneWidget);
    expect(inTile('202', 'Trễ 10\u00a0phút'), findsOneWidget);
    expect(inTile('303', 'Ngừng dùng'), findsOneWidget);
  });

  testWidgets('tóm tắt phòng trống theo hạng, không tính phòng ngừng dùng', (
    tester,
  ) async {
    const off = Room(id: 'r303', code: '303', type: standard, active: false);
    await open(
      tester,
      rooms: [r101, r102, r202, off],
      bookings: [
        booking('b', [
          stay('b1', at(-60), at(60), room: r102, status: StayStatus.checkedIn),
        ]),
      ],
    );

    expect(find.text('Đang trống'), findsOneWidget);
    expect(find.text('Deluxe 1/1'), findsOneWidget);
    // Standard có 3 phòng (102, 202, 303), chỉ 202 trống.
    expect(find.text('Standard 1/3'), findsOneWidget);
  });

  Finder lockIn(String code) =>
      find.descendant(of: key('room-$code'), matching: find.byIcon(Icons.lock));

  testWidgets('phòng đang khoá trên app có ổ khoá, chạm vẫn nhận khách', (
    tester,
  ) async {
    const off = Room(id: 'r303', code: '303', type: standard, active: false);
    await open(tester, rooms: [r101, r102, off], locked: {'101', '303'});

    expect(lockIn('101'), findsOneWidget);
    expect(lockIn('102'), findsNothing);
    expect(lockIn('303'), findsNothing);
    final tooltip = find.ancestor(
      of: lockIn('101'),
      matching: find.byType(Tooltip),
    );
    expect(tester.widget<Tooltip>(tooltip).message, 'Đang khoá trên app');
    expect(
      tester.widget<Icon>(lockIn('101')).semanticLabel,
      'Đang khoá trên app',
    );

    await tester.tap(key('room-101'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsOneWidget);
  });

  testWidgets('màn 320 chữ x1.5: ô gọn có ổ khoá không tràn', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await open(tester, size: const Size(320, 900), locked: {'101', '202'});
    await tester.tap(key('room-filter-more'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(key('cell-compact'));
    await tester.tap(key('cell-compact'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(key('room-101'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(lockIn('101'), findsOneWidget);
    final tile = tester.getRect(key('room-101'));
    expect(tile.contains(tester.getRect(lockIn('101')).bottomRight), isTrue);
  });

  testWidgets('tầng cao đứng trên', (tester) async {
    await open(tester);
    final top = tester.getTopLeft(key('room-202')).dy;
    final bottom = tester.getTopLeft(key('room-101')).dy;
    expect(top, lessThan(bottom));
    // Cùng tầng thì cùng hàng.
    expect(tester.getTopLeft(key('room-102')).dy, bottom);
  });

  testWidgets('phòng trống báo khách kế tiếp, phòng đang ở cũng báo', (
    tester,
  ) async {
    await open(
      tester,
      bookings: [
        booking('a', [stay('a1', at(180), at(300), room: r101)]),
        booking('b', [
          stay('b1', at(-60), at(60), room: r102, status: StayStatus.checkedIn),
          stay('b2', at(120), at(240), room: r102),
        ]),
      ],
    );

    expect(inTile('101', 'Trống'), findsOneWidget);
    expect(inTile('101', 'Kế tiếp 18:00'), findsOneWidget);
    expect(inTile('102', 'Đang ở'), findsOneWidget);
    expect(inTile('102', 'Kế tiếp 17:00'), findsOneWidget);
    // Phòng chờ khách thì giờ đến đã nằm ở dòng "Trễ", không lặp "Kế tiếp".
    expect(inTile('202', 'Kế tiếp'), findsNothing);
  });

  testWidgets('chờ khách không lặp dòng Kế tiếp', (tester) async {
    await open(
      tester,
      bookings: [
        booking('c', [stay('c1', at(-10), at(110), room: r202)]),
      ],
    );
    expect(inTile('202', 'Chờ khách'), findsOneWidget);
    expect(find.textContaining('Kế tiếp'), findsNothing);
  });

  testWidgets('chạm phòng trống mở hộp khách vãng lai', (tester) async {
    await open(tester);
    await tester.tap(key('room-101'));
    await tester.pumpAndSettle();
    expect(find.text('Khách vãng lai · 101 Deluxe'), findsOneWidget);
  });

  testWidgets('chạm phòng đang ở mở chi tiết đơn', (tester) async {
    await open(
      tester,
      bookings: [
        booking('a', [
          stay('a1', at(-30), at(90), room: r101, status: StayStatus.checkedIn),
        ], nickname: 'Mây'),
      ],
    );
    await tester.tap(key('room-101'));
    await tester.pumpAndSettle();
    expect(find.text('MA-a · Zalo'), findsOneWidget);
    // Tên hiện cả trên ô phòng lẫn trong chi tiết đơn.
    expect(
      find.descendant(of: find.byType(Dialog), matching: find.text('Mây')),
      findsOneWidget,
    );
  });

  testWidgets('chạm phòng ngừng dùng không làm gì', (tester) async {
    const off = Room(id: 'r303', code: '303', type: standard, active: false);
    await open(tester, rooms: [off]);
    await tester.tap(key('room-303'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    expect(find.byType(AlertDialog), findsNothing);
  });
}
