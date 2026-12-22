import 'package:admin_web/data/admin_api.dart';
import 'package:admin_web/data/api_client.dart';
import 'package:admin_web/ui/areas_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fakes.dart';

Future<FakeAdminApi> pump(WidgetTester tester, [FakeAdminApi? api]) async {
  final fake = api ?? FakeAdminApi();
  await tester.pumpWidget(MaterialApp(home: AreasScreen(api: fake)));
  await tester.pumpAndSettle();
  return fake;
}

Future<void> fill(
  WidgetTester tester, {
  String? name,
  String? order,
  String? center,
}) async {
  if (name != null) {
    await tester.enterText(find.byKey(const ValueKey('areaName')), name);
  }
  if (order != null) {
    await tester.enterText(find.byKey(const ValueKey('areaOrder')), order);
  }
  if (center != null) {
    await tester.enterText(find.byKey(const ValueKey('areaCenter')), center);
  }
  await tester.tap(find.byKey(const ValueKey('saveArea')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('danh sách trống', (tester) async {
    await pump(tester);
    expect(find.text('Chưa có khu vực nào.'), findsOneWidget);
  });

  testWidgets('hiện khu vực theo thứ tự', (tester) async {
    final api = FakeAdminApi()
      ..areaList.addAll(const [
        Area(id: 'a1', name: 'Quận 3', sortOrder: 2),
        Area(id: 'a2', name: 'Quận 1', sortOrder: 1),
      ]);
    await pump(tester, api);
    final q1 = tester.getTopLeft(find.text('Quận 1')).dy;
    final q3 = tester.getTopLeft(find.text('Quận 3')).dy;
    expect(q1, lessThan(q3));
    expect(find.text('Thứ tự 2 · chưa có toạ độ'), findsOneWidget);
  });

  testWidgets('thêm khu vực: gọn khoảng trắng, tải lại danh sách', (
    tester,
  ) async {
    final api = await pump(tester);
    await tester.tap(find.byKey(const ValueKey('addArea')));
    await tester.pumpAndSettle();
    await fill(tester, name: '  Quận   1 ', order: '5');
    expect(api.calls, ['list areas', 'create Quận 1 5', 'list areas']);
    expect(find.text('Quận 1'), findsOneWidget);
    expect(
      find.text('Thêm khu vực'),
      findsOneWidget,
    ); // chỉ còn nút, hộp thoại đã đóng
  });

  testWidgets('tên trống hoặc thứ tự quá lớn: chặn, không gửi', (tester) async {
    final api = await pump(tester);
    await tester.tap(find.byKey(const ValueKey('addArea')));
    await tester.pumpAndSettle();
    await fill(tester, name: '   ');
    expect(find.text('Nhập tên khu vực.'), findsOneWidget);
    await fill(tester, name: 'Quận 1', order: '10001');
    expect(find.text('Thứ tự là số nguyên từ 0 đến 10000.'), findsOneWidget);
    expect(api.calls, ['list areas']);
  });

  testWidgets('sửa: chỉ gửi trường đổi; không đổi gì thì không gửi', (
    tester,
  ) async {
    final api = FakeAdminApi()
      ..areaList.add(const Area(id: 'a1', name: 'Quận 1', sortOrder: 1));
    await pump(tester, api);
    await tester.tap(find.byTooltip('Sửa'));
    await tester.pumpAndSettle();
    await fill(tester);
    expect(api.calls, ['list areas']);

    await tester.tap(find.byTooltip('Sửa'));
    await tester.pumpAndSettle();
    await fill(tester, order: '7');
    expect(api.calls, ['list areas', 'update a1 - 7', 'list areas']);
    expect(find.textContaining('Thứ tự 7'), findsOneWidget);
  });

  test('đọc toạ độ dán vào', () {
    const q1 = (lat: 10.7769, lng: 106.7009);
    for (final text in [
      '10.7769, 106.7009',
      ' 10.7769,106.7009 ',
      '(10.7769, 106.7009)',
      '10.7769 106.7009',
    ]) {
      expect(parseCenter(text), q1, reason: text);
    }
    expect(parseCenter('-90, 180'), (lat: -90.0, lng: 180.0));
    for (final text in [
      '',
      '10.7769',
      '106.7009, 10.7769', // đảo thứ tự: vĩ độ vượt 90
      '10.7, 180.1',
      'Quận 1, 106',
      '10, 106, 5',
    ]) {
      expect(parseCenter(text), isNull, reason: text);
    }
  });

  testWidgets('toạ độ: thêm, không đổi thì không gửi, xoá trống thì gỡ', (
    tester,
  ) async {
    final api = await pump(tester);
    await tester.tap(find.byKey(const ValueKey('addArea')));
    await tester.pumpAndSettle();
    await fill(tester, name: 'Quận 1', center: '106.7009, 10.7769');
    expect(find.textContaining('Toạ độ gồm vĩ độ rồi kinh độ'), findsOneWidget);
    expect(api.calls, ['list areas']);
    await fill(tester, center: '10.7769, 106.7009');
    expect(api.calls.last, 'list areas');
    expect(api.calls, contains('create Quận 1 0 10.7769,106.7009'));
    expect(find.text('Thứ tự 0 · 10.7769, 106.7009'), findsOneWidget);

    api.calls.clear();
    await tester.tap(find.byTooltip('Sửa'));
    await tester.pumpAndSettle();
    await fill(tester);
    expect(api.calls, isEmpty);

    await tester.tap(find.byTooltip('Sửa'));
    await tester.pumpAndSettle();
    await fill(tester, center: '');
    expect(api.calls, ['update a1 - - null,null', 'list areas']);
    expect(find.text('Thứ tự 0 · chưa có toạ độ'), findsOneWidget);
  });

  testWidgets('xoá: phải xác nhận; huỷ thì không gửi; xoá xong tải lại', (
    tester,
  ) async {
    final api = FakeAdminApi()
      ..areaList.add(const Area(id: 'a1', name: 'Quận 1', sortOrder: 1));
    await pump(tester, api);
    await tester.tap(find.byKey(const ValueKey('deleteArea-a1')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Xoá khu vực "Quận 1"?'), findsOneWidget);
    await tester.tap(find.text('Huỷ'));
    await tester.pumpAndSettle();
    expect(api.calls, ['list areas']);

    await tester.tap(find.byKey(const ValueKey('deleteArea-a1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirmDeleteArea')));
    await tester.pumpAndSettle();
    expect(api.calls, ['list areas', 'delete area a1', 'list areas']);
    expect(find.text('Chưa có khu vực nào.'), findsOneWidget);
  });

  testWidgets('xoá khu vực còn khách sạn gắn: báo lý do, giữ hộp thoại', (
    tester,
  ) async {
    final api = FakeAdminApi()
      ..areaList.add(const Area(id: 'a1', name: 'Quận 1', sortOrder: 1))
      ..areasInUse.add('a1');
    await pump(tester, api);
    await tester.tap(find.byKey(const ValueKey('deleteArea-a1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirmDeleteArea')));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('hãy gỡ khu vực khỏi các khách sạn'),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('confirmDeleteArea')), findsOneWidget);
    await tester.tap(find.text('Huỷ'));
    await tester.pumpAndSettle();
    expect(api.calls, ['list areas', 'delete area a1']);
    expect(find.text('Quận 1'), findsOneWidget);
  });

  testWidgets(
    'máy chủ từ chối (trùng tên): báo trong hộp thoại, giữ hộp thoại',
    (tester) async {
      final api = await pump(tester);
      api.failNext = const ApiException(
        'Đã có khu vực tên này',
        statusCode: 409,
      );
      await tester.tap(find.byKey(const ValueKey('addArea')));
      await tester.pumpAndSettle();
      await fill(tester, name: 'Quận 1');
      expect(find.text('Đã có khu vực tên này'), findsOneWidget);
      expect(find.byKey(const ValueKey('saveArea')), findsOneWidget);
    },
  );

  testWidgets('lưu ném lỗi khác ApiException: hộp thoại không kẹt bận', (
    tester,
  ) async {
    final api = await pump(tester);
    api.failNext = TypeError();
    await tester.tap(find.byKey(const ValueKey('addArea')));
    await tester.pumpAndSettle();
    await fill(tester, name: 'Quận 1');
    expect(tester.takeException(), isA<TypeError>());
    expect(find.textContaining('tải lại danh sách'), findsOneWidget);
    final save = tester.widget<FilledButton>(
      find.byKey(const ValueKey('saveArea')),
    );
    expect(save.onPressed, isNotNull);
    await tester.tap(find.text('Huỷ'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('saveArea')), findsNothing);
  });

  testWidgets('không tải được danh sách: hiện lỗi, tải lại được', (
    tester,
  ) async {
    final api = FakeAdminApi()
      ..failNext = const ApiException('Máy chủ đang lỗi')
      ..areaList.add(const Area(id: 'a1', name: 'Quận 1', sortOrder: 0));
    await pump(tester, api);
    expect(find.text('Máy chủ đang lỗi'), findsOneWidget);
    await tester.tap(find.byTooltip('Tải lại'));
    await tester.pumpAndSettle();
    expect(find.text('Quận 1'), findsOneWidget);
  });

  testWidgets(
    'tải danh sách ném lỗi khác ApiException: báo lỗi, tải lại được',
    (tester) async {
      final api = FakeAdminApi()
        ..areaList.add(const Area(id: 'a1', name: 'Quận 1', sortOrder: 1))
        ..failNext = TypeError();
      await pump(tester, api);
      expect(tester.takeException(), isA<TypeError>());
      expect(find.textContaining('Có lỗi không mong đợi.'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('Chưa có khu vực nào.'), findsNothing);

      await tester.tap(find.byTooltip('Tải lại'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('areasError')), findsNothing);
      expect(find.text('Quận 1'), findsOneWidget);
    },
  );
}
