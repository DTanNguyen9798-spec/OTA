/// Giờ khách sạn. Mọi khách sạn hiện ở TP.HCM (UTC+07:00, không đổi giờ mùa hè).
///
/// Trong app, mọi `DateTime` của đơn, phòng, tiền và "bây giờ" là **giờ treo tường của
/// khách sạn**, không theo múi giờ của máy: máy quầy đặt sai múi giờ thì giờ hiện ra và
/// giờ gửi đi vẫn đúng. Đổi qua lại chỉ ở biên (đồng hồ thật, đọc và gửi API). Ngoại lệ:
/// hạn của phiên đăng nhập (`session.dart`) là thời điểm thật, không hiện ra.
///
/// Giờ treo tường luôn giữ bằng `DateTime.utc` (cờ UTC chỉ để tính toán, không có nghĩa
/// là giờ UTC thật). Đừng dựng giờ khách sạn bằng `DateTime(...)`: so với giờ khác sẽ
/// lệch theo múi giờ của máy. Cùng cách với `core/hotel_time.dart` của app Khách.
library;

const Duration hotelUtcOffset = Duration(hours: 7);

/// Một thời điểm thật (bất kỳ múi giờ nào) sang giờ treo tường của khách sạn.
DateTime toHotelTime(DateTime instant) => instant.toUtc().add(hotelUtcOffset);

/// Độ lệch đồng hồ nhỏ hơn mức này thì không bù.
const Duration clockSkewTolerance = Duration(minutes: 1);

Duration _serverOffset = Duration.zero;

/// Giờ máy [local] (thời điểm thật) đã bù theo giờ máy chủ.
DateTime toServerTime(DateTime local) => local.add(_serverOffset);

/// Bây giờ, theo giờ khách sạn, đã bù theo giờ máy chủ cho máy quầy đặt sai giờ.
DateTime hotelNow() => toHotelTime(toServerTime(DateTime.now()));

/// [instant]: giờ máy chủ vừa nhận được (header `Date`). Chỉ đổi độ lệch khi khác
/// mức đang bù từ [clockSkewTolerance] trở lên, để độ trễ mạng không làm giờ nhảy.
void observeServerTime(DateTime instant) {
  final measured = instant.difference(DateTime.now());
  if ((measured - _serverOffset).abs() < clockSkewTolerance) return;
  _serverOffset = measured;
}

/// Đọc giờ ISO 8601 có múi giờ (từ máy chủ) thành giờ khách sạn.
DateTime parseHotelTime(String iso) => toHotelTime(DateTime.parse(iso));

/// Giờ khách sạn [wall] sang ISO 8601 để gửi máy chủ (máy chủ đòi giờ kèm múi giờ).
String hotelInstant(DateTime wall) {
  assert(wall.isUtc, 'Giờ khách sạn phải dựng bằng DateTime.utc');
  return wall.subtract(hotelUtcOffset).toIso8601String();
}
