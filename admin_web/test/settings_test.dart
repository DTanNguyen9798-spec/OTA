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

  for (final (name, error) in const [
    ('mất mạng', ApiException('Mất mạng')),
    ('proxy trả 502', ApiException('Mất mạng', statusCode: 502)),
  ]) {
    testWidgets('$name sau khi máy chủ đã ghi: đọc lại cho đúng', (
      tester,
    ) async {
      final api = await pump(tester, FakeAdminApi()..anonymous = false);
      api
        ..failNext = error
        ..failAfterWrite = true;
      await tester.tap(find.byKey(const ValueKey('guestAppAnonymous')));
      await tester.pumpAndSettle();
      expect(find.textContaining('đã được lưu'), findsOneWidget);
      expect(api.calls.last, 'get privacy');
      expect(switchValue(tester), isTrue);
    });
  }

  testWidgets('504 mà đọc lại vẫn giá trị cũ: ẩn công tắc, chờ thử lại', (
    tester,
  ) async {
    final api = await pump(tester, FakeAdminApi()..anonymous = false);
    api.failNext = const ApiException('Máy chủ đang lỗi', statusCode: 504);
    await tester.tap(find.byKey(const ValueKey('guestAppAnonymous')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('guestAppAnonymous')), findsNothing);
    expect(find.textContaining('Chưa rõ đã lưu chưa'), findsOneWidget);

    api.anonymous = true;
    await tester.tap(find.text('Thử lại'));
    await tester.pumpAndSettle();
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

  testWidgets('tải ném lỗi khác ApiException: báo lỗi, thử lại được', (
    tester,
  ) async {
    final api = FakeAdminApi()..failNext = TypeError();
    await pump(tester, api);
    expect(tester.takeException(), isA<TypeError>());
    expect(find.textContaining('Có lỗi không mong đợi.'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.byKey(const ValueKey('guestAppAnonymous')), findsNothing);

    await tester.tap(find.text('Thử lại'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('settingsError')), findsNothing);
    expect(switchValue(tester), isTrue);
  });

  for (final written in [false, true]) {
    for (final target in [false, true]) {
      testWidgets('${target ? 'bật' : 'tắt'} ném lỗi khác ApiException '
          '(máy chủ ${written ? 'đã' : 'chưa'} ghi): không báo sai, '
          'không kẹt bận', (tester) async {
        final api = await pump(tester, FakeAdminApi()..anonymous = !target);
        api
          ..failNext = TypeError()
          ..failAfterWrite = written;
        await tester.tap(find.byKey(const ValueKey('guestAppAnonymous')));
        await tester.pumpAndSettle();
        if (!target) {
          await tester.tap(find.byKey(const ValueKey('confirmDisable')));
          await tester.pumpAndSettle();
        }
        expect(tester.takeException(), isA<TypeError>());
        expect(find.textContaining('chưa rõ đã lưu chưa'), findsOneWidget);
        // Không hiện công tắc có thể sai; không kẹt vòng quay.
        expect(find.byKey(const ValueKey('guestAppAnonymous')), findsNothing);
        expect(find.byType(CircularProgressIndicator), findsNothing);

        await tester.tap(find.text('Thử lại'));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('settingsError')), findsNothing);
        expect(switchValue(tester), written ? target : !target);
        expect(
          tester
              .widget<SwitchListTile>(
                find.byKey(const ValueKey('guestAppAnonymous')),
              )
              .onChanged,
          isNotNull,
        );
      });
    }
  }

  testWidgets('mất mạng rồi đọc lại ném lỗi khác ApiException: ẩn công tắc', (
    tester,
  ) async {
    final api = _ReadFailsApi()..anonymous = false;
    await pump(tester, api);
    api
      ..failNext = const ApiException('Mất mạng')
      ..failAfterWrite = true;
    await tester.tap(find.byKey(const ValueKey('guestAppAnonymous')));
    await tester.pumpAndSettle();
    expect(api.calls.last, 'get privacy');
    expect(tester.takeException(), isA<TypeError>());
    expect(find.textContaining('Chưa rõ đã lưu chưa'), findsOneWidget);
    expect(find.byKey(const ValueKey('guestAppAnonymous')), findsNothing);
    expect(find.text('Thử lại'), findsOneWidget);
  });
}

/// Đọc lại sau khi ghi thì ném lỗi khác ApiException.
class _ReadFailsApi extends FakeAdminApi {
  @override
  Future<bool> guestAppAnonymous() async {
    if (calls.contains('set privacy true')) {
      calls.add('get privacy');
      throw TypeError();
    }
    return super.guestAppAnonymous();
  }
}
