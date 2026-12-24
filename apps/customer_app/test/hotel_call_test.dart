import 'package:customer_app/app.dart';
import 'package:customer_app/domain/models.dart';
import 'package:customer_app/ui/app_scope.dart';
import 'package:customer_app/widgets/hotel_call.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support.dart';

const phone = '02800000011';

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
    child: MaterialApp(home: Scaffold(body: HotelCall(place))),
  ),
);

void main() {
  testWidgets('khách sạn chưa có số thì không hiện nút', (tester) async {
    await pump(
      tester,
      const HotelPlace(address: '1 Đường Mẫu'),
      (_) async => true,
    );
    expect(find.text('Gọi khách sạn'), findsNothing);
  });

  testWidgets('mở tel: với đúng số, mở được thì không báo lỗi', (tester) async {
    final opened = <Uri>[];
    await pump(tester, const HotelPlace(phone: phone), (url) async {
      opened.add(url);
      return true;
    });
    await tester.tap(find.text('Gọi khách sạn'));
    await tester.pump();
    expect(opened.single.toString(), 'tel:$phone');
    expect(find.textContaining(phone), findsNothing);
  });

  for (final throws in [false, true]) {
    testWidgets('không mở được (ném lỗi: $throws) thì hiện số và chép được', (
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
      await pump(tester, const HotelPlace(phone: phone), (_) async {
        if (throws) throw PlatformException(code: 'none');
        return false;
      });
      await tester.tap(find.text('Gọi khách sạn'));
      await tester.pump();
      expect(find.textContaining(phone), findsOneWidget);
      await tester.tap(find.text('Chép số'));
      await tester.pump();
      expect(copied, phone);
    });
  }

  testWidgets('trang khách sạn và chi tiết đơn có nút Gọi', (tester) async {
    final clock = FakeClock(testNow());
    final opened = <Uri>[];
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await tester.pumpWidget(
      CustomerApp(
        repository: makeRepo(clock, seed: true),
        clock: clock.call,
        openUrl: (url) async {
          opened.add(url);
          return false;
        },
      ),
    );
    await settle(tester);
    await tapText(tester, hotel('h1').name);
    await tapText(tester, 'Gọi khách sạn');
    expect(opened.single.path, hotel('h1').place.phone);
    expect(find.textContaining(hotel('h1').place.phone!), findsOneWidget);
    expectNoOverflow(tester);
    await goBack(tester);

    await tapText(tester, 'Đơn của tôi');
    await tapText(tester, 'Đã xong');
    await tapText(tester, hotel('h3').name);
    await tapText(tester, 'Gọi khách sạn');
    expect(opened.last.path, hotel('h3').place.phone);
    expectNoOverflow(tester);
  });
}
