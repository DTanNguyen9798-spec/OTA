import 'api_client.dart';

/// Trường hồ sơ khai lưu trú, đúng thứ tự backend `STAY_GUEST_FIELDS`.
const stayGuestFields = [
  'fullName',
  'birthDate',
  'gender',
  'documentType',
  'documentNumber',
  'nationality',
  'address',
  'phone',
];

const stayGuestFieldLabels = {
  'fullName': 'Họ tên',
  'birthDate': 'Ngày sinh',
  'gender': 'Giới tính',
  'documentType': 'Loại giấy tờ',
  'documentNumber': 'Số giấy tờ',
  'nationality': 'Quốc tịch',
  'address': 'Địa chỉ',
  'phone': 'Điện thoại',
};

/// Một người đã nhập ở lượt ở. Không có dữ liệu khách, chỉ trường còn thiếu.
class StayGuestSummary {
  const StayGuestSummary({required this.id, required this.missingFields});

  factory StayGuestSummary.fromJson(Map<String, Object?> json) =>
      StayGuestSummary(
        id: json['id'] as String,
        missingFields: (json['missingFields'] as List<Object?>)
            .cast<String>()
            .toList(),
      );

  final String id;
  final List<String> missingFields;
}

class StayGuestList {
  const StayGuestList({
    required this.guests,
    required this.encryptionAvailable,
  });

  final List<StayGuestSummary> guests;

  /// false: máy chủ chưa có khoá mã hoá, chưa nhập hay xem được.
  final bool encryptionAvailable;
}

/// Hồ sơ đầy đủ. Chỉ giữ trong hộp thoại đang mở, không lưu vào store hay ghi log.
class StayGuest {
  const StayGuest({required this.id, required this.profile});

  factory StayGuest.fromJson(Map<String, Object?> json) {
    final profile = json['profile'] as Map<String, Object?>;
    return StayGuest(
      id: json['id'] as String,
      profile: {for (final f in stayGuestFields) f: profile[f] as String?},
    );
  }

  final String id;
  final Map<String, String?> profile;
}

/// Hồ sơ khai lưu trú (backend `stay-guests`). Lỗi ném [ApiException].
abstract interface class StayGuestApi {
  Future<StayGuestList> list(String bookingRoomId);

  /// Mỗi lần gọi máy chủ ghi nhật ký "đã xem".
  Future<StayGuest> view(String id);

  Future<StayGuest> create(String bookingRoomId, Map<String, String?> profile);

  Future<StayGuest> update(String id, Map<String, String?> profile);
}

class HttpStayGuestApi implements StayGuestApi {
  HttpStayGuestApi(this.client);

  final ApiClient client;

  @override
  Future<StayGuestList> list(String bookingRoomId) async {
    final json = await client.get(
      'booking-rooms/${Uri.encodeComponent(bookingRoomId)}/guests',
    ) as Map<String, Object?>;
    return StayGuestList(
      guests: (json['guests'] as List<Object?>)
          .cast<Map<String, Object?>>()
          .map(StayGuestSummary.fromJson)
          .toList(),
      encryptionAvailable: json['encryptionAvailable'] as bool,
    );
  }

  @override
  Future<StayGuest> view(String id) async => StayGuest.fromJson(
    await client.get('stay-guests/${Uri.encodeComponent(id)}')
        as Map<String, Object?>,
  );

  @override
  Future<StayGuest> create(
    String bookingRoomId,
    Map<String, String?> profile,
  ) async => StayGuest.fromJson(
    await client.post(
      'booking-rooms/${Uri.encodeComponent(bookingRoomId)}/guests',
      profile,
    ) as Map<String, Object?>,
  );

  @override
  Future<StayGuest> update(String id, Map<String, String?> profile) async =>
      StayGuest.fromJson(
        await client.put('stay-guests/${Uri.encodeComponent(id)}', profile)
            as Map<String, Object?>,
      );
}
