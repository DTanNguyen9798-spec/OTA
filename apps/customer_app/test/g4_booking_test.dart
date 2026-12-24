import 'dart:async';

import 'package:customer_app/app.dart';
import 'package:customer_app/data/fake_booking_repository.dart';
import 'package:customer_app/domain/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support.dart';

/// Đếm số lệnh gửi đi; câu trả lời về khi test cho phép.
class CountingRepository extends FakeBookingRepository {
  CountingRepository(FakeClock clock)
    : super(
        clock: clock.call,
        varyAvailability: false,
        seedDemoBookings: false,
      );

  final reply = Completer<void>();
  int confirms = 0;
  int cancels = 0;

  @override
  Future<Booking> confirmHold({
    required String holdId,
    required String nickname,
  }) async {
    confirms++;
    await reply.future;
    return super.confirmHold(holdId: holdId, nickname: nickname);
  }

  @override
  Future<Booking> cancelBooking(String bookingId) {
    cancels++;
    return super.cancelBooking(bookingId);
  }
}

/// Màn 320 px, chữ 1,3, giảm chuyển động.
Future<void> pumpNarrow(
  WidgetTester tester,
  FakeClock clock,
  FakeBookingRepository repo,
  Brightness brightness,
) async {
  tester.view.physicalSize = const Size(320, 640);
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = 1.3;
  tester.platformDispatcher.platformBrightnessTestValue = brightness;
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    tester.platformDispatcher.clearAllTestValues();
  });
  await tester.pumpWidget(CustomerApp(repository: repo, clock: clock.call));
  await settle(tester);
}

Future<void> openHold(WidgetTester tester) async {
  await tapText(tester, 'Sắc Lam');
  await tapText(tester, 'Giữ chỗ 10 phút');
}

/// Không chữ nào trên màn đang mở đặt cỡ dưới 13.
void expectNoTinyText(WidgetTester tester) {
  for (final text in tester.widgetList<RichText>(find.byType(RichText))) {
    text.text.visitChildren((span) {
      final size = span.style?.fontSize;
      if (size != null) {
        expect(size, greaterThanOrEqualTo(13), reason: span.toPlainText());
      }
      return true;
    });
  }
}

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('giữ chỗ -> chi tiết -> đơn của tôi ở 320, chữ 1,3, giảm '
        'chuyển động; bấm đúp chỉ gửi một (${brightness.name})', (
      tester,
    ) async {
      final clock = FakeClock(testNow());
      final repo = CountingRepository(clock);
      await pumpNarrow(tester, clock, repo, brightness);
      await openHold(tester);

      // Giờ nhận–trả và giá luôn thấy ở thanh đáy.
      expect(find.textContaining('giá mẫu').hitTestable(), findsWidgets);
      expect(find.textContaining('20:30 – 22:30').hitTestable(), findsWidgets);
      expectNoTinyText(tester);
      expectNoOverflow(tester);

      await tester.enterText(find.byKey(const Key('nickname')), 'Mây Trắng');
      await tester.pump();
      final confirm = find.text('Xác nhận đặt phòng');
      await tester.tap(confirm);
      await tester.tap(confirm);
      await tester.pump();
      expect(repo.confirms, 1);
      repo.reply.complete();
      await settle(tester);

      expect(find.byKey(const Key('checkin-code')), findsOneWidget);
      expect(tester.hasRunningAnimations, isFalse);
      await tester.scrollUntilVisible(
        find.byKey(const Key('stay-steps')),
        200,
        scrollable: find.byType(Scrollable).hitTestable().first,
      );
      await settle(tester);
      expectNoTinyText(tester);
      expectNoOverflow(tester);

      // Bấm đúp "Huỷ đơn": chỉ một hộp hỏi lại, một lệnh huỷ.
      final cancel = find.widgetWithText(OutlinedButton, 'Huỷ đơn');
      await tester.scrollUntilVisible(
        cancel,
        200,
        scrollable: find.byType(Scrollable).hitTestable().first,
      );
      await tester.ensureVisible(cancel);
      await tester.pump();
      await tester.tap(cancel);
      await tester.tap(cancel, warnIfMissed: false);
      await settle(tester);
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Huỷ đơn'),
        ),
      );
      await settle(tester);
      expect(repo.cancels, 1);
      // Đơn huỷ không còn các bước.
      expect(find.byKey(const Key('stay-steps')), findsNothing);
      expectNoOverflow(tester);

      await goBack(tester);
      expect(find.text('Chưa có đơn sắp tới.'), findsOneWidget);
      await tapText(tester, 'Đã huỷ');
      expect(find.text('Sắc Lam'), findsOneWidget);
      expect(find.text('Mã check-in'), findsNothing);
      expectNoTinyText(tester);
      expectNoOverflow(tester);
    });
  }

  testWidgets('thẻ đơn sắp tới có mã check-in lớn', (tester) async {
    final clock = FakeClock(testNow());
    final repo = makeRepo(clock);
    await pumpNarrow(tester, clock, repo, Brightness.light);
    await openHold(tester);
    await tester.enterText(find.byKey(const Key('nickname')), 'Mây Trắng');
    await tester.pump();
    await tapText(tester, 'Xác nhận đặt phòng');
    await goBack(tester);

    final code = (await repo.bookings()).single.checkinCode;
    final text = find.text('${code.substring(0, 3)} ${code.substring(3)}');
    expect(tester.widget<Text>(text).style!.fontSize, 32);
    expectNoOverflow(tester);
  });
}
