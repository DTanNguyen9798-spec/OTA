import 'package:customer_app/data/fake_booking_repository.dart';
import 'package:customer_app/domain/models.dart';
import 'package:customer_app/domain/stay_window.dart';
import 'package:customer_app/ui/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

/// Như backend hiện nay: chưa có giá, khoảng cách, mô tả hay tiện ích.
class NoDataRepository extends FakeBookingRepository {
  NoDataRepository(FakeClock clock)
    : super(
        clock: clock.call,
        varyAvailability: false,
        seedDemoBookings: false,
      );

  // Giả như đang nối backend thật.
  @override
  bool get isSample => false;

  @override
  Future<List<HotelListing>> searchHotels({
    required String areaId,
    required StayWindow window,
  }) async => [
    for (final l in await super.searchHotels(areaId: areaId, window: window))
      HotelListing(
        hotel: l.hotel,
        distanceKm: null,
        fromPrice: null,
        roomsLeft: l.roomsLeft,
      ),
  ];

  @override
  Future<List<RoomOffer>> offers({
    required String hotelId,
    required StayWindow window,
  }) async => [
    for (final o in await super.offers(hotelId: hotelId, window: window))
      RoomOffer(
        roomType: o.roomType,
        description: '',
        amenities: const [],
        roomsLeft: o.roomsLeft,
        price: null,
      ),
  ];

  @override
  Future<Hold> createHold({
    required Hotel hotel,
    required RoomType roomType,
    required StayWindow window,
  }) async {
    final h = await super.createHold(
      hotel: hotel,
      roomType: roomType,
      window: window,
    );
    return Hold(
      id: h.id,
      hotelName: h.hotelName,
      areaName: h.areaName,
      roomType: h.roomType,
      window: h.window,
      price: null,
      createdAt: h.createdAt,
      expiresAt: h.expiresAt,
    );
  }
}

void main() {
  testWidgets(
    'backend thật thiếu giá và khoảng cách: chữ trung tính, không ghi "mẫu"',
    (tester) async {
      final clock = FakeClock(testNow());
      await pumpApp(tester, clock, NoDataRepository(clock));
      expect(find.textContaining('mẫu'), findsNothing);
      expect(find.textContaining('cách'), findsNothing);
      expect(find.textContaining(RegExp(r'\d\.\d{3}đ')), findsNothing);
      expectNoOverflow(tester);

      await tapText(tester, 'Sắc Lam');
      expect(find.text(SamplePrice.noPriceText), findsWidgets);
      expect(find.textContaining('mẫu'), findsNothing);
      expect(find.textContaining('cách'), findsNothing);
      expectNoOverflow(tester);

      await tapText(tester, 'Giữ chỗ 10 phút');
      // Giá chỉ ở thẻ, thanh đáy chỉ còn nút.
      expect(find.text(SamplePrice.noPriceText), findsOneWidget);
      expect(find.textContaining('mẫu'), findsNothing);
      expectNoOverflow(tester);
    },
  );
}
