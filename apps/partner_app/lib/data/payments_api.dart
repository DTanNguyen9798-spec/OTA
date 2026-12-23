import 'dart:math';

import 'api_client.dart';
import 'hotel_time.dart';

/// Loại khoản thu, khớp backend `PAYMENT_KINDS`.
const paymentKinds = ['booking', 'extra'];

/// Cách thu, khớp backend `PAYMENT_METHODS`.
const paymentMethods = ['banking', 'cash'];

const paymentKindLabels = {'booking': 'Tiền phòng', 'extra': 'Thu thêm'};
const paymentMethodLabels = {'banking': 'Chuyển khoản', 'cash': 'Tiền mặt'};

/// Trần kỹ thuật của backend (`MAX_VND`).
const maxVnd = 1000000000;

/// Mã lỗi 409 khi giá đã bị sửa từ nơi khác.
const priceChanged = 'price_changed';

/// Giá thật của booking. `null` = chưa biết (không phải 0).
class BookingPrice {
  const BookingPrice({
    required this.listPriceVnd,
    required this.hotelDiscountVnd,
    required this.channelDiscountVnd,
    required this.guestTotalVnd,
  });

  factory BookingPrice.fromJson(Map<String, Object?> json) => BookingPrice(
    listPriceVnd: _vnd(json, 'listPriceVnd'),
    hotelDiscountVnd: _vnd(json, 'hotelDiscountVnd'),
    channelDiscountVnd: _vnd(json, 'channelDiscountVnd'),
    guestTotalVnd: _vnd(json, 'guestTotalVnd'),
  );

  final int? listPriceVnd;
  final int? hotelDiscountVnd;
  final int? channelDiscountVnd;

  /// Máy chủ tự tính: giá thật - khách sạn giảm - kênh bù.
  final int? guestTotalVnd;
}

int? _vnd(Map<String, Object?> json, String key) {
  if (!json.containsKey(key)) throw const FormatException('missing field');
  return (json[key] as num?)?.toInt();
}

class PaymentRow {
  const PaymentRow({
    required this.id,
    required this.kind,
    required this.method,
    required this.amountVnd,
    required this.correctsId,
    required this.createdAt,
  });

  factory PaymentRow.fromJson(Map<String, Object?> json) {
    final kind = json['kind'] as String;
    final method = json['method'] as String;
    if (!paymentKinds.contains(kind) || !paymentMethods.contains(method)) {
      throw const FormatException('unknown value');
    }
    return PaymentRow(
      id: json['id'] as String,
      kind: kind,
      method: method,
      amountVnd: (json['amountVnd'] as num).toInt(),
      correctsId: json['correctsId'] as String?,
      createdAt: parseHotelTime(json['createdAt'] as String),
    );
  }

  final String id;
  final String kind;
  final String method;

  /// Âm = hoàn/sửa bớt, khi đó [correctsId] trỏ về khoản gốc.
  final int amountVnd;
  final String? correctsId;
  final DateTime createdAt;
}

class BookingPayments {
  const BookingPayments({
    required this.price,
    required this.payments,
    required this.collectedBookingVnd,
    required this.collectedExtraVnd,
  });

  factory BookingPayments.fromJson(Map<String, Object?> json) {
    final collected = json['collected'] as Map<String, Object?>;
    return BookingPayments(
      price: BookingPrice.fromJson(json['price'] as Map<String, Object?>),
      payments: [
        for (final p in json['payments'] as List<Object?>)
          PaymentRow.fromJson(p as Map<String, Object?>),
      ],
      collectedBookingVnd: (collected['bookingVnd'] as num).toInt(),
      collectedExtraVnd: (collected['extraVnd'] as num).toInt(),
    );
  }

  final BookingPrice price;
  final List<PaymentRow> payments;
  final int collectedBookingVnd;
  final int collectedExtraVnd;
}

/// Mã yêu cầu UUID v4 cho lệnh ghi khoản thu: gửi lại cùng mã không ghi trùng.
String newRequestId([Random? random]) {
  final r = random ?? Random.secure();
  final b = List<int>.generate(16, (_) => r.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-'
      '${h.substring(16, 20)}-${h.substring(20)}';
}

const _badData = ApiException(
  'Dữ liệu từ máy chủ không đúng. Thử lại sau.',
  statusCode: 200,
  errorCode: ApiException.invalidResponseCode,
);

T _parse<T>(Object? json, T Function(Map<String, Object?> json) read) {
  try {
    return read(json as Map<String, Object?>);
  } on TypeError {
    throw _badData;
  } on FormatException {
    throw _badData;
  }
}

/// Giá thật và khoản thu (backend `bookings/:id/price`, `bookings/:id/payments`).
/// Lỗi ném [ApiException], kể cả khi phản hồi sai dạng.
abstract interface class PaymentsApi {
  Future<BookingPayments> list(String bookingId);

  /// Gửi đủ ba trường, `null` = chưa biết. [expected] là giá người sửa đang thấy:
  /// giá đã đổi thì máy chủ trả 409 [priceChanged]. Ba lệnh ghi: đơn thuộc kỳ đối soát đã
  /// qua thì máy chủ trả 409 `settlement_period_ended` tới khi có
  /// [confirmEndedPeriod].
  Future<Object?> setPrice(
    String bookingId, {
    required int? listPriceVnd,
    required int? hotelDiscountVnd,
    required int? channelDiscountVnd,
    required BookingPrice expected,
    bool confirmEndedPeriod = false,
  });

  Future<Object?> record(
    String bookingId, {
    required String requestId,
    required String kind,
    required String method,
    required int amountVnd,
    bool confirmEndedPeriod = false,
  });

  /// Hoàn hoặc sửa bớt khoản [correctsId]; [amountVnd] là số dương.
  Future<Object?> correct(
    String bookingId, {
    required String requestId,
    required String correctsId,
    required String method,
    required int amountVnd,
    bool confirmEndedPeriod = false,
  });
}

class HttpPaymentsApi implements PaymentsApi {
  HttpPaymentsApi(this.client);

  final ApiClient client;

  String _base(String id) => 'bookings/${Uri.encodeComponent(id)}';

  @override
  Future<BookingPayments> list(String bookingId) async => _parse(
    await client.get('${_base(bookingId)}/payments'),
    BookingPayments.fromJson,
  );

  @override
  Future<Object?> setPrice(
    String bookingId, {
    required int? listPriceVnd,
    required int? hotelDiscountVnd,
    required int? channelDiscountVnd,
    required BookingPrice expected,
    bool confirmEndedPeriod = false,
  }) => client.put('${_base(bookingId)}/price', {
    'listPriceVnd': listPriceVnd,
    'hotelDiscountVnd': hotelDiscountVnd,
    'channelDiscountVnd': channelDiscountVnd,
    'expected': {
      'listPriceVnd': expected.listPriceVnd,
      'hotelDiscountVnd': expected.hotelDiscountVnd,
      'channelDiscountVnd': expected.channelDiscountVnd,
    },
    if (confirmEndedPeriod) 'confirmEndedPeriod': true,
  });

  @override
  Future<Object?> record(
    String bookingId, {
    required String requestId,
    required String kind,
    required String method,
    required int amountVnd,
    bool confirmEndedPeriod = false,
  }) => client.post('${_base(bookingId)}/payments', {
    'requestId': requestId,
    'kind': kind,
    'method': method,
    'amountVnd': amountVnd,
    if (confirmEndedPeriod) 'confirmEndedPeriod': true,
  });

  @override
  Future<Object?> correct(
    String bookingId, {
    required String requestId,
    required String correctsId,
    required String method,
    required int amountVnd,
    bool confirmEndedPeriod = false,
  }) => client.post('${_base(bookingId)}/payments/corrections', {
    'requestId': requestId,
    'correctsId': correctsId,
    'method': method,
    'amountVnd': amountVnd,
    if (confirmEndedPeriod) 'confirmEndedPeriod': true,
  });
}
