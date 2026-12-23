import 'dart:math';

/// Loại ở: theo giờ, qua đêm, theo ngày. Tên trùng với `stayType` của backend.
enum StayType {
  hour('Theo giờ', 'Chọn giờ vào'),
  night('Qua đêm', '22:00 – 12:00'),
  day('Theo ngày', '14:00 – 12:00');

  const StayType(this.label, this.hint);

  final String label;
  final String hint;
}

/// Bước chọn giờ vào (phút).
const int stepMinutes = 30;
const int minHours = 1;
const int nightStartHour = 22;
const int dayStartHour = 14;
const int checkoutHour = 12;

/// Khách vào trễ nhất lúc mấy giờ sáng mà vẫn đặt được "Qua đêm" của đêm đó.
const int nightLastStartHour = 3;

/// Quy tắc nhận khách do từng khách sạn cài. Mặc định dùng khi khách sạn chưa cài.
class BookingRules {
  const BookingRules({
    this.maxHours = 8,
    this.bookableDays = 3,
    this.dayLastStartHour = 27,
  });

  /// Theo giờ: số giờ tối đa một lượt.
  final int maxHours;

  /// Số ngày đặt trước được, tính cả hôm nay.
  final int bookableDays;

  /// "Theo ngày": giờ vào trễ nhất, đếm từ 00:00 của ngày đặt.
  /// 22 là 22:00 cùng ngày, 27 là 03:00 sáng hôm sau.
  final int dayLastStartHour;

  /// Mức rộng nhất của nhiều khách sạn, dùng khi khách chưa chọn khách sạn.
  static BookingRules widest(
    Iterable<BookingRules> all, {
    BookingRules base = const BookingRules(),
  }) => all.fold(
    base,
    (a, b) => BookingRules(
      maxHours: max(a.maxHours, b.maxHours),
      bookableDays: max(a.bookableDays, b.bookableDays),
      dayLastStartHour: max(a.dayLastStartHour, b.dayLastStartHour),
    ),
  );
}

/// Thời gian giữ chỗ.
const Duration holdDuration = Duration(minutes: 10);

DateTime dateOnly(DateTime d) => DateTime.utc(d.year, d.month, d.day);

/// Khung giờ ở: giờ vào và giờ ra (giờ khách sạn, xem hotel_time.dart).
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
  final start = DateTime.utc(date.year, date.month, date.day, 0, startMinute);
  return StayWindow(
    type: StayType.hour,
    start: start,
    end: start.add(Duration(hours: hours)),
  );
}

/// Giờ vào cố định [hour] của [date]; nếu khung đó đang diễn ra (chưa quá [last])
/// thì là bước 30 phút kế tiếp.
DateTime _entryTime(DateTime date, int hour, DateTime last, DateTime? now) {
  var start = DateTime.utc(date.year, date.month, date.day, hour);
  if (now != null && now.isAfter(start) && !now.isAfter(last)) {
    start = DateTime.utc(now.year, now.month, now.day, now.hour);
    while (start.isBefore(now)) {
      start = start.add(const Duration(minutes: stepMinutes));
    }
  }
  return start;
}

/// Qua đêm: 22:00 hôm [date] đến 12:00 hôm sau.
///
/// Có [now] và đêm đó đang diễn ra thì giờ vào là bước 30 phút kế tiếp,
/// để khách đến lúc 23:10 hay 1 giờ sáng vẫn đặt được đêm nay.
StayWindow nightWindow(DateTime date, {DateTime? now}) => StayWindow(
  type: StayType.night,
  start: _entryTime(date, nightStartHour, _lastNightStart(date), now),
  end: DateTime.utc(date.year, date.month, date.day + 1, checkoutHour),
);

DateTime _lastNightStart(DateTime date) =>
    DateTime.utc(date.year, date.month, date.day + 1, nightLastStartHour);

DateTime _lastDayStart(DateTime date, BookingRules rules) =>
    DateTime.utc(date.year, date.month, date.day, rules.dayLastStartHour);

/// Ngày bắt đầu của đêm: vào lúc 1 giờ sáng vẫn thuộc đêm hôm trước.
DateTime nightDateOf(DateTime start) => DateTime.utc(
  start.year,
  start.month,
  start.day - (start.hour < checkoutHour ? 1 : 0),
);

/// Theo ngày: 14:00 hôm [date] đến 12:00 hôm sau. Vào trễ thì như "Qua đêm".
StayWindow dayWindow(
  DateTime date, {
  DateTime? now,
  BookingRules rules = const BookingRules(),
}) => StayWindow(
  type: StayType.day,
  start: _entryTime(date, dayStartHour, _lastDayStart(date, rules), now),
  end: DateTime.utc(date.year, date.month, date.day + 1, checkoutHour),
);

/// Các giờ vào (phút từ 00:00) của [date] chưa qua so với [now].
List<int> hourlyStartMinutes(DateTime date, DateTime now) {
  final result = <int>[];
  for (var m = 0; m < 24 * 60; m += stepMinutes) {
    final start = DateTime.utc(date.year, date.month, date.day, 0, m);
    if (!start.isBefore(now)) result.add(m);
  }
  return result;
}

bool _onStep(DateTime t) =>
    t.minute % stepMinutes == 0 && t.second == 0 && t.millisecond == 0;

/// Khung giờ hợp lệ: đúng quy tắc từng loại, chưa qua giờ vào, trong thời hạn đặt trước.
bool isBookableWindow(
  StayWindow w,
  DateTime now, {
  BookingRules rules = const BookingRules(),
}) {
  if (w.start.isBefore(now)) return false;
  final lastDay = DateTime.utc(
    now.year,
    now.month,
    now.day + rules.bookableDays,
  );
  // Qua đêm và theo ngày tính theo ngày của đêm đó, không theo giờ vào.
  final date = w.type == StayType.hour
      ? dateOnly(w.start)
      : nightDateOf(w.start);
  if (!date.isBefore(lastDay)) return false;
  switch (w.type) {
    case StayType.hour:
      final h = w.hours;
      return _onStep(w.start) &&
          h >= minHours &&
          h <= rules.maxHours &&
          w.duration == Duration(hours: h);
    case StayType.night:
      final night = nightWindow(date);
      return _onStep(w.start) &&
          !w.start.isBefore(night.start) &&
          !w.start.isAfter(_lastNightStart(date)) &&
          w.end == night.end;
    case StayType.day:
      final day = dayWindow(date);
      return _onStep(w.start) &&
          !w.start.isBefore(day.start) &&
          !w.start.isAfter(_lastDayStart(date, rules)) &&
          w.end == day.end;
  }
}

/// Khung giờ mặc định cho [type]: sớm nhất còn hợp lệ (theo giờ: [hours] giờ, hoặc ít hơn
/// nếu khách sạn chỉ cho ít hơn).
///
/// Hết khung hợp lệ (chỉ nhận đặt trong ngày mà hôm nay đã hết giờ vào) thì trả khung đầu
/// tiên của ngày kế tiếp thay vì ném lỗi: app vẫn mở được, [isBookableWindow] trả `false`
/// nên không đặt được, máy chủ cũng từ chối.
StayWindow defaultWindowFor(
  StayType type,
  DateTime now, {
  BookingRules rules = const BookingRules(),
  int hours = 2,
}) {
  final today = dateOnly(now);
  hours = min(hours, rules.maxHours);
  // Sau nửa đêm, đêm hôm qua vẫn còn đặt được.
  for (var i = type == StayType.hour ? 0 : -1; i < rules.bookableDays; i++) {
    final date = DateTime.utc(today.year, today.month, today.day + i);
    switch (type) {
      case StayType.hour:
        final starts = hourlyStartMinutes(date, now);
        if (starts.isNotEmpty) {
          return hourlyWindow(
            date: date,
            startMinute: starts.first,
            hours: hours,
          );
        }
      case StayType.night:
        final w = nightWindow(date, now: now);
        if (isBookableWindow(w, now, rules: rules)) return w;
      case StayType.day:
        final w = dayWindow(date, now: now, rules: rules);
        if (isBookableWindow(w, now, rules: rules)) return w;
    }
  }
  // Theo giờ sau 23:30, theo ngày sau dayLastStartHour, với bookableDays là 1.
  final next = DateTime.utc(
    today.year,
    today.month,
    today.day + rules.bookableDays,
  );
  return switch (type) {
    StayType.hour => hourlyWindow(date: next, startMinute: 0, hours: hours),
    StayType.night => nightWindow(next),
    StayType.day => dayWindow(next, rules: rules),
  };
}

/// [w] nếu còn đặt được; không thì dời giờ vào sang bước kế tiếp còn hợp lệ, giữ loại ở và
/// số giờ (số giờ chỉ giảm khi vượt mức của [rules]).
///
/// Hết khung hợp lệ thì như [defaultWindowFor]: trả khung chưa đặt được.
StayWindow refreshWindow(
  StayWindow w,
  DateTime now, {
  BookingRules rules = const BookingRules(),
}) {
  if (isBookableWindow(w, now, rules: rules)) return w;
  if (w.type != StayType.hour) {
    return defaultWindowFor(w.type, now, rules: rules);
  }
  final hours = max(minHours, min(w.hours, rules.maxHours));
  // Giờ vào vẫn được, chỉ số giờ vượt mức: giữ giờ vào.
  final shorter = StayWindow(
    type: w.type,
    start: w.start,
    end: w.start.add(Duration(hours: hours)),
  );
  if (isBookableWindow(shorter, now, rules: rules)) return shorter;
  return defaultWindowFor(w.type, now, rules: rules, hours: hours);
}
