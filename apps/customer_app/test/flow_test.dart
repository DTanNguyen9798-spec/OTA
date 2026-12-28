import 'dart:async';

import 'package:customer_app/data/fake_booking_repository.dart';
import 'package:customer_app/domain/models.dart';
import 'package:customer_app/domain/stay_window.dart';
import 'package:customer_app/screens/hold_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support.dart';

/// Cho test điều khiển lúc nào máy chủ trả lời xác nhận, và đếm số lần trả phòng.
class SlowConfirmRepository extends FakeBookingRepository {
  SlowConfirmRepository(FakeClock clock)
    : super(
        clock: clock.call,
        varyAvailability: false,
        seedDemoBookings: false,
      );

  Completer<void> reply = Completer<void>();
  int released = 0;

  @override
  Future<Booking> confirmHold({
    required String holdId,
    required String nickname,
  }) async {
    // Máy chủ ghi nhận đơn ngay, chỉ câu trả lời về chậm.
    final booking = await super.confirmHold(holdId: holdId, nickname: nickname);
    await reply.future;
    return booking;
  }

  @override
  Future<void> releaseHold(String holdId) {
    released++;
    return super.releaseHold(holdId);
  }
}

void main() {
  late FakeClock clock;

  setUp(() => clock = FakeClock(testNow()));

  /// Từ màn tìm kiếm tới màn giữ chỗ của Sắc Lam, hạng Standard.
  Future<void> openHold(WidgetTester tester) async {
    await tapText(tester, 'Sắc Lam');
    expect(find.text('Hạng phòng', skipOffstage: false), findsOneWidget);
    await tapText(tester, 'Giữ chỗ 10 phút');
    expect(find.byKey(const Key('countdown')), findsOneWidget);
  }

  Future<void> typeNickname(WidgetTester tester, String text) async {
    await tester.enterText(find.byKey(const Key('nickname')), text);
    await tester.pump();
  }

  testWidgets('tìm -> giữ chỗ -> xác nhận -> thấy trong Đơn của tôi', (
    tester,
  ) async {
    final repo = makeRepo(clock);
    await pumpApp(tester, clock, repo);

    // Màn tìm: khoảng cách, giá mẫu, số phòng còn.
    await scrollToText(tester, 'Sắc Lam');
    expect(find.textContaining('cách trung tâm 600 m'), findsWidgets);
    expect(find.textContaining('giá mẫu'), findsWidgets);
    expect(find.textContaining('Còn 9 phòng'), findsWidgets);

    await openHold(tester);
    expect(find.text('10:00'), findsOneWidget);
    expect(find.textContaining('giá mẫu'), findsWidgets);
    const deadline =
        'Huỷ đơn được trước 22:30 ngày 14/12, nếu bạn chưa nhận phòng và khách '
        'sạn chưa ghi bạn không đến.';
    // Trang khách sạn bên dưới cũng ghi hạn huỷ: chỉ xét màn giữ chỗ.
    expect(
      find.descendant(
        of: find.byType(HoldScreen),
        matching: find.text(deadline, skipOffstage: false),
      ),
      findsOneWidget,
    );
    expect(
      find.text('App chưa thu tiền khi bạn đặt phòng.', skipOffstage: false),
      findsOneWidget,
    );

    await typeNickname(tester, 'Mây Trắng');
    await tapText(tester, 'Xác nhận đặt phòng');

    // Sang chi tiết đơn với mã to.
    expect(find.text('Chi tiết đơn'), findsOneWidget);
    final bookings = await repo.bookings();
    expect(bookings, hasLength(1));
    expect(find.text(bookings.single.code), findsOneWidget);
    expect(find.byKey(const Key('checkin-code')), findsOneWidget);
    final codeSize = tester.getSize(find.byKey(const Key('checkin-code')));
    expect(codeSize.height, greaterThan(40));
    expectNoOverflow(tester);
    await tester.scrollUntilVisible(
      find.text(deadline),
      200,
      scrollable: find.byType(Scrollable).hitTestable().first,
    );

    // Quay lại: đang ở tab Đơn của tôi, thấy đơn trong "Sắc tới".
    await goBack(tester);
    await settle(tester);
    expect(find.text('Đơn của tôi'), findsWidgets);
    expect(find.text('Sắc Lam'), findsOneWidget);
    expect(find.text('Mã đơn ${bookings.single.code}'), findsOneWidget);
  });

  testWidgets('trang khách sạn nói rõ chưa thu tiền và giá chưa gồm phụ thu', (
    tester,
  ) async {
    await pumpApp(tester, clock, makeRepo(clock));
    await tapText(tester, 'Sắc Lam');
    await tester.scrollUntilVisible(
      find.textContaining('App chưa thu tiền khi bạn đặt phòng.'),
      200,
      scrollable: find.byType(Scrollable).hitTestable().first,
    );
    expect(
      find.textContaining(
        'Giá là giá mẫu. App chưa thu tiền khi bạn đặt phòng. Giá chưa gồm '
        'phụ thu phát sinh tại khách sạn (nếu có).',
      ),
      findsOneWidget,
    );
  });

  testWidgets(
    'đếm ngược theo thời điểm hết hạn, đúng khi app ra nền rồi quay lại',
    (tester) async {
      await pumpApp(tester, clock, makeRepo(clock));
      await openHold(tester);

      clock.advance(const Duration(seconds: 61));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('08:59'), findsOneWidget);

      // App ra nền 8 phút: timer không chạy, đồng hồ vẫn đi.
      clock.advance(const Duration(minutes: 8, seconds: 29));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(find.text('00:30'), findsOneWidget);
      expect(find.text('Xác nhận đặt phòng'), findsOneWidget);
    },
  );

  testWidgets('hết 10 phút: báo rõ, không xác nhận được, có đường chọn lại', (
    tester,
  ) async {
    final repo = makeRepo(clock);
    await pumpApp(tester, clock, repo);
    await openHold(tester);
    await typeNickname(tester, 'Mây Trắng');

    clock.advance(holdDuration);
    await tester.pump(const Duration(seconds: 1));

    expect(find.text('Đã hết thời gian giữ chỗ'), findsOneWidget);
    expect(find.text('Xác nhận đặt phòng'), findsNothing);
    expect(find.byKey(const Key('nickname')), findsNothing);
    expect(await repo.bookings(), isEmpty);
    expectNoOverflow(tester);

    // Chọn lại: về chi tiết khách sạn, giữ chỗ được lần nữa.
    await tapText(tester, 'Chọn lại');
    // Chi tiết giữ nguyên vị trí cuộn nên tiêu đề có thể nằm ngoài khung nhìn.
    expect(find.text('Hạng phòng', skipOffstage: false), findsOneWidget);
    await tapText(tester, 'Giữ chỗ 10 phút');
    expect(find.text('10:00'), findsOneWidget);
    expect(find.text('Xác nhận đặt phòng'), findsOneWidget);
  });

  testWidgets(
    'bấm xác nhận đúng lúc đã quá hạn (timer chưa kịp chạy) vẫn bị chặn',
    (tester) async {
      final repo = makeRepo(clock);
      await pumpApp(tester, clock, repo);
      await openHold(tester);
      await typeNickname(tester, 'Mây Trắng');

      clock.advance(holdDuration + const Duration(seconds: 1));
      await tapText(tester, 'Xác nhận đặt phòng');

      expect(find.text('Đã hết thời gian giữ chỗ'), findsOneWidget);
      expect(await repo.bookings(), isEmpty);
    },
  );

  testWidgets(
    'hết giờ trong lúc chờ máy chủ thì không trả phòng, đơn vẫn hiện',
    (tester) async {
      final repo = SlowConfirmRepository(clock);
      await pumpApp(tester, clock, repo);
      await openHold(tester);
      await typeNickname(tester, 'Mây Trắng');
      await tapText(tester, 'Xác nhận đặt phòng');

      clock.advance(holdDuration);
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Đã hết thời gian giữ chỗ'), findsNothing);
      expect(repo.released, 0);

      repo.reply.complete();
      await settle(tester);
      expect(find.text('Chi tiết đơn'), findsOneWidget);
      expect(repo.released, 0);
    },
  );

  testWidgets(
    'bấm Back khi đang xác nhận: ở lại chờ kết quả, không trả phòng',
    (tester) async {
      final repo = SlowConfirmRepository(clock);
      await pumpApp(tester, clock, repo);
      await openHold(tester);
      await typeNickname(tester, 'Mây Trắng');
      await tapText(tester, 'Xác nhận đặt phòng');
      expect(find.text('Đang xác nhận...'), findsOneWidget);

      await goBack(tester);
      expect(find.text('Đang xác nhận...'), findsOneWidget);
      expect(repo.released, 0);
      expectNoOverflow(tester);

      repo.reply.complete();
      await settle(tester);
      expect(find.text('Chi tiết đơn'), findsOneWidget);
      expect(repo.released, 0);
      expectNoOverflow(tester);
    },
  );

  testWidgets('mất mạng khi xác nhận: báo lỗi và bấm lại được', (tester) async {
    final repo = SlowConfirmRepository(clock);
    await pumpApp(tester, clock, repo);
    await openHold(tester);
    await typeNickname(tester, 'Mây Trắng');
    await tapText(tester, 'Xác nhận đặt phòng');
    expect(find.text('Đang xác nhận...'), findsOneWidget);

    repo.reply.completeError(TimeoutException('mất mạng'));
    await settle(tester);
    expect(find.text('Chưa xác nhận được, hãy thử lại'), findsOneWidget);
    expect(find.text('Xác nhận đặt phòng'), findsOneWidget);
  });

  testWidgets('biệt danh giống số điện thoại bị từ chối, không tạo đơn', (
    tester,
  ) async {
    final repo = makeRepo(clock);
    await pumpApp(tester, clock, repo);
    await openHold(tester);

    for (final s in [
      '090 123 4567',
      '090.123.4567',
      '090-123-4567',
      '0901234567',
    ]) {
      await typeNickname(tester, s);
      await tapText(tester, 'Xác nhận đặt phòng');
      expect(
        find.text('Biệt danh không được giống số điện thoại'),
        findsOneWidget,
        reason: s,
      );
      expect(await repo.bookings(), isEmpty, reason: s);
    }

    await typeNickname(tester, '');
    await tapText(tester, 'Xác nhận đặt phòng');
    expect(find.text('Nhập biệt danh để lễ tân gọi bạn'), findsOneWidget);
    expect(await repo.bookings(), isEmpty);
    expectNoOverflow(tester);
  });

  testWidgets('huỷ đơn có hỏi lại, đơn chuyển sang Đã huỷ', (tester) async {
    final repo = makeRepo(clock);
    await pumpApp(tester, clock, repo);
    await openHold(tester);
    await typeNickname(tester, 'Mây Trắng');
    await tapText(tester, 'Xác nhận đặt phòng');

    // Hỏi lại, chọn "Giữ đơn" thì không huỷ.
    await tapText(tester, 'Huỷ đơn');
    expect(find.text('Huỷ đơn này?'), findsOneWidget);
    expectNoOverflow(tester);
    await tester.tap(find.text('Giữ đơn'));
    await settle(tester);
    expect((await repo.bookings()).single.status.name, 'confirmed');

    // Huỷ thật.
    await tapText(tester, 'Huỷ đơn');
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Huỷ đơn'),
      ),
    );
    await settle(tester);
    expect((await repo.bookings()).single.status.name, 'cancelled');
    expect(find.text('Đơn đã huỷ, mã không còn dùng được.'), findsOneWidget);

    await goBack(tester);
    await settle(tester);
    await tapText(tester, 'Đã huỷ');
    expect(find.text('Sắc Lam'), findsOneWidget);
  });

  testWidgets('Đơn của tôi: đơn mẫu chia đúng ba nhóm', (tester) async {
    await pumpApp(tester, clock, makeRepo(clock, seed: true));
    await tapText(tester, 'Đơn của tôi');
    expect(find.text('Chưa có đơn sắp tới.'), findsOneWidget);
    await tapText(tester, 'Đã xong');
    expect(find.text('Nguyệt Quế'), findsOneWidget);
    await tapText(tester, 'Đã huỷ');
    expect(find.text('Bạch Dương'), findsOneWidget);
    expectNoOverflow(tester);
  });

  testWidgets('đổi loại ở và khung giờ lọc lại danh sách', (tester) async {
    await pumpApp(tester, clock, makeRepo(clock));
    // Danh sách dựng lười: màn thật cao để mọi thẻ đều được dựng.
    tester.view.physicalSize = const Size(360, 4000);
    await settle(tester);
    expect(find.text('Thanh Vân'), findsOneWidget);

    // Theo ngày: Thanh Vân không nhận.
    await tapText(tester, 'Theo ngày');
    expect(find.text('Thanh Vân'), findsNothing);
    // Đã qua 14:00 thì vào ở bước 30 phút kế tiếp.
    expect(find.textContaining('20:30 – 12:00 hôm sau'), findsOneWidget);

    // Qua đêm 22:00 hôm nay còn kịp lúc 20:10.
    await tapText(tester, 'Qua đêm');
    expect(find.textContaining('22:00 – 12:00 hôm sau'), findsOneWidget);
    expectNoOverflow(tester);
  });

  testWidgets('bảng chọn giờ: không có giờ đã qua, bước 30 phút', (
    tester,
  ) async {
    await pumpApp(tester, clock, makeRepo(clock));
    await tapText(tester, 'Khung giờ');
    expect(find.text('Chọn khung giờ'), findsOneWidget);
    expect(find.text('20:30'), findsOneWidget);
    expect(find.text('20:00'), findsNothing);
    expect(find.text('08:00'), findsNothing);
    expectNoOverflow(tester);

    // Sang ngày mai thì có đủ cả ngày.
    await tapText(tester, 'Ngày mai');
    expect(find.text('00:00'), findsOneWidget);
    expect(find.text('23:30'), findsOneWidget);

    await tapText(tester, '00:00');
    await tapHourInSheet(tester, '3 giờ');
    await tapText(tester, 'Áp dụng');
    expect(find.textContaining('Ngày mai · 00:00 – 03:00'), findsOneWidget);
  });

  testWidgets('lúc 23:10 chọn Qua đêm là đêm nay, không nhảy sang đêm mai', (
    tester,
  ) async {
    final clock = FakeClock(DateTime.utc(2026, 12, 14, 23, 10));
    await pumpApp(tester, clock, makeRepo(clock));
    await tapText(tester, 'Qua đêm');
    expect(find.text('Hôm nay · 23:30 – 12:00 hôm sau'), findsOneWidget);
  });

  testWidgets('lúc 1 giờ sáng: vào ngay đêm nay hoặc chọn tối cùng ngày', (
    tester,
  ) async {
    final clock = FakeClock(DateTime.utc(2026, 12, 15, 1, 10));
    await pumpApp(tester, clock, makeRepo(clock));
    await tapText(tester, 'Qua đêm');
    expect(find.text('Hôm nay · 01:30 – 12:00'), findsOneWidget);

    await tapText(tester, 'Khung giờ');
    final now = find.widgetWithText(ChoiceChip, 'Vào ngay');
    expect(tester.widget<ChoiceChip>(now).selected, isTrue);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Hôm nay'));
    await settle(tester);
    await tapText(tester, 'Áp dụng');
    expect(find.text('Hôm nay · 22:00 – 12:00 hôm sau'), findsOneWidget);
    expectNoOverflow(tester);
  });

  testWidgets('không tràn ở 360px, chữ 1.3 lần, cả sáng và tối', (
    tester,
  ) async {
    for (final b in [Brightness.light, Brightness.dark]) {
      final c = FakeClock(testNow());
      final repo = makeRepo(c, seed: true);
      await pumpApp(tester, c, repo, brightness: b);
      expectNoOverflow(tester);

      await tapText(tester, 'Khung giờ');
      expectNoOverflow(tester);
      await tapText(
        tester,
        'Theo ngày',
      ); // chip trong bảng chọn cũng là ChoiceTile
      expectNoOverflow(tester);
      await tapText(tester, 'Áp dụng');

      await tapText(tester, 'Sắc Lam');
      expectNoOverflow(tester);
      await tapText(tester, 'Giữ chỗ 10 phút');
      expectNoOverflow(tester);
      await typeNickname(tester, 'Mây Trắng Rất Dài Tên');
      await tapText(tester, 'Xác nhận đặt phòng');
      expectNoOverflow(tester);

      await goBack(tester);
      await settle(tester);
      expectNoOverflow(tester);
      for (final tab in ['Đã xong', 'Đã huỷ', 'Sắp tới']) {
        await tapText(tester, tab);
        expectNoOverflow(tester);
      }
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    }
  });
}
