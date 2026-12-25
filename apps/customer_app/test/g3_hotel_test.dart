// G3: màn chi tiết khách sạn có thanh đặt dính đáy.
import 'dart:async';

import 'package:customer_app/data/fake_booking_repository.dart';
import 'package:customer_app/domain/models.dart';
import 'package:customer_app/domain/stay_window.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support.dart';

class CountingRepository extends FakeBookingRepository {
  CountingRepository(FakeClock clock)
    : super(
        clock: clock.call,
        varyAvailability: false,
        seedDemoBookings: false,
      );

  final holds = <RoomType>[];
  Completer<void>? holdGate;
  Completer<void>? offersGate;
  Set<RoomType> soldOut = {};
  String? description;
  List<String>? amenities;

  @override
  Future<List<RoomOffer>> offers({
    required String hotelId,
    required StayWindow window,
  }) async {
    final list = await super.offers(hotelId: hotelId, window: window);
    await offersGate?.future;
    return [
      for (final o in list)
        RoomOffer(
          roomType: o.roomType,
          description: description ?? o.description,
          amenities: amenities ?? o.amenities,
          roomsLeft: soldOut.contains(o.roomType) ? 0 : o.roomsLeft,
          price: o.price,
        ),
    ];
  }

  @override
  Future<Hold> createHold({
    required Hotel hotel,
    required RoomType roomType,
    required StayWindow window,
  }) async {
    holds.add(roomType);
    await holdGate?.future;
    return super.createHold(hotel: hotel, roomType: roomType, window: window);
  }
}

void main() {
  late FakeClock clock;
  late CountingRepository repo;
  setUp(() {
    clock = FakeClock(testNow());
    repo = CountingRepository(clock);
  });

  final bar = find.byKey(const Key('book-bar'));
  final button = find.descendant(of: bar, matching: find.byType(FilledButton));
  Finder inBar(String text) =>
      find.descendant(of: bar, matching: find.textContaining(text));

  Future<void> openHotel(WidgetTester tester) async {
    await pumpApp(tester, clock, repo);
    await tapText(tester, 'Sắc Lam');
  }

  testWidgets('rộng 320, chữ 1,3: thanh đáy đứng yên khi cuộn, không tràn', (
    tester,
  ) async {
    await openHotel(tester);
    tester.view.physicalSize = const Size(320, 640);
    await settle(tester);
    expectNoOverflow(tester);

    expect(inBar('Standard · Hôm nay · 20:30'), findsOneWidget);
    expect(inBar('182.000đ'), findsOneWidget);
    expect(tester.getSize(button).height, greaterThanOrEqualTo(48));
    expect(find.byType(FilledButton), findsOneWidget);

    final before = tester.getRect(button);
    await tester.drag(find.byType(ListView).first, const Offset(0, -600));
    await settle(tester);
    expect(tester.getRect(button), before);
    expect(before.bottom, lessThanOrEqualTo(640));
    expectNoOverflow(tester);
  });

  testWidgets('chọn hạng khác: thanh đáy đổi giá và giữ đúng hạng đó', (
    tester,
  ) async {
    await openHotel(tester);
    await tapText(tester, 'Deluxe');
    expect(inBar('Deluxe · '), findsOneWidget);
    expect(inBar('260.000đ'), findsOneWidget);
    await tester.tap(button);
    await settle(tester);
    expect(repo.holds, [deluxe]);
  });

  testWidgets('bấm hai lần chỉ gửi một lần giữ chỗ', (tester) async {
    await openHotel(tester);
    repo.holdGate = Completer<void>();
    await tester.tap(button);
    await tester.tap(button);
    await tester.pump();
    await tester.tap(button, warnIfMissed: false);
    expect(repo.holds, hasLength(1));
    expect(inBar('Đang giữ chỗ...'), findsOneWidget);
    repo.holdGate!.complete();
    await settle(tester);
    expect(find.byKey(const Key('countdown')), findsOneWidget);
  });

  testWidgets('kéo tải lại: giữ danh sách, khoá nút tới khi có số mới', (
    tester,
  ) async {
    await openHotel(tester);
    repo.offersGate = Completer<void>();
    tester
        .state<RefreshIndicatorState>(
          find.byType(RefreshIndicator).hitTestable().last,
        )
        .show()
        .ignore();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Standard', skipOffstage: false), findsOneWidget);
    expect(tester.widget<FilledButton>(button).onPressed, isNull);
    repo.offersGate!.complete();
    await settle(tester);
    expect(tester.widget<FilledButton>(button).onPressed, isNotNull);
  });

  testWidgets('hạng đầu hết phòng thì chọn hạng còn; hết sạch thì khoá nút', (
    tester,
  ) async {
    repo.soldOut = {standard};
    await openHotel(tester);
    expect(inBar('Deluxe · '), findsOneWidget);

    await goBack(tester);
    repo.soldOut = {standard, deluxe, luxury};
    await tapText(tester, 'Sắc Lam');
    expect(inBar('Hết phòng'), findsOneWidget);
    expect(inBar('đ /'), findsNothing);
    expect(tester.widget<FilledButton>(button).onPressed, isNull);
  });

  testWidgets('hạng đã chọn hết phòng thì không tự đổi hạng, khách chọn lại', (
    tester,
  ) async {
    await openHotel(tester);
    await tapText(tester, 'Deluxe');
    repo.soldOut = {deluxe};
    tester
        .state<RefreshIndicatorState>(
          find.byType(RefreshIndicator).hitTestable().last,
        )
        .show()
        .ignore();
    await settle(tester);
    expect(inBar('Hãy chọn hạng khác'), findsOneWidget);
    expect(tester.widget<FilledButton>(button).onPressed, isNull);
    await tapText(tester, 'Standard');
    await tester.tap(button);
    await settle(tester);
    expect(repo.holds, [standard]);
  });

  testWidgets('giảm chuyển động: màn chi tiết không còn hiệu ứng', (
    tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await openHotel(tester);
    await tapText(tester, 'Deluxe');
    // Cho vệt mực khi chạm tắt hẳn.
    await tester.pump(const Duration(seconds: 2));
    expect(tester.hasRunningAnimations, isFalse);
  });

  for (final size in const [Size(360, 780), Size(780, 360), Size(1280, 800)]) {
    testWidgets(
      '${size.width.toInt()}x${size.height.toInt()} chữ 1,5: mô tả 500 '
      'ký tự, 20 tiện ích dài hiện đủ, không tràn',
      (tester) async {
        repo.description = 'Phòng rộng, yên tĩnh, có ban công. ' * 15;
        repo.description = repo.description!.substring(0, 500);
        repo.amenities = [
          for (var i = 10; i < 30; i++)
            'Tiện ích số $i rất dài '.padRight(40, 'm'),
        ];
        await pumpApp(tester, clock, repo, textScale: 1.5);
        await tapText(tester, 'Sắc Lam');
        tester.view.physicalSize = size;
        await settle(tester);
        expectNoOverflow(tester);

        // Cả ba hạng cùng mô tả và tiện ích; danh sách dựng lười.
        final last = find.text(repo.amenities!.last);
        for (var i = 0; i < 100 && last.evaluate().isEmpty; i++) {
          await tester.drag(find.byType(ListView).first, const Offset(0, -200));
          await tester.pump();
        }
        expect(last, findsWidgets);
        expect(tester.getRect(last.first).right, lessThanOrEqualTo(size.width));
        expect(button.hitTestable(), findsOneWidget);
        // Cuộn hết trang: các phần dưới cũng không tràn.
        for (var i = 0; i < 60; i++) {
          await tester.drag(find.byType(ListView).first, const Offset(0, -300));
          await tester.pump();
          expectNoOverflow(tester);
        }
        await settle(tester);
        expectNoOverflow(tester);
      },
    );
  }
}
