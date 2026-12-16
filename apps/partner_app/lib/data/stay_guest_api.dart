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

/// Giá trị hợp lệ của trường chọn, khớp backend `stay-guest.schemas.ts` và các
/// mục trong hộp thoại.
const stayGuestChoices = {
  'gender': {'male', 'female'},
  'documentType': {'cccd', 'passport', 'other'},
};

/// Một người đã nhập ở lượt ở. Không có dữ liệu khách, chỉ trường còn thiếu.
class StayGuestSummary {
  const StayGuestSummary({required this.id, required this.missingFields});

  factory StayGuestSummary.fromJson(Map<String, Object?> json) =>
      StayGuestSummary(
        id: json['id'] as String,
        missingFields: [
          for (final f in json['missingFields'] as List<Object?>) f as String,
        ],
      );

  final String id;
  final List<String> missingFields;
}

class StayGuestList {
  const StayGuestList({required this.guests});

  final List<StayGuestSummary> guests;
}

/// Hồ sơ đầy đủ. Chỉ giữ trong hộp thoại đang mở, không lưu vào store hay ghi log.
class StayGuest {
  const StayGuest({required this.id, required this.profile});

  /// Máy chủ luôn trả đủ mọi trường. Thiếu trường hay giá trị lạ thì coi là sai
  /// dạng: nếu điền `null` rồi lưu (ghi đè cả hồ sơ) sẽ xoá dữ liệu đang có.
  factory StayGuest.fromJson(Map<String, Object?> json) {
    final profile = json['profile'] as Map<String, Object?>;
    final read = <String, String?>{};
    for (final f in stayGuestFields) {
      if (!profile.containsKey(f)) throw const FormatException('missing field');
      final value = profile[f] as String?;
      final allowed = stayGuestChoices[f];
      if (value != null && allowed != null && !allowed.contains(value)) {
        throw const FormatException('unknown value');
      }
      read[f] = value;
    }
    return StayGuest(id: json['id'] as String, profile: read);
  }

  final String id;
  final Map<String, String?> profile;
}

/// Máy chủ trả 2xx nhưng JSON sai dạng (thiếu trường, sai kiểu). Với lệnh ghi
/// thì chưa rõ máy chủ đã lưu hay chưa ([ApiException.outcomeUnknown]).
const _badData = ApiException(
  'Dữ liệu từ máy chủ không đúng. Thử lại sau.',
  statusCode: 200,
  errorCode: ApiException.invalidResponseCode,
);

/// Đọc phản hồi; sai dạng thì ném [_badData]. Không ghi log: có dữ liệu khách.
T _parse<T>(Object? json, T Function(Map<String, Object?> json) read) {
  try {
    return read(json as Map<String, Object?>);
  } on TypeError {
    throw _badData;
  } on FormatException {
    throw _badData;
  }
}

/// Hồ sơ khai lưu trú (backend `stay-guests`). Lỗi ném [ApiException], kể cả
/// khi phản hồi sai dạng.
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
  Future<StayGuestList> list(String bookingRoomId) async => _parse(
    await client.get(
      'booking-rooms/${Uri.encodeComponent(bookingRoomId)}/guests',
    ),
    (json) => StayGuestList(
      guests: (json['guests'] as List<Object?>)
          .map((g) => StayGuestSummary.fromJson(g as Map<String, Object?>))
          .toList(),
    ),
  );

  @override
  Future<StayGuest> view(String id) async => _parse(
    await client.get('stay-guests/${Uri.encodeComponent(id)}'),
    StayGuest.fromJson,
  );

  @override
  Future<StayGuest> create(
    String bookingRoomId,
    Map<String, String?> profile,
  ) async => _parse(
    await client.post(
      'booking-rooms/${Uri.encodeComponent(bookingRoomId)}/guests',
      profile,
    ),
    StayGuest.fromJson,
  );

  @override
  Future<StayGuest> update(String id, Map<String, String?> profile) async =>
      _parse(
        await client.put('stay-guests/${Uri.encodeComponent(id)}', profile),
        StayGuest.fromJson,
      );
}
