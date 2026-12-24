import 'package:admin_web/data/admin_api.dart';
import 'package:admin_web/data/api_client.dart';
import 'package:admin_web/ui/hotels_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fakes.dart';

Finder key(String k) => find.byKey(ValueKey(k));

Future<FakeAdminApi> pump(WidgetTester tester) async {
  final api = FakeAdminApi()
    ..hotelList.addAll(const [
      HotelLocation(code: 'KSA', name: 'Sao Mai', areaName: 'Quận 10'),
      HotelLocation(
        code: 'KSB',
        name: 'Trăng',
        areaName: null,
        location: (lat: 10.5, lng: 106.5),
      ),
    ]);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(body: HotelsScreen(api: api)),
    ),
  );
  await tester.pumpAndSettle();
  return api;
}

Future<void> save(WidgetTester tester, String text) async {
  await tester.enterText(key('hotelLocation'), text);
  await tester.tap(key('saveHotelLocation'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('hiện khu vực và toạ độ', (tester) async {
    await pump(tester);
    expect(find.text('KSA · Quận 10 · chưa có toạ độ'), findsOneWidget);
    expect(find.text('KSB · chưa gán khu vực · 10.5, 106.5'), findsOneWidget);
  });

  testWidgets('đặt toạ độ: sai dạng thì chặn, đúng thì gửi và tải lại', (
    tester,
  ) async {
    final api = await pump(tester);
    await tester.tap(key('editHotel-KSA'));
    await tester.pumpAndSettle();
    await save(tester, '10.7725');
    expect(key('hotelLocationError'), findsOneWidget);
    await save(tester, '10.7725, 106.6678');
    expect(api.calls, [
      'list hotels',
      'locate KSA 10.7725,106.6678',
      'list hotels',
    ]);
    expect(find.textContaining('10.7725, 106.6678'), findsOneWidget);
  });

  testWidgets('để trống là xoá; không đổi thì không gửi', (tester) async {
    final api = await pump(tester);
    await tester.tap(key('editHotel-KSB'));
    await tester.pumpAndSettle();
    await save(tester, '10.5, 106.5');
    expect(api.calls, ['list hotels']);
    await tester.tap(key('editHotel-KSB'));
    await tester.pumpAndSettle();
    await save(tester, '');
    expect(api.calls[1], 'locate KSB null,null');
  });

  testWidgets('nhập, giữ nguyên rồi xoá địa chỉ', (tester) async {
    final api = await pump(tester);
    Future<void> submit(String address) async {
      await tester.tap(key('editHotel-KSB'));
      await tester.pumpAndSettle();
      await tester.enterText(key('hotelAddress'), address);
      await tester.tap(key('saveHotelLocation'));
      await tester.pumpAndSettle();
    }

    await submit('  1 Đường Mẫu ');
    expect(api.calls[1], 'locate KSB 10.5,106.5 [1 Đường Mẫu]');
    expect(find.textContaining('· 1 Đường Mẫu'), findsOneWidget);
    await submit('1 Đường Mẫu');
    expect(api.calls, hasLength(3));
    await submit('');
    expect(api.calls[3], 'locate KSB 10.5,106.5 []');
    expect(find.textContaining('Đường Mẫu'), findsNothing);
  });

  testWidgets('lỗi: báo trong hộp, lưu lại được', (tester) async {
    final api = await pump(tester);
    await tester.tap(key('editHotel-KSA'));
    await tester.pumpAndSettle();
    api.failNext = const ApiException('Mất mạng.');
    await save(tester, '10, 106');
    expect(find.textContaining('Mất mạng.'), findsOneWidget);
    await save(tester, '10, 106');
    expect(key('hotelLocation'), findsNothing);
  });
}
