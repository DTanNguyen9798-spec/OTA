import 'package:flutter_test/flutter_test.dart';
import 'package:partner_app/data/front_desk_store.dart';
import 'package:partner_app/data/models.dart';

void main() {
  final noon = DateTime(2026, 12, 12, 12);
  const r101 = Room('101', RoomType.deluxe);
  const r102 = Room('102', RoomType.standard);
  const r202 = Room('202', RoomType.standard);
  late DateTime now;

  DateTime at(int minutes) => noon.add(Duration(minutes: minutes));

  Stay stay(int from, int to, {String? room}) => Stay(
    type: RoomType.standard,
    stayType: StayType.hour,
    startsAt: at(from),
    endsAt: at(to),
    roomCode: room,
  );

  FrontDeskStore storeWith(List<Stay> stays) => FrontDeskStore(
    rooms: const [r101, r102, r202],
    clock: () => now,
    bookings: [
      for (final (i, s) in stays.indexed)
        Booking(
          code: 'OTA-$i',
          checkInCode: '000$i',
          channel: 'Zalo',
          receivedAt: noon,
          stays: [s],
        ),
    ],
  );

  final refused = throwsA(isA<FrontDeskException>());

  setUp(() => now = noon);

  test('nhận phòng, quá giờ rồi trả phòng', () {
    final s = stay(0, 120);
    final store = storeWith([s]);

    store.checkIn(s, r102);
    expect(store.stateOf(r102), RoomState.occupied);
    expect(store.bookings.single.isNew, isFalse);

    now = at(121);
    expect(store.stateOf(r102), RoomState.overdue);

    store.checkOut(s);
    expect(store.stateOf(r102), RoomState.free);
    expect(s.checkedOutAt, now);
    expect(() => store.checkOut(s), refused);
  });

  test('không xếp hai khách chồng giờ, nhưng nối giờ thì được', () {
    final overlapping = stay(119, 200);
    final following = stay(120, 200);
    final store = storeWith([
      stay(0, 120, room: '102'),
      overlapping,
      following,
    ]);

    expect(() => store.assignRoom(overlapping, r102), refused);
    store.assignRoom(following, r102);
    expect(following.roomCode, '102');
  });

  test('khách trước quá giờ chưa ra thì khách sau không vào được', () {
    final first = stay(0, 60);
    final second = stay(60, 120, room: '102');
    final store = storeWith([first, second])..checkIn(first, r102);

    now = at(65);
    expect(() => store.checkIn(second, r102), refused);
    store.checkOut(first);
    store.checkIn(second, r102);
    expect(second.status, StayStatus.checkedIn);
  });

  test('khách đến sớm không được chen vào lượt đã xếp trước đó', () {
    final early = stay(180, 240);
    final store = storeWith([stay(60, 120, room: '102'), early]);

    expect(() => store.checkIn(early, r102), refused);
    expect(store.roomsFor(early, forCheckIn: true).map((r) => r.code), [
      '202',
      '101',
    ], reason: 'cùng hạng đứng trước');
  });

  test('không đến: chỉ sau giờ hẹn, nhả phòng, khách muộn vẫn vào được', () {
    final s = stay(30, 120, room: '102');
    final store = storeWith([s]);
    expect(() => store.markNoShow(s), refused);

    now = at(40);
    expect(store.stateOf(r102), RoomState.awaiting);
    store.markNoShow(s);
    expect(store.stateOf(r102), RoomState.free);

    store.checkIn(s, r102);
    expect(store.stateOf(r102), RoomState.occupied);
  });

  test('bấm nhận đơn hai lần vẫn giữ giờ nhận đầu tiên', () {
    final store = storeWith([stay(0, 60)]);
    final booking = store.newBookings.single;
    store.acknowledge(booking);
    now = at(5);
    store.acknowledge(booking);
    expect(booking.acknowledgedAt, noon);
    expect(store.newBookings, isEmpty);
  });
}
