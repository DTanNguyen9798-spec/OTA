import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:partner_app/demo/demo_app.dart';
import 'package:partner_app/demo/demo_backend.dart';
import 'package:partner_app/ui/desk_action.dart';

/// Máy để cỡ chữ hệ thống lớn: không tràn, chữ quan trọng còn đọc được. Dùng
/// phông thật của app vì phông test rộng hơn nên báo tràn giả.
Future<void> _loadFonts() async {
  final roboto = FontLoader('Roboto');
  for (final file in Directory('assets/fonts').listSync().whereType<File>()) {
    if (!file.path.endsWith('.ttf')) continue;
    roboto.addFont(Future.value(ByteData.sublistView(file.readAsBytesSync())));
  }
  await roboto.load();
}

void _view(WidgetTester tester, Size size, double scale) {
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

Future<void> _wait(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _demo(WidgetTester tester) async {
  final data = jsonDecode(
    File('assets/demo/demo_data.json').readAsStringSync(),
  ) as Map<String, Object?>;
  await tester.pumpWidget(createDemoApp('', backend: DemoBackend(data)));
  await _wait(tester);
}

Future<void> _menu(WidgetTester tester, String key) async {
  // Mục hay dùng nằm sẵn trên thanh trên, mục khác ở ngăn kéo.
  if (find.byKey(ValueKey(key)).evaluate().isEmpty) {
    await tester.tap(find.byKey(const ValueKey('moreActions')));
    await _wait(tester);
  }
  await tester.ensureVisible(find.byKey(ValueKey(key)));
  await _wait(tester);
  await tester.tap(find.byKey(ValueKey(key)));
  await _wait(tester);
}

Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 2));
}

void main() {
  setUpAll(_loadFonts);

  testWidgets('danh sách đơn chữ gấp đôi: không tràn, còn chỗ cho đơn', (
    tester,
  ) async {
    _view(tester, const Size(360, 740), 2);
    await _demo(tester);
    await tester.tap(find.text('Đơn').last);
    await _wait(tester);
    expect(tester.takeException(), isNull);
    expect(
      find.textContaining('Đơn mới chờ nhận').hitTestable(),
      findsOneWidget,
    );
    await _close(tester);
  });

  testWidgets('số mở bán chữ lớn: ô nhập nằm dưới tên hạng', (tester) async {
    _view(tester, const Size(360, 740), 2);
    await _demo(tester);
    await _menu(tester, 'roomSales');
    final submit = find.widgetWithText(FilledButton, 'Xác nhận').first;
    await tester.ensureVisible(submit);
    await _wait(tester);
    expect(tester.takeException(), isNull);
    final tile = find.ancestor(of: submit, matching: find.byType(ListTile));
    final title = find.descendant(of: tile, matching: find.byType(Text)).first;
    expect(
      tester.getTopLeft(submit).dy,
      greaterThan(tester.getBottomLeft(title).dy),
    );
    await _close(tester);
  });

  for (final (scale, label) in [(1.0, findsOneWidget), (2.0, findsNothing)]) {
    testWidgets('Kết ca cỡ chữ $scale: tiêu đề còn đủ chỗ', (tester) async {
      _view(tester, const Size(360, 740), scale);
      await _demo(tester);
      await _menu(tester, 'cashShift');
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('cashShiftHistory')), findsOneWidget);
      expect(find.text('Phiếu đã kết'), label);
      await _close(tester);
    });
  }

  testWidgets('hộp xác nhận chữ lớn, màn ngang: cuộn tới được cuối câu', (
    tester,
  ) async {
    _view(tester, const Size(740, 360), 2);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => confirmAction(
              context,
              title: 'Kết ca?',
              body: '${'Một dòng nội dung.\n' * 8}Dòng cuối.',
              action: 'Kết ca',
            ),
            child: const Text('mở'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('mở'));
    await tester.pumpAndSettle();
    await tester.drag(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(SingleChildScrollView),
      ),
      const Offset(0, -2000),
    );
    await tester.pumpAndSettle();
    final confirm = find.byKey(const ValueKey('confirm'));
    expect(
      tester.getBottomLeft(find.textContaining('Dòng cuối.')).dy,
      lessThanOrEqualTo(tester.getTopLeft(confirm).dy),
    );
    expect(confirm.hitTestable(), findsOneWidget);
  });
}
