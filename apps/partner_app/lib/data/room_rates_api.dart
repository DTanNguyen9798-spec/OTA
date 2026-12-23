import 'api_client.dart';

/// Giá thường của một hạng phòng (backend `RoomRate`, bảng `room_type_rates`).
class RoomRate {
  const RoomRate({
    required this.hourFirstHours,
    required this.hourFirstVnd,
    required this.hourExtraVnd,
    required this.nightVnd,
    required this.dayVnd,
  });

  factory RoomRate.fromJson(Map<String, Object?> json) => RoomRate(
    hourFirstHours: json['hourFirstHours'] as int,
    hourFirstVnd: json['hourFirstVnd'] as int,
    hourExtraVnd: json['hourExtraVnd'] as int,
    nightVnd: json['nightVnd'] as int,
    dayVnd: json['dayVnd'] as int,
  );

  /// Số giờ của gói giờ đầu.
  final int hourFirstHours;
  final int hourFirstVnd;

  /// Giá mỗi giờ thêm sau gói đầu.
  final int hourExtraVnd;
  final int nightVnd;
  final int dayVnd;

  /// Đủ năm trường: máy chủ thay cả dòng giá.
  Map<String, Object?> toJson() => {
    'hourFirstHours': hourFirstHours,
    'hourFirstVnd': hourFirstVnd,
    'hourExtraVnd': hourExtraVnd,
    'nightVnd': nightVnd,
    'dayVnd': dayVnd,
  };
}

/// Hạng phòng kèm giá. [rate] `null` khi hạng chưa có giá.
class RoomTypeRate {
  const RoomTypeRate({
    required this.roomTypeId,
    required this.code,
    required this.name,
    required this.rate,
  });

  factory RoomTypeRate.fromJson(Map<String, Object?> json) {
    final rate = json['rate'];
    return RoomTypeRate(
      roomTypeId: json['roomTypeId'] as String,
      code: json['code'] as String,
      name: json['name'] as String,
      rate: rate == null
          ? null
          : RoomRate.fromJson(rate as Map<String, Object?>),
    );
  }

  final String roomTypeId;
  final String code;
  final String name;
  final RoomRate? rate;
}

/// Khoảng hợp lệ, giống `ROOM_RATE_LIMITS` của backend.
const roomRateLimits = (
  hourFirstHours: (min: 1, max: 24),
  vnd: (min: 0, max: 1000000000),
);

/// Bảng giá theo hạng phòng (backend `hotel/room-rates`). Lỗi ném [ApiException].
abstract interface class RoomRatesApi {
  Future<List<RoomTypeRate>> roomRates();

  /// Thêm mới hoặc thay cả dòng giá của hạng; trả hạng kèm giá mới. [expected] là
  /// giá người sửa đang thấy (`null` = chưa có giá); giá đã đổi thì máy chủ trả 409
  /// `price_changed`.
  Future<RoomTypeRate> updateRoomRate(
    String roomTypeId,
    RoomRate rate, {
    required RoomRate? expected,
  });

  /// Đưa hạng về "chưa có giá"; trả hạng với `rate` là `null`. [expected] là giá
  /// người xoá đang thấy; giá đã đổi thì máy chủ trả 409 `price_changed`.
  Future<RoomTypeRate> deleteRoomRate(
    String roomTypeId, {
    required RoomRate expected,
  });
}

class HttpRoomRatesApi implements RoomRatesApi {
  HttpRoomRatesApi(this.client);

  final ApiClient client;

  @override
  Future<List<RoomTypeRate>> roomRates() async =>
      (await client.get('hotel/room-rates') as List<Object?>)
          .cast<Map<String, Object?>>()
          .map(RoomTypeRate.fromJson)
          .toList();

  @override
  Future<RoomTypeRate> updateRoomRate(
    String roomTypeId,
    RoomRate rate, {
    required RoomRate? expected,
  }) async => RoomTypeRate.fromJson(
    await client.put('hotel/room-rates/${Uri.encodeComponent(roomTypeId)}', {
      ...rate.toJson(),
      'expected': expected?.toJson(),
    }) as Map<String, Object?>,
  );

  @override
  Future<RoomTypeRate> deleteRoomRate(
    String roomTypeId, {
    required RoomRate expected,
  }) async {
    // Thứ tự năm số giống `RATE_KEYS` của backend.
    final seen = [
      expected.hourFirstHours,
      expected.hourFirstVnd,
      expected.hourExtraVnd,
      expected.nightVnd,
      expected.dayVnd,
    ].join(',');
    return RoomTypeRate.fromJson(
      await client.delete(
        'hotel/room-rates/${Uri.encodeComponent(roomTypeId)}?expected=$seen',
      ) as Map<String, Object?>,
    );
  }
}
