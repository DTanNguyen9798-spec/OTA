// Câu 101 (A) và 103 (A): nhắc "Chưa dọn" tới khi bấm "Đã dọn xong" (chỉ để nhắc, vẫn nhận
// khách được), báo dọn gấp khi khách trả muộn làm vướng giờ dọn.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:partner_app/data/front_desk_store.dart';
import 'package:partner_app/data/models.dart';
import 'package:partner_app/ui/room_board.dart';
import 'package:partner_app/ui/room_timeline.dart';

import 'fake_api.dart';

final _now = DateTime.utc(2026, 12, 12, 15);
DateTime _at(int minutes) => _now.add(Duration(minutes: minutes));

Room _dirty(Room room, String stayId, {bool rush = false}) => Room(
  id: room.id,
  code: room.code,
  type: room.type,
  cleaning: RoomCleaning(stayId: stayId, vacatedAt: _at(-40), rush: rush),
);

/// Lượt đã trả lúc [left] phút, giữ phòng tới [until] phút (giờ dọn máy chủ giữ).
Stay _out(String id, Room room, {required int left, required int until}) =>
    Stay(
      id: id,
      type: room.type,
      stayType: StayType.hour,
      startsAt: _at(left - 120),
      endsAt: _at(left),
      roomId: room.id,
      roomCode: room.code,
      status: StayStatus.checkedOut,
      checkedInAt: _at(left - 120),
      checkedOutAt: _at(left),
      occupiedUntil: _at(until),
    );

Future<(FakeApi, FrontDeskStore)> _store({
  required List<Room> rooms,
  List<Booking> bookings = const [],
}) async {
  final api = FakeApi(rooms: rooms, bookings: [...bookings]);
  final store = FrontDeskStore(api, clock: () => _now);
  await store.refresh();
  return (api, store);
}

Future<void> _board(WidgetTester tester, FrontDeskStore store) async {
  tester.view
    ..physicalSize = const Size(1180, 820)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: ListenableBuilder(
          listenable: store,
          builder: (_, _) => RoomBoard(store: store),
        ),
      ),
    ),
  );
}

void main() {
  group('Room.fromJson', () {
    test('đọc nhắc "Chưa dọn"; máy chủ cũ không có thì null', () {
      final base = {'roomId': 'r1', 'code': '101', 'roomTypeCode': 'STANDARD'};
      expect(Room.fromJson(base).cleaning, isNull);
      expect(Room.fromJson({...base, 'cleaning': null}).cleaning, isNull);
      final room = Room.fromJson({
        ...base,
        'cleaning': {
          'bookingRoomId': 's1',
          'vacatedAt': '2026-12-12T21:20:00+07:00',
          'rush': true,
        },
      });
      expect(room.cleaning?.stayId, 's1');
      expect(room.cleaning?.rush, isTrue);
      // Giờ khách sạn (hotel_time.dart).
      expect(room.cleaning?.vacatedAt, DateTime.utc(2026, 12, 12, 21, 20));
    });
  });

  group('trạng thái phòng', () {
    test(
      'chưa bấm thì "Chưa dọn" kể cả hết giờ dọn, vẫn nhận khách được',
      () async {
        final (_, store) = await _store(
          rooms: [_dirty(r102, 'a1'), r202],
          bookings: [
            booking('a', [_out('a1', r102, left: -40, until: -10)]),
          ],
        );
        final room = store.rooms.firstWhere((r) => r.id == r102.id);
        expect(store.stateOf(room), RoomState.uncleaned);
        expect(store.canWalkIn(room), isTrue);
        expect(store.needsRushCleaning(room), isFalse);
        final late = stay('w1', _at(-5), _at(60));
        expect(store.roomsFor(late, forCheckIn: true), contains(room));
      },
    );

    test(
      'còn trong giờ dọn máy chủ giữ thì chưa nhận khách vãng lai',
      () async {
        final (_, store) = await _store(
          rooms: [_dirty(r102, 'a1')],
          bookings: [
            booking('a', [_out('a1', r102, left: -5, until: 25)]),
          ],
        );
        final room = store.rooms.single;
        expect(store.stateOf(room), RoomState.uncleaned);
        expect(store.canWalkIn(room), isFalse);
      },
    );

    test('khách kế tiếp đã tới giờ mà chưa dọn: dọn gấp', () async {
      final (_, store) = await _store(
        rooms: [_dirty(r102, 'a1')],
        bookings: [
          booking('a', [_out('a1', r102, left: -40, until: -10)]),
          booking('b', [stay('b1', _at(-5), _at(60), room: r102)]),
        ],
      );
      final room = store.rooms.single;
      expect(store.stateOf(room), RoomState.awaiting);
      expect(store.uncleaned(room), isNotNull);
      expect(store.needsRushCleaning(room), isTrue);
    });

    test('khách mới đã vào phòng thì không nhắc nữa', () async {
      final (_, store) = await _store(
        rooms: [_dirty(r102, 'a1')],
        bookings: [
          booking('b', [
            stay(
              'b1',
              _at(-5),
              _at(60),
              room: r102,
              status: StayStatus.checkedIn,
            ),
          ]),
        ],
      );
      final room = store.rooms.single;
      expect(store.stateOf(room), RoomState.occupied);
      expect(store.uncleaned(room), isNull);
    });
  });

  group('sơ đồ phòng', () {
    testWidgets('"Đã dọn xong" gửi đúng lượt, phòng thành trống', (
      tester,
    ) async {
      final (api, store) = await _store(
        rooms: [_dirty(r102, 'a1'), r202],
        bookings: [
          booking('a', [_out('a1', r102, left: -40, until: -10)]),
        ],
      );
      await _board(tester, store);
      expect(find.text('Chưa dọn'), findsWidgets);
      await tester.tap(find.byKey(const ValueKey('room-cleaned-102')));
      await tester.pumpAndSettle();
      expect(api.calls, ['cleaned r102 a1']);
      expect(find.text('Phòng 102 đã dọn xong'), findsOneWidget);
      final room = store.rooms.firstWhere((r) => r.id == r102.id);
      expect(store.stateOf(room), RoomState.free);
      expect(find.byKey(const ValueKey('room-cleaned-102')), findsNothing);
    });

    testWidgets('máy chủ báo dọn gấp: ô ghi "Dọn gấp"', (tester) async {
      final (_, store) = await _store(
        rooms: [_dirty(r102, 'a1', rush: true)],
        bookings: [
          booking('a', [_out('a1', r102, left: -40, until: -10)]),
        ],
      );
      await _board(tester, store);
      expect(find.byKey(const ValueKey('room-rush-102')), findsOneWidget);
    });

    testWidgets('trả phòng vướng giờ dọn: báo dọn gấp, phòng hiện "Chưa dọn"', (
      tester,
    ) async {
      final (api, store) = await _store(
        rooms: [r102],
        bookings: [
          booking('a', [
            stay(
              'a1',
              _at(-180),
              _at(-60),
              room: r102,
              status: StayStatus.checkedIn,
            ),
          ]),
        ],
      );
      api.checkOutRush = true;
      await _board(tester, store);
      await tester.tap(find.byKey(const ValueKey('room-102')));
      await tester.pumpAndSettle();
      final checkout = find.text('Trả phòng');
      await tester.ensureVisible(checkout);
      await tester.tap(checkout);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm')));
      await tester.pumpAndSettle();
      expect(api.calls, ['checkOut a1']);
      expect(find.byKey(const ValueKey('rush-cleaning')), findsOneWidget);
      expect(find.text('Phòng 102 cần dọn gấp'), findsOneWidget);
      final room = store.rooms.single;
      expect(store.uncleaned(room)?.stayId, 'a1');
      expect(store.needsRushCleaning(room), isTrue);
    });
  });

  testWidgets('sơ đồ giờ: chạm "Chưa dọn" là báo đã dọn xong', (tester) async {
    final (api, store) = await _store(
      rooms: [_dirty(r102, 'a1'), r202],
      bookings: [
        booking('a', [_out('a1', r102, left: -40, until: -10)]),
      ],
    );
    tester.view
      ..physicalSize = const Size(1180, 820)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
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
    await tester.pumpAndSettle();
    // Bấm vào số phòng cũng được: cả ô nhận chạm, không chỉ dòng chữ nhỏ.
    final cell = find.byKey(const ValueKey('timelineCleaned-102'));
    expect(tester.getSize(cell).height, greaterThanOrEqualTo(40));
    await tester.tapAt(tester.getTopLeft(cell) + const Offset(4, 4));
    await tester.pumpAndSettle();
    expect(api.calls, ['cleaned r102 a1']);
    expect(find.byKey(const ValueKey('timelineCleaned-102')), findsNothing);
  });
}
