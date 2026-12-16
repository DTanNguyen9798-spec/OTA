String _two(int n) => n.toString().padLeft(2, '0');

String formatTime(DateTime t) => '${_two(t.hour)}:${_two(t.minute)}';

/// Kèm ngày khi khác ngày hôm nay, để không nhầm khách qua đêm.
String formatMoment(DateTime t, DateTime now) {
  final sameDay =
      t.year == now.year && t.month == now.month && t.day == now.day;
  return sameDay
      ? formatTime(t)
      : '${formatTime(t)} ${_two(t.day)}/${_two(t.month)}';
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
