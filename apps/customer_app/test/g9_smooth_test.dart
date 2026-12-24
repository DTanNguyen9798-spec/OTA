import 'dart:async';

import 'package:customer_app/data/api/api_client.dart';
import 'package:customer_app/data/api/device_key.dart';
import 'package:customer_app/data/fake_booking_repository.dart';
import 'package:customer_app/data/sample_data.dart';
import 'package:customer_app/domain/exceptions.dart';
import 'package:customer_app/domain/models.dart';
import 'package:customer_app/domain/stay_window.dart';
import 'package:customer_app/screens/booking_detail_screen.dart';
import 'package:customer_app/ui/room_photo.dart';
import 'package:customer_app/ui/stay_picker_sheet.dart';
import 'package:customer_app/ui/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'support.dart';

/// Bật [failing] thì các lời gọi đọc mất mạng.
class _FlakyRepo extends FakeBookingRepository {
  _FlakyRepo(FakeClock clock)
    : super(
        clock: clock.call,
        varyAvailability: false,
        seedDemoBookings: false,
      );

  bool failing = false;

  @override
  Future<List<HotelListing>> searchHotels({
    required String areaId,
    required StayWindow window,
  }) async {
    if (failing) throw const NetworkException();
    return super.searchHotels(areaId: areaId, window: window);
  }

  @override
  Future<List<RoomOffer>> offers({
    required String hotelId,
    required StayWindow window,
  }) async {
    if (failing) throw const NetworkException();
    return super.offers(hotelId: hotelId, window: window);
  }
}

class _HangingStore implements SecretStore {
  @override
  Future<String?> read(String key) => Completer<String?>().future;

  @override
  Future<void> write(String key, String value) async {}
}

void main() {
  late FakeClock clock;

  setUp(() => clock = FakeClock(testNow()));

  /// Hai lần chạm trong cùng một khung hình.
  Future<void> doubleTap(WidgetTester tester, Finder f) async {
    await tester.ensureVisible(f);
    await tester.pump();
    final at = tester.getCenter(f);
    await tester.tapAt(at);
    await tester.tapAt(at);
    await settle(tester);
  }

  Future<void> pull(WidgetTester tester, Finder scrollable) async {
    await tester.fling(scrollable, const Offset(0, 500), 1000);
    await settle(tester);
    await settle(tester);
  }

  test(
    'kho mã máy treo: báo lỗi sau thời hạn, lời gọi không được gửi',
    () async {
      var sent = 0;
      final api = ApiClient(
        baseUrl: Uri.parse('http://test'),
        client: MockClient((_) async {
          sent++;
          return http.Response('{}', 200);
        }),
        deviceKey: DeviceKey(_HangingStore()),
        timeout: const Duration(milliseconds: 20),
      );
      await expectLater(
        api.post('/public/holds', identify: true),
        throwsA(isA<DeviceKeyException>()),
      );
      expect(sent, 0);
    },
  );

  testWidgets('trang chủ tải lại hỏng: giữ danh sách, có Thử lại', (
    tester,
  ) async {
    final repo = _FlakyRepo(clock);
    await pumpApp(tester, clock, repo, textScale: 1);
    expect(find.byType(RoomPhoto), findsWidgets);
    repo.failing = true;
    await pull(tester, find.byType(CustomScrollView));
    expect(find.byType(RoomPhoto), findsWidgets);
    expect(find.byType(StaleNotice), findsOneWidget);
    expect(find.byType(ErrorState), findsNothing);

    repo.failing = false;
    await tapText(tester, 'Thử lại');
    expect(find.byType(StaleNotice), findsNothing);
    expectNoOverflow(tester);
  });

  testWidgets('hạng phòng tải lại hỏng: giữ danh sách và nút giữ chỗ', (
    tester,
  ) async {
    final repo = _FlakyRepo(clock);
    await pumpApp(tester, clock, repo, textScale: 1);
    await tapText(tester, 'Sắc Lam');
    repo.failing = true;
    await pull(tester, find.byType(ListView).last);
    expect(find.byKey(const Key('book-bar')), findsOneWidget);
    expect(find.byType(StaleNotice, skipOffstage: false), findsOneWidget);
    expect(find.byType(ErrorState), findsNothing);
    expectNoOverflow(tester);
  });

  testWidgets('bấm hai lần ô khung giờ ở khách sạn chỉ mở một bảng', (
    tester,
  ) async {
    await pumpApp(tester, clock, makeRepo(clock), textScale: 1);
    await tapText(tester, 'Sắc Lam');
    await doubleTap(tester, find.textContaining('· đổi'));
    expect(find.byType(StayPickerSheet), findsOneWidget);
  });

  testWidgets('bấm hai lần đơn chỉ mở một màn; hộp huỷ chỉ đóng chính nó', (
    tester,
  ) async {
    final repo = makeRepo(clock);
    final hold = await repo.createHold(
      hotel: sampleHotels.first.hotel,
      roomType: standard,
      window: hourlyWindow(
        date: DateTime.utc(2026, 12, 14),
        startMinute: 21 * 60,
        hours: 2,
      ),
    );
    await repo.confirmHold(holdId: hold.id, nickname: 'Mây');
    await pumpApp(tester, clock, repo, textScale: 1);
    await tapText(tester, 'Đơn của tôi');
    await doubleTap(tester, find.textContaining('Mã đơn ').first);
    expect(
      find.byType(BookingDetailScreen, skipOffstage: false),
      findsOneWidget,
    );
    await tapText(tester, 'Huỷ đơn');
    await doubleTap(tester, find.text('Giữ đơn'));
    expect(find.byType(BookingDetailScreen), findsOneWidget);
    expectNoOverflow(tester);
  });

  testWidgets('danh sách khách sạn dựng lười', (tester) async {
    await pumpApp(tester, clock, makeRepo(clock), textScale: 1);
    final shown = find.byType(RoomPhoto, skipOffstage: false).evaluate().length;
    final areas = await makeRepo(clock).areas();
    final all = await makeRepo(clock).searchHotels(
      areaId: areas.first.id,
      window: defaultWindowFor(StayType.hour, clock()),
    );
    expect(shown, lessThan(all.length));
  });

  testWidgets('đếm ngược chạy không dựng lại ô biệt danh', (tester) async {
    await pumpApp(tester, clock, makeRepo(clock), textScale: 1);
    await tapText(tester, 'Sắc Lam');
    await tester.tap(find.text('Giữ chỗ 10 phút'));
    await settle(tester);
    String countdown() =>
        tester.widget<Text>(find.byKey(const Key('countdown'))).data!;
    final field = tester.widget(find.byKey(const Key('nickname')));
    final before = countdown();
    clock.advance(const Duration(seconds: 5));
    await tester.pump(const Duration(seconds: 1));
    expect(countdown(), isNot(before));
    expect(tester.widget(find.byKey(const Key('nickname'))), same(field));
  });
}
