import '../domain/models.dart';
import '../domain/stay_window.dart';

/// Cửa duy nhất để app lấy và ghi dữ liệu. Có hai bản: `FakeBookingRepository`
/// (dữ liệu mẫu) và `ApiBookingRepository` (nối backend); màn hình không đổi.
abstract class BookingRepository {
  /// Khu vực để khách chọn tay (không dùng vị trí thật).
  Future<List<Area>> areas();

  /// Mức rộng nhất trong các khách sạn, cho ô chọn giờ ở màn tìm.
  Future<BookingRules> searchRules();

  /// Khách sạn nhận loại ở của [window] ở khu vực [areaId], còn phòng xếp trước.
  Future<List<HotelListing>> searchHotels({
    required String areaId,
    required StayWindow window,
  });

  Future<List<RoomOffer>> offers({
    required String hotelId,
    required StayWindow window,
  });

  /// Giữ chỗ [holdDuration]. Ném [SoldOutException] hoặc [InvalidWindowException].
  /// Gọi lại y hệt (mất mạng rồi bấm lại) vẫn chỉ một chỗ giữ.
  Future<Hold> createHold({
    required Hotel hotel,
    required RoomType roomType,
    required StayWindow window,
  });

  /// Trả lại phòng đang giữ. Không bao giờ được nhả chỗ đã thành đơn: bỏ qua
  /// nếu giữ chỗ đã (hoặc có thể đã) được xác nhận.
  Future<void> releaseHold(String holdId);

  /// Xác nhận giữ chỗ thành đơn. Ném [HoldExpiredException] nếu quá hạn,
  /// [InvalidNicknameException] nếu biệt danh không hợp lệ. Gọi lại được an toàn:
  /// khách bấm lại sau khi mất mạng vẫn chỉ có một đơn.
  Future<Booking> confirmHold({
    required String holdId,
    required String nickname,
  });

  Future<List<Booking>> bookings();

  /// Ném [BookingNotCancellableException] nếu đã nhận phòng hoặc đã qua giờ ra.
  Future<Booking> cancelBooking(String bookingId);

  /// Phát tín hiệu mỗi khi danh sách đơn đổi (hoặc có thể đã đổi).
  Stream<void> get changes;

  /// true: dữ liệu mẫu. Màn hình chỉ ghi "giá mẫu", "dữ liệu mẫu" khi true.
  bool get isSample;
}
