import 'package:customer_app/domain/exceptions.dart';
import 'package:customer_app/domain/models.dart';
import 'package:customer_app/domain/stay_window.dart';
import 'package:customer_app/data/fake_booking_repository.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

/// Bản giả bị "mất mạng" ở những thao tác có tên trong [down].
class FlakyRepository extends FakeBookingRepository {
  FlakyRepository(FakeClock clock)
    : super(
        clock: clock.call,
        varyAvailability: false,
        seedDemoBookings: false,
      );

  final down = <String>{};

  Future<T> _call<T>(String name, Future<T> Function() real) async {
    if (down.contains(name)) throw const NetworkException();
    return real();
  }

  @override
  Future<List<Area>> areas() => _call('areas', super.areas);

  @override
  Future<List<HotelListing>> searchHotels({
    required String areaId,
    required StayWindow window,
  }) =>
      _call('search', () => super.searchHotels(areaId: areaId, window: window));

  @override
  Future<List<RoomOffer>> offers({
    required String hotelId,
    required StayWindow window,
  }) => _call('offers', () => super.offers(hotelId: hotelId, window: window));

  @override
  Future<Hold> createHold({
    required Hotel hotel,
    required RoomType roomType,
    required StayWindow window,
  }) => _call(
    'hold',
    () => super.createHold(hotel: hotel, roomType: roomType, window: window),
  );

  @override
  Future<List<Booking>> bookings() => _call('bookings', super.bookings);
}

void main() {
  late FakeClock clock;
  late FlakyRepository repo;
  setUp(() {
    clock = FakeClock(testNow());
    repo = FlakyRepository(clock);
  });

  const offline = 'Không kết nối được. Kiểm tra mạng rồi thử lại.';

  for (final step in ['areas', 'search']) {
    testWidgets('màn tìm: mất mạng ở $step thì báo và thử lại được', (
      tester,
    ) async {
      repo.down.add(step);
      await pumpApp(tester, clock, repo);
      expect(find.text(offline), findsOneWidget);
      expectNoOverflow(tester);

      repo.down.clear();
      await tapText(tester, 'Thử lại');
      expect(find.text(offline), findsNothing);
      expect(find.text('Sắc Lam'), findsOneWidget);
    });
  }

  testWidgets('chi tiết khách sạn: mất mạng khi tải và khi giữ chỗ', (
    tester,
  ) async {
    repo.down.add('offers');
    await pumpApp(tester, clock, repo);
    await tapText(tester, 'Sắc Lam');
    expect(find.text(offline), findsOneWidget);

    repo.down
      ..clear()
      ..add('hold');
    await tapText(tester, 'Thử lại');
    await tapText(tester, 'Giữ chỗ 10 phút');
    expect(find.text(offline), findsOneWidget);
    // Vẫn ở màn chi tiết, nút bấm lại được.
    expect(find.text('Xác nhận đặt phòng'), findsNothing);
    expect(find.text('Giữ chỗ 10 phút'), findsWidgets);
    expect(find.text('Đang giữ chỗ...'), findsNothing);
  });

  testWidgets('đơn của tôi: mất mạng thì báo, có mạng lại thì tải được', (
    tester,
  ) async {
    repo.down.add('bookings');
    await pumpApp(tester, clock, repo);
    await tapText(tester, 'Đơn của tôi');
    expect(find.text(offline), findsOneWidget);

    repo.down.clear();
    await tapText(tester, 'Thử lại');
    expect(find.text('Chưa có đơn sắp tới.'), findsOneWidget);
  });
}
