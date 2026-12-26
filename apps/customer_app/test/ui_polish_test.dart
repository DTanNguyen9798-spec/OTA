import 'package:customer_app/data/fake_booking_repository.dart';
import 'package:customer_app/ui/motion.dart';
import 'package:customer_app/ui/room_photo.dart';
import 'package:customer_app/ui/widgets.dart';
import 'package:customer_app/ui/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support.dart';

/// Tỉ lệ tương phản WCAG giữa hai màu.
double contrast(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final hi = la > lb ? la : lb;
  final lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}

void main() {
  late FakeClock clock;

  setUp(() => clock = FakeClock(testNow()));

  FakeBookingRepository slowRepo() => FakeBookingRepository(
    clock: clock.call,
    varyAvailability: false,
    seedDemoBookings: false,
    latency: const Duration(milliseconds: 400),
  );

  group('skeleton', () {
    testWidgets('danh sách khách sạn hiện khung xám khi đang tải', (
      tester,
    ) async {
      final repo = slowRepo();
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await pumpApp(tester, clock, repo, textScale: 1);
      expect(find.byType(HotelListSkeleton), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.bySemanticsLabel('Đang tải danh sách khách sạn'), findsOne);
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(seconds: 2));
      expect(find.byType(HotelListSkeleton), findsNothing);
      await scrollToText(tester, 'Sắc Lam');
      expectNoOverflow(tester);
    });

    testWidgets('hạng phòng hiện khung xám rồi ra thẻ', (tester) async {
      await pumpApp(tester, clock, slowRepo());
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(seconds: 2));
      await scrollToText(tester, 'Sắc Lam');
      await tester.pump();
      await tester.tap(find.text('Sắc Lam'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.byType(OfferListSkeleton), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(seconds: 2));
      expect(find.byType(OfferListSkeleton), findsNothing);
      expect(find.text('Giữ chỗ 10 phút'), findsWidgets);
      expectNoOverflow(tester);
    });
  });

  group('tắt hiệu ứng (reduced motion)', () {
    testWidgets('khung xám đứng yên, màn mới hiện ngay', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await pumpApp(tester, clock, slowRepo());
      expect(find.byType(HotelListSkeleton), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(HotelListSkeleton),
          matching: find.byType(ShaderMask),
        ),
        findsNothing,
      );
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(seconds: 2));
      // Chạm thẻ: chỉ một khung hình là sang màn chi tiết, không chờ chuyển cảnh.
      await scrollToText(tester, 'Sắc Lam');
      await tester.pump();
      await tester.tap(find.text('Sắc Lam'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      expect(find.text('Chi tiết'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
    });

    testWidgets('bình thường có hiệu ứng chuyển màn', (tester) async {
      await pumpApp(tester, clock, makeRepo(clock));
      await scrollToText(tester, 'Sắc Lam');
      await tester.pump();
      await tester.tap(find.text('Sắc Lam'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byType(FadeTransition), findsWidgets);
      await settle(tester);
      expect(find.text('Chi tiết'), findsOneWidget);
    });
  });

  group('ảnh phòng', () {
    Widget host(Widget child) => MaterialApp(
      theme: buildTheme(Brightness.light),
      home: Scaffold(body: child),
    );

    testWidgets('chưa có ảnh: khối thấp, không biểu tượng', (tester) async {
      await tester.pumpWidget(
        host(const RoomPhoto(seed: 'Standard', heroTag: 'x')),
      );
      expect(find.byType(Image), findsNothing);
      expect(find.byType(Hero), findsNothing);
      expect(find.byType(Icon), findsNothing);
      expect(tester.getSize(find.byType(RoomPhoto)).height, 88);
    });

    testWidgets('có URL: dựng ảnh kèm Hero, lỗi tải thì về nền cũ', (
      tester,
    ) async {
      await tester.pumpWidget(
        host(
          const RoomPhoto(
            seed: 'Standard',
            imageUrl: 'https://example.invalid/a.jpg',
            heroTag: 'x',
          ),
        ),
      );
      expect(find.byType(Image), findsOneWidget);
      expect(find.byType(Hero), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump(const Duration(milliseconds: 200));
      // Ảnh lỗi: giữ chiều cao của ảnh, chỉ còn nền.
      expect(find.byType(Icon), findsNothing);
      expect(tester.getSize(find.byType(RoomPhoto)).height, 132);
    });
  });

  group('chạm và cỡ chữ lớn', () {
    testWidgets('ô chọn, ô chọn giờ và nút chính cao ít nhất 48', (
      tester,
    ) async {
      await pumpApp(tester, clock, makeRepo(clock), textScale: 1);
      for (final label in ['Theo giờ', 'Qua đêm']) {
        final h = tester.getSize(find.text(label).first).height;
        expect(h, greaterThan(0));
      }
      final tiles = find.byType(ChoiceTile);
      expect(tiles, findsWidgets);
      for (final e in tiles.evaluate()) {
        expect(
          tester.getSize(find.byWidget(e.widget)).height,
          greaterThanOrEqualTo(48),
        );
      }
      await tapText(tester, 'Sắc Lam');
      final button = find.widgetWithText(FilledButton, 'Giữ chỗ 10 phút').first;
      expect(tester.getSize(button).height, greaterThanOrEqualTo(48));
    });

    testWidgets('chữ 2 lần: thẻ không tràn', (tester) async {
      await pumpApp(tester, clock, makeRepo(clock), textScale: 2);
      expectNoOverflow(tester);
      await tapText(tester, 'Sắc Lam');
      expectNoOverflow(tester);
    });
  });

  group('kéo để tải lại', () {
    testWidgets('kéo xuống ở trang chủ tải lại danh sách', (tester) async {
      await pumpApp(tester, clock, makeRepo(clock));
      expect(find.byType(RefreshIndicator), findsOneWidget);
      await tester.fling(
        find.byType(CustomScrollView),
        const Offset(0, 400),
        1000,
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await settle(tester);
      await scrollToText(tester, 'Sắc Lam');
      expectNoOverflow(tester);
    });

    testWidgets('chi tiết: kéo xuống tải lại hạng phòng', (tester) async {
      await pumpApp(tester, clock, makeRepo(clock));
      await tapText(tester, 'Sắc Lam');
      expect(find.byType(RefreshIndicator), findsOneWidget);
      await tester.fling(
        find.byType(ListView).first,
        const Offset(0, 400),
        1000,
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await settle(tester);
      expect(find.text('Giữ chỗ 10 phút'), findsWidgets);
    });
  });

  group('thành công và đếm ngược', () {
    testWidgets('đặt xong có dấu tích động, đếm ngược dễ đọc', (tester) async {
      await pumpApp(tester, clock, makeRepo(clock));
      await tapText(tester, 'Sắc Lam');
      await tapText(tester, 'Giữ chỗ 10 phút');
      expect(find.text('10:00'), findsOneWidget);
      expect(find.bySemanticsLabel('Còn 10 phút 0 giây'), findsOneWidget);
      expect(find.text('Sắp hết giờ, hãy xác nhận ngay.'), findsNothing);

      clock.advance(const Duration(minutes: 9, seconds: 20));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Sắp hết giờ, hãy xác nhận ngay.'), findsOneWidget);
      // Trình đọc màn hình tự báo, và ô biệt danh có tên.
      expect(
        tester.getSemantics(find.text('Sắp hết giờ, hãy xác nhận ngay.')),
        isSemantics(isLiveRegion: true),
      );
      expect(find.text('Biệt danh'), findsOneWidget);
      expectNoOverflow(tester);

      await tester.scrollUntilVisible(
        find.byKey(const Key('nickname')),
        200,
        scrollable: find.byType(Scrollable).hitTestable().first,
      );
      await tester.enterText(find.byKey(const Key('nickname')), 'Mây Trắng');
      await tester.pump();
      await tapText(tester, 'Xác nhận đặt phòng');
      expect(find.byType(SuccessBadge), findsOneWidget);
      expect(find.bySemanticsLabel('Đặt phòng thành công'), findsOne);
      expect(find.text('Đã xác nhận đặt phòng'), findsOneWidget);
      expectNoOverflow(tester);
    });
  });

  group('tương phản', () {
    for (final b in Brightness.values) {
      test('chữ trên nền đạt 4.5:1 (${b.name})', () {
        final c = buildTheme(b).colorScheme;
        final bg = buildTheme(b).scaffoldBackgroundColor;
        final pairs = <String, (Color, Color)>{
          'onSurface/surface': (c.onSurface, c.surface),
          'onSurface/nền': (c.onSurface, bg),
          'onSurfaceVariant/surface': (c.onSurfaceVariant, c.surface),
          'onSurfaceVariant/nền': (c.onSurfaceVariant, bg),
          'primary (giá)/surface': (c.primary, c.surface),
          'primary/nền': (c.primary, bg),
          'secondary/surface': (c.secondary, c.surface),
          'onSecondary/secondary': (c.onSecondary, c.secondary),
          'onSecondaryContainer/secondaryContainer': (
            c.onSecondaryContainer,
            c.secondaryContainer,
          ),
          'tertiary/nền': (c.tertiary, bg),
          'onPrimary/primary': (c.onPrimary, c.primary),
          'onPrimaryContainer/primaryContainer': (
            c.onPrimaryContainer,
            c.primaryContainer,
          ),
          'onTertiaryContainer/tertiaryContainer': (
            c.onTertiaryContainer,
            c.tertiaryContainer,
          ),
          'onErrorContainer/errorContainer': (
            c.onErrorContainer,
            c.errorContainer,
          ),
          'error/surface': (c.error, c.surface),
        };
        pairs.forEach((name, p) {
          expect(contrast(p.$1, p.$2), greaterThanOrEqualTo(4.5), reason: name);
        });
      });
    }
  });
}
