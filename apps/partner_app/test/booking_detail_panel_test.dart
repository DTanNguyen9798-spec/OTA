import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:partner_app/data/front_desk_store.dart';
import 'package:partner_app/data/api_client.dart';
import 'package:partner_app/data/models.dart';
import 'package:partner_app/data/session.dart';
import 'package:partner_app/push/push_service.dart';
import 'package:partner_app/ui/booking_detail.dart';
import 'package:partner_app/ui/home_shell.dart';

import 'fake_api.dart';
import 'push_service_test.dart' show FakePlatform;

void main() {
  final now = DateTime.utc(2026, 12, 12, 15);
  DateTime at(int minutes) => now.add(Duration(minutes: minutes));
  Finder key(String value) => find.byKey(ValueKey(value));
  Finder inPanel(Finder finder) =>
      find.descendant(of: find.byType(Dialog), matching: finder);
  Finder panel() => inPanel(find.byType(Material)).first;

  Booking seen() => booking('a', [stay('a1', at(60), at(180))]);
  Booking waiting() =>
      booking('b', [stay('b1', at(60), at(180))], waitingSince: at(0));

  late FakeApi api;

  Future<FrontDeskStore> open(
    WidgetTester tester, {
    Size size = const Size(1280, 700),
    double textScale = 1,
    bool reduceMotion = false,
    List<Booking>? bookings,
    String id = 'a',
    bool settle = true,
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    api = FakeApi(bookings: bookings ?? [seen()]);
    final store = FrontDeskStore(api, clock: () => now);
    addTearDown(store.dispose);
    await store.refresh();
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(textScale),
            disableAnimations: reduceMotion,
          ),
          child: child!,
        ),
        home: Builder(
          builder: (context) => TextButton(
            key: const ValueKey('open'),
            onPressed: () => showBookingDetail(context, store, id),
            child: const Text('mở'),
          ),
        ),
      ),
    );
    await tester.tap(key('open'));
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
    }
    return store;
  }

  testWidgets('màn rộng: khung sát phải, cao hết màn, rộng 420', (
    tester,
  ) async {
    await open(tester);
    expect(tester.getRect(panel()), const Rect.fromLTRB(860, 0, 1280, 700));
  });

  testWidgets('đúng ngưỡng 1000: khung bên phải', (tester) async {
    await open(tester, size: const Size(1000, 700));
    expect(tester.getRect(panel()), const Rect.fromLTRB(580, 0, 1000, 700));
  });

  testWidgets('999: vẫn là hộp giữa màn', (tester) async {
    await open(tester, size: const Size(999, 700));
    final rect = tester.getRect(panel());
    expect(rect.center.dx, 499.5);
    expect(rect.width, 520);
  });

  testWidgets('màn hẹp: vẫn là hộp giữa màn', (tester) async {
    await open(tester, size: const Size(390, 844));
    final rect = tester.getRect(panel());
    expect(rect.left, 16);
    expect(rect.right, 374);
    expect(rect.top, greaterThan(0));
    expect(rect.bottom, lessThan(844));
  });

  testWidgets('bấm ra ngoài thì đóng', (tester) async {
    await open(tester);
    await tester.tapAt(const Offset(100, 300));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
  });

  testWidgets('trượt vào từ bên phải', (tester) async {
    await open(tester, settle: false);
    expect(tester.getRect(panel()).left, greaterThan(860));
    await tester.pumpAndSettle();
    expect(tester.getRect(panel()).left, 860);
  });

  testWidgets('giảm chuyển động: không trượt', (tester) async {
    await open(tester, reduceMotion: true, settle: false);
    expect(tester.getRect(panel()).left, 860);
    await tester.pumpAndSettle();
  });

  testWidgets('xoay sang màn hẹp khi đang mở thì về hộp giữa màn', (
    tester,
  ) async {
    await open(tester);
    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpAndSettle();
    expect(tester.getRect(panel()).right, 374);
    expect(tester.takeException(), isNull);
  });

  for (final size in const [Size(1000, 600), Size(1000, 390), Size(390, 844)]) {
    testWidgets('chữ to gấp đôi, $size: không tràn', (tester) async {
      await open(
        tester,
        size: size,
        textScale: 2,
        bookings: [seen(), waiting()],
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('có đơn mới khác: nhận được ngay trong khung', (tester) async {
    await open(tester, bookings: [seen(), waiting()]);
    expect(inPanel(find.text('Đơn mới MA-b')), findsOneWidget);
    await tester.tap(inPanel(key('acknowledge')));
    await tester.pumpAndSettle();
    expect(api.calls, ['acknowledge b']);
  });

  testWidgets('đang xem chính đơn mới: không nhắc lặp', (tester) async {
    await open(tester, bookings: [waiting()], id: 'b');
    expect(inPanel(find.text('Đơn mới MA-b')), findsNothing);
    expect(inPanel(find.text('Nhận đơn')), findsOneWidget);
  });

  testWidgets('màn hẹp: hộp không chèn lời nhắc đơn mới', (tester) async {
    await open(
      tester,
      size: const Size(390, 844),
      bookings: [seen(), waiting()],
    );
    expect(inPanel(find.text('Đơn mới MA-b')), findsNothing);
  });

  testWidgets('đang xem đơn mới đứng đầu: vẫn nhắc đơn mới phía sau', (
    tester,
  ) async {
    Booking later() =>
        booking('c', [stay('c1', at(90), at(180))], waitingSince: at(0));
    await open(tester, bookings: [waiting(), later()], id: 'b');
    expect(inPanel(find.text('Đơn mới MA-b')), findsNothing);
    expect(inPanel(find.text('Đơn mới MA-c')), findsOneWidget);
  });

  testWidgets('bấm thân lời nhắc trong khung không mở chồng khung', (
    tester,
  ) async {
    await open(tester, bookings: [seen(), waiting()]);
    await tester.tap(inPanel(find.text('Đơn mới MA-b')));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsOneWidget);
  });

  testWidgets('tải đơn lỗi ở màn thấp, chữ to: cuộn được, không tràn', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(1000, 240)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = FrontDeskStore(FakeApi(bookings: []), clock: () => now);
    addTearDown(store.dispose);
    await store.refresh();
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(3)),
          child: child!,
        ),
        home: Builder(
          builder: (context) => TextButton(
            key: const ValueKey('open'),
            onPressed: () => showFetchedBookingDetail(context, store, 'x'),
            child: const Text('mở'),
          ),
        ),
      ),
    );
    await tester.tap(key('open'));
    await tester.pumpAndSettle();
    expect(key('booking-load-error'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  // Để cuối file: nạp Roboto đổi phông của mọi test chạy sau.
  testWidgets('1000: nút "Xem đơn mới" không đè tên khách trong khung', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(1000, 700)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // Phông giả của test rộng hơn chữ thật nhiều: đo bằng Roboto.
    await tester.runAsync(() async {
      final loader = FontLoader('Roboto');
      for (final weight in ['Regular', 'Medium', 'Bold']) {
        loader.addFont(rootBundle.load('assets/fonts/Roboto-$weight.ttf'));
      }
      await loader.load();
    });
    final platform = FakePlatform();
    final client = ApiClient(
      Uri.parse('https://api.example/'),
      client: MockClient((_) async => http.Response('', 204)),
    );
    final push = PushService(
      api: client,
      platform: platform,
      platformName: 'android',
    );
    await tester.runAsync(push.init);
    final store = FrontDeskStore(FakeApi(bookings: [seen()]), clock: () => now);
    addTearDown(store.dispose);
    await store.refresh();
    await tester.pumpWidget(
      MaterialApp(
        home: HomeShell(
          store: store,
          auth: AuthController(api: client, storage: MemoryStorage()),
          ring: () {},
          push: push,
        ),
      ),
    );
    unawaited(
      showBookingDetail(tester.element(find.byType(HomeShell)), store, 'a'),
    );
    await tester.pumpAndSettle();
    platform.opened.add(null);
    await tester.pumpAndSettle();

    final button = tester.getRect(key('openNewBookings'));
    final name = inPanel(find.text(seen().guestLabel));
    expect(
      button.overlaps(tester.getRect(name)),
      isFalse,
      reason: '$button ${tester.getRect(name)}',
    );
    await tester.pumpWidget(const SizedBox());
  });
}
