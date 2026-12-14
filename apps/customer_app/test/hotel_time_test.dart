import 'package:customer_app/core/clock.dart';
import 'package:customer_app/core/hotel_time.dart';
import 'package:customer_app/domain/stay_window.dart';
import 'package:flutter_test/flutter_test.dart';

/// Các ngày đổi giờ mùa hè ở châu Âu và Mỹ trong năm 2026. Dart không cho đổi
/// múi giờ trong test, nên kiểm cờ `isUtc`: còn giữ cờ này thì múi giờ của máy
/// không chen được vào phép tính.
final dstDays = [
  DateTime.utc(2026, 3, 8),
  DateTime.utc(2026, 3, 29),
  DateTime.utc(2026, 10, 25),
  DateTime.utc(2026, 11, 1),
];

void main() {
  test('giờ đọc từ máy chủ và đồng hồ thật đều giữ bằng UTC', () {
    expect(systemClock().isUtc, isTrue);
    expect(toHotelTime(DateTime(2026, 3, 29, 12)).isUtc, isTrue);
    final t = parseHotelTime('2026-03-29T02:30:00+07:00');
    expect(t, DateTime.utc(2026, 3, 29, 2, 30));
    expect(hotelIso(t), '2026-03-29T02:30:00+07:00');
  });

  test('gửi đi rồi đọc lại đúng cùng một thời điểm', () {
    const sent = '2026-10-25T02:30:00+07:00';
    expect(hotelIso(parseHotelTime(sent)), sent);
    // +07:00 nghĩa là sớm hơn UTC 7 giờ.
    expect(DateTime.parse(sent), DateTime.utc(2026, 10, 24, 19, 30));
  });

  test('khung giờ quanh ngày đổi giờ mùa hè không lệch 1 giờ', () {
    for (final day in dstDays) {
      for (var m = 0; m < 24 * 60; m += stepMinutes) {
        final w = hourlyWindow(date: day, startMinute: m, hours: 2);
        expect(w.start.isUtc && w.end.isUtc, isTrue);
        expect(w.start.hour * 60 + w.start.minute, m, reason: '$day $m');
        expect(w.end.hour, (w.start.hour + 2) % 24, reason: '$day $m');
      }
      final eve = DateTime.utc(day.year, day.month, day.day - 1);
      for (final w in [nightWindow(eve), dayWindow(eve)]) {
        expect(w.start.isUtc && w.end.isUtc, isTrue);
        expect(w.end.hour, checkoutHour);
      }
      expect(nightWindow(eve).duration, const Duration(hours: 14));
      expect(dayWindow(eve).duration, const Duration(hours: 22));
      expect(hotelIso(nightWindow(eve).end), endsWith('T12:00:00+07:00'));
    }
  });

  test('khung giờ mặc định và ngày cắt giờ giữ bằng UTC', () {
    final now = DateTime.utc(2026, 3, 29, 1, 10);
    expect(dateOnly(now), DateTime.utc(2026, 3, 29));
    for (final type in StayType.values) {
      final w = defaultWindowFor(type, now);
      expect(w.start.isUtc && w.end.isUtc, isTrue, reason: type.name);
    }
  });
}
