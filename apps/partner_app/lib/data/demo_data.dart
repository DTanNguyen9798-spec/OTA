/// DỮ LIỆU GIẢ để xem giao diện. Xoá file này khi nối API.
library;

import 'front_desk_store.dart';
import 'models.dart';

/// 18 phòng, khớp `backend/db/seeds/dev.sql`.
const demoRooms = [
  Room('101', RoomType.deluxe),
  Room('102', RoomType.standard),
  Room('103', RoomType.deluxe),
  Room('201', RoomType.deluxe),
  Room('202', RoomType.standard),
  Room('203', RoomType.deluxe),
  Room('301', RoomType.deluxe),
  Room('302', RoomType.standard),
  Room('303', RoomType.deluxe),
  Room('401', RoomType.deluxe),
  Room('402', RoomType.standard),
  Room('403', RoomType.luxury),
  Room('501', RoomType.luxury),
  Room('502', RoomType.standard),
  Room('503', RoomType.luxury),
  Room('601', RoomType.luxury),
  Room('602', RoomType.standard),
  Room('603', RoomType.luxury),
];

/// Giờ tính theo [now] để lúc nào mở app cũng có đủ các trạng thái.
List<Booking> demoBookings(DateTime now) {
  DateTime at(int minutes) => now.add(Duration(minutes: minutes));

  Booking booking(
    String code,
    String checkInCode,
    String channel,
    String? nickname,
    int receivedAt,
    List<Stay> stays,
  ) => Booking(
    code: code,
    checkInCode: checkInCode,
    channel: channel,
    nickname: nickname,
    receivedAt: at(receivedAt),
    acknowledgedAt: at(receivedAt + 1),
    stays: stays,
  );

  Stay stay(
    RoomType type,
    StayType stayType,
    int from,
    int to, {
    String? room,
    int? checkedIn,
    int? checkedOut,
  }) => Stay(
    type: type,
    stayType: stayType,
    startsAt: at(from),
    endsAt: at(to),
    roomCode: room,
    status: checkedOut != null
        ? StayStatus.checkedOut
        : checkedIn != null
        ? StayStatus.checkedIn
        : StayStatus.reserved,
    checkedInAt: checkedIn == null ? null : at(checkedIn),
    checkedOutAt: checkedOut == null ? null : at(checkedOut),
  );

  const standard = RoomType.standard;
  const deluxe = RoomType.deluxe;
  const luxury = RoomType.luxury;
  const hour = StayType.hour;

  return [
    booking('OTA-1031', '4182', 'Đặt trực tiếp', 'Mây', -120, [
      stay(standard, hour, -95, 25, room: '102', checkedIn: -95),
    ]),
    booking('OTA-1029', '7730', 'Zalo', 'Bin Bin', -170, [
      stay(deluxe, hour, -135, -12, room: '203', checkedIn: -133),
    ]),
    booking('OTA-1024', '2956', 'G2J', null, -90, [
      stay(deluxe, hour, -40, 140, room: '301', checkedIn: -38),
    ]),
    booking('OTA-1018', '6601', 'EZ Agoda', 'Kiwi', -900, [
      stay(luxury, StayType.day, -300, 960, room: '501', checkedIn: -290),
    ]),
    booking('OTA-1033', '9047', 'Facebook', 'Sóc Nâu', -80, [
      stay(standard, hour, -10, 110, room: '302'),
    ]),
    booking('OTA-1035', '3518', 'Zalo', 'Nhóm Cam', -50, [
      stay(standard, StayType.night, 180, 1020),
      stay(standard, StayType.night, 180, 1020),
      stay(deluxe, StayType.night, 180, 1020),
    ]),
    booking('OTA-1036', '8264', 'Đặt trực tiếp', null, -30, [
      stay(luxury, hour, 90, 210, room: '601'),
    ]),
    booking('OTA-1015', '1379', 'Đặt trực tiếp', 'Gấu', -260, [
      stay(
        deluxe,
        hour,
        -200,
        -80,
        room: '101',
        checkedIn: -198,
        checkedOut: -84,
      ),
    ]),
  ];
}

/// Đơn mới giả, thay cho WebSocket/FCM.
Booking demoIncomingBooking(FrontDeskStore store) {
  final number = 1040 + store.bookings.length;
  final (code, checkInCode) = store.nextCodes();
  final start = store.now.add(const Duration(minutes: 30));
  return Booking(
    code: code,
    checkInCode: checkInCode,
    channel: 'Đặt trực tiếp',
    nickname: number.isEven ? 'Bơ' : null,
    receivedAt: store.now,
    stays: [
      Stay(
        type: RoomType.values[number % RoomType.values.length],
        stayType: StayType.hour,
        startsAt: start,
        endsAt: start.add(const Duration(hours: 2)),
      ),
    ],
  );
}
