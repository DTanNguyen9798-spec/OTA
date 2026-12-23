import 'package:customer_app/domain/nickname.dart';
import 'package:customer_app/domain/stay_window.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final today = DateTime.utc(2026, 12, 14);

  group('khung giờ theo giờ', () {
    test('bước 30 phút, giờ ra = giờ vào + số giờ', () {
      final w = hourlyWindow(date: today, startMinute: 20 * 60 + 30, hours: 3);
      expect(w.start, DateTime.utc(2026, 12, 14, 20, 30));
      expect(w.end, DateTime.utc(2026, 12, 14, 23, 30));
      expect(w.hours, 3);
    });

    test('qua nửa đêm thì giờ ra sang ngày sau', () {
      final w = hourlyWindow(date: today, startMinute: 23 * 60, hours: 2);
      expect(w.end, DateTime.utc(2026, 12, 15, 1));
    });

    test('không có giờ vào đã qua', () {
      final now = DateTime.utc(2026, 12, 14, 20, 10);
      final starts = hourlyStartMinutes(today, now);
      expect(starts.first, 20 * 60 + 30);
      expect(starts.last, 23 * 60 + 30);
      expect(starts.every((m) => m % stepMinutes == 0), isTrue);
    });

    test('đúng giờ tròn thì giờ đó còn chọn được', () {
      final starts = hourlyStartMinutes(today, DateTime.utc(2026, 12, 14, 20));
      expect(starts.first, 20 * 60);
    });

    test('ngày mai có đủ 48 giờ vào', () {
      final tomorrow = DateTime.utc(2026, 12, 15);
      expect(
        hourlyStartMinutes(tomorrow, DateTime.utc(2026, 12, 14, 20)).length,
        48,
      );
    });

    test('từ chối giờ lệch bước, quá số giờ hoặc đã qua', () {
      final now = DateTime.utc(2026, 12, 14, 20, 10);
      final odd = StayWindow(
        type: StayType.hour,
        start: DateTime.utc(2026, 12, 14, 20, 45),
        end: DateTime.utc(2026, 12, 14, 22, 45),
      );
      expect(isBookableWindow(odd, now), isFalse);
      expect(
        isBookableWindow(
          hourlyWindow(
            date: today,
            startMinute: 21 * 60,
            hours: const BookingRules().maxHours + 1,
          ),
          now,
        ),
        isFalse,
      );
      expect(
        isBookableWindow(
          hourlyWindow(date: today, startMinute: 20 * 60, hours: 2),
          now,
        ),
        isFalse,
      );
      expect(
        isBookableWindow(
          hourlyWindow(date: today, startMinute: 21 * 60, hours: 2),
          now,
        ),
        isTrue,
      );
    });
  });

  group('qua đêm và theo ngày', () {
    test('đêm: 22:00 đến 12:00 hôm sau', () {
      final w = nightWindow(today);
      expect(w.start, DateTime.utc(2026, 12, 14, 22));
      expect(w.end, DateTime.utc(2026, 12, 15, 12));
      expect(w.hours, 14);
    });

    test('ngày: 14:00 đến 12:00 hôm sau', () {
      final w = dayWindow(today);
      expect(w.start, DateTime.utc(2026, 12, 14, 14));
      expect(w.end, DateTime.utc(2026, 12, 15, 12));
      expect(w.hours, 22);
    });

    test('qua cuối tháng, cuối năm vẫn đúng', () {
      expect(
        nightWindow(DateTime.utc(2026, 12, 31)).end,
        DateTime.utc(2027, 1, 1, 12),
      );
    });

    test('khung đêm 22:00 và khung ngày 14:00 đã qua thì không hợp lệ', () {
      final late = DateTime.utc(2026, 12, 14, 22, 5);
      expect(isBookableWindow(nightWindow(today), late), isFalse);
      expect(
        isBookableWindow(dayWindow(today), DateTime.utc(2026, 12, 14, 14, 1)),
        isFalse,
      );
      expect(
        isBookableWindow(nightWindow(DateTime.utc(2026, 12, 15)), late),
        isTrue,
      );
    });

    test('không đặt xa quá ${const BookingRules().bookableDays} ngày', () {
      final now = DateTime.utc(2026, 12, 14, 9);
      expect(
        isBookableWindow(nightWindow(DateTime.utc(2026, 12, 16)), now),
        isTrue,
      );
      expect(
        isBookableWindow(nightWindow(DateTime.utc(2026, 12, 17)), now),
        isFalse,
      );
    });

    test('khung đêm bị sửa giờ thì không hợp lệ', () {
      final fake = StayWindow(
        type: StayType.night,
        start: DateTime.utc(2026, 12, 14, 21),
        end: DateTime.utc(2026, 12, 15, 12),
      );
      expect(isBookableWindow(fake, DateTime.utc(2026, 12, 14, 9)), isFalse);
    });
  });

  group('quy tắc theo khách sạn', () {
    test('theo ngày vào trễ được tới 03:00, trả phòng 12:00', () {
      for (final (now, start) in [
        (DateTime.utc(2026, 12, 14, 9), DateTime.utc(2026, 12, 14, 14)),
        (
          DateTime.utc(2026, 12, 14, 20, 10),
          DateTime.utc(2026, 12, 14, 20, 30),
        ),
        (DateTime.utc(2026, 12, 15, 1, 10), DateTime.utc(2026, 12, 15, 1, 30)),
      ]) {
        final w = defaultWindowFor(StayType.day, now);
        expect(w.start, start, reason: '$now');
        expect(isBookableWindow(w, now), isTrue, reason: '$now');
      }
    });

    test('khách sạn đóng nhận theo ngày lúc 22:00', () {
      const rules = BookingRules(dayLastStartHour: 22);
      final now = DateTime.utc(2026, 12, 14, 22, 10);
      expect(
        defaultWindowFor(StayType.day, now, rules: rules).start,
        DateTime.utc(2026, 12, 15, 14),
      );
      expect(
        isBookableWindow(
          defaultWindowFor(StayType.day, now),
          now,
          rules: rules,
        ),
        isFalse,
      );
    });

    test('số giờ và số ngày đặt trước theo khách sạn', () {
      const rules = BookingRules(maxHours: 12, bookableDays: 7);
      final now = DateTime.utc(2026, 12, 14, 9);
      final long = hourlyWindow(
        date: DateTime.utc(2026, 12, 20),
        startMinute: 600,
        hours: 12,
      );
      expect(isBookableWindow(long, now), isFalse);
      expect(isBookableWindow(long, now, rules: rules), isTrue);
      final widest = BookingRules.widest([const BookingRules(), rules]);
      expect((widest.maxHours, widest.bookableDays), (12, 7));
    });
  });

  group('đặt trước 1 ngày, lúc 23:40', () {
    const rules = BookingRules(bookableDays: 1);
    final now = DateTime.utc(2026, 12, 14, 23, 40);

    test('vào 00:00 vẫn thuộc đêm nay, đêm mai thì ngoài hạn', () {
      for (final type in [StayType.night, StayType.day]) {
        bool ok(DateTime start, DateTime end) => isBookableWindow(
          StayWindow(type: type, start: start, end: end),
          now,
          rules: rules,
        );
        final noon = DateTime.utc(2026, 12, 15, 12);
        final nextNoon = DateTime.utc(2026, 12, 16, 12);
        expect(ok(DateTime.utc(2026, 12, 15), noon), isTrue);
        expect(ok(DateTime.utc(2026, 12, 15, 3), noon), isTrue);
        expect(ok(DateTime.utc(2026, 12, 15, 3, 30), noon), isFalse);
        expect(ok(DateTime.utc(2026, 12, 15, 22), nextNoon), isFalse);
        expect(ok(DateTime.utc(2026, 12, 16), nextNoon), isFalse);
      }
    });

    test('khung mặc định qua đêm và theo ngày là 00:00', () {
      for (final type in [StayType.night, StayType.day]) {
        final w = defaultWindowFor(type, now, rules: rules);
        expect(w.start, DateTime.utc(2026, 12, 15));
        expect(w.end, DateTime.utc(2026, 12, 15, 12));
      }
    });

    test('theo giờ vẫn tính theo ngày của giờ vào', () {
      final w = hourlyWindow(
        date: DateTime.utc(2026, 12, 15),
        startMinute: 0,
        hours: 2,
      );
      expect(isBookableWindow(w, now, rules: rules), isFalse);
      expect(isBookableWindow(w, now), isTrue);
    });
  });

  group('khung giờ mặc định', () {
    test('theo giờ: giờ vào sớm nhất, 2 giờ', () {
      final w = defaultWindowFor(
        StayType.hour,
        DateTime.utc(2026, 12, 14, 20, 10),
      );
      expect(w.start, DateTime.utc(2026, 12, 14, 20, 30));
      expect(w.hours, 2);
    });

    test('khách sạn chỉ cho 1 giờ thì mặc định 1 giờ', () {
      const rules = BookingRules(maxHours: 1);
      final now = DateTime.utc(2026, 12, 14, 20, 10);
      final w = defaultWindowFor(StayType.hour, now, rules: rules);
      expect(w.hours, 1);
      expect(isBookableWindow(w, now, rules: rules), isTrue);
    });

    test(
      'chỉ nhận trong ngày mà hết giờ vào: khung ngày mai, không đặt được',
      () {
        const rules = BookingRules(bookableDays: 1, dayLastStartHour: 20);
        final now = DateTime.utc(2026, 12, 14, 23, 40);
        final hour = defaultWindowFor(StayType.hour, now, rules: rules);
        expect(hour.start, DateTime.utc(2026, 12, 15));
        final day = defaultWindowFor(StayType.day, now, rules: rules);
        expect(day.start, DateTime.utc(2026, 12, 15, 14));
        expect(day.end, DateTime.utc(2026, 12, 16, 12));
        for (final w in [hour, day]) {
          expect(isBookableWindow(w, now, rules: rules), isFalse);
        }
        // Qua đêm vẫn vào được đêm nay.
        final night = defaultWindowFor(StayType.night, now, rules: rules);
        expect(isBookableWindow(night, now, rules: rules), isTrue);
      },
    );

    test('sau 23:30 thì sang 00:00 ngày mai', () {
      final w = defaultWindowFor(
        StayType.hour,
        DateTime.utc(2026, 12, 14, 23, 40),
      );
      expect(w.start, DateTime.utc(2026, 12, 15));
    });

    test('đêm: đặt được đêm nay tới 3 giờ sáng, trả phòng 12:00', () {
      for (final (now, start) in [
        (DateTime.utc(2026, 12, 14, 20), DateTime.utc(2026, 12, 14, 22)),
        (DateTime.utc(2026, 12, 14, 22), DateTime.utc(2026, 12, 14, 22)),
        (DateTime.utc(2026, 12, 14, 22, 5), DateTime.utc(2026, 12, 14, 22, 30)),
        (DateTime.utc(2026, 12, 14, 23, 40), DateTime.utc(2026, 12, 15)),
        (
          DateTime.utc(2026, 12, 15, 0, 0, 1),
          DateTime.utc(2026, 12, 15, 0, 30),
        ),
        (DateTime.utc(2026, 12, 15, 3), DateTime.utc(2026, 12, 15, 3)),
      ]) {
        final w = defaultWindowFor(StayType.night, now);
        expect(w.start, start, reason: '$now');
        expect(w.end, DateTime.utc(2026, 12, 15, 12), reason: '$now');
        expect(isBookableWindow(w, now), isTrue, reason: '$now');
      }
    });

    test('đêm: sau 3 giờ sáng thì sang tối cùng ngày', () {
      final w = defaultWindowFor(
        StayType.night,
        DateTime.utc(2026, 12, 15, 3, 0, 1),
      );
      expect(w.start, DateTime.utc(2026, 12, 15, 22));
      expect(
        isBookableWindow(
          StayWindow(
            type: StayType.night,
            start: DateTime.utc(2026, 12, 15, 3, 30),
            end: DateTime.utc(2026, 12, 15, 12),
          ),
          DateTime.utc(2026, 12, 15, 3, 10),
        ),
        isFalse,
      );
    });
  });

  group('biệt danh', () {
    test('chấp nhận biệt danh bình thường', () {
      expect(validateNickname('Mây Trắng'), isNull);
      expect(validateNickname('  Gấu 99 '), isNull);
      expect(validateNickname('khach_12345678'), isNull); // 8 chữ số
    });

    test('từ chối rỗng, quá ngắn, quá dài', () {
      expect(validateNickname(''), isNotNull);
      expect(validateNickname('   '), isNotNull);
      expect(validateNickname(null), isNotNull);
      expect(validateNickname('A'), isNotNull);
      expect(validateNickname('a' * (nicknameMaxLength + 1)), isNotNull);
    });

    test('đếm theo code point giống backend', () {
      expect(validateNickname('😀' * 11), isNull); // 22 đơn vị UTF-16
      expect(validateNickname('😀' * nicknameMaxLength), isNull);
      expect(validateNickname('😀' * (nicknameMaxLength + 1)), isNotNull);
      expect(validateNickname('😀'), isNotNull); // 1 code point, dưới tối thiểu
      expect(validateNickname('👨‍👩‍👧' * 4), isNull); // 4 x 5 = 20
      expect(validateNickname('👨‍👩‍👧' * 5), isNotNull);
    });

    test('từ chối chuỗi giống số điện thoại, kể cả có ký tự ngăn', () {
      for (final s in [
        '0901234567',
        '090 123 4567',
        '090.123.4567',
        '090-123-4567',
        '+84 901 234 567',
        '(090) 123 4567',
        '123456789',
        'Minh 0901234567',
        '０９０１２３４５６７', // chữ số toàn chiều rộng
        'a1b2c3d4e5f6g7h8i9',
      ]) {
        expect(validateNickname(s), isNotNull, reason: s);
      }
    });
  });

  group('refreshWindow', () {
    final day = DateTime.utc(2026, 12, 14);
    StayWindow hour(int minute, int hours, [DateTime? date]) =>
        hourlyWindow(date: date ?? day, startMinute: minute, hours: hours);

    test('còn đặt được thì giữ nguyên', () {
      final w = hour(1230, 5);
      expect(refreshWindow(w, DateTime.utc(2026, 12, 14, 20, 30)), w);
    });

    test('theo giờ: dời sang bước kế tiếp, giữ số giờ, qua được nửa đêm', () {
      final w = hour(1230, 5);
      expect(
        refreshWindow(w, DateTime.utc(2026, 12, 14, 20, 31)),
        hour(1260, 5),
      );
      expect(
        refreshWindow(w, DateTime.utc(2026, 12, 14, 23, 45)),
        hour(0, 5, DateTime.utc(2026, 12, 15)),
      );
    });

    test('số giờ vượt mức thì chỉ giảm số giờ, giữ giờ vào', () {
      expect(
        refreshWindow(
          hour(1320, 6),
          DateTime.utc(2026, 12, 14, 20),
          rules: const BookingRules(maxHours: 4),
        ),
        hour(1320, 4),
      );
    });

    test('qua đêm, theo ngày: giữ loại ở và ngày, chỉ dời giờ vào', () {
      final now = DateTime.utc(2026, 12, 14, 22, 10);
      final night = refreshWindow(nightWindow(day), now);
      expect(night.type, StayType.night);
      expect(night.start, DateTime.utc(2026, 12, 14, 22, 30));
      expect(night.end, nightWindow(day).end);
      final full = refreshWindow(dayWindow(day), now);
      expect(full.type, StayType.day);
      expect(full.start, DateTime.utc(2026, 12, 14, 22, 30));
      expect(full.end, dayWindow(day).end);
    });
  });
}
