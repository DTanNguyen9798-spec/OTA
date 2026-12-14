/// Loại ở: theo giờ, qua đêm, theo ngày.
enum StayType {
  hourly('Theo giờ', 'Chọn giờ vào'),
  night('Qua đêm', '22:00 – 12:00'),
  day('Theo ngày', '14:00 – 12:00');

  const StayType(this.label, this.hint);

  final String label;
  final String hint;
}

/// Bước chọn giờ vào (phút).
const int stepMinutes = 30;
const int minHours = 1;
const int maxHours = 8;
const int nightStartHour = 22;
const int dayStartHour = 14;
const int checkoutHour = 12;

/// Số ngày có thể đặt trước, tính cả hôm nay.
const int bookableDays = 3;

/// Thời gian giữ chỗ.
const Duration holdDuration = Duration(minutes: 10);

DateTime dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

/// Khung giờ ở: giờ vào và giờ ra (giờ địa phương).
class StayWindow {
  const StayWindow({
    required this.type,
    required this.start,
    required this.end,
  });

  final StayType type;
  final DateTime start;
  final DateTime end;

  Duration get duration => end.difference(start);
  int get hours => duration.inMinutes ~/ 60;

  bool overlaps(StayWindow other) =>
      start.isBefore(other.end) && other.start.isBefore(end);

  @override
  bool operator ==(Object other) =>
      other is StayWindow &&
      other.type == type &&
      other.start == start &&
      other.end == end;

  @override
  int get hashCode => Object.hash(type, start, end);
}

/// Theo giờ: [startMinute] là số phút từ 00:00 của [date], bội của 30.
StayWindow hourlyWindow({
  required DateTime date,
  required int startMinute,
  required int hours,
}) {
  final start = DateTime(date.year, date.month, date.day, 0, startMinute);
  return StayWindow(
    type: StayType.hourly,
    start: start,
    end: start.add(Duration(hours: hours)),
  );
}

/// Qua đêm: 22:00 hôm [date] đến 12:00 hôm sau.
StayWindow nightWindow(DateTime date) => StayWindow(
  type: StayType.night,
  start: DateTime(date.year, date.month, date.day, nightStartHour),
  end: DateTime(date.year, date.month, date.day + 1, checkoutHour),
);

/// Theo ngày: 14:00 hôm [date] đến 12:00 hôm sau.
StayWindow dayWindow(DateTime date) => StayWindow(
  type: StayType.day,
  start: DateTime(date.year, date.month, date.day, dayStartHour),
  end: DateTime(date.year, date.month, date.day + 1, checkoutHour),
);

/// Các giờ vào (phút từ 00:00) của [date] chưa qua so với [now].
List<int> hourlyStartMinutes(DateTime date, DateTime now) {
  final result = <int>[];
  for (var m = 0; m < 24 * 60; m += stepMinutes) {
    final start = DateTime(date.year, date.month, date.day, 0, m);
    if (!start.isBefore(now)) result.add(m);
  }
  return result;
}

/// Khung giờ hợp lệ: đúng quy tắc từng loại, chưa qua giờ vào, trong thời hạn đặt trước.
bool isBookableWindow(StayWindow w, DateTime now) {
  if (w.start.isBefore(now)) return false;
  final lastDay = dateOnly(now).add(const Duration(days: bookableDays));
  if (!w.start.isBefore(lastDay)) return false;
  switch (w.type) {
    case StayType.hourly:
      final onStep =
          w.start.minute % stepMinutes == 0 &&
          w.start.second == 0 &&
          w.start.millisecond == 0;
      final h = w.hours;
      return onStep &&
          h >= minHours &&
          h <= maxHours &&
          w.duration == Duration(hours: h);
    case StayType.night:
      return w == nightWindow(w.start);
    case StayType.day:
      return w == dayWindow(w.start);
  }
}

/// Khung giờ mặc định cho [type]: sớm nhất còn hợp lệ (theo giờ: 2 giờ).
StayWindow defaultWindowFor(StayType type, DateTime now) {
  final today = dateOnly(now);
  for (var i = 0; i < bookableDays; i++) {
    final date = DateTime(today.year, today.month, today.day + i);
    switch (type) {
      case StayType.hourly:
        final starts = hourlyStartMinutes(date, now);
        if (starts.isNotEmpty) {
          return hourlyWindow(date: date, startMinute: starts.first, hours: 2);
        }
      case StayType.night:
        final w = nightWindow(date);
        if (isBookableWindow(w, now)) return w;
      case StayType.day:
        final w = dayWindow(date);
        if (isBookableWindow(w, now)) return w;
    }
  }
  // Không thể xảy ra: ngày mai luôn còn khung hợp lệ.
  throw StateError('Không có khung giờ hợp lệ');
}
