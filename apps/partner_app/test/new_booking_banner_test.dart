import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:partner_app/data/api_client.dart';
import 'package:partner_app/data/front_desk_store.dart';
import 'package:partner_app/data/models.dart';
import 'package:partner_app/data/session.dart';
import 'package:partner_app/ui/home_shell.dart';
import 'package:partner_app/ui/new_booking_banner.dart';
import 'package:partner_app/ui/theme.dart';

import 'fake_api.dart';

void main() {
  final start = DateTime.utc(2026, 12, 12, 15);
  late DateTime now;
  late FrontDeskStore store;

  setUp(() => now = start);

  /// Đơn đã chờ [waited] tính tới [start].
  Booking waiting(String id, Duration waited) => booking(id, [
    stay(
      '$id-1',
      start.add(const Duration(minutes: 30)),
      start.add(const Duration(minutes: 150)),
    ),
  ], waitingSince: start.subtract(waited));

  Future<void> load(List<Booking> bookings) async {
    store = FrontDeskStore(FakeApi(bookings: bookings), clock: () => now);
    await store.refresh();
  }

  final banner = find.byType(NewBookingBanner);
  Color? background(WidgetTester tester) => tester
      .widget<Material>(
        find.descendant(of: banner, matching: find.byType(Material)).first,
      )
      .color;
  ColorScheme scheme(WidgetTester tester) =>
      Theme.of(tester.element(banner)).colorScheme;

  Future<void> open(WidgetTester tester, List<Booking> bookings) async {
    await load(bookings);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(Brightness.light),
        home: Scaffold(
          body: ListenableBuilder(
            listenable: store,
            builder: (_, _) => NewBookingBanner(store: store),
          ),
        ),
      ),
    );
  }

  // Qua HomeShell vì nhịp 1 giây của nó là thứ vẽ lại banner.
  testWidgets('đổi sang màu báo động khi đơn chờ đủ 60 giây', (tester) async {
    await load([waiting('a', Duration.zero)]);
    final auth = AuthController(
      api: ApiClient(
        Uri.parse('https://api.example/'),
        client: MockClient((_) async => http.Response('', 204)),
      ),
      storage: MemoryStorage(),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(Brightness.light),
        home: HomeShell(store: store, auth: auth, ring: () {}),
      ),
    );
    final colors = scheme(tester);
    expect(background(tester), colors.tertiaryContainer);

    now = start.add(const Duration(seconds: 59));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Đã chờ 00:59'), findsOneWidget);
    expect(background(tester), colors.tertiaryContainer);

    now = start.add(const Duration(seconds: 60));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Đã chờ 01:00'), findsOneWidget);
    expect(background(tester), colors.error);
  });

  testWidgets('một đơn thì không có dòng "còn N đơn"', (tester) async {
    await open(tester, [waiting('a', Duration.zero)]);

    expect(find.text('Đơn mới MA-a'), findsOneWidget);
    expect(find.textContaining('(còn'), findsNothing);
  });

  testWidgets('nhiều đơn: hiện đơn chờ lâu nhất, đếm số đơn còn lại', (
    tester,
  ) async {
    await open(tester, [
      waiting('moi', const Duration(seconds: 5)),
      waiting('cu', const Duration(seconds: 90)),
      waiting('giua', const Duration(seconds: 30)),
    ]);
    expect(find.text('Đơn mới MA-cu (còn 2 đơn)'), findsOneWidget);
    expect(background(tester), scheme(tester).error);

    await tester.tap(find.byKey(const ValueKey('acknowledge')));
    await tester.pumpAndSettle();

    // Đơn kế tiếp chưa quá 60 giây nên trở về màu thường.
    expect(find.text('Đơn mới MA-giua (còn 1 đơn)'), findsOneWidget);
    expect(background(tester), scheme(tester).tertiaryContainer);
  });

  testWidgets('giờ máy chậm hơn máy chủ thì không đếm số âm', (tester) async {
    await open(tester, [waiting('a', const Duration(seconds: -30))]);

    expect(find.text('Đã chờ 00:00'), findsOneWidget);
  });

  testWidgets('không có đơn chờ thì banner trống', (tester) async {
    await open(tester, []);

    expect(
      find.descendant(of: banner, matching: find.byType(Text)),
      findsNothing,
    );
  });
}
