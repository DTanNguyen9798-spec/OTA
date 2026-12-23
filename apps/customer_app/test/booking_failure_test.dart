import 'dart:async';

import 'package:customer_app/data/fake_booking_repository.dart';
import 'package:customer_app/domain/exceptions.dart';
import 'package:customer_app/domain/models.dart';
import 'package:customer_app/domain/stay_window.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support.dart';

/// Bản giả ném lỗi theo ý test và ghi lại các chỗ đã trả.
class FailingRepository extends FakeBookingRepository {
  FailingRepository(FakeClock clock)
    : super(
        clock: clock.call,
        varyAvailability: false,
        seedDemoBookings: false,
      );

  BookingException? holdError;
  BookingException? confirmError;
  final released = <String>[];
  final log = <String>[];
  Completer<void>? releaseGate;

  @override
  Future<Hold> createHold({
    required Hotel hotel,
    required RoomType roomType,
    required StayWindow window,
  }) async {
    if (holdError case final e?) throw e;
    return super.createHold(hotel: hotel, roomType: roomType, window: window);
  }

  @override
  Future<List<RoomOffer>> offers({
    required String hotelId,
    required StayWindow window,
  }) {
    log.add('offers');
    return super.offers(hotelId: hotelId, window: window);
  }

  @override
  Future<Booking> confirmHold({
    required String holdId,
    required String nickname,
  }) async {
    if (confirmError case final e?) throw e;
    return super.confirmHold(holdId: holdId, nickname: nickname);
  }

  @override
  Future<void> releaseHold(String holdId) async {
    released.add(holdId);
    log.add('release');
    await releaseGate?.future;
    return super.releaseHold(holdId);
  }
}

void main() {
  late FakeClock clock;
  late FailingRepository repo;
  setUp(() {
    clock = FakeClock(testNow());
    repo = FailingRepository(clock);
  });

  Future<void> openHotel(WidgetTester tester) async {
    await pumpApp(tester, clock, repo);
    await tapText(tester, 'Sắc Lam');
  }

  Future<void> confirm(WidgetTester tester) async {
    await tester.enterText(find.byKey(const Key('nickname')), 'Mây Trắng');
    await tester.pump();
    await tapText(tester, 'Xác nhận đặt phòng');
  }

  for (final (name, error, message) in [
    ('hết phòng', const SoldOutException(), const SoldOutException().message),
    (
      'khung giờ không hợp lệ',
      const InvalidWindowException(),
      '${const InvalidWindowException().message} Hãy chọn lại khung giờ.',
    ),
    (
      'chặn đặt mới',
      const BookingRestrictedException(),
      const BookingRestrictedException().message,
    ),
    (
      'cần OTP',
      VerificationRequiredException(VerificationKind.otp),
      VerificationRequiredException(VerificationKind.otp).message,
    ),
    (
      'cần đặt cọc',
      VerificationRequiredException(VerificationKind.deposit, 100000),
      VerificationRequiredException(VerificationKind.deposit).message,
    ),
    (
      'chưa kiểm được xác thực',
      const VerificationUnavailableException(),
      const VerificationUnavailableException().message,
    ),
  ]) {
    testWidgets('giữ chỗ bị $name: báo rõ, không sang màn giữ chỗ', (
      tester,
    ) async {
      repo.holdError = error;
      await openHotel(tester);
      await tapText(tester, 'Giữ chỗ 10 phút');

      expect(find.textContaining(message), findsOneWidget);
      expect(find.byKey(const Key('countdown')), findsNothing);
      expectNoOverflow(tester);
    });
  }

  testWidgets('rời màn giữ chỗ khi chưa xác nhận thì trả phòng một lần', (
    tester,
  ) async {
    await openHotel(tester);
    await tapText(tester, 'Giữ chỗ 10 phút');
    expect(repo.released, isEmpty);

    await goBack(tester);
    await settle(tester);
    expect(repo.released, hasLength(1));
    expect(await repo.bookings(), isEmpty);
  });

  testWidgets('xác nhận mất mạng, có mạng lại bấm lại: đúng một đơn, '
      'không trả phòng', (tester) async {
    await openHotel(tester);
    await tapText(tester, 'Giữ chỗ 10 phút');

    repo.confirmError = const NetworkException();
    await confirm(tester);
    expect(find.textContaining('Chưa xác nhận được.'), findsOneWidget);
    expect(await repo.bookings(), isEmpty);

    repo.confirmError = null;
    await tapText(tester, 'Xác nhận đặt phòng');
    expect(find.text('Chi tiết đơn'), findsOneWidget);
    expect(await repo.bookings(), hasLength(1));
    expect(repo.released, isEmpty);
  });

  testWidgets('trả phòng xong mới tải lại: phòng cuối không hiện hết phòng', (
    tester,
  ) async {
    await openHotel(tester);
    await tapText(tester, 'Giữ chỗ 10 phút');
    repo.releaseGate = Completer<void>();
    repo.log.clear();

    await goBack(tester);
    expect(repo.log, ['release']);
    repo.releaseGate!.complete();
    await settle(tester);
    expect(repo.log, ['release', 'offers']);
  });

  testWidgets('chưa rõ đơn đã thành: Back hỏi lại, mở được Đơn của tôi, '
      'không trả phòng', (tester) async {
    await openHotel(tester);
    await tapText(tester, 'Giữ chỗ 10 phút');
    repo.confirmError = const NetworkException();
    await confirm(tester);
    // Bấm lại bị chặn giữa đường: vẫn chưa biết lần đầu đã thành đơn chưa.
    repo.confirmError = const ServerException(429);
    await tapText(tester, 'Xác nhận đặt phòng');

    await goBack(tester);
    expect(find.text('Đơn có thể đã thành'), findsOneWidget);
    await tapText(tester, 'Ở lại');
    expect(find.text('Giữ chỗ'), findsOneWidget);

    await goBack(tester);
    await tapText(tester, 'Xem đơn của tôi');
    expect(find.text('Giữ chỗ'), findsNothing);
    expect(find.text('Đơn của tôi'), findsWidgets);
    expect(repo.released, isEmpty);
    expectNoOverflow(tester);
  });

  for (final (name, error, unsure) in [
    ('mất mạng', const NetworkException(), true),
    ('máy chủ 500', const ServerException(500), true),
    ('máy chủ từ chối 400', const ServerException(400), false),
  ]) {
    testWidgets('xác nhận lỗi ($name) rồi hết giờ: chỉ nhắc xem đơn khi chưa '
        'rõ kết quả', (tester) async {
      await openHotel(tester);
      await tapText(tester, 'Giữ chỗ 10 phút');
      repo.confirmError = error;
      await confirm(tester);

      clock.advance(const Duration(minutes: 11));
      await tester.pump(const Duration(seconds: 1));
      await settle(tester);

      expect(find.text('Đã hết thời gian giữ chỗ'), findsOneWidget);
      expect(
        find.textContaining('đơn có thể đã thành'),
        unsure ? findsOneWidget : findsNothing,
      );
      expectNoOverflow(tester);
    });
  }
}
