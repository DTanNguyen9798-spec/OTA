import 'package:customer_app/app.dart';
import 'package:customer_app/data/fake_booking_repository.dart';
import 'package:customer_app/domain/models.dart';
import 'package:customer_app/domain/stay_window.dart';
import 'package:customer_app/screens/hotel_detail_screen.dart';
import 'package:customer_app/ui/motion.dart';
import 'package:customer_app/ui/stay_picker_sheet.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support.dart';

class _EmptyRepository extends FakeBookingRepository {
  _EmptyRepository(FakeClock clock)
    : super(clock: clock.call, seedDemoBookings: false);

  @override
  Future<List<HotelListing>> searchHotels({
    required String areaId,
    required StayWindow window,
  }) async => const [];
}

void main() {
  late FakeClock clock;

  setUp(() => clock = FakeClock(testNow()));

  Future<void> pumpNarrow(
    WidgetTester tester, [
    FakeBookingRepository? repo,
  ]) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(() {
      tester.view.reset();
      tester.platformDispatcher.clearAllTestValues();
    });
    await tester.pumpWidget(
      CustomerApp(repository: repo ?? makeRepo(clock), clock: clock.call),
    );
    await settle(tester);
  }

  /// Hai lần chạm trong cùng một khung hình.
  Future<void> doubleTap(WidgetTester tester, Finder f) async {
    await Scrollable.ensureVisible(tester.element(f), alignment: 0.5);
    await tester.pump();
    final at = tester.getCenter(f);
    await tester.tapAt(at);
    await tester.tapAt(at);
    await settle(tester);
  }

  testWidgets('chạm lại loại đang chọn thì giữ khung giờ đã chọn', (
    tester,
  ) async {
    await pumpNarrow(tester);
    await tapText(tester, 'Khung giờ');
    await tapText(tester, 'Ngày mai');
    await tapText(tester, '00:00');
    await tapHourInSheet(tester, '3 giờ');
    await tapText(tester, 'Áp dụng');
    expect(find.textContaining('Ngày mai · 00:00 – 03:00'), findsOneWidget);
    await tapText(tester, 'Theo giờ');
    expect(find.textContaining('Ngày mai · 00:00 – 03:00'), findsOneWidget);
  });

  Finder windowCard() => find.text('Khung giờ');

  testWidgets('rộng 320, chữ 1,3: trang chủ và các bảng chọn không tràn', (
    tester,
  ) async {
    await pumpNarrow(tester);
    expectNoOverflow(tester);
    await tapText(tester, 'Khu vực');
    expectNoOverflow(tester);
    Navigator.of(tester.element(find.text('Chọn khu vực'))).pop();
    await settle(tester);
    await tapText(tester, 'Khung giờ');
    expect(find.text('Nhận 20:30 → Trả 22:30'), findsOneWidget);
    expectNoOverflow(tester);
  });

  testWidgets('tên app dùng màu chính, chữ trang chủ không dưới 13', (
    tester,
  ) async {
    await pumpNarrow(tester);
    final name = find.text(appName);
    expect(
      tester.widget<Text>(name).style!.color,
      Theme.of(tester.element(name)).colorScheme.primary,
    );
    for (final t in tester.widgetList<RichText>(find.byType(RichText))) {
      // Biểu tượng cũng là RichText nhưng không phải chữ để đọc.
      if (t.text.style?.fontFamily == 'MaterialIcons') continue;
      t.text.visitChildren((span) {
        final size = span.style?.fontSize;
        if (size != null) expect(size, greaterThanOrEqualTo(13));
        return true;
      });
    }
  });

  testWidgets('bấm hai lần thẻ khách sạn chỉ mở một màn', (tester) async {
    await pumpNarrow(tester);
    await tester.scrollUntilVisible(
      find.text('Sắc Lam'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await doubleTap(tester, find.text('Sắc Lam'));
    expect(find.byType(HotelDetailScreen, skipOffstage: false), findsOneWidget);
  });

  testWidgets('bấm hai lần ô khung giờ, Áp dụng: một bảng, không thoát app', (
    tester,
  ) async {
    await pumpNarrow(tester);
    await doubleTap(tester, windowCard());
    expect(find.byType(StayPickerSheet), findsOneWidget);
    await doubleTap(tester, find.widgetWithText(FilledButton, 'Áp dụng'));
    expect(find.byType(StayPickerSheet), findsNothing);
    expect(windowCard(), findsOneWidget);
    expectNoOverflow(tester);
  });

  testWidgets('tắt hiệu ứng: bảng chọn giờ hiện và đóng ngay', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    await pumpNarrow(tester);
    await tester.tap(windowCard());
    await tester.pump();
    await tester.pump();
    final at = tester.getTopLeft(find.byType(StayPickerSheet));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.getTopLeft(find.byType(StayPickerSheet)), at);
    Navigator.of(tester.element(find.byType(StayPickerSheet))).pop();
    await tester.pump();
    await tester.pump();
    expect(find.byType(StayPickerSheet), findsNothing);
  });

  testWidgets('tải lại cùng khung giờ giữ danh sách, đổi loại ở thì tải mới', (
    tester,
  ) async {
    final repo = FakeBookingRepository(
      clock: clock.call,
      varyAvailability: false,
      seedDemoBookings: false,
      latency: const Duration(milliseconds: 400),
    );
    await pumpNarrow(tester, repo);
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(seconds: 2));
    expect(find.byType(HotelListSkeleton), findsNothing);

    await tester.fling(
      find.byType(CustomScrollView),
      const Offset(0, 400),
      1000,
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(HotelListSkeleton, skipOffstage: false), findsNothing);
    await tester.pump(const Duration(seconds: 2));
    await settle(tester);

    await tester.tap(find.text('Qua đêm'));
    await tester.pump();
    expect(find.byType(HotelListSkeleton, skipOffstage: false), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('thẻ khách sạn có địa chỉ', (tester) async {
    await pumpNarrow(tester);
    await scrollToText(tester, 'Sắc Lam');
    expect(find.textContaining('Đường Mẫu'), findsWidgets);
    expectNoOverflow(tester);
  });

  testWidgets('không có khách sạn: có nút đổi khu vực', (tester) async {
    await pumpNarrow(tester, _EmptyRepository(clock));
    await tapText(tester, 'Đổi khu vực');
    expect(find.text('Chọn khu vực'), findsOneWidget);
    expectNoOverflow(tester);
  });
}
