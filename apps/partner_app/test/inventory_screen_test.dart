import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:partner_app/data/front_desk_store.dart';
import 'package:partner_app/data/api_client.dart';
import 'package:partner_app/data/hotel_time.dart';
import 'package:partner_app/data/models.dart';
import 'package:partner_app/ui/inventory_screen.dart';

import 'fake_api.dart';

RoomTypeInventory cell(
  String code,
  DateTime block, {
  int total = 4,
  int booked = 0,
  int held = 0,
  int blocked = 0,
  int overstay = 0,
  int? sellable,
}) => RoomTypeInventory(
  roomTypeId: 'id-$code',
  code: code,
  name: 'Hạng $code',
  blockStart: block,
  total: total,
  booked: booked,
  held: held,
  blocked: blocked,
  overstay: overstay,
  sellable:
      sellable ??
      (total - booked - held - blocked - overstay).clamp(0, total).toInt(),
);

void main() {
  // Giờ khách sạn quy ước bằng DateTime.utc (xem hotel_time.dart).
  final day = DateTime.utc(2026, 12, 28, 20);
  final blocks = [
    for (var i = 0; i < 4; i++)
      DateTime.utc(2026, 12, 28, 14).add(Duration(minutes: 30 * i)),
  ];

  testWidgets('vẽ ô theo hạng và block, bấm ô hiện số liệu', (tester) async {
    tester.view
      ..physicalSize = const Size(390, 844)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = FakeApi()
      ..inventoryList = [
        for (final b in blocks) cell('A', b, booked: 1, sellable: 3),
        cell('B', blocks.first, blocked: 2),
        for (final b in blocks.skip(1)) cell('B', b),
      ];
    final store = FrontDeskStore(api, clock: () => day);
    addTearDown(store.dispose);
    await tester.pumpWidget(MaterialApp(home: InventoryScreen(store: store)));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('inv-A-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('inv-B-3')), findsOneWidget);
    expect(find.text('A'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('inv-A-0')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Còn bán: 3 / 4 phòng'), findsOneWidget);
    expect(find.textContaining('Đã đặt: 1'), findsOneWidget);
    await tester.tap(find.text('Đóng'));
    await tester.pumpAndSettle();
  });

  testWidgets('gửi khoảng ngày bằng giờ UTC để máy chủ nhận được', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(390, 844)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = FakeApi();
    final store = FrontDeskStore(api, clock: () => day);
    addTearDown(store.dispose);
    await tester.pumpWidget(MaterialApp(home: InventoryScreen(store: store)));
    await tester.pumpAndSettle();
    final (from, to) = api.inventoryAsked.single;
    expect(from.isUtc, isTrue);
    expect(to.isUtc, isTrue);
    expect(from, DateTime.utc(2026, 12, 28));
    expect(() => hotelInstant(from), returnsNormally);
    expect(to.difference(from), const Duration(hours: 24));
  });

  testWidgets('block đã qua mờ đi, block còn lại thì không', (tester) async {
    tester.view
      ..physicalSize = const Size(390, 844)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // 15:10 hôm nay: block 14:30 đã kết thúc, block 15:00 thì chưa.
    final now = DateTime.utc(2026, 12, 28, 15, 10);
    final api = FakeApi()
      ..inventoryList = [
        for (final b in blocks) cell('A', b, booked: 1, sellable: 3),
      ];
    final store = FrontDeskStore(api, clock: () => now);
    addTearDown(store.dispose);
    await tester.pumpWidget(MaterialApp(home: InventoryScreen(store: store)));
    await tester.pumpAndSettle();

    final scheme = Theme.of(tester.element(find.byType(Scaffold))).colorScheme;
    Color fill(String key) {
      final box = tester.widget<Container>(
        find.descendant(
          of: find.byKey(ValueKey(key)),
          matching: find.byType(Container),
        ),
      );
      return (box.decoration! as BoxDecoration).color!;
    }

    expect(fill('inv-A-0'), scheme.surfaceContainer); // 14:00, đã qua
    expect(fill('inv-A-1'), scheme.surfaceContainer); // 14:30, đã qua
    expect(fill('inv-A-2'), scheme.surfaceContainerHighest); // 15:00, chưa qua
  });

  testWidgets('lỗi tải hiện lý do và nút thử lại tải được', (tester) async {
    tester.view
      ..physicalSize = const Size(390, 844)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = FakeApi()
      ..inventoryList = [cell('A', blocks.first)]
      ..inventoryFailure = const ApiException('Mất mạng, thử lại sau');
    final store = FrontDeskStore(api, clock: () => day);
    addTearDown(store.dispose);
    await tester.pumpWidget(MaterialApp(home: InventoryScreen(store: store)));
    await tester.pumpAndSettle();

    expect(find.textContaining('Mất mạng'), findsOneWidget);
    expect(find.textContaining('Instance of'), findsNothing);

    api.inventoryFailure = null;
    await tester.tap(find.text('Thử lại'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('inv-A-0')), findsOneWidget);
    expect(find.textContaining('Mất mạng'), findsNothing);
  });

  testWidgets('chưa có hạng phòng thì báo rỗng', (tester) async {
    tester.view
      ..physicalSize = const Size(390, 844)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = FrontDeskStore(FakeApi(), clock: () => day);
    addTearDown(store.dispose);
    await tester.pumpWidget(MaterialApp(home: InventoryScreen(store: store)));
    await tester.pumpAndSettle();
    expect(find.text('Chưa có hạng phòng nào'), findsOneWidget);
  });
}
