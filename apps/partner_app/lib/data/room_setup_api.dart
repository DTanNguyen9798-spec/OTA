import 'api_client.dart';

/// Hạng phòng của khách sạn, để thêm phòng vào đúng hạng.
class SetupRoomType {
  const SetupRoomType({
    required this.id,
    required this.code,
    required this.name,
    this.description = '',
    this.amenities = const [],
  });

  final String id;
  final String code;
  final String name;

  /// Rỗng: chưa nhập. App Khách hiện cho khách.
  final String description;
  final List<String> amenities;
}

/// Mô tả, tiện ích đã bị người khác sửa sau lúc người dùng mở ra xem.
const roomTypeInfoChanged = 'room_type_info_changed';

/// Thêm hạng phòng và phòng, sửa tên, mô tả, tiện ích của hạng, sửa mã, đổi hạng, ngừng và
/// bật lại phòng (backend
/// `hotel/room-types`, `hotel/rooms`; quyền `manageRooms`). Lỗi ném [ApiException]; trùng mã là 409
/// `room_type_code_taken`, `room_code_taken`; không ngừng được là 409
/// `room_in_use`, `room_needed_for_bookings`; không đổi hạng được là 409 `room_has_stays`,
/// `room_locked`, `room_needed_for_bookings`; người khác vừa sửa là 409 `room_changed`,
/// [roomTypeInfoChanged].
abstract interface class RoomSetupApi {
  /// Mọi hạng của khách sạn, theo thứ tự hiện, kể cả hạng chưa có phòng.
  Future<List<SetupRoomType>> roomTypes();

  Future<void> createRoomType({required String code, required String name});

  Future<void> createRoom({required String roomTypeId, required String code});

  /// Chỉ đổi tên hiển thị, mã hạng giữ nguyên.
  Future<void> renameRoomType({
    required String roomTypeId,
    required String name,
  });

  /// Chỉ gửi trường khác `null` (trường không gửi giữ nguyên); [description] rỗng là xoá mô
  /// tả, [amenities] thay cả danh sách. [seen] là hạng người sửa đang thấy: máy chủ đã khác
  /// thì 409 [roomTypeInfoChanged].
  Future<void> updateRoomTypeInfo({
    required SetupRoomType seen,
    String? description,
    List<String>? amenities,
  });

  /// Chỉ gửi trường khác `null`; [active] `false` là ngừng phòng, `true` là bật lại.
  Future<void> updateRoom({
    required String roomId,
    String? code,
    String? roomTypeId,
    bool? active,
  });
}

class HttpRoomSetupApi implements RoomSetupApi {
  HttpRoomSetupApi(this.client);

  final ApiClient client;

  /// Không có route riêng liệt kê hạng: `hotel/room-rates` trả đủ mọi hạng.
  @override
  Future<List<SetupRoomType>> roomTypes() async => [
    for (final json in (await client.get(
      'hotel/room-rates',
    ) as List<Object?>).cast<Map<String, Object?>>())
      SetupRoomType(
        id: json['roomTypeId'] as String,
        code: json['code'] as String,
        name: json['name'] as String,
        description: json['description'] as String? ?? '',
        amenities: [
          ...(json['amenities'] as List<Object?>? ?? const []).cast<String>(),
        ],
      ),
  ];

  @override
  Future<void> createRoomType({
    required String code,
    required String name,
  }) async {
    await client.post('hotel/room-types', {'code': code, 'name': name});
  }

  @override
  Future<void> createRoom({
    required String roomTypeId,
    required String code,
  }) async {
    await client.post('hotel/rooms', {'roomTypeId': roomTypeId, 'code': code});
  }

  @override
  Future<void> renameRoomType({
    required String roomTypeId,
    required String name,
  }) async {
    await client.patch('hotel/room-types/${Uri.encodeComponent(roomTypeId)}', {
      'name': name,
    });
  }

  @override
  Future<void> updateRoomTypeInfo({
    required SetupRoomType seen,
    String? description,
    List<String>? amenities,
  }) async {
    await client.patch('hotel/room-types/${Uri.encodeComponent(seen.id)}', {
      'description': ?description,
      'amenities': ?amenities,
      'expected': {
        'description': seen.description,
        'amenities': seen.amenities,
      },
    });
  }

  @override
  Future<void> updateRoom({
    required String roomId,
    String? code,
    String? roomTypeId,
    bool? active,
  }) async {
    await client.patch('hotel/rooms/${Uri.encodeComponent(roomId)}', {
      'code': ?code,
      'roomTypeId': ?roomTypeId,
      'isActive': ?active,
    });
  }
}
