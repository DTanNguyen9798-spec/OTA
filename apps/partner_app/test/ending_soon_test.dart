import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:partner_app/data/front_desk_store.dart';
import 'package:partner_app/data/models.dart';
import 'package:partner_app/ui/ending_soon_banner.dart';
import 'package:partner_app/ui/room_board.dart';

import 'fake_api.dart';

void main() {
  final now = DateTime.utc(2026, 12, 12, 15);
  DateTime at(int minutes) => now.add(Duration(minutes: minutes));
  Finder key(String value) => find.byKey(ValueKey(value));

  Booking inRoom(String id, Room room, int endsInMinutes) => booking(id, [
    stay(
      '${id}1',
      at(-60),
      at(endsInMinutes),
      room: room,
      status: StayStatus.checkedIn,
    ),
  ], nickname: 'Mây');

  Future<FrontDeskStore> load(
    List<Booking> bookings,
    DateTime Function() clock,
  ) async {
    final store = FrontDeskStore(FakeApi(bookings: bookings), clock: clock);
    addTearDown(store.dispose);
    await store.refresh();
    return store;
  }

  List<String> codes(FrontDeskStore store) => [
    for (final (room, _) in store.endingSoon) room.code,
  ];

  test('còn đúng ngưỡng trở xuống mới nhắc, sắp hết nhất đứng đầu', () async {
    final minutes = endingSoonWithin.inMinutes;
    final store = await load([
      inRoom('a', r101, minutes),
      inRoom('b', r102, 5),
      inRoom('c', r202, minutes + 1),
    ], () => now);
    expect(codes(store), ['102', '101']);
  });

  test('quá giờ hoặc chưa nhận phòng thì không nhắc', () async {
    final store = await load([
      inRoom('a', r101, -1),
      booking('b', [stay('b1', at(-60), at(5), room: r102)]),
    ], () => now);
    expect(codes(store), isEmpty);
  });

  test('tới ngưỡng theo đồng hồ thì nhắc, qua giờ ra thì thôi', () async {
    var time = now;
    final store = await load([inRoom('a', r101, 30)], () => time);
    expect(codes(store), isEmpty);
    time = at(20);
    expect(codes(store), ['101']);
    time = at(31);
    expect(codes(store), isEmpty);
  });

  Future<void> pump(WidgetTester tester, Widget child) =>
      tester.pumpWidget(MaterialApp(home: Scaffold(body: child)));

  testWidgets('banner hiện số phòng, mã đơn, không hiện tên khách', (
    tester,
  ) async {
    final store = await load([inRoom('a', r101, 10)], () => now);
    await pump(tester, EndingSoonBanner(store: store));

    expect(find.text('Sắp hết giờ (1)'), findsOneWidget);
    expect(find.text('Phòng 101 · MA-a · còn 10 phút'), findsOneWidget);
    expect(find.textContaining('Mây'), findsNothing);

    await tester.tap(key('endingSoon-101'));
    await tester.pumpAndSettle();
    expect(find.text('MA-a · Zalo'), findsOneWidget);
  });

  testWidgets('không có phòng sắp hết giờ thì banner trống', (tester) async {
    final store = await load([inRoom('a', r101, 90)], () => now);
    await pump(tester, EndingSoonBanner(store: store));
    expect(find.textContaining('Sắp hết giờ'), findsNothing);
  });

  testWidgets('ô phòng đổi chữ khi sắp hết giờ', (tester) async {
    final store = await load([
      inRoom('a', r101, 10),
      inRoom('b', r102, 90),
    ], () => now);
    await pump(tester, RoomBoard(store: store));

    Finder inTile(String code, String text) =>
        find.descendant(of: key('room-$code'), matching: find.text(text));
    expect(inTile('101', 'Sắp hết giờ'), findsOneWidget);
    expect(inTile('101', 'Còn 10\u00a0phút'), findsOneWidget);
    expect(inTile('102', 'Đang ở'), findsOneWidget);
  });
}
