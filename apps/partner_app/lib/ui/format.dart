import '../data/models.dart';

String _two(int n) => n.toString().padLeft(2, '0');

String formatTime(DateTime t) => '${_two(t.hour)}:${_two(t.minute)}';

/// Kèm ngày khi khác ngày hôm nay, để không nhầm khách qua đêm. Cách quá 180 ngày thì kèm
/// năm: đơn đặt trước gần một năm không bị đọc thành đơn đã qua.
String formatMoment(DateTime t, DateTime now) {
  final sameDay =
      t.year == now.year && t.month == now.month && t.day == now.day;
  if (sameDay) return formatTime(t);
  final year = t.difference(now).inDays.abs() > 180
      ? '/${_two(t.year % 100)}'
      : '';
  return '${formatTime(t)} ${_two(t.day)}/${_two(t.month)}$year';
}

String formatRange(DateTime from, DateTime to, DateTime now) =>
    '${formatMoment(from, now)} – ${formatMoment(to, now)}';

/// 25 phút, 2 giờ, 1 giờ 20.
String formatDuration(Duration d) {
  final minutes = d.inMinutes;
  if (minutes < 60) return '$minutes phút';
  final rest = minutes % 60;
  final hours = '${minutes ~/ 60} giờ';
  return rest == 0 ? hours : '$hours ${_two(rest)}';
}

String formatWaiting(Duration d) =>
    '${_two(d.inMinutes)}:${_two(d.inSeconds % 60)}';

/// 150000 -> "150.000 đ", -500000 -> "-500.000 đ" (dòng hoàn/sửa bớt).
String formatVnd(int vnd) {
  final digits = vnd.abs().toString();
  final out = StringBuffer(vnd < 0 ? '-' : '');
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) out.write('.');
    out.write(digits[i]);
  }
  return '$out đ';
}

/// "Theo giờ · 2 giờ", "Qua đêm", "Theo ngày · 3 đêm". Đơn nhiều phòng khác loại
/// hay khác thời lượng thì liệt kê từng kiểu một lần.
String describeStayTypes(Booking booking) =>
    {for (final stay in booking.stays) _describeStay(stay)}.join(', ');

String _describeStay(Stay stay) {
  final from = stay.startsAt;
  final to = stay.endsAt;
  if (stay.stayType == StayType.hour) {
    return '${stay.stayType.label} · ${formatDuration(to.difference(from))}';
  }
  // Số đêm theo ngày lịch của khách sạn; vào sau nửa đêm, ra cùng ngày là 1 đêm.
  final days = DateTime.utc(
    to.year,
    to.month,
    to.day,
  ).difference(DateTime.utc(from.year, from.month, from.day)).inDays;
  final nights = days < 1 ? 1 : days;
  if (stay.stayType == StayType.night && nights == 1) {
    return stay.stayType.label;
  }
  return '${stay.stayType.label} · $nights đêm';
}
