// Trạng thái đổi ở máy chủ hoặc theo thời gian trong lúc app đang mở.
import 'dart:async';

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

  /// Proxy trả lỗi này cho lệnh huỷ; [cancelApplied] thì máy chủ đã huỷ trước đó.
  BookingException? cancelError;
  bool cancelApplied = false;

  /// Tải danh sách đơn gặp lỗi mạng.
  bool listOffline = false;

  /// Có thì tải danh sách chờ tới khi hoàn tất.
  Completer<void>? listGate;

  /// Đơn đã biến mất khỏi máy chủ.
  final Set<String> removed = {};
  BookingRules? rules;
  StayWindow? searched;

  @override
  Future<List<Booking>> bookings() async {
    if (listGate case final gate?) await gate.future;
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
    if (cancelError case final error?) {
      if (cancelApplied) await super.cancelBooking(bookingId);
      throw error;
    }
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

  testWidgets('hết giờ nhận trong hạn đặt trước: báo rõ, không hỏi máy chủ', (
    tester,
  ) async {
    clock.now = DateTime.utc(2026, 12, 14, 23, 40);
    repo.rules = const BookingRules(bookableDays: 1, dayLastStartHour: 20);
    await pumpApp(tester, clock, repo);
    repo.searched = null;
    await tapText(tester, 'Theo ngày');
    expect(tester.takeException(), isNull);
    expect(repo.searched, isNull);
    expect(find.textContaining('đã hết giờ nhận loại này'), findsOneWidget);
    await tapText(tester, 'Qua đêm');
    expect(repo.searched?.type, StayType.night);
  });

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

  Future<void> openNewBooking(WidgetTester tester) async {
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
  }

  Future<void> cancelOnDetail(WidgetTester tester) async {
    await tapText(tester, 'Huỷ đơn');
    await tester.tap(find.text('Huỷ đơn').last);
    await settle(tester);
  }

  final cancelButton = find.widgetWithText(OutlinedButton, 'Huỷ đơn');
  final unknownNotice = find.byKey(const Key('cancel-unknown-notice'));

  testWidgets('proxy 504 sau khi máy chủ đã huỷ: tải lại thấy đơn đã huỷ', (
    tester,
  ) async {
    await openNewBooking(tester);
    repo.cancelError = const ServerException(504);
    repo.cancelApplied = true;
    await cancelOnDetail(tester);
    expect(find.text('Đơn đã huỷ, mã không còn dùng được.'), findsOneWidget);
    expect(cancelButton, findsNothing);
    expect(unknownNotice, findsNothing);
    expect(find.text('Đã huỷ đơn.'), findsOneWidget);
  });

  testWidgets(
    'proxy 503 khi máy chủ chưa huỷ: đơn còn, báo lỗi, huỷ lại được',
    (tester) async {
      await openNewBooking(tester);
      repo.cancelError = const ServerException(503);
      await cancelOnDetail(tester);
      expect(cancelButton, findsOneWidget);
      expect(unknownNotice, findsNothing);
      expect(find.text('Máy chủ đang lỗi, hãy thử lại sau.'), findsOneWidget);
    },
  );

  testWidgets('proxy 504 và tải lại cũng lỗi: nói rõ chưa rõ đã huỷ chưa', (
    tester,
  ) async {
    await openNewBooking(tester);
    repo.cancelError = const ServerException(504);
    repo.cancelApplied = true;
    repo.listOffline = true;
    await cancelOnDetail(tester);
    expect(unknownNotice, findsOneWidget);
    expect(
      find.text('Đưa mã check-in và mã đơn cho lễ tân khi đến.'),
      findsNothing,
    );
    expect(find.byType(SnackBar), findsNothing);

    // Mạng trở lại, bấm huỷ lần nữa: backend trả 200 kèm đơn đã huỷ.
    repo.cancelError = null;
    repo.listOffline = false;
    await cancelOnDetail(tester);
    expect(unknownNotice, findsNothing);
    expect(find.text('Đơn đã huỷ, mã không còn dùng được.'), findsOneWidget);
    expect(find.text('Đã huỷ đơn.'), findsOneWidget);
  });

  testWidgets('đang tải lại sau 504 thì nút Huỷ vẫn khoá', (tester) async {
    await openNewBooking(tester);
    repo.cancelError = const ServerException(504);
    repo.cancelApplied = true;
    final gate = repo.listGate = Completer<void>();
    await cancelOnDetail(tester);
    final busy = find.widgetWithText(OutlinedButton, 'Đang huỷ...');
    expect(busy, findsOneWidget);
    expect(tester.widget<OutlinedButton>(busy).onPressed, isNull);

    gate.complete();
    repo.listGate = null;
    await settle(tester);
    expect(find.text('Đơn đã huỷ, mã không còn dùng được.'), findsOneWidget);
    expect(cancelButton, findsNothing);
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
