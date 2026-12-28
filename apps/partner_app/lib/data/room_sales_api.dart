import 'api_client.dart';
import 'hotel_time.dart';

/// Phòng đang khoá tạm, app Khách không bán (backend `RoomLockView`).
class RoomLock {
  const RoomLock({
    required this.roomId,
    required this.roomCode,
    this.lockedAt,
    this.lockedByName,
  });

  factory RoomLock.fromJson(Map<String, Object?> json) {
    final at = json['lockedAt'] as String?;
    final by = json['lockedBy'] as Map<String, Object?>?;
    return RoomLock(
      roomId: json['roomId'] as String,
      roomCode: json['roomCode'] as String,
      lockedAt: at == null ? null : parseHotelTime(at),
      lockedByName: by?['displayName'] as String?,
    );
  }

  final String roomId;
  final String roomCode;
  final DateTime? lockedAt;
  final String? lockedByName;
}

/// Một lần nhập số phòng mở bán.
class SaleCap {
  const SaleCap({
    required this.rooms,
    required this.startsAt,
    required this.endsAt,
  });

  factory SaleCap.fromJson(Map<String, Object?> json) => SaleCap(
    rooms: json['rooms'] as int,
    startsAt: parseHotelTime(json['startsAt'] as String),
    endsAt: parseHotelTime(json['endsAt'] as String),
  );

  final int rooms;
  final DateTime startsAt;
  final DateTime endsAt;
}

class SaleCapType {
  const SaleCapType({
    required this.roomTypeId,
    required this.code,
    required this.name,
    required this.latest,
    required this.enteredToday,
  });

  factory SaleCapType.fromJson(Map<String, Object?> json) {
    final latest = json['latest'] as Map<String, Object?>?;
    return SaleCapType(
      roomTypeId: json['roomTypeId'] as String,
      code: json['code'] as String,
      name: json['name'] as String,
      latest: latest == null ? null : SaleCap.fromJson(latest),
      enteredToday: json['enteredToday'] as bool,
    );
  }

  final String roomTypeId;
  final String code;
  final String name;

  /// Lần nhập gần nhất, `null` khi chưa nhập lần nào.
  final SaleCap? latest;
  final bool enteredToday;
}

class SaleCaps {
  const SaleCaps({required this.today, required this.types});

  factory SaleCaps.fromJson(Map<String, Object?> json) => SaleCaps(
    today: DateTime.parse('${json['today']}T00:00:00Z'),
    types: (json['types'] as List<Object?>)
        .cast<Map<String, Object?>>()
        .map(SaleCapType.fromJson)
        .toList(),
  );

  /// Ngày hôm nay theo giờ khách sạn (chỉ phần ngày).
  final DateTime today;
  final List<SaleCapType> types;
}

/// Kết quả khoá: [created] là lần này có tạo khoá mới không; chỉ khi có thì mới được
/// hoàn tác, và [lockedAt] là giờ khoá để gửi kèm lệnh hoàn tác.
class RoomLockResult {
  const RoomLockResult({required this.created, this.lockedAt});

  final bool created;
  final DateTime? lockedAt;
}

/// Trần số phòng mở bán, giống `MAX_SALE_CAP_ROOMS` của backend.
const maxSaleCapRooms = 1000;

/// Khoá tạm phòng và số phòng mở bán cho app Khách. Lỗi ném [ApiException].
abstract interface class RoomSalesApi {
  /// Chỉ các phòng đang khoá.
  Future<List<RoomLock>> roomLocks();
  Future<RoomLockResult> lockRoom(String roomId);
  Future<void> unlockRoom(String roomId);

  /// Hoàn tác đúng lần khoá vừa tạo; máy chủ từ chối nếu khoá đã đổi.
  Future<void> undoRoomLock(String roomId, DateTime lockedAt);
  Future<SaleCaps> saleCaps();
  Future<void> setSaleCap({
    required String roomTypeId,
    required DateTime startsAt,
    required DateTime endsAt,
    required int rooms,
  });
}

class HttpRoomSalesApi implements RoomSalesApi {
  HttpRoomSalesApi(this.client);

  final ApiClient client;

  @override
  Future<List<RoomLock>> roomLocks() async =>
      (await client.get('room-locks') as List<Object?>)
          .cast<Map<String, Object?>>()
          .map(RoomLock.fromJson)
          .toList();

  @override
  Future<RoomLockResult> lockRoom(String roomId) async {
    final json = await client.put(
      'room-locks/${Uri.encodeComponent(roomId)}',
      const {},
    ) as Map<String, Object?>;
    final at = json['lockedAt'] as String?;
    return RoomLockResult(
      // Máy chủ cũ không có trường này: coi như chưa tạo, không hiện hoàn tác.
      created: json['created'] == true,
      lockedAt: at == null ? null : parseHotelTime(at),
    );
  }

  @override
  Future<void> undoRoomLock(String roomId, DateTime lockedAt) async {
    await client.post('room-locks/${Uri.encodeComponent(roomId)}/undo', {
      'lockedAt': hotelInstant(lockedAt),
    });
  }

  @override
  Future<void> unlockRoom(String roomId) =>
      client.delete('room-locks/${Uri.encodeComponent(roomId)}');

  @override
  Future<SaleCaps> saleCaps() async =>
      SaleCaps.fromJson(await client.get('sale-caps') as Map<String, Object?>);

  @override
  Future<void> setSaleCap({
    required String roomTypeId,
    required DateTime startsAt,
    required DateTime endsAt,
    required int rooms,
  }) => client.post('sale-caps', {
    'roomTypeId': roomTypeId,
    'startsAt': hotelInstant(startsAt),
    'endsAt': hotelInstant(endsAt),
    'rooms': rooms,
  });
}
