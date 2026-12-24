import '../domain/stay_window.dart';

const _weekdays = ['T2', 'T3', 'T4', 'T5', 'T6', 'T7', 'CN'];

String two(int n) => n.toString().padLeft(2, '0');

/// 1250000 -> "1.250.000đ"
String formatPrice(int vnd) {
  final s = vnd.toString();
  final buf = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) buf.write('.');
    buf.write(s[i]);
  }
  return '$bufđ';
}

String formatTime(DateTime t) => '${two(t.hour)}:${two(t.minute)}';

String formatMinuteOfDay(int minute) =>
    '${two(minute ~/ 60)}:${two(minute % 60)}';

/// "Hôm nay", "Ngày mai" hoặc "T4 16/12".
String formatDay(DateTime d, DateTime now) {
  final diff = dateOnly(d).difference(dateOnly(now)).inDays;
  if (diff == 0) return 'Hôm nay';
  if (diff == 1) return 'Ngày mai';
  return '${_weekdays[d.weekday - 1]} ${two(d.day)}/${two(d.month)}';
}

/// "0,6 km" hoặc "450 m".
String formatDistance(double km) {
  if (km < 1) return '${(km * 1000).round()} m';
  return '${km.toStringAsFixed(1).replaceAll('.', ',')} km';
}

/// "Hôm nay · 20:00 – 22:00"
String formatWindow(StayWindow w, DateTime now) {
  final sameDay = dateOnly(w.start) == dateOnly(w.end);
  final nextDay = dateOnly(w.end).difference(dateOnly(w.start)).inDays == 1;
  final endDay = sameDay
      ? ''
      : nextDay
      ? ' hôm sau'
      : ' ${formatDay(w.end, now).toLowerCase()}';
  return '${formatDay(w.start, now)} · ${formatTime(w.start)} – '
      '${formatTime(w.end)}$endDay';
}

/// Hạn khách tự huỷ, đúng điều kiện máy chủ áp dụng: chưa nhận phòng, chưa bị
/// chốt không đến và chưa qua giờ ra.
String cancelDeadlineNote(StayWindow w) =>
    'Huỷ đơn được trước ${formatTime(w.end)} ngày '
    '${two(w.end.day)}/${two(w.end.month)}, nếu bạn chưa nhận phòng và khách sạn '
    'chưa ghi bạn không đến.';

/// Bản gọn cho thanh đáy chật.
String cancelDeadlineShort(StayWindow w) =>
    'Huỷ đơn được trước ${formatTime(w.end)} ngày '
    '${two(w.end.day)}/${two(w.end.month)} nếu chưa nhận phòng.';

/// Báo khung giờ khách chọn đã bị dời vì không còn đặt được.
String windowMovedMessage(StayWindow w, DateTime now) =>
    'Giờ vào đã chọn không còn đặt được. Đã đổi sang ${formatWindow(w, now)}.';

/// Độ dài khung giờ: "2 giờ", "1 đêm", "1 ngày".
String formatUnit(StayWindow w) => switch (w.type) {
  StayType.hour => '${w.hours} giờ',
  StayType.night => '1 đêm',
  StayType.day => '1 ngày',
};

/// 09:41
String formatCountdown(Duration d) {
  final s = d.inSeconds < 0 ? 0 : d.inSeconds;
  return '${two(s ~/ 60)}:${two(s % 60)}';
}

/// "482917" -> "482 917"
String groupCode(String code) =>
    code.length == 6 ? '${code.substring(0, 3)} ${code.substring(3)}' : code;

/// "Quận 1 · cách trung tâm 0,6 km": tính từ tâm khu vực, không phải từ chỗ khách
/// (app không dùng vị trí). Chưa có khoảng cách thì chỉ tên khu vực.
String formatPlace(String areaName, double? km) =>
    km == null ? areaName : '$areaName · cách trung tâm ${formatDistance(km)}';
