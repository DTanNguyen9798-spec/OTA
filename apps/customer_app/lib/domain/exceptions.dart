sealed class BookingException implements Exception {
  const BookingException(this.message);

  final String message;

  @override
  String toString() => message;
}

class SoldOutException extends BookingException {
  const SoldOutException()
    : super('Hạng phòng này vừa hết trong khung giờ đã chọn.');
}

class InvalidWindowException extends BookingException {
  const InvalidWindowException() : super('Khung giờ không hợp lệ hoặc đã qua.');
}

class HoldExpiredException extends BookingException {
  const HoldExpiredException() : super('Đã hết thời gian giữ chỗ.');
}

class InvalidNicknameException extends BookingException {
  const InvalidNicknameException(super.message);
}

class BookingNotFoundException extends BookingException {
  const BookingNotFoundException() : super('Không tìm thấy đơn.');
}

class BookingNotCancellableException extends BookingException {
  const BookingNotCancellableException() : super('Đơn này không còn huỷ được.');
}

class NetworkException extends BookingException {
  const NetworkException()
    : super('Không kết nối được. Kiểm tra mạng rồi thử lại.');
}

class HotelNotFoundException extends BookingException {
  const HotelNotFoundException()
    : super('Khách sạn này hiện không nhận đặt trên app.');
}

/// Máy này đang bị chặn giữ chỗ mới trên app (`booking_restricted`). Backend cố
/// ý không nói lý do hay số lần, app cũng không đoán.
class BookingRestrictedException extends BookingException {
  const BookingRestrictedException()
    : super(
        'Xin lỗi, hiện chưa đặt được phòng mới trên app. Bạn vui lòng liên hệ '
        'trực tiếp khách sạn để được hỗ trợ.',
      );
}

/// Cách xác thực backend đòi khi máy bị chặn mà đang bật cọc/OTP.
enum VerificationKind { otp, deposit, unknown }

/// Backend đòi xác thực (OTP hoặc đặt cọc) trước khi giữ chỗ
/// (`verification_required`). App chưa có bước OTP hay đặt cọc nên chỉ báo rõ
/// và hướng khách liên hệ khách sạn. [amountVnd] là số cọc backend gửi kèm
/// (chỉ khi [kind] là [VerificationKind.deposit]), giữ lại cho bước cọc sau này.
class VerificationRequiredException extends BookingException {
  VerificationRequiredException(this.kind, [this.amountVnd])
    : super(_message(kind));

  final VerificationKind kind;
  final int? amountVnd;

  static String _message(VerificationKind kind) => switch (kind) {
    VerificationKind.otp =>
      'Để đặt phòng trên app, bạn cần xác thực bằng mã OTP. Phiên bản app này '
          'chưa hỗ trợ bước này, bạn vui lòng liên hệ trực tiếp khách sạn để '
          'được hỗ trợ.',
    VerificationKind.deposit =>
      'Để đặt phòng trên app, bạn cần đặt cọc trước. Phiên bản app này chưa '
          'hỗ trợ đặt cọc, bạn vui lòng liên hệ trực tiếp khách sạn để được '
          'hỗ trợ.',
    VerificationKind.unknown =>
      'Để đặt phòng trên app, bạn cần xác thực thêm. Phiên bản app này chưa '
          'hỗ trợ bước này, bạn vui lòng liên hệ trực tiếp khách sạn để được '
          'hỗ trợ.',
  };
}

/// Máy chủ chưa kiểm được xác thực (`verification_unavailable`, 503). Lỗi xảy
/// ra trước khi tạo chỗ giữ nên biết chắc là chưa giữ chỗ, thử lại được.
class VerificationUnavailableException extends BookingException {
  const VerificationUnavailableException()
    : super('Chưa kiểm được xác thực, bạn vui lòng thử lại sau ít phút.');
}

/// Máy chủ trả lỗi. [statusCode] và [errorCode] (mã ổn định của backend, ví dụ
/// `sold_out`) để lớp dữ liệu đổi sang lỗi cụ thể hơn. [verification]: trường
/// `verification` thô của lỗi `verification_required` (nếu có).
class ServerException extends BookingException {
  const ServerException(
    this.statusCode, [
    String? message,
    this.errorCode,
    this.verification,
  ]) : super(message ?? 'Máy chủ đang lỗi, hãy thử lại sau.');

  final int statusCode;
  final String? errorCode;
  final Object? verification;
}

/// Không đọc được mã ẩn danh của máy (Keystore/Keychain lỗi). Không kèm lỗi gốc.
class DeviceKeyException extends BookingException {
  const DeviceKeyException()
    : super('Không đọc được mã của máy này. Hãy mở lại app rồi thử lại.');
}

/// Thao tác ghi (giữ chỗ, xác nhận, huỷ) không có câu trả lời chắc chắn: mất
/// mạng, lỗi máy chủ (5xx), hoặc máy chủ báo thành công mà phản hồi đọc không
/// được. Lỗi 4xx là máy chủ đã từ chối, biết chắc là chưa làm.
bool outcomeUnknown(Object error) =>
    error is NetworkException ||
    (error is ServerException &&
        (error.statusCode >= 500 || error.statusCode < 300));
