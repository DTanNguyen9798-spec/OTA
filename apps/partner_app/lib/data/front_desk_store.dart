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
    final moving = stay.status == StayStatus.checkedIn;
    final current = currentStay(room);
    if ((forCheckIn || moving) && current != null) return false;
    // Khách quá giờ chưa biết lúc nào ra, chưa xếp ai vào phòng đó.
    if (current != null && current != stay && current.isOverdue(now)) {
      return false;
    }
    // Đến sớm thì chiếm phòng từ lúc đến. Chuyển phòng thì tính từ bây giờ.
    // Khoảng giờ dạng [vào, ra).
    final from = moving || (forCheckIn && now.isBefore(stay.startsAt))
        ? now
        : stay.startsAt;
    // Khách đang quá giờ vẫn đang ở, nên phòng mới phải trống ngay lúc này.
    final until = moving && !stay.endsAt.isAfter(now)
        ? now.add(const Duration(minutes: 1))
        : stay.endsAt;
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
          return !from.isBefore(s.endsAt) || !start.isBefore(until);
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
    _require(
      canCheckIn(stay),
      'Đã hết giờ đặt hoặc lượt đã xử lý, hãy tạo lượt mới',
    );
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

  /// Mã đơn và mã check-in giả; khi có API thì backend cấp.
  (String code, String checkInCode) nextCodes() {
    final number = 1040 + _bookings.length;
    return ('OTA-$number', '${(number * 7919) % 9000 + 1000}');
  }

  /// Giờ ra mặc định của khách vào ngay. Qua đêm và theo ngày trả lúc 12:00.
  DateTime walkInEnd(StayType type, {int hours = 2}) {
    if (type == StayType.hour) return now.add(Duration(hours: hours));
    final switchHour = type == StayType.night ? 12 : 6;
    final days = now.hour < switchHour ? 0 : 1;
    return DateTime(now.year, now.month, now.day + days, 12);
  }

  /// Khách vãng lai: tạo đơn tại quầy và nhận phòng luôn.
  Booking walkIn(
    Room room, {
    required StayType stayType,
    int hours = 2,
    String nickname = '',
  }) {
    final name = nickname.trim();
    // Khách sạn chỉ được thấy biệt danh, không để lọt số điện thoại.
    _require(
      name.replaceAll(RegExp(r'\D'), '').length < 8,
      'Chỉ ghi biệt danh, không ghi số điện thoại',
    );
    final stay = Stay(
      type: room.type,
      stayType: stayType,
      startsAt: now,
      endsAt: walkInEnd(stayType, hours: hours),
    );
    _require(
      _isAvailable(room, stay, forCheckIn: true),
      'Phòng ${room.code} đang bận hoặc vướng khách sau',
    );
    // Đơn đã bán theo hạng mà chưa xếp phòng vẫn cần có phòng để vào.
    final unassigned = _bookings
        .expand((b) => b.stays)
        .where(
          (s) =>
              s.roomCode == null &&
              s.status == StayStatus.reserved &&
              s.type == room.type &&
              s.startsAt.isBefore(stay.endsAt) &&
              s.endsAt.isAfter(stay.startsAt),
        )
        .length;
    final free = roomsFor(
      stay,
      forCheckIn: true,
    ).where((r) => r.type == room.type).length;
    _require(
      free > unassigned,
      'Phòng ${room.type.label} còn lại đang giữ cho đơn chưa xếp phòng',
    );
    final (code, checkInCode) = nextCodes();
    final booking = Booking(
      code: code,
      checkInCode: checkInCode,
      channel: 'Tại quầy',
      nickname: name.isEmpty ? null : name,
      receivedAt: now,
      acknowledgedAt: now,
      stays: [stay],
    );
    _bookings.add(booking);
    checkIn(stay, room);
    return booking;
  }

  bool canExtend(Stay stay) =>
      stay.status == StayStatus.checkedIn && stay.stayType == StayType.hour;

  /// Ở thêm giờ, tính từ giờ ra đã đặt.
  void extend(Stay stay, {int hours = 1}) {
    _require(canExtend(stay), 'Lượt này không thêm giờ được');
    final end = stay.endsAt.add(Duration(hours: hours));
    final blocked = _bookings
        .expand((b) => b.stays)
        .any(
          (s) =>
              s != stay &&
              s.roomCode == stay.roomCode &&
              s.status == StayStatus.reserved &&
              s.startsAt.isBefore(end) &&
              s.endsAt.isAfter(stay.endsAt),
        );
    _require(
      !blocked,
      'Phòng ${stay.roomCode} đã có khách sau, không thêm được',
    );
    stay.endsAt = end;
    notifyListeners();
  }

  void moveRoom(Stay stay, Room room) {
    _require(stay.status == StayStatus.checkedIn, 'Khách không ở trong phòng');
    _require(
      _isAvailable(room, stay, forCheckIn: true),
      'Phòng ${room.code} đang bận hoặc vướng khách sau',
    );
    stay.roomCode = room.code;
    notifyListeners();
  }

  /// Khách đến muộn vẫn nhận được phòng sau khi đã ghi "không đến".
  bool canCheckIn(Stay stay) =>
      (stay.status == StayStatus.reserved ||
          stay.status == StayStatus.noShow) &&
      stay.endsAt.isAfter(now);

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
