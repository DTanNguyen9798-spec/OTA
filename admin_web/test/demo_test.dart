import 'package:admin_web/demo/demo_app.dart';
import 'package:admin_web/demo/demo_backend.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('bản xem thử: mở lần lượt mọi màn không lỗi', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final backend = DemoBackend();
    await tester.pumpWidget(createDemoApp(backend: backend));
    await tester.pumpAndSettle();
    expect(find.textContaining(demoBannerText), findsOneWidget);
    expect(find.text('Quản trị mẫu (QTMAU)'), findsOneWidget);
    expect(find.byKey(const ValueKey('guestAppAnonymous')), findsOneWidget);

    Future<void> open(String label) async {
      await tester.tap(find.widgetWithText(ListTile, label).first);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: label);
    }

    Future<void> load(String field, String button) async {
      await tester.enterText(find.byKey(ValueKey(field)), 'MAU');
      await tester.tap(find.byKey(ValueKey(button)));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: button);
      expect(find.textContaining('Khách sạn Mẫu (MAU)'), findsOneWidget);
    }

    await open('Khu vực');
    expect(find.text('Bình Thạnh'), findsOneWidget);
    await open('Kênh');
    expect(find.text('Nghỉ Nhanh'), findsOneWidget);
    await open('Điều khoản kênh');
    await load('hotelCode', 'loadTerms');
    await open('Mở chặn');
    await tester.enterText(
      find.byKey(const ValueKey('unblockHotelCode')),
      'MAU',
    );
    await tester.enterText(
      find.byKey(const ValueKey('unblockBookingCode')),
      'MAU234',
    );
    await tester.tap(find.byKey(const ValueKey('unblock')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirmUnblock')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Đã xoá 3 lượt'), findsOneWidget);
    await open('Khách sạn');
    expect(find.textContaining('Nhà nghỉ Lá Xanh'), findsOneWidget);
    await open('Hạng phòng kênh');
    await load('mapHotelCode', 'loadMap');
    expect(find.textContaining('Standard Room'), findsOneWidget);
    await open('Thư đến');
    expect(find.text('Thư không có mã khách sạn'), findsOneWidget);
    await open('Người gửi kênh');
    expect(
      find.textContaining('booking@nghinhanh.example.com'),
      findsOneWidget,
    );
    await open('Nhật ký');
    expect(find.text('Mở chặn máy khách'), findsOneWidget);

    // Đăng xuất thì tự vào lại.
    await tester.tap(find.byKey(const ValueKey('logout')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirmLogout')));
    await tester.pumpAndSettle();
    expect(find.text('Quản trị mẫu (QTMAU)'), findsOneWidget);
    expect(tester.takeException(), isNull);
    expect(backend.unhandled, isEmpty);
  });
}
