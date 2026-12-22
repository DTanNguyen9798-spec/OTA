import 'api_client.dart';

/// Loại khớp máy chủ trả (backend `guest-lookup.schemas.ts`).
const guestLookupKindLabels = {
  'document': 'Giấy tờ',
  'phone': 'Điện thoại',
  'nickname': 'Biệt danh',
};

/// Một đơn cũ khớp. Không có điện thoại hay giấy tờ; họ tên `null` khi ẩn danh.
class GuestLookupHit {
  const GuestLookupHit({
    required this.bookingId,
    required this.bookingCode,
    required this.guestNickname,
    required this.guestFullName,
    required this.guestAnonymous,
    required this.lastStayAt,
    required this.roomCode,
    required this.matchedBy,
    this.stayGuestIds = const [],
  });

  factory GuestLookupHit.fromJson(Map<String, Object?> json) {
    final matchedBy = [
      for (final k in json['matchedBy'] as List<Object?>) k as String,
    ];
    if (matchedBy.any((k) => !guestLookupKindLabels.containsKey(k))) {
      throw const FormatException('unknown kind');
    }
    return GuestLookupHit(
      bookingId: json['bookingId'] as String,
      bookingCode: json['bookingCode'] as String,
      guestNickname: json['guestNickname'] as String?,
      guestFullName: json['guestFullName'] as String?,
      guestAnonymous: json['guestAnonymous'] as bool,
      lastStayAt: DateTime.parse(json['lastStayAt'] as String).toLocal(),
      roomCode: json['roomCode'] as String?,
      matchedBy: matchedBy,
      stayGuestIds: [
        for (final id in json['stayGuestIds'] as List<Object?>) id as String,
      ],
    );
  }

  final String bookingId;
  final String bookingCode;
  final String? guestNickname;
  final String? guestFullName;
  final bool guestAnonymous;
  final DateTime lastStayAt;
  final String? roomCode;
  final List<String> matchedBy;

  /// Hồ sơ lưu trú khớp giấy tờ hoặc điện thoại (khớp biệt danh thì không có).
  /// Chỉ là id; mở xem qua `StayGuestApi.view`, máy chủ kiểm quyền và ghi nhật ký.
  final List<String> stayGuestIds;

  /// Có biệt danh thì lấy biệt danh, không có thì họ tên (CLAUDE.md, Riêng tư).
  String get displayName =>
      guestNickname ??
      guestFullName ??
      (guestAnonymous ? 'Khách ẩn danh' : 'Chưa có tên');
}

class GuestLookupResult {
  const GuestLookupResult({required this.results, required this.truncated});

  final List<GuestLookupHit> results;

  /// Còn đơn khớp nhưng máy chủ không trả: gõ cụ thể hơn.
  final bool truncated;
}

/// Tra khách cũ (backend `POST /guest-lookup`). Chuỗi gõ đi trong body, không
/// lên URL. Lỗi ném [ApiException], kể cả khi phản hồi sai dạng.
abstract interface class GuestLookupApi {
  Future<GuestLookupResult> search(String query);
}

class HttpGuestLookupApi implements GuestLookupApi {
  HttpGuestLookupApi(this.client);

  final ApiClient client;

  @override
  Future<GuestLookupResult> search(String query) async {
    final json = await client.post('guest-lookup', {'query': query});
    // Không ghi log: có dữ liệu khách.
    try {
      final map = json as Map<String, Object?>;
      return GuestLookupResult(
        results: [
          for (final r in map['results'] as List<Object?>)
            GuestLookupHit.fromJson(r as Map<String, Object?>),
        ],
        truncated: map['truncated'] as bool,
      );
    } on TypeError {
      throw _badData;
    } on FormatException {
      throw _badData;
    }
  }
}

const _badData = ApiException(
  'Dữ liệu từ máy chủ không đúng. Thử lại sau.',
  statusCode: 200,
  errorCode: ApiException.invalidResponseCode,
);
