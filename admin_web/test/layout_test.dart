import 'dart:convert';

import 'package:admin_web/data/admin_api.dart';
import 'package:admin_web/data/api_client.dart';
import 'package:admin_web/data/session.dart';
import 'package:admin_web/main.dart';
import 'package:admin_web/ui/areas_screen.dart';
import 'package:admin_web/ui/audit_log_screen.dart';
import 'package:admin_web/ui/common.dart';
import 'package:admin_web/ui/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'fakes.dart';

Finder key(String k) => find.byKey(ValueKey(k));

void narrow(WidgetTester tester) {
  tester.view.physicalSize = const Size(320, 640);
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = 1.3;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearAllTestValues);
}

FakeAdminApi sampleApi() => FakeAdminApi()
  ..areaList.addAll(const [
    Area(id: 'a1', name: 'Quận 1', sortOrder: 1),
    Area(id: 'a2', name: 'Thủ Đức và các vùng phụ cận rất dài', sortOrder: 2),
  ])
  ..channelList.add(
    const Channel(
      code: 'kenh_ten_dai',
      name: 'Kênh có tên rất dài để thử xuống dòng',
      hasExternalCode: true,
      isActive: false,
      system: false,
    ),
  )
  ..hotelList.add(
    const HotelLocation(
      code: 'KSA',
      name: 'Sao Mai',
      areaName: 'Quận 10',
      location: (lat: 10.7725, lng: 106.6678),
    ),
  );

Future<FakeAdminApi> pumpApp(WidgetTester tester) async {
  final client = ApiClient(
    Uri.parse('https://api.example/'),
    client: MockClient(
      (request) async => http.Response.bytes(
        utf8.encode(
          jsonEncode({
            'code': 'QTHT',
            'displayName': 'Quản trị viên tên dài',
            'expiresAt': '2099-01-01T00:00:00.000Z',
          }),
        ),
        200,
      ),
    ),
  );
  final auth = AuthController(api: client, storage: MemoryStorage());
  await auth.restore();
  await auth.login('pa_dung');
  final api = sampleApi();
  await tester.pumpWidget(AdminApp(auth: auth, api: api));
  await tester.pumpAndSettle();
  return api;
}

Future<void> openSection(WidgetTester tester, String label) async {
  await tester.tap(
    find.byTooltip('Open navigation menu').evaluate().isEmpty
        ? find.byType(DrawerButton)
        : find.byTooltip('Open navigation menu'),
  );
  await tester.pumpAndSettle();
  final item = find.descendant(
    of: find.byType(Drawer),
    matching: find.text(label),
  );
  await tester.ensureVisible(item);
  await tester.tap(item);
  await tester.pumpAndSettle();
  expect(find.byType(Drawer), findsNothing);
}

void main() {
  testWidgets('màn 320, chữ 1,3: ngăn kéo, mọi mục mở được và không tràn', (
    tester,
  ) async {
    narrow(tester);
    await pumpApp(tester);
    for (final label in [
      'Khu vực',
      'Kênh',
      'Điều khoản kênh',
      'Mở chặn',
      'Khách sạn',
      'Hạng phòng kênh',
      'Thư đến',
      'Người gửi kênh',
      'Nhật ký',
      'Cài đặt',
    ]) {
      await openSection(tester, label);
      expect(tester.takeException(), isNull, reason: label);
    }
  });

  testWidgets('màn hẹp: hộp thoại thêm khu vực và đăng xuất không tràn', (
    tester,
  ) async {
    narrow(tester);
    await pumpApp(tester);
    await openSection(tester, 'Khu vực');
    await tester.tap(key('addArea'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Huỷ'));
    await tester.pumpAndSettle();
    await tester.tap(key('logout'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Huỷ'));
    await tester.pumpAndSettle();
    expect(find.text('Quận 1'), findsOneWidget);
  });

  testWidgets('đổi bề rộng không tải lại màn đang mở', (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = await pumpApp(tester);
    expect(find.byType(Drawer), findsNothing);
    await tester.tap(find.text('Khu vực'));
    await tester.pumpAndSettle();
    await tester.enterText(key('search'), 'thu duc');
    tester.view.physicalSize = const Size(500, 800);
    await tester.pumpAndSettle();
    expect(api.calls.where((c) => c == 'list areas'), hasLength(1));
    expect(find.text('Quận 1'), findsNothing);
  });

  testWidgets('tìm không cần dấu, không gọi lại máy chủ, xoá ô tìm', (
    tester,
  ) async {
    final api = sampleApi();
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: AreasScreen(api: api),
      ),
    );
    await tester.pumpAndSettle();
    final calls = api.calls.length;
    await tester.enterText(key('search'), 'THU DUC');
    await tester.pumpAndSettle();
    expect(key('area-a2'), findsOneWidget);
    expect(key('area-a1'), findsNothing);

    await tester.enterText(key('search'), 'không có');
    await tester.pumpAndSettle();
    expect(find.text('Không có dòng nào khớp "không có".'), findsOneWidget);
    expect(find.text('Chưa có khu vực nào.'), findsNothing);

    await tester.tap(find.byTooltip('Xoá ô tìm'));
    await tester.pumpAndSettle();
    expect(key('area-a1'), findsOneWidget);
    expect(api.calls, hasLength(calls));
  });

  testWidgets('nhật ký phân trang: nói rõ chỉ tìm trong dòng đã tải', (
    tester,
  ) async {
    final api = FakeAdminApi()
      ..auditList.addAll([
        for (var i = 0; i < auditLogPageSize; i++)
          PlatformAuditEntry(
            id: '${100 - i}',
            at: DateTime.utc(2026, 12, 1),
            actorCode: 'QTHT',
            action: 'area.created',
            targetType: 'area',
            targetId: 'x$i',
          ),
      ]);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: AuditLogScreen(api: api)),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Chỉ tìm trong $auditLogPageSize dòng đã tải'),
      findsOneWidget,
    );
  });

  testWidgets('tải lỗi có "Thử lại"; tải lại lỗi không mất danh sách', (
    tester,
  ) async {
    final api = sampleApi()..failNext = const ApiException('Mất mạng');
    await tester.pumpWidget(MaterialApp(home: AreasScreen(api: api)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Thử lại'));
    await tester.pumpAndSettle();
    expect(find.text('Quận 1'), findsOneWidget);

    api.failNext = const ApiException('Mất mạng');
    await tester.tap(find.byTooltip('Tải lại'));
    await tester.pumpAndSettle();
    expect(find.text('Quận 1'), findsOneWidget);
    expect(find.text('Thử lại'), findsOneWidget);
  });

  test('bỏ dấu tiếng Việt, cả dấu tổ hợp', () {
    expect(foldText('Đường Quận'), 'duong quan');
    expect(foldText('Qua\u0302\u0323n'), 'quan');
  });
}
