import 'package:customer_app/data/fake_booking_repository.dart';
import 'package:customer_app/domain/exceptions.dart';
import 'package:customer_app/domain/models.dart';
import 'package:customer_app/domain/stay_window.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

void main() {
  late FakeClock clock;
  late FakeBookingRepository repo;
  late StayWindow window;

  setUp(() {
    clock = FakeClock(testNow());
    repo = makeRepo(clock);
    window = defaultWindowFor(StayType.hourly, clock.now);
  });

  Future<int> roomsLeft(RoomTier tier) async => (await repo.offers(
    hotelId: 'h1',
    window: window,
  )).firstWhere((o) => o.tier == tier).roomsLeft;

  test('giữ chỗ hết hạn đúng 10 phút, quá hạn không xác nhận được', () async {
    final hold = await repo.createHold(
      hotelId: 'h1',
      tier: RoomTier.standard,
      window: window,
    );
    expect(hold.expiresAt, clock.now.add(const Duration(minutes: 10)));

    clock.advance(const Duration(minutes: 9, seconds: 59));
    expect(hold.isExpired(clock.now), isFalse);
    expect(hold.remaining(clock.now), const Duration(seconds: 1));

    clock.advance(const Duration(seconds: 1));
    expect(hold.isExpired(clock.now), isTrue);
    expect(hold.remaining(clock.now), Duration.zero);
    await expectLater(
      repo.confirmHold(holdId: hold.id, nickname: 'Mây Trắng'),
      throwsA(isA<HoldExpiredException>()),
    );
    expect(await repo.bookings(), isEmpty);
  });

  test('xác nhận trong hạn tạo đơn có mã đơn và mã check-in', () async {
    final hold = await repo.createHold(
      hotelId: 'h1',
      tier: RoomTier.deluxe,
      window: window,
    );
    final b = await repo.confirmHold(holdId: hold.id, nickname: ' Mây Trắng ');
    expect(b.nickname, 'Mây Trắng');
    expect(b.code, matches(RegExp(r'^DH-[A-Z0-9]{6}$')));
    expect(b.checkinCode, matches(RegExp(r'^\d{6}$')));
    expect(b.status, BookingStatus.confirmed);
    expect(await repo.bookings(), hasLength(1));
    // Xác nhận lại cùng giữ chỗ thì không được.
    await expectLater(
      repo.confirmHold(holdId: hold.id, nickname: 'Mây Trắng'),
      throwsA(isA<HoldExpiredException>()),
    );
  });

  test('biệt danh giống số điện thoại bị chặn cả ở repository', () async {
    final hold = await repo.createHold(
      hotelId: 'h1',
      tier: RoomTier.standard,
      window: window,
    );
    await expectLater(
      repo.confirmHold(holdId: hold.id, nickname: '090 123 4567'),
      throwsA(isA<InvalidNicknameException>()),
    );
    expect(await repo.bookings(), isEmpty);
  });

  test('giữ chỗ trừ tồn, hết hạn hoặc nhả thì trả lại', () async {
    final before = await roomsLeft(RoomTier.luxury);
    final hold = await repo.createHold(
      hotelId: 'h1',
      tier: RoomTier.luxury,
      window: window,
    );
    expect(await roomsLeft(RoomTier.luxury), before - 1);

    clock.advance(holdDuration);
    expect(await roomsLeft(RoomTier.luxury), before);

    final again = await repo.createHold(
      hotelId: 'h1',
      tier: RoomTier.luxury,
      window: defaultWindowFor(StayType.hourly, clock.now),
    );
    await repo.releaseHold(again.id);
    expect(hold.id, isNot(again.id));
  });

  test('hết phòng thì không giữ được nữa (không đặt trùng)', () async {
    final total = await roomsLeft(RoomTier.luxury);
    for (var i = 0; i < total; i++) {
      await repo.createHold(
        hotelId: 'h1',
        tier: RoomTier.luxury,
        window: window,
      );
    }
    expect(await roomsLeft(RoomTier.luxury), 0);
    await expectLater(
      repo.createHold(hotelId: 'h1', tier: RoomTier.luxury, window: window),
      throwsA(isA<SoldOutException>()),
    );
  });

  test('không giữ chỗ cho khung giờ đã qua', () async {
    final past = hourlyWindow(
      date: dateOnly(clock.now),
      startMinute: 19 * 60,
      hours: 2,
    );
    await expectLater(
      repo.createHold(hotelId: 'h1', tier: RoomTier.standard, window: past),
      throwsA(isA<InvalidWindowException>()),
    );
  });

  test('khách sạn không nhận theo ngày thì không giữ được loại đó', () async {
    final day = defaultWindowFor(StayType.day, clock.now);
    final listings = await repo.searchHotels(areaId: 'q1', window: day);
    expect(listings.any((l) => l.hotel.id == 'h2'), isFalse);
    await expectLater(
      repo.createHold(hotelId: 'h2', tier: RoomTier.standard, window: day),
      throwsA(isA<InvalidWindowException>()),
    );
  });

  test('tìm kiếm sắp theo khoảng cách tới khu vực đã chọn', () async {
    final q1 = await repo.searchHotels(areaId: 'q1', window: window);
    final tb = await repo.searchHotels(areaId: 'tb', window: window);
    expect(q1.first.hotel.id, 'h1');
    expect(tb.first.hotel.id, 'h7');
    final d = q1.map((l) => l.distanceKm).toList();
    expect(d, [...d]..sort());
  });

  test('huỷ đơn trả phòng; đã qua giờ vào thì không huỷ được', () async {
    final hold = await repo.createHold(
      hotelId: 'h1',
      tier: RoomTier.standard,
      window: window,
    );
    final b = await repo.confirmHold(holdId: hold.id, nickname: 'Mây Trắng');
    final held = await roomsLeft(RoomTier.standard);

    final cancelled = await repo.cancelBooking(b.id);
    expect(cancelled.status, BookingStatus.cancelled);
    expect(await roomsLeft(RoomTier.standard), held + 1);

    final hold2 = await repo.createHold(
      hotelId: 'h1',
      tier: RoomTier.standard,
      window: window,
    );
    final b2 = await repo.confirmHold(holdId: hold2.id, nickname: 'Mây Trắng');
    clock.now = window.start;
    await expectLater(
      repo.cancelBooking(b2.id),
      throwsA(isA<BookingNotCancellableException>()),
    );
  });
}
