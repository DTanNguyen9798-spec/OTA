import '../domain/models.dart';
import '../domain/stay_window.dart';

/// Cửa duy nhất để app lấy và ghi dữ liệu. Sau này nối API chỉ cần
/// thay bản cài đặt, màn hình không đổi.
abstract class BookingRepository {
  /// Khu vực mẫu để khách chọn tay (không dùng vị trí thật).
  Future<List<Area>> areas();

  /// Mức rộng nhất trong các khách sạn, cho ô chọn giờ ở màn tìm.
  Future<BookingRules> searchRules();

  /// Khách sạn nhận loại ở của [window], sắp theo khoảng cách tới [areaId].
  Future<List<HotelListing>> searchHotels({
    required String areaId,
    required StayWindow window,
  });

  Future<List<RoomOffer>> offers({
    required String hotelId,
    required StayWindow window,
  });

  /// Giữ chỗ [holdDuration]. Ném [SoldOutException] hoặc [InvalidWindowException].
  Future<Hold> createHold({
    required String hotelId,
    required RoomTier tier,
    required StayWindow window,
  });

  /// Trả lại phòng đang giữ. Không được huỷ đơn đã xác nhận: bản nối API phải
  /// bỏ qua nếu giữ chỗ đã thành đơn.
  Future<void> releaseHold(String holdId);

  /// Xác nhận giữ chỗ thành đơn. Ném [HoldExpiredException] nếu quá hạn,
  /// [InvalidNicknameException] nếu biệt danh không hợp lệ. Bản nối API phải gọi
  /// lại được an toàn: khách bấm lại sau khi mất mạng vẫn chỉ có một đơn.
  Future<Booking> confirmHold({
    required String holdId,
    required String nickname,
  });

  Future<List<Booking>> bookings();

  /// Ném [BookingNotCancellableException] nếu đã qua giờ vào.
  Future<Booking> cancelBooking(String bookingId);

  /// Phát tín hiệu mỗi khi danh sách đơn đổi.
  Stream<void> get changes;
}
