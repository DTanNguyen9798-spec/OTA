import 'api_client.dart';
import 'hotel_time.dart';

/// Vì sao thư phải xem tay, khớp backend `InboundEmailReason`.
const inboundEmailReasonLabels = {
  'not_parsed': 'Chưa tự đọc được nội dung thư',
  'no_hotel_code': 'Thư không có mã khách sạn',
  'unknown_hotel_code': 'Mã khách sạn trong thư không đúng',
  'ambiguous_hotel_code': 'Thư có nhiều mã khách sạn',
  'unreadable': 'Không đọc được thư',
};

/// Thư của kênh cần lễ tân xem tay. [sender] là dữ liệu cá nhân: không ghi log.
class InboundEmail {
  const InboundEmail({
    required this.id,
    required this.receivedAt,
    required this.sender,
    required this.messageId,
    required this.reason,
    required this.handledAt,
  });

  factory InboundEmail.fromJson(Map<String, Object?> json) {
    final handledAt = json['handledAt'] as String?;
    return InboundEmail(
      id: json['id'] as String,
      receivedAt: parseHotelTime(json['receivedAt'] as String),
      sender: json['sender'] as String?,
      messageId: json['messageId'] as String,
      reason: json['reason'] as String,
      handledAt: handledAt == null ? null : parseHotelTime(handledAt),
    );
  }

  final String id;
  final DateTime receivedAt;
  final String? sender;

  /// Để tìm thư gốc trong hộp thư (Gmail: `rfc822msgid:<mã>`).
  final String messageId;

  /// Khoá của [inboundEmailReasonLabels]; máy chủ thêm lý do mới vẫn hiện được.
  final String reason;
  final DateTime? handledAt;
}

/// Thư gốc dạng chữ thô. Có tên, số điện thoại khách: chỉ hiện trên màn, không
/// lưu, không ghi log.
class RawInboundEmail {
  const RawInboundEmail({
    required this.content,
    required this.truncated,
    required this.expiresAt,
  });

  factory RawInboundEmail.fromJson(Map<String, Object?> json) =>
      RawInboundEmail(
        content: json['content'] as String,
        truncated: json['truncated'] as bool,
        expiresAt: parseHotelTime(json['expiresAt'] as String),
      );

  final String content;

  /// Thư dài, máy chủ chỉ lưu phần đầu.
  final bool truncated;

  /// Lúc máy chủ tự xoá thư gốc.
  final DateTime expiresAt;
}

/// Danh sách thư; [truncated] khi máy chủ còn thư khác chưa trả.
typedef InboundEmailList = ({List<InboundEmail> items, bool truncated});

const _badData = ApiException(
  'Dữ liệu từ máy chủ không đúng. Thử lại sau.',
  statusCode: 200,
  errorCode: ApiException.invalidResponseCode,
);

/// Backend `GET /inbound-emails`, `POST /inbound-emails/:id/handled`: Chủ hoặc
/// người được cấp `approve_channel_bookings`. `GET /inbound-emails/:id/raw`: chỉ
/// Chủ. Lỗi ném [ApiException].
abstract interface class InboundEmailsApi {
  /// [handled] `false` = đang cần xem tay (mới trước); `true` = đã xử lý.
  Future<InboundEmailList> list({bool handled = false});

  /// Chỉ đóng thư, không tạo hay sửa đơn. Gọi lại không sao.
  Future<void> markHandled(String id);

  /// Thư gốc, chỉ Chủ. Mỗi lần gọi máy chủ ghi một dòng nhật ký.
  Future<RawInboundEmail> raw(String id);
}

class HttpInboundEmailsApi implements InboundEmailsApi {
  HttpInboundEmailsApi(this.client);

  final ApiClient client;

  @override
  Future<InboundEmailList> list({bool handled = false}) async {
    final (:body, :truncated) = await client.getList(
      'inbound-emails',
      handled ? {'status': 'handled'} : null,
    );
    try {
      return (
        items: [
          for (final item in body as List<Object?>)
            InboundEmail.fromJson(item as Map<String, Object?>),
        ],
        truncated: truncated,
      );
    } on TypeError {
      throw _badData;
    } on FormatException {
      throw _badData;
    }
  }

  @override
  Future<void> markHandled(String id) async {
    await client.post('inbound-emails/$id/handled');
  }

  @override
  Future<RawInboundEmail> raw(String id) async {
    final body = await client.get('inbound-emails/$id/raw');
    try {
      return RawInboundEmail.fromJson(body as Map<String, Object?>);
    } on TypeError {
      throw _badData;
    } on FormatException {
      throw _badData;
    }
  }
}
