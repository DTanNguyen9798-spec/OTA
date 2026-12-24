import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:partner_app/data/api_client.dart';
import 'package:partner_app/data/front_desk_store.dart';
import 'package:partner_app/data/session.dart';
import 'package:partner_app/ui/booking_list.dart';
import 'package:partner_app/ui/home_shell.dart';
import 'package:partner_app/ui/room_board.dart';

import 'fake_api.dart';

void main() {
  final now = DateTime.utc(2026, 12, 12, 15);
  const phone = Size(360, 740);
  const tablet = Size(1180, 820);

  Future<void> open(WidgetTester tester, Size size) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = FrontDeskStore(FakeApi(), clock: () => now);
    await store.refresh();
    final auth = AuthController(
      api: ApiClient(
        Uri.parse('https://api.example/'),
        client: MockClient((_) async => http.Response('', 204)),
      ),
      storage: MemoryStorage(),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: HomeShell(store: store, auth: auth, ring: () {}),
      ),
    );
  }

  // IndexedStack giữ cả hai màn; finder mặc định chỉ thấy màn đang hiện.
  void expectTab(int index) {
    expect(find.byType(RoomBoard), index == 0 ? findsOneWidget : findsNothing);
    expect(
      find.byType(BookingList),
      index == 1 ? findsOneWidget : findsNothing,
    );
  }

  Future<void> select(WidgetTester tester, String label) async {
    await tester.tap(find.text(label));
    await tester.pumpAndSettle();
  }

  testWidgets('điện thoại: chuyển tab bằng thanh dưới', (tester) async {
    await open(tester, phone);
    int selected() =>
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex;
    expect(find.byType(NavigationRail), findsNothing);
    expectTab(0);
    expect(selected(), 0);

    await select(tester, 'Đơn');
    expectTab(1);
    expect(selected(), 1);

    await select(tester, 'Phòng');
    expectTab(0);
    expect(selected(), 0);
  });

  testWidgets('tablet: chuyển tab bằng thanh bên', (tester) async {
    await open(tester, tablet);
    String selected() {
      final tile = tester
          .widgetList<ListTile>(find.byType(ListTile))
          .singleWhere((t) => t.selected);
      return (tile.key! as ValueKey<String>).value;
    }

    expect(find.byType(NavigationBar), findsNothing);
    expectTab(0);
    expect(selected(), 'tab-rooms');

    await select(tester, 'Đơn');
    expectTab(1);
    expect(selected(), 'tab-bookings');

    await select(tester, 'Phòng');
    expectTab(0);
    expect(selected(), 'tab-rooms');
  });

  testWidgets('đổi tab rồi quay lại vẫn giữ chữ trong ô tìm', (tester) async {
    await open(tester, phone);
    await select(tester, 'Đơn');
    await tester.enterText(find.byType(TextField), '012345');

    await select(tester, 'Phòng');
    await select(tester, 'Đơn');

    expect(find.text('012345'), findsOneWidget);
  });

  testWidgets('xoay máy sang màn rộng vẫn ở tab đang chọn', (tester) async {
    await open(tester, phone);
    await select(tester, 'Đơn');

    tester.view.physicalSize = tablet;
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('sideBar')), findsOneWidget);
    expectTab(1);
  });

  testWidgets('điện thoại: nút ít dùng nằm trong menu Thêm', (tester) async {
    await open(tester, phone);
    const logout = ValueKey('logout');
    expect(find.byKey(logout), findsNothing);

    await tester.tap(find.byKey(const ValueKey('moreActions')));
    await tester.pumpAndSettle();

    expect(find.text('Cài đặt khách sạn'), findsOneWidget);
    expect(find.text('Bảng giá phòng'), findsOneWidget);
    // Chọn mục trong menu chạy đúng việc của nút cũ (hỏi lại trước khi thoát).
    await tester.tap(find.byKey(logout));
    await tester.pumpAndSettle();
    expect(find.text('Đăng xuất?'), findsOneWidget);
  });

  testWidgets('màn rộng: đủ mục trên thanh bên, không có nút mở ngăn kéo', (
    tester,
  ) async {
    await open(tester, tablet);

    expect(find.byKey(const ValueKey('logout')), findsOneWidget);
    expect(find.byKey(const ValueKey('moreActions')), findsNothing);
  });
}
