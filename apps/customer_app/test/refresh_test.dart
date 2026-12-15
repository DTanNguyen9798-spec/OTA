// Trạng thái đổi ở máy chủ hoặc theo thời gian trong lúc app đang mở.
import 'package:customer_app/data/fake_booking_repository.dart';
import 'package:customer_app/domain/exceptions.dart';
import 'package:customer_app/domain/models.dart';
import 'package:customer_app/domain/stay_window.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support.dart';

class DeskRepository extends FakeBookingRepository {
  DeskRepository(FakeClock clock)
    : super(clock: clock.call, varyAvailability: false, seedDemoBookings: true);

  /// Quầy đã nhận khách: không phát tín hiệu [changes], như backend.
  bool checkedIn = false;
  bool cancelNotFound = false;

  /// Tải danh sách đơn gặp lỗi mạng.
  bool listOffline = false;

  /// Đơn đã biến mất khỏi máy chủ.
  final Set<String> removed = {};
  BookingRules? rules;
  StayWindow? searched;

  @override
  Future<List<Booking>> bookings() async {
    if (listOffline) throw const NetworkException();
    final list = [
      for (final b in await super.bookings())
        if (!removed.contains(b.id)) b,
    ];
    if (!checkedIn) return list;
    return [for (final b in list) b.copyWith(stayStatus: StayStatus.checkedIn)];
  }

  @override
  Future<Booking> cancelBooking(String bookingId) async {
    if (cancelNotFound) throw const BookingNotFoundException();
    if (checkedIn) throw const BookingNotCancellableException();
    return super.cancelBooking(bookingId);
  }

  @override
  Future<BookingRules> searchRules() async =>
      rules ?? await super.searchRules();

  @override
  Future<List<HotelListing>> searchHotels({
    required String areaId,
    required StayWindow window,
  }) {
    searched = window;
    return super.searchHotels(areaId: areaId, window: window);
  }
}

void main() {
  late FakeClock clock;
  late DeskRepository repo;
  setUp(() {
    clock = FakeClock(testNow());
    repo = DeskRepository(clock);
  });

  final inStay = find.text('Đang ở');

  testWidgets('mở lại tab Đơn của tôi thì tải lại', (tester) async {
    await pumpApp(tester, clock, repo);
    await tapText(tester, 'Đơn của tôi');
    expect(inStay, findsNothing);
    await tapText(tester, 'Tìm phòng');
    repo.checkedIn = true;
    await tapText(tester, 'Đơn của tôi');
    expect(inStay, findsWidgets);
  });

  testWidgets('đưa app trở lại thì tải lại đơn', (tester) async {
    await pumpApp(tester, clock, repo);
    await tapText(tester, 'Đơn của tôi');
    repo.checkedIn = true;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
    expect(inStay, findsWidgets);
  });

  testWidgets('huỷ bị từ chối thì chi tiết hiện trạng thái mới', (
    tester,
  ) async {
    final window = defaultWindowFor(StayType.hour, clock.now);
    final held = await repo.createHold(
      hotel: hotel('h1'),
      roomType: standard,
      window: window,
    );
    final booking = await repo.confirmHold(
      holdId: held.id,
      nickname: 'Mây Trắng',
    );
    await pumpApp(tester, clock, repo);
    await tapText(tester, 'Đơn của tôi');
    await tapText(tester, 'Mã đơn ${booking.code}');
    repo.checkedIn = true;
    await tapText(tester, 'Huỷ đơn');
    await tester.tap(find.text('Huỷ đơn').last);
    await settle(tester);
    expect(inStay, findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Huỷ đơn'), findsNothing);
  });

  testWidgets('huỷ báo không tìm thấy đơn thì cũng tải lại', (tester) async {
    final held = await repo.createHold(
      hotel: hotel('h1'),
      roomType: standard,
      window: defaultWindowFor(StayType.hour, clock.now),
    );
    final booking = await repo.confirmHold(
      holdId: held.id,
      nickname: 'Mây Trắng',
    );
    await pumpApp(tester, clock, repo);
    await tapText(tester, 'Đơn của tôi');
    await tapText(tester, 'Mã đơn ${booking.code}');
    repo.checkedIn = true;
    repo.cancelNotFound = true;
    await tapText(tester, 'Huỷ đơn');
    await tester.tap(find.text('Huỷ đơn').last);
    await settle(tester);
    expect(inStay, findsOneWidget);
  });

  testWidgets('đơn không còn trên máy chủ thì chi tiết ẩn nút huỷ', (
    tester,
  ) async {
    final held = await repo.createHold(
      hotel: hotel('h1'),
      roomType: standard,
      window: defaultWindowFor(StayType.hour, clock.now),
    );
    final booking = await repo.confirmHold(
      holdId: held.id,
      nickname: 'Mây Trắng',
    );
    await pumpApp(tester, clock, repo);
    await tapText(tester, 'Đơn của tôi');
    await tapText(tester, 'Mã đơn ${booking.code}');
    repo.removed.add(booking.id);
    repo.cancelNotFound = true;
    await tapText(tester, 'Huỷ đơn');
    await tester.tap(find.text('Huỷ đơn').last);
    await settle(tester);
    expect(find.widgetWithText(OutlinedButton, 'Huỷ đơn'), findsNothing);
    expect(find.byKey(const Key('booking-gone-notice')), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('tải lại gặp lỗi mạng thì nút Huỷ vẫn còn', (tester) async {
    final held = await repo.createHold(
      hotel: hotel('h1'),
      roomType: standard,
      window: defaultWindowFor(StayType.hour, clock.now),
    );
    final booking = await repo.confirmHold(
      holdId: held.id,
      nickname: 'Mây Trắng',
    );
    await pumpApp(tester, clock, repo);
    await tapText(tester, 'Đơn của tôi');
    await tapText(tester, 'Mã đơn ${booking.code}');
    repo.cancelNotFound = true;
    repo.listOffline = true;
    await tapText(tester, 'Huỷ đơn');
    await tester.tap(find.text('Huỷ đơn').last);
    await settle(tester);
    expect(find.widgetWithText(OutlinedButton, 'Huỷ đơn'), findsOneWidget);
    expect(find.byKey(const Key('booking-gone-notice')), findsNothing);
    expect(find.byType(SnackBar), findsOneWidget);
    expect(find.text('Không tìm thấy đơn.'), findsOneWidget);
  });

  testWidgets('đóng ô chọn giờ không chọn: danh sách theo khung giờ mới', (
    tester,
  ) async {
    await pumpApp(tester, clock, repo);
    clock.advance(const Duration(hours: 3));
    await tapText(tester, 'Khung giờ');
    await tester.tapAt(const Offset(10, 10));
    await settle(tester);
    expect(find.text('Áp dụng'), findsNothing);
    expect(repo.searched!.start.isBefore(clock.now), isFalse);
  });

  testWidgets('để app mở qua giờ vào thì tìm lại bằng khung giờ mới', (
    tester,
  ) async {
    await pumpApp(tester, clock, repo);
    clock.advance(const Duration(hours: 3));
    await tapText(tester, 'Sắc Lam');
    await goBack(tester);
    expect(repo.searched!.type, StayType.hour);
    expect(repo.searched!.start.isBefore(clock.now), isFalse);
  });

  testWidgets('ô chọn giờ ở màn tìm theo quy tắc mới nhất', (tester) async {
    await pumpApp(tester, clock, repo);
    repo.rules = const BookingRules(maxHours: 12);
    await tapText(tester, 'Khung giờ');
    expect(find.text('12 giờ'), findsOneWidget);
  });
}
