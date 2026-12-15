import 'dart:async';

import 'package:admin_web/data/api_client.dart';
import 'package:admin_web/ui/settings_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fakes.dart';

Future<FakeAdminApi> pump(WidgetTester tester, [FakeAdminApi? api]) async {
  final fake = api ?? FakeAdminApi();
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(body: SettingsScreen(api: fake)),
    ),
  );
  await tester.pumpAndSettle();
  return fake;
}

bool switchValue(WidgetTester tester) => tester
    .widget<SwitchListTile>(find.byKey(const ValueKey('guestAppAnonymous')))
    .value;

void main() {
  testWidgets('hiện trạng thái đọc từ máy chủ', (tester) async {
    final api = await pump(tester);
    expect(
      find.text('Ẩn danh thông tin khách trong app Khách'),
      findsOneWidget,
    );
    expect(switchValue(tester), isTrue);
    expect(api.calls, ['get privacy']);
  });

  testWidgets('tắt ẩn danh phải xác nhận; huỷ thì không gửi', (tester) async {
    final api = await pump(tester);
    await tester.tap(find.byKey(const ValueKey('guestAppAnonymous')));
    await tester.pumpAndSettle();
    expect(find.text('Tắt ẩn danh?'), findsOneWidget);
    await tester.tap(find.text('Huỷ'));
    await tester.pumpAndSettle();
    expect(api.calls, ['get privacy']);
    expect(switchValue(tester), isTrue);

    await tester.tap(find.byKey(const ValueKey('guestAppAnonymous')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirmDisable')));
    await tester.pumpAndSettle();
    expect(api.calls.last, 'set privacy false');
    expect(switchValue(tester), isFalse);
  });

  testWidgets('bật lại ẩn danh không cần hỏi', (tester) async {
    final api = await pump(tester, FakeAdminApi()..anonymous = false);
    await tester.tap(find.byKey(const ValueKey('guestAppAnonymous')));
    await tester.pumpAndSettle();
    expect(find.text('Tắt ẩn danh?'), findsNothing);
    expect(api.calls.last, 'set privacy true');
    expect(switchValue(tester), isTrue);
  });

  testWidgets('máy chủ từ chối: báo lỗi, công tắc giữ nguyên', (tester) async {
    final api = await pump(tester, FakeAdminApi()..anonymous = false);
    api.failNext = const ApiException('Không có quyền', statusCode: 403);
    await tester.tap(find.byKey(const ValueKey('guestAppAnonymous')));
    await tester.pumpAndSettle();
    expect(find.text('Không có quyền'), findsOneWidget);
    expect(switchValue(tester), isFalse);
  });

  testWidgets('mất mạng sau khi máy chủ đã ghi: đọc lại cho đúng', (
    tester,
  ) async {
    final api = await pump(tester, FakeAdminApi()..anonymous = false);
    api
      ..failNext = const ApiException('Mất mạng')
      ..failAfterWrite = true;
    await tester.tap(find.byKey(const ValueKey('guestAppAnonymous')));
    await tester.pumpAndSettle();
    expect(find.text('Mất mạng'), findsOneWidget);
    expect(api.calls.last, 'get privacy');
    expect(switchValue(tester), isTrue);
  });

  testWidgets('khoá công tắc khi đang gửi', (tester) async {
    final api = await pump(tester, FakeAdminApi()..anonymous = false);
    api.hold = Completer<void>();
    await tester.tap(find.byKey(const ValueKey('guestAppAnonymous')));
    await tester.pump();
    expect(
      tester
          .widget<SwitchListTile>(
            find.byKey(const ValueKey('guestAppAnonymous')),
          )
          .onChanged,
      isNull,
    );
    api.hold!.complete();
    api.hold = null;
    await tester.pumpAndSettle();
    expect(switchValue(tester), isTrue);
  });

  testWidgets('không tải được: hiện lỗi và nút thử lại', (tester) async {
    final api = FakeAdminApi()
      ..failNext = const ApiException('Không kết nối được máy chủ.');
    await pump(tester, api);
    expect(find.text('Không kết nối được máy chủ.'), findsOneWidget);
    await tester.tap(find.text('Thử lại'));
    await tester.pumpAndSettle();
    expect(switchValue(tester), isTrue);
  });
}
