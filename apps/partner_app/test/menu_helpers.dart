import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Các nút "⋯" trong chi tiết đơn.
final _menus = find.byType(PopupMenuButton<String>);

Future<void> _close(WidgetTester tester) async {
  await tester.tapAt(const Offset(1, 1));
  await tester.pumpAndSettle();
}

/// Mở menu "⋯" nào đang chứa [item] và để nguyên menu đó. Trả `false` (menu đã
/// đóng hết) khi không menu nào có, hoặc khi [item] vốn đã hiện sẵn.
Future<bool> revealInMenu(WidgetTester tester, Finder item) async {
  if (item.evaluate().isNotEmpty) return false;
  for (var i = 0; i < _menus.evaluate().length; i++) {
    await tester.ensureVisible(_menus.at(i));
    await tester.tap(_menus.at(i));
    await tester.pumpAndSettle();
    if (item.evaluate().isNotEmpty) return true;
    await _close(tester);
  }
  return false;
}

/// [item] có hay không, tính cả bên trong các menu.
Future<void> expectInMenu(
  WidgetTester tester,
  Finder item,
  Matcher matcher,
) async {
  final opened = await revealInMenu(tester, item);
  expect(item, matcher);
  if (opened) await _close(tester);
}
