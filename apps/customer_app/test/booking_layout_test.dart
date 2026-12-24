// Bố cục đặt phòng: thanh đáy, khối giấy tờ, hạng hết phòng, thẻ tìm, lưới giờ.
import 'package:customer_app/data/fake_booking_repository.dart';
import 'package:customer_app/domain/models.dart';
import 'package:customer_app/domain/stay_window.dart';
import 'package:customer_app/ui/format.dart';
import 'package:customer_app/ui/stay_picker_sheet.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support.dart';

class SoldOutRepository extends FakeBookingRepository {
  SoldOutRepository(FakeClock clock)
    : super(
        clock: clock.call,
        varyAvailability: false,
        seedDemoBookings: false,
      );

  Set<RoomType> soldOut = {};

  @override
  Future<List<RoomOffer>> offers({
    required String hotelId,
    required StayWindow window,
  }) async {
    final list = await super.offers(hotelId: hotelId, window: window);
    return [
      for (final o in list)
        RoomOffer(
          roomType: o.roomType,
          description: o.description,
          amenities: o.amenities,
          roomsLeft: soldOut.contains(o.roomType) ? 0 : o.roomsLeft,
          price: o.price,
        ),
    ];
  }
}

void main() {
  late FakeClock clock;
  late SoldOutRepository repo;
  setUp(() {
    clock = FakeClock(testNow());
    repo = SoldOutRepository(clock);
  });

  const noAccount = 'Không cần tài khoản · đặt bằng biệt danh';

  Future<void> open(WidgetTester tester, {double textScale = 1.3}) async {
    await pumpApp(tester, clock, repo, textScale: textScale);
    tester.view.physicalSize = const Size(375, 667);
    await settle(tester);
  }

  for (final scale in [1.0, 1.3, 2.0]) {
    testWidgets('375x667, chữ $scale: dòng không cần tài khoản ở thanh đáy, '
        'danh sách không bị che', (tester) async {
      await open(tester, textScale: scale);
      await tapText(tester, 'Sắc Lam');
      final bar = find.byKey(const Key('book-bar'));
      expect(
        find.descendant(of: bar, matching: find.text(noAccount)),
        findsOneWidget,
      );
      expect(find.textContaining('không cần tên thật'), findsNothing);
      // Cỡ thường: thấy ngay, không phải cuộn trong thanh đáy. Chữ rất to thì
      // phần chữ của thanh cuộn được.
      if (scale < 2) {
        final area = find.descendant(
          of: bar,
          matching: find.byType(SingleChildScrollView),
        );
        expect(
          tester.getRect(find.text(noAccount)).bottom,
          lessThanOrEqualTo(tester.getRect(area).bottom),
        );
      }
      final list = find.byType(ListView).last;
      expect(
        tester.getRect(list).bottom,
        lessThanOrEqualTo(tester.getRect(bar).top),
      );
      expect(tester.getSize(list).height, greaterThan(300));
      expectNoOverflow(tester);
    });
  }

  testWidgets('giấy tờ lúc nhận phòng là khối riêng', (tester) async {
    await open(tester);
    await tapText(tester, 'Sắc Lam');
    await scrollToText(tester, 'Khi nhận phòng');
    expect(
      find.descendant(
        of: find.byKey(const Key('check-in-note')),
        matching: find.text('Khách sạn cần xem giấy tờ để khai báo lưu trú.'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('hạng hết phòng xếp cuối, nút đổi khung giờ mở bảng chọn', (
    tester,
  ) async {
    repo.soldOut = {standard};
    await open(tester);
    await tapText(tester, 'Sắc Lam');
    // Danh sách là Column nên mọi hạng đều đã dựng.
    double top(String name) =>
        tester.getTopLeft(find.text(name, skipOffstage: false).first).dy;
    expect(top(standard.name), greaterThan(top(deluxe.name)));
    expect(top(standard.name), greaterThan(top(luxury.name)));

    final change = find.widgetWithText(OutlinedButton, 'Đổi khung giờ');
    await tapText(tester, 'Đổi khung giờ');
    expect(change, findsOneWidget);
    expect(find.byType(StayPickerSheet), findsOneWidget);
    expectNoOverflow(tester);
  });

  testWidgets('một thẻ tìm; cuộn thì ghim tóm tắt, chạm quay lên', (
    tester,
  ) async {
    await open(tester);
    final card = find.byKey(const Key('search-card'));
    for (final text in ['Khu vực', 'Theo giờ', 'Qua đêm', 'Khung giờ']) {
      expect(
        find.descendant(of: card, matching: find.text(text)),
        findsOneWidget,
      );
    }
    final summary = find.byKey(const Key('search-summary'));
    expect(summary, findsNothing);

    await tester.drag(find.byType(CustomScrollView), const Offset(0, -700));
    await settle(tester);
    expect(summary, findsOneWidget);
    expect(tester.getTopLeft(summary).dy, 0);
    expect(
      find.descendant(
        of: summary,
        matching: find.textContaining('Theo giờ · Hôm nay · 20:30'),
      ),
      findsOneWidget,
    );
    expectNoOverflow(tester);

    await tester.tap(summary);
    await settle(tester);
    expect(summary, findsNothing);
    expect(card.hitTestable(), findsOneWidget);
  });

  testWidgets('lưới giờ chia theo buổi, đủ giờ, số giờ nằm trên', (
    tester,
  ) async {
    clock = FakeClock(DateTime.utc(2026, 12, 14, 0, 0));
    repo = SoldOutRepository(clock);
    await open(tester);
    await tapText(tester, 'Khung giờ');

    final shown = <String>[];
    for (final part in ['Đêm', 'Sáng', 'Chiều', 'Tối']) {
      final chips = find.descendant(
        of: find.byKey(Key('starts-$part')),
        matching: find.byType(ChoiceChip),
      );
      shown.addAll([
        for (final chip in tester.widgetList<ChoiceChip>(chips))
          (chip.label as Text).data!,
      ]);
    }
    expect(shown, [
      for (final m in hourlyStartMinutes(dateOnly(clock.now), clock.now))
        formatMinuteOfDay(m),
    ]);
    expect(
      tester.getTopLeft(find.text('Số giờ')).dy,
      lessThan(tester.getTopLeft(find.text('Giờ vào')).dy),
    );
    expectNoOverflow(tester);
  });

  testWidgets('buổi không còn giờ thì không hiện tiêu đề', (tester) async {
    await open(tester);
    await tapText(tester, 'Khung giờ');
    expect(find.text('Tối'), findsOneWidget);
    for (final part in ['Đêm', 'Sáng', 'Chiều']) {
      expect(find.text(part), findsNothing);
    }
  });
}
