/// Giờ khách sạn. Mọi khách sạn hiện ở TP.HCM (UTC+07:00, không đổi giờ mùa hè).
///
/// Trong app, mọi `DateTime` của khung giờ và "bây giờ" là **giờ treo tường của
/// khách sạn**, không phải giờ theo múi giờ của máy: máy để múi giờ khác thì giờ
/// hiện ra và giờ gửi đi vẫn đúng giờ khách sạn. Đổi qua lại chỉ ở biên (đồng hồ
/// thật, gửi và nhận API).
///
/// Giờ treo tường luôn được giữ bằng `DateTime.utc` (cờ UTC chỉ để tính toán,
/// không có nghĩa là giờ UTC thật). `DateTime` địa phương sẽ bị máy có giờ mùa hè
/// làm lệch 1 giờ, nên đừng dựng giờ khách sạn bằng `DateTime(...)`.
const Duration hotelUtcOffset = Duration(hours: 7);

/// Chuỗi múi giờ gửi kèm, khớp [hotelUtcOffset].
const String hotelOffsetText = '+07:00';

/// Một thời điểm thật (bất kỳ múi giờ nào) sang giờ treo tường của khách sạn.
DateTime toHotelTime(DateTime instant) {
  final t = instant.toUtc().add(hotelUtcOffset);
  return DateTime.utc(
    t.year,
    t.month,
    t.day,
    t.hour,
    t.minute,
    t.second,
    t.millisecond,
  );
}

/// Đọc giờ ISO 8601 có múi giờ (từ máy chủ) thành giờ khách sạn.
DateTime parseHotelTime(String iso) => toHotelTime(DateTime.parse(iso));

String _two(int n) => n.toString().padLeft(2, '0');

/// Giờ khách sạn [wall] sang ISO 8601 kèm `+07:00`, ví dụ
/// `2026-12-14T20:30:00+07:00`. Backend từ chối giờ không kèm múi giờ.
String hotelIso(DateTime wall) =>
    '${wall.year.toString().padLeft(4, '0')}-${_two(wall.month)}-'
    '${_two(wall.day)}T${_two(wall.hour)}:${_two(wall.minute)}:'
    '${_two(wall.second)}$hotelOffsetText';
