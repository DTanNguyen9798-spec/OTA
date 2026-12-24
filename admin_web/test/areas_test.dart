import 'dart:async';

import 'package:admin_web/data/admin_api.dart';
import 'package:admin_web/data/api_client.dart';
import 'package:admin_web/ui/areas_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fakes.dart';

/// Cho test giữ lại câu trả lời của một lần tải danh sách.
class SlowListApi extends FakeAdminApi {
  Completer<List<Area>>? slow;

  @override
  Future<List<Area>> areas() => slow?.future ?? super.areas();
}

Future<FakeAdminApi> pump(WidgetTester tester, [FakeAdminApi? api]) async {
  final fake = api ?? FakeAdminApi();
  await tester.pumpWidget(MaterialApp(home: AreasScreen(api: fake)));
  await tester.pumpAndSettle();
  return fake;
}

Future<void> fill(WidgetTester tester, {String? name, String? order}) async {
  if (name != null) {
    await tester.enterText(find.byKey(const ValueKey('areaName')), name);
  }
  if (order != null) {
    await tester.enterText(find.byKey(const ValueKey('areaOrder')), order);
  }
  await tester.tap(find.byKey(const ValueKey('saveArea')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('danh sách trống', (tester) async {
    await pump(tester);
    expect(find.text('Chưa có khu vực nào.'), findsOneWidget);
  });

  testWidgets('đang lưu thì bấm ra ngoài không đóng hộp thoại', (tester) async {
    final api = await pump(tester);
    await tester.tap(find.byKey(const ValueKey('addArea')));
    await tester.pumpAndSettle();
    api.hold = Completer<void>();
    await tester.enterText(find.byKey(const ValueKey('areaName')), 'Quận 1');
    await tester.tap(find.byKey(const ValueKey('saveArea')));
    await tester.pump();
    await tester.tapAt(const Offset(5, 5));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byKey(const ValueKey('saveArea')), findsOneWidget);

    api.hold!.complete();
    api.hold = null;
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('saveArea')), findsNothing);
    expect(find.text('Quận 1'), findsOneWidget);
  });

  testWidgets('danh sách cũ về muộn không đè danh sách mới', (tester) async {
    final api = SlowListApi()
      ..areaList.add(const Area(id: 'a1', name: 'Quận 1', sortOrder: 1));
    await pump(tester, api);
    // Bấm tải lại, câu trả lời chưa về thì sửa xong và danh sách tải lần nữa.
    api.slow = Completer<List<Area>>();
    final stale = api.slow!;
    await tester.tap(find.byTooltip('Tải lại'));
    await tester.pump();
    api.slow = null;
    await tester.tap(find.byTooltip('Sửa'));
    await tester.pump(const Duration(seconds: 1));
    await fill(tester, name: 'Quận Một');
    expect(find.text('Quận Một'), findsOneWidget);

    stale.complete(const [Area(id: 'a1', name: 'Quận 1', sortOrder: 1)]);
    await tester.pumpAndSettle();
    expect(find.text('Quận Một'), findsOneWidget);
  });

  testWidgets(
    '502 mà máy chủ đã ghi: gửi lại giá trị cũ được, đóng thì tải lại',
    (tester) async {
      final api = await pump(
        tester,
        FakeAdminApi()
          ..areaList.add(const Area(id: 'a1', name: 'Quận 1', sortOrder: 1)),
      );
      await tester.tap(find.byTooltip('Sửa'));
      await tester.pumpAndSettle();
      api
        ..failNext = const ApiException('Máy chủ đang lỗi', statusCode: 502)
        ..failAfterWrite = true;
      await fill(tester, name: 'Quận Một');
      expect(find.textContaining('để xem đã lưu chưa'), findsOneWidget);

      // Bấm ra ngoài cũng tải lại, không chỉ nút Huỷ.
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(api.calls.last, 'list areas');
      expect(find.text('Quận Một'), findsOneWidget);

      await tester.tap(find.byTooltip('Sửa'));
      await tester.pumpAndSettle();
      api
        ..failNext = const ApiException('Máy chủ đang lỗi', statusCode: 502)
        ..failAfterWrite = true;
      await fill(tester, name: 'Quận Hai');

      // Gõ lại tên cũ: không được coi là "không đổi gì".
      api.failNext = const ApiException('Trùng tên', statusCode: 409);
      api.calls.clear();
      await fill(tester, name: 'Quận Một');
      expect(api.calls, hasLength(1));

      await tester.tap(find.text('Huỷ'));
      await tester.pumpAndSettle();
      expect(api.calls.last, 'list areas');
      expect(find.text('Quận Hai'), findsOneWidget);
    },
  );

  testWidgets('gửi lại sau lỗi không rõ: chỉ gửi trường đã từng gửi', (
    tester,
  ) async {
    final api = await pump(
      tester,
      FakeAdminApi()
        ..areaList.add(const Area(id: 'a1', name: 'Quận 1', sortOrder: 1)),
    );
    await tester.tap(find.byTooltip('Sửa'));
    await tester.pumpAndSettle();
    api.failNext = const ApiException('Máy chủ đang lỗi', statusCode: 502);
    await fill(tester, name: 'Quận Một');
    // Người khác vừa nhập toạ độ.
    api.areaList[0] = const Area(
      id: 'a1',
      name: 'Quận 1',
      sortOrder: 1,
      center: (lat: 10.5, lng: 106.5),
    );
    api.calls.clear();
    await fill(tester);
    expect(api.calls.first, 'update a1 Quận Một -');
    expect(api.areaList.single.center, (lat: 10.5, lng: 106.5));
  });

  testWidgets('máy chủ từ chối rõ rồi gõ lại tên cũ: không gửi', (
    tester,
  ) async {
    final api = await pump(
      tester,
      FakeAdminApi()
        ..areaList.add(const Area(id: 'a1', name: 'Quận 1', sortOrder: 1)),
    );
    await tester.tap(find.byTooltip('Sửa'));
    await tester.pumpAndSettle();
    api.failNext = const ApiException('Trùng tên', statusCode: 409);
    await fill(tester, name: 'Quận Một');
    api.calls.clear();
    await fill(tester, name: 'Quận 1');
    expect(api.calls, isEmpty);
    expect(find.byKey(const ValueKey('saveArea')), findsNothing);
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
    expect(find.text('Thứ tự 2'), findsOneWidget);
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
    expect(find.text('Thứ tự 7'), findsOneWidget);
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
    expect(find.textContaining('Đóng hộp thoại để xem'), findsOneWidget);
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

  testWidgets('toạ độ tâm: thêm, sai dạng thì chặn, xoá trống thì gửi null', (
    tester,
  ) async {
    final api = await pump(tester);
    await tester.tap(find.byKey(const ValueKey('addArea')));
    await tester.pumpAndSettle();
    final field = find.byKey(const ValueKey('areaCenter'));
    for (final bad in ['10.7', '91, 106', '10, x', 'NaN, 106']) {
      await tester.enterText(field, bad);
      await fill(tester, name: 'Quận 10');
      expect(find.textContaining('Toạ độ dạng'), findsOneWidget);
    }
    expect(api.calls, ['list areas']);
    await tester.enterText(field, ' 10.7725, 106.6678 ');
    await fill(tester);
    expect(api.calls[1], 'create Quận 10 0 10.7725,106.6678');
    expect(find.text('Thứ tự 0 · tâm 10.7725, 106.6678'), findsOneWidget);

    await tester.tap(find.byTooltip('Sửa'));
    await tester.pumpAndSettle();
    await tester.enterText(field, '');
    await fill(tester);
    expect(api.calls[3], 'update a1 - - null,null');
    expect(find.text('Thứ tự 0'), findsOneWidget);
  });
}
