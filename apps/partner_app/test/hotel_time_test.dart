import 'package:flutter_test/flutter_test.dart';
import 'package:partner_app/data/hotel_time.dart';
import 'package:partner_app/data/models.dart';
import 'package:partner_app/ui/format.dart';

/// Chạy thêm bằng `TZ=America/New_York flutter test` để thử máy đặt sai múi giờ.
void main() {
  test('giờ máy chủ thành giờ khách sạn, không theo múi giờ của máy', () {
    final wall = DateTime.utc(2026, 12, 13, 0, 30);
    expect(parseHotelTime('2026-12-12T17:30:00.000Z'), wall);
    expect(parseHotelTime('2026-12-13T00:30:00+07:00'), wall);
    expect(toHotelTime(DateTime.utc(2026, 12, 12, 17, 30).toLocal()), wall);
    expect(formatTime(wall), '00:30');
  });

  test('gửi đi đúng thời điểm thật, đọc lại ra giờ cũ', () {
    final wall = DateTime.utc(2026, 12, 13, 0, 30, 15, 250);
    expect(hotelInstant(wall), '2026-12-12T17:30:15.250Z');
    expect(parseHotelTime(hotelInstant(wall)), wall);
  });

  test('bây giờ là giờ khách sạn', () {
    final gap = hotelNow().difference(
      DateTime.now().toUtc().add(const Duration(hours: 7)),
    );
    expect(gap.inSeconds.abs(), lessThan(5));
    expect(hotelNow().isUtc, isTrue);
  });

  test('lượt ở đọc từ máy chủ hiện giờ khách sạn', () {
    final stay = Stay.fromJson(const {
      'bookingRoomId': 'r1',
      'roomTypeCode': 'STD',
      'stayType': 'night',
      'startsAt': '2026-12-12T15:00:00.000Z',
      'endsAt': '2026-12-13T05:00:00.000Z',
      'status': 'reserved',
    });
    expect(
      formatRange(stay.startsAt, stay.endsAt, DateTime.utc(2026, 12, 12, 20)),
      '22:00 – 12:00 13/12',
    );
  });
}
