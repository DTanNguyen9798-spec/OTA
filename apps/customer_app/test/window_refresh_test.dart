// Giờ vào đã chọn trôi qua trong lúc app đang mở: giữ loại ở và số giờ, chỉ dời giờ vào.
import 'package:customer_app/data/fake_booking_repository.dart';
import 'package:customer_app/domain/exceptions.dart';
import 'package:customer_app/domain/models.dart';
import 'package:customer_app/domain/stay_window.dart';
import 'package:customer_app/ui/stay_picker_sheet.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support.dart';

/// Từ chối khung giờ đã qua ở mọi lời gọi, như máy chủ thật.
class ServerLikeRepository extends FakeBookingRepository {
  ServerLikeRepository(FakeClock clock)
    : super(clock: clock.call, varyAvailability: false);

  StayWindow? searched;
  StayWindow? offered;
  int offerCalls = 0;
  bool offline = false;

  @override
  Future<List<HotelListing>> searchHotels({
    required String areaId,
    required StayWindow window,
  }) {
    searched = window;
    return super.searchHotels(areaId: areaId, window: window);
  }

  @override
  Future<List<RoomOffer>> offers({
    required String hotelId,
    required StayWindow window,
  }) async {
    offered = window;
    offerCalls++;
    if (offline) throw const NetworkException();
    if (window.start.isBefore(clock())) throw const InvalidWindowException();
    return super.offers(hotelId: hotelId, window: window);
  }
}

void main() {
  late FakeClock clock;
  late ServerLikeRepository repo;
  final day = DateTime.utc(2026, 12, 14);
  // Đã chọn 20:30, 5 giờ; đồng hồ sang 20:40 thì giờ vào kế tiếp là 21:00.
  final moved = hourlyWindow(date: day, startMinute: 21 * 60, hours: 5);
  final notice = find.textContaining('Đã đổi sang Hôm nay · 21:00');

  setUp(() {
    clock = FakeClock(testNow());
    repo = ServerLikeRepository(clock);
  });

  Future<void> pickFiveHours(WidgetTester tester) async {
    await pumpApp(tester, clock, repo);
    await tapText(tester, 'Khung giờ');
    await tapText(tester, '5 giờ');
    await tapText(tester, 'Áp dụng');
    expect(repo.searched!.hours, 5);
  }

  Future<void> pull(WidgetTester tester) async {
    tester
        .state<RefreshIndicatorState>(
          find.byType(RefreshIndicator).hitTestable().last,
        )
        .show()
        .ignore();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
  }

  testWidgets('màn tìm tải lại: giữ số giờ, dời giờ vào và báo', (
    tester,
  ) async {
    await pickFiveHours(tester);
    clock.advance(const Duration(minutes: 30));
    await pull(tester);
    expect(repo.searched, moved);
    expect(notice, findsOneWidget);
  });

  testWidgets('màn tìm: giờ vào chưa qua thì không đổi, không báo', (
    tester,
  ) async {
    await pickFiveHours(tester);
    clock.advance(const Duration(minutes: 10));
    repo.searched = null;
    await pull(tester);
    expect(repo.searched!.start, DateTime.utc(2026, 12, 14, 20, 30));
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('đóng ô chọn mà không chọn: vẫn báo đã đổi giờ', (tester) async {
    await pickFiveHours(tester);
    clock.advance(const Duration(minutes: 30));
    await tapText(tester, 'Khung giờ');
    await tester.tapAt(const Offset(10, 10));
    await settle(tester);
    expect(repo.searched, moved);
    expect(notice, findsOneWidget);
  });

  testWidgets('mở khách sạn sau khi giờ vào qua: màn chi tiết dùng khung mới', (
    tester,
  ) async {
    await pickFiveHours(tester);
    clock.advance(const Duration(minutes: 30));
    await tapText(tester, 'Sắc Lam');
    expect(repo.offered, moved);
    expect(notice, findsWidgets);
  });

  testWidgets('màn chi tiết: "Thử lại" sau khi giờ vào qua dùng khung mới', (
    tester,
  ) async {
    await pickFiveHours(tester);
    repo.offline = true;
    await tapText(tester, 'Sắc Lam');
    repo.offline = false;
    clock.advance(const Duration(minutes: 30));
    await tapText(tester, 'Thử lại');
    expect(repo.offered, moved);
    expect(notice, findsWidgets);
    expect(find.text('Thử lại'), findsNothing);
  });

  testWidgets('màn chi tiết: kéo tải lại sau khi giờ vào qua', (tester) async {
    await pickFiveHours(tester);
    await tapText(tester, 'Sắc Lam');
    clock.advance(const Duration(minutes: 30));
    await pull(tester);
    expect(repo.offered, moved);
    expect(notice, findsWidgets);
  });

  testWidgets('giữ chỗ bị từ chối vì giờ vào đã qua: đổi khung, tải lại, báo', (
    tester,
  ) async {
    await pickFiveHours(tester);
    await tapText(tester, 'Sắc Lam');
    clock.advance(const Duration(minutes: 30));
    final calls = repo.offerCalls;
    await tapText(tester, 'Giữ chỗ 10 phút');
    expect(repo.offerCalls, calls + 1);
    expect(repo.offered, moved);
    expect(notice, findsWidgets);
  });

  testWidgets('màn chi tiết: đóng ô chọn mà không chọn thì cũng dời giờ', (
    tester,
  ) async {
    await pickFiveHours(tester);
    await tapText(tester, 'Sắc Lam');
    clock.advance(const Duration(minutes: 30));
    await tapText(tester, 'Theo giờ · đổi');
    await tester.tapAt(const Offset(10, 10));
    await settle(tester);
    expect(repo.offered, moved);
    expect(notice, findsWidgets);
  });

  testWidgets('ô chọn mở với giờ đã qua: tự chọn giờ kế tiếp, giữ số giờ', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StayPickerSheet(
            initial: hourlyWindow(date: day, startMinute: 1230, hours: 5),
            now: DateTime.utc(2026, 12, 14, 20, 40),
            rules: const BookingRules(),
          ),
        ),
      ),
    );
    final selected = tester
        .widgetList<ChoiceChip>(find.byType(ChoiceChip))
        .where((c) => c.selected)
        // Ô giờ vào bọc chữ trong SizedBox để căn giữa.
        .map(
          (c) => switch (c.label) {
            final SizedBox box => (box.child! as Text).data,
            final label => (label as Text).data,
          },
        );
    expect(selected, ['Hôm nay', '5 giờ', '21:00']);
    final apply = find.widgetWithText(FilledButton, 'Áp dụng');
    expect(tester.widget<FilledButton>(apply).onPressed, isNotNull);
  });
}
