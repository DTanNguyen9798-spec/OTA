/// Tên và trạng thái bám theo schema backend (`bookings`, `booking_rooms`).
library;

enum RoomType {
  standard('Standard'),
  deluxe('Deluxe'),
  luxury('Luxury');

  const RoomType(this.label);
  final String label;
}

enum StayType {
  hour('Theo giờ'),
  night('Qua đêm'),
  day('Theo ngày');

  const StayType(this.label);
  final String label;
}

enum StayStatus { reserved, checkedIn, checkedOut, noShow }

class Room {
  const Room(this.code, this.type);

  final String code;
  final RoomType type;

  int get floor => int.parse(code.substring(0, code.length - 2));
}

/// Một phòng trong booking. Booking 3 phòng có 3 lượt.
class Stay {
  Stay({
    required this.type,
    required this.stayType,
    required this.startsAt,
    required this.endsAt,
    this.roomCode,
    this.status = StayStatus.reserved,
    this.checkedInAt,
    this.checkedOutAt,
  });

  /// Hạng đã bán. Phòng thực tế có thể khác hạng.
  final RoomType type;
  final StayType stayType;
  final DateTime startsAt;

  /// Đổi được khi khách ở thêm giờ.
  DateTime endsAt;
  String? roomCode;
  StayStatus status;
  DateTime? checkedInAt;
  DateTime? checkedOutAt;

  bool isOverdue(DateTime now) =>
      status == StayStatus.checkedIn && now.isAfter(endsAt);
}

/// Khách sạn chỉ thấy mã đơn, mã check-in và biệt danh.
/// Không thêm họ tên, điện thoại hay giấy tờ vào đây.
class Booking {
  Booking({
    required this.code,
    required this.checkInCode,
    required this.channel,
    required this.receivedAt,
    required this.stays,
    this.nickname,
    this.acknowledgedAt,
  });

  final String code;
  final String checkInCode;
  final String channel;
  final DateTime receivedAt;
  final List<Stay> stays;
  final String? nickname;

  /// Lúc lễ tân bấm nhận đơn. Chưa có thì đơn còn đang báo.
  DateTime? acknowledgedAt;

  bool get isNew => acknowledgedAt == null;
  String get guestLabel => nickname ?? 'Khách ẩn danh';
  DateTime get firstStart =>
      stays.map((s) => s.startsAt).reduce((a, b) => a.isBefore(b) ? a : b);
}
