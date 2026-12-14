import 'package:flutter/foundation.dart';

import 'models.dart';

enum RoomState { free, awaiting, occupied, overdue }

/// Thao tác không hợp lệ. [message] hiển thị thẳng cho lễ tân.
class FrontDeskException implements Exception {
  const FrontDeskException(this.message);
  final String message;
}

/// Trạng thái quầy lễ tân, hiện giữ trong bộ nhớ.
///
/// Khi có API, thay phần thân các hàm thao tác bằng lời gọi backend. Các kiểm
/// tra ở đây chỉ để giao diện phản hồi đúng; PostgreSQL mới là nơi chặn trùng.
class FrontDeskStore extends ChangeNotifier {
  FrontDeskStore({
    required this.rooms,
    required List<Booking> bookings,
    this.clock = DateTime.now,
  }) : _bookings = [...bookings];

  final List<Room> rooms;
  final DateTime Function() clock;
  final List<Booking> _bookings;

  DateTime get now => clock();
  List<Booking> get bookings => List.unmodifiable(_bookings);

  /// Đơn chờ lâu nhất đứng đầu.
  List<Booking> get newBookings =>
      _bookings.where((b) => b.isNew).toList()
        ..sort((a, b) => a.receivedAt.compareTo(b.receivedAt));

  Iterable<Stay> _staysIn(Room room) =>
      _bookings.expand((b) => b.stays).where((s) => s.roomCode == room.code);

  Stay? currentStay(Room room) =>
      _staysIn(room).where((s) => s.status == StayStatus.checkedIn).firstOrNull;

  /// Lượt đã xếp phòng này, chưa nhận và chưa hết giờ.
  Stay? nextStay(Room room) {
    final upcoming =
        _staysIn(room)
            .where(
              (s) => s.status == StayStatus.reserved && s.endsAt.isAfter(now),
            )
            .toList()
          ..sort((a, b) => a.startsAt.compareTo(b.startsAt));
    return upcoming.firstOrNull;
  }

  RoomState stateOf(Room room) {
    final current = currentStay(room);
    if (current != null) {
      return current.isOverdue(now) ? RoomState.overdue : RoomState.occupied;
    }
    final next = nextStay(room);
    return next != null && !next.startsAt.isAfter(now)
        ? RoomState.awaiting
        : RoomState.free;
  }

  Booking bookingOf(Stay stay) =>
      _bookings.firstWhere((b) => b.stays.contains(stay));

  /// Phòng xếp được cho [stay], cùng hạng đứng trước.
  /// [forCheckIn]: khách vào ngay, nên phòng phải trống từ bây giờ.
  List<Room> roomsFor(Stay stay, {required bool forCheckIn}) {
    final free = rooms
        .where((r) => _isAvailable(r, stay, forCheckIn: forCheckIn))
        .toList();
    return [
      ...free.where((r) => r.type == stay.type),
      ...free.where((r) => r.type != stay.type),
    ];
  }

  bool _isAvailable(Room room, Stay stay, {required bool forCheckIn}) {
    if (forCheckIn && currentStay(room) != null) return false;
    // Đến sớm thì chiếm phòng từ lúc đến. Khoảng giờ dạng [vào, ra).
    final from = forCheckIn && now.isBefore(stay.startsAt)
        ? now
        : stay.startsAt;
    return _staysIn(room)
        .where((s) => s != stay)
        .where(
          (s) =>
              s.status == StayStatus.reserved ||
              s.status == StayStatus.checkedIn,
        )
        .every((s) {
          final arrived = s.checkedInAt;
          final start = arrived != null && arrived.isBefore(s.startsAt)
              ? arrived
              : s.startsAt;
          return !from.isBefore(s.endsAt) || !start.isBefore(stay.endsAt);
        });
  }

  void receive(Booking booking) {
    _bookings.add(booking);
    notifyListeners();
  }

  void acknowledge(Booking booking) {
    // Bấm hai lần vẫn giữ giờ nhận đầu tiên.
    booking.acknowledgedAt ??= now;
    notifyListeners();
  }

  void assignRoom(Stay stay, Room room) {
    _require(
      stay.status == StayStatus.reserved,
      'Lượt này không còn chờ xếp phòng',
    );
    _require(
      _isAvailable(room, stay, forCheckIn: false),
      'Phòng ${room.code} đã có khách trong khung giờ này',
    );
    stay.roomCode = room.code;
    notifyListeners();
  }

  void checkIn(Stay stay, Room room) {
    _require(canCheckIn(stay), 'Lượt này không thể nhận phòng');
    _require(
      _isAvailable(room, stay, forCheckIn: true),
      'Phòng ${room.code} đang bận hoặc vướng khách sau',
    );
    bookingOf(stay).acknowledgedAt ??= now;
    stay
      ..roomCode = room.code
      ..status = StayStatus.checkedIn
      ..checkedInAt = now;
    notifyListeners();
  }

  void checkOut(Stay stay) {
    _require(stay.status == StayStatus.checkedIn, 'Khách không ở trong phòng');
    stay
      ..status = StayStatus.checkedOut
      ..checkedOutAt = now;
    notifyListeners();
  }

  /// Khách đến muộn vẫn nhận được phòng sau khi đã ghi "không đến".
  bool canCheckIn(Stay stay) =>
      stay.status == StayStatus.reserved || stay.status == StayStatus.noShow;

  bool canMarkNoShow(Stay stay) =>
      stay.status == StayStatus.reserved && now.isAfter(stay.startsAt);

  void markNoShow(Stay stay) {
    _require(canMarkNoShow(stay), 'Chưa tới giờ khách hẹn');
    stay.status = StayStatus.noShow;
    notifyListeners();
  }

  void _require(bool ok, String message) {
    if (!ok) throw FrontDeskException(message);
  }
}
