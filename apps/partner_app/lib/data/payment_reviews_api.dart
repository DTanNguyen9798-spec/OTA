import 'api_client.dart';
import 'hotel_time.dart';

/// Kết quả duyệt, khớp backend `REVIEW_OUTCOMES`.
const reviewOutcomes = ['matched', 'mismatched', 'not_received', 'cancelled'];

/// Nhãn đúng theo tài liệu nghiệp vụ (mục 3, backend `REVIEW_OUTCOME_LABELS`).
const reviewOutcomeLabels = {
  'matched': 'Đã khớp',
  'mismatched': 'Lệch tiền',
  'not_received': 'Chưa thấy tiền',
  'cancelled': 'Không nhận tiền – Đã hủy booking',
};

/// Trạng thái dòng duyệt, khớp backend `REVIEW_STATUSES`.
const reviewStatusLabels = {
  'pending': 'Chờ duyệt',
  'reviewed': 'Đã duyệt',
  'reconciled_direct': 'Vào thẳng đối soát',
  're_review': 'Chờ duyệt lại',
};

/// Tối đa số khoản trong một lần duyệt (backend `approvePaymentsSchema`).
const maxReviewBatch = 200;

/// Mã lỗi 409 khi khoản đã được duyệt hoặc sửa tiền từ nơi khác.
const reviewChanged = 'review_changed';

/// Kết quả suy từ thực nhận, như backend `outcomeFromReceived`.
String outcomeFromReceived(int expectedVnd, int receivedVnd) {
  if (receivedVnd == 0) return 'not_received';
  return receivedVnd == expectedVnd ? 'matched' : 'mismatched';
}

class ReviewQueueItem {
  const ReviewQueueItem({
    required this.paymentId,
    required this.bookingId,
    required this.bookingCode,
    required this.channelCode,
    required this.externalCode,
    required this.kind,
    required this.status,
    required this.amountVnd,
    required this.expectedVnd,
    required this.recordedAt,
    required this.outcome,
    required this.receivedVnd,
    required this.reviewedAt,
  });

  factory ReviewQueueItem.fromJson(Map<String, Object?> json) {
    final status = json['status'] as String;
    final outcome = json['outcome'] as String?;
    if (!reviewStatusLabels.containsKey(status) ||
        (outcome != null && !reviewOutcomes.contains(outcome))) {
      throw const FormatException('unknown value');
    }
    final reviewedAt = json['reviewedAt'] as String?;
    return ReviewQueueItem(
      paymentId: json['paymentId'] as String,
      bookingId: json['bookingId'] as String,
      bookingCode: json['bookingCode'] as String,
      channelCode: json['channelCode'] as String,
      externalCode: json['externalCode'] as String?,
      kind: json['kind'] as String,
      status: status,
      amountVnd: (json['amountVnd'] as num).toInt(),
      expectedVnd: (json['expectedVnd'] as num).toInt(),
      recordedAt: parseHotelTime(json['recordedAt'] as String),
      outcome: outcome,
      receivedVnd: (json['receivedVnd'] as num?)?.toInt(),
      reviewedAt: reviewedAt == null ? null : parseHotelTime(reviewedAt),
    );
  }

  final String paymentId;
  final String bookingId;
  final String bookingCode;
  final String channelCode;
  final String? externalCode;

  /// `booking` (tiền phòng) hoặc `extra` (thu thêm).
  final String kind;
  final String status;

  /// Số ghi lúc thu.
  final int amountVnd;

  /// Số phải nhận bây giờ (đã trừ các lần sửa bớt bằng chuyển khoản).
  final int expectedVnd;
  final DateTime recordedAt;

  /// Lần duyệt gần nhất; `null` nếu chưa duyệt lần nào.
  final String? outcome;
  final int? receivedVnd;
  final DateTime? reviewedAt;
}

/// Danh sách khoản; [truncated] khi máy chủ còn khoản khác chưa trả.
typedef ReviewQueue = ({List<ReviewQueueItem> items, bool truncated});

/// Một dòng gửi đi khi duyệt.
class ReviewDecision {
  const ReviewDecision({
    required this.paymentId,
    required this.receivedVnd,
    required this.outcome,
    required this.expectedReviewedAt,
    required this.expectedVnd,
  });

  final String paymentId;
  final int receivedVnd;
  final String outcome;

  /// Lần duyệt trước (giờ khách sạn) và số phải nhận mà người duyệt đang thấy;
  /// `null` = chưa duyệt lần nào. Khác máy chủ thì 409 [reviewChanged].
  final DateTime? expectedReviewedAt;
  final int expectedVnd;

  Map<String, Object?> toJson() => {
    'paymentId': paymentId,
    'receivedVnd': receivedVnd,
    'outcome': outcome,
    'expectedReviewedAt': switch (expectedReviewedAt) {
      final at? => hotelInstant(at),
      null => null,
    },
    'expectedVnd': expectedVnd,
  };
}

const _badData = ApiException(
  'Dữ liệu từ máy chủ không đúng. Thử lại sau.',
  statusCode: 200,
  errorCode: ApiException.invalidResponseCode,
);

T _parse<T>(T Function() read) {
  try {
    return read();
  } on TypeError {
    throw _badData;
  } on FormatException {
    throw _badData;
  }
}

/// Hàng chờ duyệt chuyển khoản (backend `GET/POST /payment-reviews`). Chỉ Chủ
/// hoặc người được cấp `approve_payments`; lỗi ném [ApiException].
abstract interface class PaymentReviewsApi {
  /// [status] `null` = chờ duyệt và chờ duyệt lại.
  Future<ReviewQueue> queue({String? status});

  /// Duyệt hàng loạt, tất cả hoặc không gì. Gửi lại cùng [requestId] và cùng
  /// nội dung thì máy chủ trả kết quả cũ, không ghi trùng.
  Future<Object?> approve({
    required String requestId,
    required List<ReviewDecision> items,
  });
}

class HttpPaymentReviewsApi implements PaymentReviewsApi {
  HttpPaymentReviewsApi(this.client);

  final ApiClient client;

  @override
  Future<ReviewQueue> queue({String? status}) async {
    final (:body, :truncated) = await client.getList(
      'payment-reviews',
      status == null ? null : {'status': status},
    );
    return _parse(
      () => (
        items: [
          for (final item in body as List<Object?>)
            ReviewQueueItem.fromJson(item as Map<String, Object?>),
        ],
        truncated: truncated,
      ),
    );
  }

  @override
  Future<Object?> approve({
    required String requestId,
    required List<ReviewDecision> items,
  }) => client.post('payment-reviews', {
    'requestId': requestId,
    'items': [for (final i in items) i.toJson()],
  });
}
