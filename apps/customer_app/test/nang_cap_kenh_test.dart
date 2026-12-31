// Nâng cấp theo kênh OTA: dòng tóm tắt ở màn giữ chỗ, sắp xếp nhanh, chip số giờ,
// thẻ "Trước khi đặt", ảnh đầu trang chi tiết.
import 'dart:async';
import 'dart:io';

import 'package:customer_app/data/fake_booking_repository.dart';
import 'package:customer_app/domain/models.dart';
import 'package:customer_app/domain/stay_window.dart';
import 'package:customer_app/ui/room_photo.dart';
import 'package:customer_app/ui/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support.dart';

class _Repo extends FakeBookingRepository {
  _Repo(FakeClock clock)
    : super(
        clock: clock.call,
        varyAvailability: false,
        seedDemoBookings: false,
      );

  /// (tên, giá, km, phòng còn) theo thứ tự máy chủ trả; null: dùng dữ liệu mẫu.
  List<(String, int?, double?, int)>? rows;
  final searches = <StayWindow>[];
  String? imageUrl;

  @override
  Future<List<HotelListing>> searchHotels({
    required String areaId,
    required StayWindow window,
  }) async {
    searches.add(window);
    final list = await super.searchHotels(areaId: areaId, window: window);
    final rows = this.rows;
    if (rows == null) return list;
    return [
      for (final (name, price, km, left) in rows)
        HotelListing(
          hotel: Hotel(
            id: name,
            name: name,
            areaId: areaId,
            areaName: 'Quận 1',
            stayTypes: StayType.values.toSet(),
          ),
          distanceKm: km,
          fromPrice: price,
          roomsLeft: left,
        ),
    ];
  }

  @override
  Future<List<RoomOffer>> offers({
    required String hotelId,
    required StayWindow window,
  }) async {
    final list = await super.offers(hotelId: hotelId, window: window);
    final url = imageUrl;
    if (url == null) return list;
    return [
      for (final (i, o) in list.indexed)
        RoomOffer(
          roomType: i == 0
              ? RoomType(
                  id: o.roomType.id,
                  name: o.roomType.name,
                  imageUrl: url,
                )
              : o.roomType,
          description: o.description,
          amenities: o.amenities,
          roomsLeft: o.roomsLeft,
          price: o.price,
        ),
    ];
  }
}

/// Ảnh tải mãi không xong, để xem đầu trang khi ảnh chưa lỗi.
class _HangingHttp implements HttpClient {
  @override
  Future<HttpClientRequest> getUrl(Uri url) =>
      Completer<HttpClientRequest>().future;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  setUpAll(loadRoboto);
  late FakeClock clock;
  late _Repo repo;
  setUp(() {
    clock = FakeClock(testNow());
    repo = _Repo(clock);
  });

  Future<void> open(
    WidgetTester tester, {
    Size size = const Size(320, 568),
    double scale = 1.3,
  }) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    await pumpApp(tester, clock, repo, textScale: scale);
    tester.view.physicalSize = size;
    await settle(tester);
  }

  const rows = [
    ('Đắt gần', 300000, 0.5, 2),
    ('Rẻ xa', 100000, 3.0, 1),
    ('Hết rẻ nhất', 50000, 0.1, 0),
    ('Chưa giá', null, null, 1),
    ('Rẻ bằng', 100000, 2.0, 1),
  ];

  /// Thứ tự thẻ trên màn (màn cao để dựng đủ).
  List<String> order(WidgetTester tester) {
    final names = [for (final r in rows) r.$1];
    names.sort(
      (a, b) => tester
          .getTopLeft(find.text(a))
          .dy
          .compareTo(tester.getTopLeft(find.text(b)).dy),
    );
    return names;
  }

  testWidgets('sắp xếp nhanh: ổn định, hết phòng cuối, giữ khi đổi tìm', (
    tester,
  ) async {
    repo.rows = rows;
    await open(tester, size: const Size(360, 3000), scale: 1);
    expect(find.text('Giá cho cả khung giờ đã chọn'), findsOneWidget);

    await tapText(tester, 'Giá thấp');
    expect(order(tester), [
      'Rẻ xa',
      'Rẻ bằng',
      'Đắt gần',
      'Chưa giá',
      'Hết rẻ nhất',
    ]);
    expect(find.text('5 khách sạn · giá thấp xếp trước'), findsOneWidget);

    await tapText(tester, 'Gần trung tâm');
    const near = ['Đắt gần', 'Rẻ bằng', 'Rẻ xa', 'Chưa giá', 'Hết rẻ nhất'];
    expect(order(tester), near);

    await tapText(tester, 'Qua đêm');
    expect(order(tester), near);

    await tapText(tester, 'Mặc định');
    // Đúng thứ tự máy chủ trả, app không tự xếp lại.
    expect(order(tester), [for (final r in rows) r.$1]);
    expectNoOverflow(tester);
  });

  testWidgets('không có khoảng cách thì không hiện "Gần trung tâm"', (
    tester,
  ) async {
    repo.rows = const [('A', 2000, null, 1), ('B', 1000, null, 1)];
    await open(tester);
    await scrollToText(tester, 'Giá thấp');
    expect(find.text('Gần trung tâm'), findsNothing);
    expectNoOverflow(tester);
  });

  testWidgets('chip số giờ: giữ giờ vào, chạm lại không tìm thêm', (
    tester,
  ) async {
    await open(tester);
    final first = repo.searches.last;
    final before = repo.searches.length;
    await tapText(tester, '2 giờ');
    expect(repo.searches.length, before);
    await tapText(tester, '4 giờ');
    expect(repo.searches.length, before + 1);
    expect(repo.searches.last.start, first.start);
    expect(repo.searches.last.hours, 4);
    await tapText(tester, 'Qua đêm');
    expect(find.text('4 giờ'), findsNothing);
    expectNoOverflow(tester);
  });

  testWidgets('màn chi tiết: thẻ "Trước khi đặt" đủ lưu ý, ảnh đầu như cũ', (
    tester,
  ) async {
    await open(tester);
    await tapText(tester, 'Sắc Lam');
    final header = find.byKey(const Key('header-photo'));
    expect(tester.widget<RoomPhoto>(header).imageUrl, isNull);
    await scrollToText(tester, 'Trước khi đặt');
    final card = find.byKey(const Key('check-in-note'));
    for (final text in [
      'Giữ chỗ trong 10 phút.',
      'Huỷ đơn được trước',
      'Khách sạn cần xem giấy tờ',
      'App chưa thu tiền khi bạn đặt phòng.',
      'phụ thu phát sinh',
    ]) {
      expect(
        find.descendant(of: card, matching: find.textContaining(text)),
        findsOneWidget,
      );
    }
    expectNoOverflow(tester);
  });

  testWidgets('ảnh hạng lỗi thì đầu trang về nền giữ chỗ', (tester) async {
    // HttpClient của flutter_test trả 400 nên ảnh luôn lỗi.
    repo.imageUrl = 'https://example.test/phong.jpg';
    await open(tester);
    await tapText(tester, 'Sắc Lam');
    await settle(tester);
    final header = find.byKey(const Key('header-photo'), skipOffstage: false);
    expect(tester.widget<RoomPhoto>(header).imageUrl, isNull);
    expect(tester.widget<RoomPhoto>(header).badge, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ảnh hạng làm ảnh đầu trang, ghi tên hạng', (tester) async {
    debugNetworkImageHttpClientProvider = _HangingHttp.new;
    repo.imageUrl = 'https://example.test/cho.jpg';
    await open(tester);
    await tapText(tester, 'Sắc Lam');
    final header = find.byKey(const Key('header-photo'), skipOffstage: false);
    final photo = tester.widget<RoomPhoto>(header);
    expect(photo.imageUrl, repo.imageUrl);
    expect((photo.badge! as Pill).text, standard.name);
    expectNoOverflow(tester);
    debugNetworkImageHttpClientProvider = null;
  });

  testWidgets('màn giữ chỗ 320x568, chữ 1,3: tóm tắt trên nút, né bàn phím', (
    tester,
  ) async {
    await open(tester);
    await tapText(tester, 'Sắc Lam');
    await tapText(tester, 'Giữ chỗ ${holdDuration.inMinutes} phút');
    final summary = find.byKey(const Key('hold-summary'));
    final confirm = find.widgetWithText(FilledButton, 'Xác nhận đặt phòng');
    expect(
      tester.getRect(summary).bottom,
      lessThanOrEqualTo(tester.getRect(confirm).top),
    );
    expect(
      find.descendant(
        of: summary,
        matching: find.textContaining('20:30 – 22:30'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: summary,
        matching: find.textContaining('Tổng', findRichText: true),
      ),
      findsWidgets,
    );
    expectNoOverflow(tester);

    tester.view.viewInsets = const FakeViewPadding(bottom: 260);
    addTearDown(tester.view.resetViewInsets);
    await settle(tester);
    expect(summary, findsNothing);
    final field = find.byKey(const Key('nickname'));
    await tester.ensureVisible(field);
    await settle(tester);
    expect(field.hitTestable(), findsOneWidget);
    expect(
      tester.getRect(field).bottom,
      lessThanOrEqualTo(tester.getRect(confirm).top),
    );
    expectNoOverflow(tester);
  });
}
