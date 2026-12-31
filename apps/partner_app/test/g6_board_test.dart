import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:partner_app/data/front_desk_store.dart';
import 'package:partner_app/data/models.dart';
import 'package:partner_app/ui/booking_list.dart';
import 'package:partner_app/ui/room_board.dart';
import 'package:partner_app/ui/room_timeline.dart';

import 'fake_api.dart';

void main() {
  final now = DateTime.utc(2026, 12, 12, 15);
  DateTime at(int minutes) => now.add(Duration(minutes: minutes));
  Finder key(String value) => find.byKey(ValueKey(value));

  List<Booking> sample() => [
    booking('o', [
      stay('o1', at(-30), at(90), room: r101, status: StayStatus.checkedIn),
    ], nickname: 'Gió'),
    booking('m', [
      stay('m1', at(60), at(180), room: r202),
    ], waitingSince: at(-1)),
    booking('h', [stay('h1', at(30), at(90))], status: BookingStatus.held),
  ];

  Future<FrontDeskStore> open(
    WidgetTester tester,
    Widget Function(FrontDeskStore) screen, {
    List<Room>? rooms,
    List<Booking>? bookings,
    Size size = const Size(800, 1400),
    double textScale = 1,
    bool reduceMotion = false,
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = FrontDeskStore(
      FakeApi(rooms: rooms, bookings: bookings ?? sample()),
      clock: () => now,
    );
    addTearDown(store.dispose);
    await store.refresh();
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(textScale),
            disableAnimations: reduceMotion,
          ),
          child: child!,
        ),
        home: Scaffold(body: screen(store)),
      ),
    );
    return store;
  }

  Widget board(FrontDeskStore store) => RoomBoard(store: store);

  Future<void> tap(WidgetTester tester, String value) async {
    await tester.ensureVisible(key(value));
    await tester.tap(key(value));
    await tester.pumpAndSettle();
  }

  testWidgets('lọc theo tầng, hạng, trạng thái; chip có số đếm', (
    tester,
  ) async {
    await open(tester, board, bookings: [sample().first]);
    await tap(tester, 'room-filter-more');
    expect(find.text('Tầng 1 (2)'), findsOneWidget);
    expect(find.text('Deluxe (1)'), findsOneWidget);
    expect(find.text('Đang ở (1)'), findsOneWidget);
    expect(find.text('Trống (2)'), findsOneWidget);
    expect(find.text('Quá giờ (0)'), findsNothing);

    await tap(tester, 'floor-2');
    expect(key('room-202'), findsOneWidget);
    expect(key('room-101'), findsNothing);

    await tap(tester, 'type-DELUXE');
    expect(find.text('Không có phòng khớp bộ lọc'), findsOneWidget);
    await tap(tester, 'room-filter-clear');
    expect(key('room-101'), findsOneWidget);

    await tap(tester, 'state-occupied');
    expect(key('room-101'), findsOneWidget);
    expect(key('room-102'), findsNothing);
    // Bấm lại là bỏ lọc.
    await tap(tester, 'state-occupied');
    expect(key('room-102'), findsOneWidget);
  });

  testWidgets('một tầng, một hạng thì không vẽ chip tầng, hạng', (
    tester,
  ) async {
    await open(tester, board, rooms: [r102], bookings: []);
    await tap(tester, 'room-filter-more');
    expect(find.textContaining('Tầng'), findsNothing);
    expect(key('type-STANDARD'), findsNothing);
  });

  testWidgets('bộ lọc không giấu phòng có đơn mới', (tester) async {
    await open(tester, board);
    await tap(tester, 'room-filter-more');
    await tap(tester, 'floor-1');
    await tap(tester, 'state-occupied');
    expect(key('room-202'), findsOneWidget);
    expect(
      find.descendant(of: key('room-202'), matching: find.text('Đơn mới')),
      findsOneWidget,
    );
    expect(key('room-102'), findsNothing);
  });

  testWidgets('ô hiện giờ ra, thời gian còn lại; ô gọn bỏ hạng', (
    tester,
  ) async {
    await open(tester, board);
    Finder inTile(String text) =>
        find.descendant(of: key('room-101'), matching: find.text(text));
    expect(inTile('Ra 16:30'), findsOneWidget);
    expect(inTile('Còn 1\u00a0giờ\u00a030'), findsOneWidget);
    // Phòng đang ở: tên khách chung dòng với hạng, ô không cao thêm.
    final typeLine = find.descendant(
      of: key('room-101'),
      matching: find.textContaining(' · Deluxe'),
    );
    expect(typeLine, findsOneWidget);
    final medium = tester.getSize(key('room-101')).height;

    await tap(tester, 'room-filter-more');
    await tap(tester, 'cell-compact');
    expect(typeLine, findsNothing);
    expect(inTile('Ra 16:30'), findsOneWidget);
    expect(tester.getSize(key('room-101')).height, lessThan(medium));
  });

  testWidgets('danh sách đơn: nhóm nào cũng thấy đơn mới ở đầu', (
    tester,
  ) async {
    await open(tester, (store) => BookingList(store: store));
    for (final label in ['Chưa chốt (0)', 'Đang ở (1)', 'Đã xong (0)']) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(find.textContaining('MA-m'), findsOneWidget);
    }
    await tester.tap(find.text('Đang ở (1)'));
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.textContaining('MA-m')).dy,
      lessThan(tester.getTopLeft(find.textContaining('MA-o')).dy),
    );
  });

  testWidgets('sơ đồ giờ: nút về hiện tại', (tester) async {
    await open(
      tester,
      (store) => RoomTimeline(store: store),
      size: const Size(400, 800),
    );
    final scroll = find.byWidgetPredicate(
      (w) => w is SingleChildScrollView && w.controller != null,
    );
    ScrollController body() =>
        tester.widget<SingleChildScrollView>(scroll.last).controller!;
    final start = body().offset;
    await tester.tap(key('timelineNext'));
    await tester.pump();
    body().jumpTo(0);

    await tester.tap(key('timelineNow'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Hôm nay'), findsOneWidget);
    expect(body().offset, start);
  });

  for (final (name, screen) in <(String, Widget Function(FrontDeskStore))>[
    ('sơ đồ phòng', board),
    ('danh sách đơn', (store) => BookingList(store: store)),
    ('sơ đồ giờ', (store) => RoomTimeline(store: store)),
  ]) {
    testWidgets('$name: rộng 320, phóng chữ 1,3 không tràn', (tester) async {
      await open(tester, screen, size: const Size(320, 640), textScale: 1.3);
      expect(tester.takeException(), isNull);
      for (final value in [
        'room-filter-more',
        'cell-compact',
        'timelinePrevious',
      ]) {
        if (key(value).evaluate().isEmpty) continue;
        await tap(tester, value);
        expect(tester.takeException(), isNull);
      }
    });
  }

  testWidgets('giảm chuyển động: đổi bộ lọc hiện ngay, không mờ dần', (
    tester,
  ) async {
    await open(tester, board, reduceMotion: true);
    await tester.tap(key('state-free'));
    await tester.pump();
    final fade = tester.widget<FadeTransition>(
      find
          .ancestor(
            of: find.byType(ListView),
            matching: find.byType(FadeTransition),
          )
          .first,
    );
    expect(fade.opacity.value, 1);
  });
}
