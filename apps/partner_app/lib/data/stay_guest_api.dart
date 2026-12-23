import 'api_client.dart';
import 'hotel_time.dart';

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

/// Trạng thái khai lưu trú (backend `DECLARATION_STATUSES`, mục 5).
const stayDeclarationLabels = {
  'not_declared': 'Chưa khai',
  'declared': 'Đã khai',
  'outdated': 'Đã khai, hồ sơ đã sửa: cần khai lại',
};

String _declarationStatus(Object? value) {
  final status = value as String;
  if (!stayDeclarationLabels.containsKey(status)) {
    throw const FormatException('unknown declaration status');
  }
  return status;
}

DateTime? _time(Object? value) =>
    value == null ? null : parseHotelTime(value as String);

/// Một người đã nhập ở lượt ở. Không có dữ liệu khách, chỉ trường còn thiếu và
/// trạng thái khai.
class StayGuestSummary {
  const StayGuestSummary({
    required this.id,
    required this.missingFields,
    this.declarationStatus = 'not_declared',
    this.declaredAt,
    this.updatedAt,
  });

  factory StayGuestSummary.fromJson(Map<String, Object?> json) =>
      StayGuestSummary(
        id: json['id'] as String,
        missingFields: [
          for (final f in json['missingFields'] as List<Object?>) f as String,
        ],
        declarationStatus: _declarationStatus(json['declarationStatus']),
        declaredAt: _time(json['declaredAt']),
        updatedAt: json['updatedAt'] as String?,
      );

  final String id;
  final List<String> missingFields;

  /// `not_declared`, `declared` hoặc `outdated` ([stayDeclarationLabels]).
  final String declarationStatus;

  /// Lần khai cuối, `null` khi chưa khai.
  final DateTime? declaredAt;

  /// Bản hồ sơ đang thấy, nguyên chuỗi máy chủ trả: gửi lại khi đánh dấu đã khai.
  final String? updatedAt;

  bool get declared => declarationStatus == 'declared';
}

/// Một người còn thiếu khai. Không có dữ liệu khách: chỉ thứ tự trong lượt ở.
class PendingGuest {
  const PendingGuest({
    required this.id,
    required this.position,
    required this.missingFields,
    required this.declarationStatus,
    this.updatedAt,
  });

  factory PendingGuest.fromJson(Map<String, Object?> json) {
    final status = _declarationStatus(json['declarationStatus']);
    if (status == 'declared') throw const FormatException('declared');
    return PendingGuest(
      id: json['id'] as String,
      position: json['position'] as int,
      missingFields: [
        for (final f in json['missingFields'] as List<Object?>) f as String,
      ],
      declarationStatus: status,
      updatedAt: json['updatedAt'] as String?,
    );
  }

  final String id;

  /// "Khách 1", "Khách 2"... như trong hộp thoại hồ sơ.
  final int position;
  final List<String> missingFields;
  final String declarationStatus;

  /// Như [StayGuestSummary.updatedAt]. Máy chủ bản cũ không trả.
  final String? updatedAt;
}

/// Một phòng còn người chưa khai, hoặc chưa nhập hồ sơ nào ([guestCount] = 0).
class PendingStay {
  const PendingStay({
    required this.bookingRoomId,
    required this.bookingCode,
    required this.roomCode,
    required this.checkedInAt,
    required this.checkedOutAt,
    required this.guestCount,
    required this.guests,
  });

  factory PendingStay.fromJson(Map<String, Object?> json) => PendingStay(
    bookingRoomId: json['bookingRoomId'] as String,
    bookingCode: json['bookingCode'] as String,
    roomCode: json['roomCode'] as String,
    checkedInAt: _time(json['checkedInAt'])!,
    checkedOutAt: _time(json['checkedOutAt']),
    guestCount: json['guestCount'] as int,
    guests: [
      for (final g in json['guests'] as List<Object?>)
        PendingGuest.fromJson(g as Map<String, Object?>),
    ],
  );

  final String bookingRoomId;
  final String bookingCode;
  final String roomCode;
  final DateTime checkedInAt;
  final DateTime? checkedOutAt;
  final int guestCount;
  final List<PendingGuest> guests;
}

class PendingDeclarations {
  const PendingDeclarations({required this.stays, required this.truncated});

  final List<PendingStay> stays;

  /// Máy chủ chỉ trả một phần (quá giới hạn một lần tải).
  final bool truncated;
}

class StayGuestList {
  const StayGuestList({required this.guests});

  final List<StayGuestSummary> guests;
}

/// Hồ sơ đầy đủ. Chỉ giữ trong hộp thoại đang mở, không lưu vào store hay ghi log.
class StayGuest {
  const StayGuest({required this.id, required this.profile, this.updatedAt});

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
    return StayGuest(
      id: json['id'] as String,
      profile: read,
      updatedAt: json['updatedAt'] as String?,
    );
  }

  final String id;
  final Map<String, String?> profile;

  /// Bản hồ sơ đang mở, gửi lại khi lưu để không ghi đè người khác vừa sửa.
  final String? updatedAt;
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

  /// [seen]: `updatedAt` của bản đang mở. Hồ sơ đã bị người khác sửa thì máy chủ
  /// trả `409 stay_guest_changed`, không ghi đè.
  Future<StayGuest> update(
    String id,
    Map<String, String?> profile, {
    String? seen,
  });

  /// Đánh dấu đã khai với bản hồ sơ [seen] (`409 stay_guest_changed` khi đã đổi).
  /// Gọi lại khi hồ sơ chưa đổi thì máy chủ không ghi thêm, nên gửi lại sau lỗi
  /// mạng là an toàn.
  Future<StayGuestSummary> declare(String id, {String? seen});

  /// Xoá cứng hồ sơ nhập nhầm, chỉ chủ. Hồ sơ đã đánh dấu khai thì máy chủ trả
  /// `409 stay_guest_declared`.
  Future<void> delete(String id);

  /// Phòng còn người chưa khai. [past] = khách đã trả phòng (chủ, quản lý).
  Future<PendingDeclarations> pending({bool past = false});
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
  Future<StayGuest> update(
    String id,
    Map<String, String?> profile, {
    String? seen,
  }) async => _parse(
    await client.put('stay-guests/${Uri.encodeComponent(id)}', {
      ...profile,
      'expectedUpdatedAt': ?seen,
    }),
    StayGuest.fromJson,
  );

  @override
  Future<StayGuestSummary> declare(String id, {String? seen}) async => _parse(
    await client.post('stay-guests/${Uri.encodeComponent(id)}/declaration', {
      'expectedUpdatedAt': ?seen,
    }),
    StayGuestSummary.fromJson,
  );

  @override
  Future<void> delete(String id) async {
    await client.delete('stay-guests/${Uri.encodeComponent(id)}');
  }

  @override
  Future<PendingDeclarations> pending({bool past = false}) async => _parse(
    await client.get(
      'stay-declarations/pending',
      past ? const {'scope': 'past'} : null,
    ),
    (json) => PendingDeclarations(
      stays: [
        for (final s in json['stays'] as List<Object?>)
          PendingStay.fromJson(s as Map<String, Object?>),
      ],
      truncated: json['truncated'] as bool,
    ),
  );
}
