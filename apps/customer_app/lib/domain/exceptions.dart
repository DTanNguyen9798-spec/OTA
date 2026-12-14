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

/// Máy chủ trả lỗi. [statusCode] và [errorCode] (mã ổn định của backend, ví dụ
/// `sold_out`) để lớp dữ liệu đổi sang lỗi cụ thể hơn.
class ServerException extends BookingException {
  const ServerException(this.statusCode, [String? message, this.errorCode])
    : super(message ?? 'Máy chủ đang lỗi, hãy thử lại sau.');

  final int statusCode;
  final String? errorCode;
}
