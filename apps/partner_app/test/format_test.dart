import 'package:flutter_test/flutter_test.dart';
import 'package:partner_app/ui/format.dart';

void main() {
  final now = DateTime.utc(2026, 12, 12, 15);

  test('formatTime đệm số 0', () {
    expect(formatTime(DateTime.utc(2026, 1, 1, 7, 5)), '07:05');
    expect(formatTime(DateTime.utc(2026, 1, 1, 0, 0)), '00:00');
  });

  test('formatMoment: cùng ngày chỉ giờ, khác ngày kèm ngày/tháng', () {
    expect(formatMoment(DateTime.utc(2026, 12, 12, 9, 30), now), '09:30');
    expect(formatMoment(DateTime.utc(2026, 12, 13, 12), now), '12:00 13/12');
    expect(formatMoment(DateTime.utc(2026, 12, 3, 8), now), '08:00 03/12');
    // Cùng ngày/tháng nhưng khác năm vẫn phải kèm ngày.
    expect(formatMoment(DateTime.utc(2027, 12, 12, 8), now), '08:00 12/12/27');
  });

  test('formatMoment: xa quá 180 ngày kèm năm, đơn sát năm mới thì không', () {
    expect(formatMoment(DateTime.utc(2027, 11, 10, 14), now), '14:00 10/11/27');
    expect(formatMoment(DateTime.utc(2026, 1, 5, 14), now), '14:00 05/01/26');
    expect(formatMoment(DateTime.utc(2027, 1, 1, 12), now), '12:00 01/01');
    expect(
      formatMoment(now.add(const Duration(days: 180)), now),
      '15:00 10/06',
    );
  });

  test('formatRange qua đêm ghi ngày ở đầu ra', () {
    expect(
      formatRange(
        DateTime.utc(2026, 12, 12, 22),
        DateTime.utc(2026, 12, 13, 12),
        now,
      ),
      '22:00 – 12:00 13/12',
    );
  });

  test('formatDuration: phút, giờ tròn, giờ lẻ', () {
    expect(formatDuration(Duration.zero), '0 phút');
    expect(formatDuration(const Duration(minutes: 59)), '59 phút');
    expect(formatDuration(const Duration(minutes: 60)), '1 giờ');
    expect(formatDuration(const Duration(minutes: 61)), '1 giờ 01');
    expect(formatDuration(const Duration(minutes: 80)), '1 giờ 20');
    expect(formatDuration(const Duration(hours: 2)), '2 giờ');
  });

  test('formatWaiting là phút:giây', () {
    expect(formatWaiting(Duration.zero), '00:00');
    expect(formatWaiting(const Duration(seconds: 125)), '02:05');
    expect(formatWaiting(const Duration(minutes: 61, seconds: 9)), '61:09');
  });
}
