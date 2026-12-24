import 'package:customer_app/app.dart';
import 'package:customer_app/domain/models.dart';
import 'package:customer_app/ui/app_scope.dart';
import 'package:customer_app/widgets/hotel_directions.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support.dart';

Future<void> pump(
  WidgetTester tester,
  HotelPlace place,
  Future<bool> Function(Uri) openUrl,
) => tester.pumpWidget(
  AppScope(
    services: AppServices(
      repository: makeRepo(FakeClock(testNow())),
      clock: testNow,
      openUrl: openUrl,
    ),
    child: MaterialApp(home: Scaffold(body: HotelDirections(place))),
  ),
);

void main() {
  test('ưu tiên toạ độ, không có thì địa chỉ, không có gì thì null', () {
    const both = HotelPlace(address: '1 Đường Mẫu', lat: 10.5, lng: 106.5);
    expect(both.directionsUrl!.queryParameters['destination'], '10.5,106.5');
    const half = HotelPlace(address: '1 Đường Mẫu', lat: 10.5);
    expect(half.directionsUrl!.queryParameters['destination'], '1 Đường Mẫu');
    expect(const HotelPlace().directionsUrl, isNull);
  });

  testWidgets('không có địa chỉ, toạ độ thì ẩn', (tester) async {
    await pump(tester, const HotelPlace(), (_) async => true);
    expect(find.text('Chỉ đường'), findsNothing);
  });

  testWidgets('mở được thì không báo lỗi', (tester) async {
    final opened = <Uri>[];
    await pump(tester, const HotelPlace(lat: 10.5, lng: 106.5), (url) async {
      opened.add(url);
      return true;
    });
    await tester.tap(find.text('Chỉ đường'));
    await tester.pump();
    expect(opened.single.host, 'www.google.com');
    expect(find.text('Không mở được bản đồ.'), findsNothing);
  });

  for (final throws in [false, true]) {
    testWidgets('không mở được (ném lỗi: $throws) thì báo và chép địa chỉ', (
      tester,
    ) async {
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String;
          }
          return null;
        },
      );
      await pump(tester, const HotelPlace(address: '1 Đường Mẫu'), (_) async {
        if (throws) throw PlatformException(code: 'none');
        return false;
      });
      await tester.tap(find.text('Chỉ đường'));
      await tester.pump();
      expect(find.text('Không mở được bản đồ.'), findsOneWidget);
      await tester.tap(find.text('Chép địa chỉ'));
      await tester.pump();
      expect(copied, '1 Đường Mẫu');
    });
  }

  testWidgets('trang khách sạn và chi tiết đơn hiện địa chỉ, Chỉ đường', (
    tester,
  ) async {
    final clock = FakeClock(testNow());
    final opened = <Uri>[];
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      CustomerApp(
        repository: makeRepo(clock, seed: true),
        clock: clock.call,
        openUrl: (url) async {
          opened.add(url);
          return true;
        },
      ),
    );
    await settle(tester);
    final address = hotel('h1').place.address!;
    await tapText(tester, hotel('h1').name);
    await scrollToText(tester, 'Chỉ đường');
    expect(find.text(address), findsOneWidget);
    await tapText(tester, 'Chỉ đường');
    expect(opened.single.queryParameters['destination'], address);
    await goBack(tester);

    await tapText(tester, 'Đơn của tôi');
    await tapText(tester, 'Đã xong');
    await tapText(tester, hotel('h3').name);
    await scrollToText(tester, 'Chỉ đường');
    expect(find.text(hotel('h3').place.address!), findsOneWidget);
    expectNoOverflow(tester);
  });
}
