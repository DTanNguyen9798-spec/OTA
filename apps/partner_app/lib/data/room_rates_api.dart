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

/// Giá riêng của một hạng: theo khoảng ngày, thứ trong tuần hoặc khung giờ
/// (backend `hotel/rate-rules`). Chỉ áp cho giá app Khách.
class RateRuleInput {
  const RateRuleInput({
    required this.roomTypeId,
    required this.name,
    this.dateFrom,
    this.dateTo,
    this.weekdays,
    this.timeFrom,
    this.timeTo,
    required this.rate,
  });

  final String roomTypeId;
  final String name;

  /// "YYYY-MM-DD"; `null` cả hai khi không theo ngày.
  final String? dateFrom;
  final String? dateTo;

  /// 1..7, 1 là Thứ Hai; `null` khi không theo thứ.
  final List<int>? weekdays;

  /// "HH:MM"; `null` cả hai khi không theo giờ. [timeTo] nhỏ hơn [timeFrom] là
  /// qua nửa đêm.
  final String? timeFrom;
  final String? timeTo;
  final RoomRate rate;

  Map<String, Object?> toJson() => {
    'roomTypeId': roomTypeId,
    'name': name,
    'dateFrom': dateFrom,
    'dateTo': dateTo,
    'weekdays': weekdays,
    'timeFrom': timeFrom,
    'timeTo': timeTo,
    ...rate.toJson(),
  };
}

/// Giá riêng đã lưu.
class RateRule extends RateRuleInput {
  const RateRule({
    required this.id,
    required this.updatedAt,
    required super.roomTypeId,
    required super.name,
    super.dateFrom,
    super.dateTo,
    super.weekdays,
    super.timeFrom,
    super.timeTo,
    required super.rate,
  });

  factory RateRule.fromJson(Map<String, Object?> json) => RateRule(
    id: json['id'] as String,
    updatedAt: json['updatedAt'] as String,
    roomTypeId: json['roomTypeId'] as String,
    name: json['name'] as String,
    dateFrom: json['dateFrom'] as String?,
    dateTo: json['dateTo'] as String?,
    weekdays: (json['weekdays'] as List<Object?>?)?.cast<int>().toList(),
    timeFrom: json['timeFrom'] as String?,
    timeTo: json['timeTo'] as String?,
    rate: RoomRate.fromJson(json),
  );

  final String id;

  /// Giữ nguyên chuỗi của máy chủ để gửi lại làm `expectedUpdatedAt`.
  final String updatedAt;
}

/// Máy chủ báo giá riêng đã bị sửa từ nơi khác.
const rateRuleChanged = 'rate_rule_changed';

/// Khoảng hợp lệ, giống `ROOM_RATE_LIMITS` của backend.
const roomRateLimits = (
  hourFirstHours: (min: 1, max: 24),
  vnd: (min: 0, max: 1000000000),
);

/// Bảng giá theo hạng phòng (backend `hotel/room-rates`). Lỗi ném [ApiException].
abstract interface class RoomRatesApi {
  Future<List<RoomTypeRate>> roomRates();

  /// Đổi tên hiển thị của hạng (mã hạng không đổi); trả tên máy chủ đã lưu.
  Future<String> renameRoomType(String roomTypeId, String name);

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

  /// Giá riêng của mọi hạng.
  Future<List<RateRule>> rateRules();

  Future<void> createRateRule(RateRuleInput rule);

  /// [expectedUpdatedAt] là bản người sửa đang thấy; đã đổi thì máy chủ trả 409
  /// [rateRuleChanged].
  Future<void> updateRateRule(
    String id,
    RateRuleInput rule, {
    required String expectedUpdatedAt,
  });

  Future<void> deleteRateRule(String id);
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
  Future<String> renameRoomType(String roomTypeId, String name) async =>
      (await client.patch(
            'hotel/room-types/${Uri.encodeComponent(roomTypeId)}',
            {'name': name},
          ) as Map<String, Object?>)['name']
          as String;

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

  @override
  Future<List<RateRule>> rateRules() async =>
      (await client.get('hotel/rate-rules') as List<Object?>)
          .cast<Map<String, Object?>>()
          .map(RateRule.fromJson)
          .toList();

  @override
  Future<void> createRateRule(RateRuleInput rule) async {
    await client.post('hotel/rate-rules', rule.toJson());
  }

  @override
  Future<void> updateRateRule(
    String id,
    RateRuleInput rule, {
    required String expectedUpdatedAt,
  }) async {
    await client.put('hotel/rate-rules/${Uri.encodeComponent(id)}', {
      ...rule.toJson(),
      'expectedUpdatedAt': expectedUpdatedAt,
    });
  }

  @override
  Future<void> deleteRateRule(String id) async {
    await client.delete('hotel/rate-rules/${Uri.encodeComponent(id)}');
  }
}
