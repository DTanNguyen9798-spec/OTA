/// Bám theo dữ liệu `GET /rooms` và `GET /bookings` của backend.
library;

import 'hotel_time.dart';

/// Hạng phòng do từng khách sạn khai, app không giả định trước.
class RoomType {
  const RoomType(this.code);

  final String code;

  /// "STANDARD" -> "Standard".
  String get label => code.isEmpty
      ? code
      : '${code[0].toUpperCase()}${code.substring(1).toLowerCase()}';

  @override
  bool operator ==(Object other) => other is RoomType && other.code == code;

  @override
  int get hashCode => code.hashCode;
}

enum StayType {
  hour('hour', 'Theo giờ'),
  night('night', 'Qua đêm'),
  day('day', 'Theo ngày');

  const StayType(this.wire, this.label);
  final String wire;
  final String label;
}

enum StayStatus {
  reserved('reserved'),
  checkedIn('checked_in'),
  checkedOut('checked_out'),
  cancelled('cancelled'),
  noShow('no_show');

  const StayStatus(this.wire);
  final String wire;
}

/// Bên huỷ đơn. Khách sạn huỷ thì kênh không còn nợ tiền đơn không hoàn tiền.
enum CancelledBy { guest, hotel }

enum BookingStatus { held, confirmed, cancelled, expired }

/// Nhắc "Chưa dọn" (câu 101: A): khách đã trả mà chưa ai bấm "Đã dọn xong". Chỉ để nhắc,
/// phòng vẫn bán, xếp, nhận khách được.
class RoomCleaning {
  const RoomCleaning({
    required this.stayId,
    required this.vacatedAt,
    this.rush = false,
  });

  factory RoomCleaning.fromJson(Map<String, Object?> json) => RoomCleaning(
    stayId: json['bookingRoomId'] as String,
    vacatedAt: _time(json['vacatedAt']),
    rush: json['rush'] as bool? ?? false,
  );

  /// Lượt vừa trả; gửi kèm khi bấm "Đã dọn xong".
  final String stayId;
  final DateTime vacatedAt;

  /// Khách trả muộn mà giờ dọn vướng khách kế tiếp hoặc hạng đã kín (câu 103: A): phòng đã
  /// bán lại được trước khi dọn xong, phải dọn gấp.
  final bool rush;
}

class Room {
  const Room({
    required this.id,
    required this.code,
    required this.type,
    this.active = true,
    this.cleaning,
  });

  factory Room.fromJson(Map<String, Object?> json) => Room(
    id: json['roomId'] as String,
    code: json['code'] as String,
    type: RoomType(json['roomTypeCode'] as String),
    active: json['state'] != 'inactive',
    // Máy chủ cũ chưa có trường này: coi như không có gì chờ dọn.
    cleaning: switch (json['cleaning']) {
      final Map<String, Object?> cleaning => RoomCleaning.fromJson(cleaning),
      _ => null,
    },
  );

  final String id;
  final String code;
  final RoomType type;

  /// Phòng ngừng dùng thì không xếp khách được.
  final bool active;

  /// `null`: không có gì chờ dọn.
  final RoomCleaning? cleaning;

  /// "302" là tầng 3. Mã không theo kiểu số thì gom vào tầng 0.
  int get floor => code.length > 2
      ? int.tryParse(code.substring(0, code.length - 2)) ?? 0
      : 0;
}

DateTime _time(Object? value) => parseHotelTime(value as String);
DateTime? _optionalTime(Object? value) => value == null ? null : _time(value);

/// Một phòng trong booking. Booking 3 phòng có 3 lượt.
class Stay {
  const Stay({
    required this.id,
    required this.type,
    required this.stayType,
    required this.startsAt,
    required this.endsAt,
    this.roomId,
    this.roomCode,
    this.status = StayStatus.reserved,
    this.checkedInAt,
    this.checkedOutAt,
    this.occupiedUntil,
  });

  factory Stay.fromJson(Map<String, Object?> json) => Stay(
    id: json['bookingRoomId'] as String,
    type: RoomType(json['roomTypeCode'] as String),
    stayType: StayType.values.firstWhere((t) => t.wire == json['stayType']),
    startsAt: _time(json['startsAt']),
    endsAt: _time(json['endsAt']),
    roomId: json['roomId'] as String?,
    roomCode: json['roomCode'] as String?,
    status: StayStatus.values.firstWhere((s) => s.wire == json['status']),
    checkedInAt: _optionalTime(json['checkedInAt']),
    checkedOutAt: _optionalTime(json['checkedOutAt']),
    occupiedUntil: _optionalTime(json['occupiedUntil']),
  );

  /// `bookingRoomId`, dùng cho mọi thao tác trên lượt ở.
  final String id;

  /// Hạng đã bán. Phòng thực tế có thể khác hạng.
  final RoomType type;
  final StayType stayType;
  final DateTime startsAt;
  final DateTime endsAt;
  final String? roomId;
  final String? roomCode;
  final StayStatus status;
  final DateTime? checkedInAt;
  final DateTime? checkedOutAt;

  /// Hết khoảng chiếm phòng database đã ghi (`booking_rooms.occupied`), gồm phút dọn
  /// chụp lúc thêm lượt. Chỉ để vẽ sơ đồ; null khi máy chủ cũ chưa trả.
  final DateTime? occupiedUntil;

  bool isOverdue(DateTime now) =>
      status == StayStatus.checkedIn && now.isAfter(endsAt);
}

/// Khách sạn thấy mã đơn, mã check-in và biệt danh. Họ tên chỉ có khi hai nút ẩn danh
/// cho phép (máy chủ quyết, xem backend `privacy/guest-privacy.ts`).
/// Không thêm điện thoại hay giấy tờ vào đây.
class Booking {
  const Booking({
    required this.id,
    required this.code,
    required this.channel,
    required this.createdAt,
    required this.stays,
    this.channelCode,
    this.channelIsMessaging,
    this.status = BookingStatus.confirmed,
    this.nickname,
    this.fullName,
    this.externalCode,
    this.waitingSince,
    this.checkinCode,
    this.quotedPriceVnd,
    this.nonRefundable = false,
    this.confirmedAt,
    this.cancelledBy,
    this.vacated = const [],
  });

  factory Booking.fromJson(Map<String, Object?> json) {
    final stays = (json['stays'] as List<Object?>).cast<Map<String, Object?>>();
    // Chuyển phòng tạo lượt mới; lượt cũ chỉ còn là lịch sử, không đếm thành phòng.
    final movedAway = {for (final s in stays) s['movedFromId']};
    return Booking(
      id: json['bookingId'] as String,
      code: json['code'] as String,
      channel: json['channelName'] as String,
      channelCode: json['channelCode'] as String?,
      channelIsMessaging: json['channelIsMessaging'] as bool?,
      createdAt: _time(json['createdAt']),
      status: BookingStatus.values.byName(json['status'] as String),
      nickname: json['guestNickname'] as String?,
      fullName: json['guestFullName'] as String?,
      externalCode: json['externalCode'] as String?,
      // Đơn quầy tự tạo có `ack: null`, không cần ai bấm nhận.
      waitingSince: switch (json['ack']) {
        {'status': 'waiting', 'waitingSince': final String since} => _time(
          since,
        ),
        _ => null,
      },
      checkinCode: json['checkinCode'] as String?,
      quotedPriceVnd: (json['quotedPriceVnd'] as num?)?.toInt(),
      nonRefundable: json['nonRefundable'] as bool? ?? false,
      confirmedAt: _optionalTime(json['confirmedAt']),
      cancelledBy: CancelledBy.values.asNameMap()[json['cancelledBy']],
      stays: [
        for (final s in stays)
          if (!movedAway.contains(s['bookingRoomId'])) Stay.fromJson(s),
      ],
      vacated: [
        for (final s in stays)
          if (movedAway.contains(s['bookingRoomId'])) Stay.fromJson(s),
      ],
    );
  }

  final String id;
  final String code;

  /// Tên kênh do máy chủ gửi kèm đơn, đúng cả khi kênh đó đã tắt.
  final String channel;

  /// Mã kênh (`g2j`, `walk_in`...). `null` khi máy chủ không gửi.
  final String? channelCode;

  /// Kênh nhắn tin (Zalo, Facebook, kênh nhắn tin thêm sau), theo cờ của kênh trên máy
  /// chủ. `null` khi máy chủ bản cũ không gửi.
  final bool? channelIsMessaging;

  /// Khách kênh nhắn tin trả thẳng khách sạn: đơn không hoàn tiền chưa thu thì không
  /// tính (câu 71, 86). Máy chủ bản cũ không gửi cờ thì theo mã Zalo, Facebook như trước.
  bool get paysHotel =>
      channelIsMessaging ?? const {'zalo', 'facebook'}.contains(channelCode);
  final DateTime createdAt;
  final BookingStatus status;
  final List<Stay> stays;

  /// Lượt đã chuyển đi phòng khác: không đếm thành phòng của đơn, nhưng phòng cũ
  /// còn bị chiếm tới hết giờ dọn.
  final List<Stay> vacated;
  final String? nickname;

  /// Họ tên khách. `null` khi đang ẩn danh hoặc đơn không có họ tên.
  final String? fullName;

  /// Mã đơn của kênh bán (kênh có `hasExternalCode`).
  final String? externalCode;

  /// Máy chủ chờ lễ tân nhận đơn từ lúc này. `null` là không chờ.
  final DateTime? waitingSince;

  bool get awaitingAck => waitingSince != null;

  /// 6 số khách đọc khi nhận phòng. Chỉ đơn khách đặt trên app, từ lúc xác nhận.
  /// Đơn huỷ vẫn giữ mã cũ nhưng mã đó có thể đã cấp cho đơn khác.
  final String? checkinCode;

  /// Giá app Khách đã báo lúc giữ chỗ, chỉ để tham khảo (chưa gồm giờ thêm, phụ thu).
  /// `null`: đơn không qua app Khách hoặc hạng chưa có giá.
  final int? quotedPriceVnd;

  /// Đơn không hoàn tiền (mục 12): huỷ hay không đến vẫn tính công nợ với kênh.
  final bool nonRefundable;

  /// Lúc xác nhận. `null`: chưa từng xác nhận (kể cả đơn huỷ khi còn giữ chỗ), hoặc
  /// máy chủ không gửi.
  final DateTime? confirmedAt;

  /// Bên huỷ đơn. `null`: chưa huỷ, hoặc chưa biết (đơn huỷ trước khi app hỏi).
  final CancelledBy? cancelledBy;

  /// Có biệt danh thì lấy biệt danh, không thì họ tên (nếu được thấy).
  String get guestLabel =>
      _present(nickname) ?? _present(fullName) ?? 'Khách ẩn danh';
  DateTime get firstStart =>
      stays.map((s) => s.startsAt).reduce((a, b) => a.isBefore(b) ? a : b);
}

String? _present(String? text) =>
    text == null || text.trim().isEmpty ? null : text;

/// Kênh bán đang bật, máy chủ gửi qua `GET /channels`. Kênh đã tắt không có ở đây.
class SaleChannel {
  const SaleChannel({
    required this.code,
    required this.name,
    required this.hasExternalCode,
    this.nonRefundableAllowed = true,
    this.isMessaging,
  });

  factory SaleChannel.fromJson(Map<String, Object?> json) => SaleChannel(
    code: json['code'] as String,
    name: json['name'] as String,
    hasExternalCode: json['hasExternalCode'] as bool,
    nonRefundableAllowed: json['nonRefundableAllowed'] as bool? ?? true,
    isMessaging: json['isMessaging'] as bool?,
  );

  final String code;
  final String name;

  /// Kênh cấp mã đơn riêng (G2J, EZ...): lễ tân nhập mã lúc xác nhận.
  final bool hasExternalCode;

  /// Chủ cho đánh dấu đơn không hoàn tiền của kênh này. Máy chủ bản cũ chưa gửi thì
  /// coi là được, máy chủ vẫn kiểm.
  final bool nonRefundableAllowed;

  /// Kênh nhắn tin. `null` khi máy chủ bản cũ không gửi.
  final bool? isMessaging;

  /// Như [Booking.paysHotel], cho đơn đang nhập.
  bool get paysHotel =>
      isMessaging ?? const {'zalo', 'facebook'}.contains(code);
}

/// Một hạng phòng trong `GET /bookings/availability`: số phòng còn bán được trong
/// suốt khoảng giờ đã hỏi. Máy chủ đã tính cả phút dọn và khách quá giờ.
/// Một ô của `GET /bookings/inventory`: hạng × block 30 phút. [sellable] là số
/// phòng còn bán được; các số khác là lý do vì sao không bán được.
class RoomTypeInventory {
  const RoomTypeInventory({
    required this.roomTypeId,
    required this.code,
    required this.name,
    required this.blockStart,
    required this.total,
    required this.booked,
    required this.held,
    required this.blocked,
    required this.overstay,
    required this.sellable,
  });

  factory RoomTypeInventory.fromJson(Map<String, Object?> json) =>
      RoomTypeInventory(
        roomTypeId: json['roomTypeId'] as String,
        code: json['code'] as String,
        name: json['name'] as String,
        blockStart: DateTime.parse(json['blockStart'] as String).toLocal(),
        total: json['total'] as int,
        booked: json['booked'] as int,
        held: json['held'] as int,
        blocked: json['blocked'] as int,
        overstay: json['overstay'] as int,
        sellable: json['sellable'] as int,
      );

  final String roomTypeId;
  final String code;
  final String name;
  final DateTime blockStart;
  final int total;
  final int booked;
  final int held;
  final int blocked;
  final int overstay;
  final int sellable;
}

class RoomTypeAvailability {
  const RoomTypeAvailability({
    required this.roomTypeId,
    required this.code,
    required this.name,
    required this.available,
  });

  factory RoomTypeAvailability.fromJson(Map<String, Object?> json) =>
      RoomTypeAvailability(
        roomTypeId: json['roomTypeId'] as String,
        code: json['code'] as String,
        name: json['name'] as String,
        available: json['available'] as int,
      );

  final String roomTypeId;
  final String code;
  final String name;
  final int available;
}

/// Giữ chỗ vừa tạo (`POST /bookings`): phải xác nhận trước [expiresAt].
class HeldBooking {
  const HeldBooking({
    required this.bookingId,
    required this.code,
    this.expiresAt,
  });

  factory HeldBooking.fromJson(Map<String, Object?> json) => HeldBooking(
    bookingId: json['bookingId'] as String,
    code: json['code'] as String,
    expiresAt: _time(json['holdExpiresAt']),
  );

  final String bookingId;
  final String code;

  /// `null` khi không biết (đơn tìm lại sau khi mất mạng).
  final DateTime? expiresAt;
}
