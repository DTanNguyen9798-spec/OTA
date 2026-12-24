import 'dart:async';

import 'package:admin_web/data/admin_api.dart';
import 'package:admin_web/data/api_client.dart';
import 'package:admin_web/ui/channels_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fakes.dart';

const g2j = Channel(
  code: 'g2j',
  name: 'G2J',
  hasExternalCode: true,
  isActive: true,
  system: false,
);
const direct = Channel(
  code: 'direct',
  name: 'App Khách',
  hasExternalCode: false,
  isActive: true,
  system: true,
);

Future<FakeAdminApi> pump(WidgetTester tester, [FakeAdminApi? api]) async {
  final fake = api ?? FakeAdminApi();
  await tester.pumpWidget(MaterialApp(home: ChannelsScreen(api: fake)));
  await tester.pumpAndSettle();
  return fake;
}

Future<void> fill(WidgetTester tester, {String? code, String? name}) async {
  if (code != null) {
    await tester.enterText(find.byKey(const ValueKey('channelCode')), code);
  }
  if (name != null) {
    await tester.enterText(find.byKey(const ValueKey('channelName')), name);
  }
  await tester.tap(find.byKey(const ValueKey('saveChannel')));
  await tester.pumpAndSettle();
}

Switch switchOf(WidgetTester tester, String code) =>
    tester.widget<Switch>(find.byKey(ValueKey('active-$code')));

/// Ghi được rồi mất mạng trước khi tải lại danh sách.
class _OfflineAfterToggle extends FakeAdminApi {
  @override
  Future<Channel> updateChannel(
    String code, {
    String? name,
    bool? isActive,
  }) async {
    final channel = await super.updateChannel(
      code,
      name: name,
      isActive: isActive,
    );
    failNext = const ApiException('Không kết nối được máy chủ.');
    return channel;
  }
}

/// Lần tải danh sách thứ hai treo tới khi hoàn thành [reload].
class _SlowReload extends FakeAdminApi {
  final reload = Completer<void>();
  var _lists = 0;

  /// Có giá trị thì lệnh ghi treo tới khi hoàn thành.
  Completer<void>? write;

  @override
  Future<Channel> updateChannel(
    String code, {
    String? name,
    bool? isActive,
  }) async {
    await write?.future;
    return super.updateChannel(code, name: name, isActive: isActive);
  }

  @override
  Future<List<Channel>> channels() async {
    if (++_lists == 2) await reload.future;
    return super.channels();
  }
}

void main() {
  testWidgets('danh sách trống', (tester) async {
    await pump(tester);
    expect(find.text('Chưa có kênh nào.'), findsOneWidget);
  });

  testWidgets('hiện mã, có mã đơn; kênh hệ thống không tắt được', (
    tester,
  ) async {
    final api = FakeAdminApi()..channelList.addAll(const [g2j, direct]);
    await pump(tester, api);
    expect(find.text('Mã g2j · có mã đơn của kênh'), findsOneWidget);
    expect(find.text('Mã direct · kênh hệ thống'), findsOneWidget);
    expect(switchOf(tester, 'direct').onChanged, isNull);
    expect(switchOf(tester, 'g2j').onChanged, isNotNull);
  });

  testWidgets('thêm kênh: gửi mã, tên gọn, có mã đơn; tải lại', (tester) async {
    final api = await pump(tester);
    await tester.tap(find.byKey(const ValueKey('addChannel')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('channelHasExternalCode')));
    await fill(tester, code: 'traveloka', name: '  Trave   loka ');
    expect(api.calls, [
      'list channels',
      'create channel traveloka Trave loka true false',
      'list channels',
    ]);
    expect(find.text('Trave loka'), findsOneWidget);
  });

  testWidgets('thêm kênh nhắn tin: gửi cờ; danh sách ghi rõ kênh nhắn tin', (
    tester,
  ) async {
    final api = await pump(tester);
    await tester.tap(find.byKey(const ValueKey('addChannel')));
    await tester.pumpAndSettle();
    final box = tester.widget<CheckboxListTile>(
      find.byKey(const ValueKey('channelIsMessaging')),
    );
    expect(box.value, isFalse);
    await tester.tap(find.byKey(const ValueKey('channelIsMessaging')));
    await fill(tester, code: 'tiktok', name: 'TikTok');
    expect(api.calls, [
      'list channels',
      'create channel tiktok TikTok false true',
      'list channels',
    ]);
    expect(find.text('Mã tiktok · kênh nhắn tin'), findsOneWidget);
  });

  testWidgets(
    'đổi tên kênh: không đổi được "kênh nhắn tin" (lệch đối soát cũ)',
    (tester) async {
      final api = FakeAdminApi()
        ..channelList.add(
          const Channel(
            code: 'zalo',
            name: 'Zalo',
            hasExternalCode: false,
            isMessaging: true,
            isActive: true,
            system: false,
          ),
        );
      await pump(tester, api);
      expect(find.text('Mã zalo · kênh nhắn tin'), findsOneWidget);
      await tester.tap(find.byTooltip('Đổi tên'));
      await tester.pumpAndSettle();
      final box = tester.widget<CheckboxListTile>(
        find.byKey(const ValueKey('channelIsMessaging')),
      );
      expect(box.value, isTrue);
      expect(box.onChanged, isNull);
      await fill(tester, name: 'Zalo OA');
      expect(api.calls, [
        'list channels',
        'update channel zalo Zalo OA -',
        'list channels',
      ]);
      expect(find.text('Mã zalo · kênh nhắn tin'), findsOneWidget);
    },
  );

  testWidgets('mã sai hoặc tên trống: chặn, không gửi', (tester) async {
    final api = await pump(tester);
    await tester.tap(find.byKey(const ValueKey('addChannel')));
    await tester.pumpAndSettle();
    for (final code in ['Agoda', 'a', 'ez-agoda', '1abc']) {
      await fill(tester, code: code, name: 'X');
      expect(
        find.textContaining('Mã kênh gồm 2 đến 32 ký tự'),
        findsOneWidget,
        reason: code,
      );
    }
    await fill(tester, code: 'agoda', name: '   ');
    expect(find.text('Nhập tên kênh.'), findsOneWidget);
    expect(api.calls, ['list channels']);
  });

  testWidgets('đổi tên: không sửa được mã; không đổi gì thì không gửi', (
    tester,
  ) async {
    final api = FakeAdminApi()..channelList.add(g2j);
    await pump(tester, api);
    await tester.tap(find.byTooltip('Đổi tên'));
    await tester.pumpAndSettle();
    final code = tester.widget<TextField>(
      find.byKey(const ValueKey('channelCode')),
    );
    expect(code.enabled, isFalse);
    await fill(tester);
    expect(api.calls, ['list channels']);

    await tester.tap(find.byTooltip('Đổi tên'));
    await tester.pumpAndSettle();
    await fill(tester, name: 'G2J Việt Nam');
    expect(api.calls, [
      'list channels',
      'update channel g2j G2J Việt Nam -',
      'list channels',
    ]);
    expect(find.text('G2J Việt Nam'), findsOneWidget);
  });

  testWidgets('tắt kênh phải xác nhận; bấm Không thì không gửi', (
    tester,
  ) async {
    final api = FakeAdminApi()..channelList.add(g2j);
    await pump(tester, api);
    await tester.tap(find.byKey(const ValueKey('active-g2j')));
    await tester.pumpAndSettle();
    expect(find.text('Tắt kênh G2J?'), findsOneWidget);
    await tester.tap(find.text('Không'));
    await tester.pumpAndSettle();
    expect(api.calls, ['list channels']);
    expect(switchOf(tester, 'g2j').value, isTrue);

    await tester.tap(find.byKey(const ValueKey('active-g2j')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirmDisable')));
    await tester.pumpAndSettle();
    expect(api.calls, [
      'list channels',
      'update channel g2j - false',
      'list channels',
    ]);
    expect(switchOf(tester, 'g2j').value, isFalse);
    expect(find.text('Mã g2j · có mã đơn của kênh · đang tắt'), findsOneWidget);

    // Bật lại không cần xác nhận.
    await tester.tap(find.byKey(const ValueKey('active-g2j')));
    await tester.pumpAndSettle();
    expect(api.calls.sublist(3), [
      'update channel g2j - true',
      'list channels',
    ]);
    expect(switchOf(tester, 'g2j').value, isTrue);
  });

  testWidgets(
    'máy chủ từ chối (trùng mã): báo trong hộp thoại, giữ hộp thoại',
    (tester) async {
      final api = await pump(tester);
      api.failNext = const ApiException(
        'Mã kênh đã có, hãy chọn mã khác',
        statusCode: 409,
      );
      await tester.tap(find.byKey(const ValueKey('addChannel')));
      await tester.pumpAndSettle();
      await fill(tester, code: 'g2j', name: 'G2J');
      expect(find.text('Mã kênh đã có, hãy chọn mã khác'), findsOneWidget);
      expect(find.byKey(const ValueKey('saveChannel')), findsOneWidget);
    },
  );

  testWidgets('lưu ném lỗi khác ApiException: hộp thoại không kẹt bận', (
    tester,
  ) async {
    final api = await pump(tester);
    api.failNext = TypeError();
    await tester.tap(find.byKey(const ValueKey('addChannel')));
    await tester.pumpAndSettle();
    await fill(tester, code: 'agoda', name: 'Agoda');
    expect(tester.takeException(), isA<TypeError>());
    expect(find.textContaining('Đóng hộp thoại để xem'), findsOneWidget);
    final save = tester.widget<FilledButton>(
      find.byKey(const ValueKey('saveChannel')),
    );
    expect(save.onPressed, isNotNull);
    await tester.tap(find.text('Huỷ'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('saveChannel')), findsNothing);
  });

  testWidgets('bật/tắt gặp lỗi máy chủ: nhắc tải lại, công tắc giữ nguyên', (
    tester,
  ) async {
    final api = FakeAdminApi()..channelList.add(g2j);
    await pump(tester, api);
    api.failNext = const ApiException('Máy chủ đang lỗi', statusCode: 500);
    await tester.tap(find.byKey(const ValueKey('active-g2j')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirmDisable')));
    await tester.pumpAndSettle();
    // 5xx: máy chủ có thể đã ghi, phải nhắc tải lại.
    expect(
      find.text('Máy chủ đang lỗi\nTải lại danh sách để xem đã lưu chưa.'),
      findsOneWidget,
    );
    expect(switchOf(tester, 'g2j').value, isTrue);
  });

  testWidgets(
    'tải danh sách ném lỗi khác ApiException: báo lỗi, tải lại được',
    (tester) async {
      final api = FakeAdminApi()
        ..channelList.add(g2j)
        ..failNext = TypeError();
      await pump(tester, api);
      expect(tester.takeException(), isA<TypeError>());
      expect(find.textContaining('Có lỗi không mong đợi.'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('Chưa có kênh nào.'), findsNothing);

      await tester.tap(find.byTooltip('Tải lại'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('channelsError')), findsNothing);
      expect(find.text('G2J'), findsOneWidget);
    },
  );

  for (final written in [false, true]) {
    for (final active in [false, true]) {
      testWidgets('${active ? 'bật' : 'tắt'} ném lỗi khác ApiException '
          '(máy chủ ${written ? 'đã' : 'chưa'} ghi): báo lỗi, không kẹt bận', (
        tester,
      ) async {
        final api = FakeAdminApi()
          ..channelList.add(
            Channel(
              code: 'g2j',
              name: 'G2J',
              hasExternalCode: true,
              isActive: !active,
              system: false,
            ),
          );
        await pump(tester, api);
        api
          ..failNext = TypeError()
          ..failAfterWrite = written;
        await tester.tap(find.byKey(const ValueKey('active-g2j')));
        await tester.pumpAndSettle();
        if (!active) {
          await tester.tap(find.byKey(const ValueKey('confirmDisable')));
          await tester.pumpAndSettle();
        }
        expect(tester.takeException(), isA<TypeError>());
        expect(find.textContaining('xem đã lưu chưa'), findsOneWidget);
        // Không tự coi là thành công: công tắc giữ giá trị cũ, bấm lại được.
        expect(switchOf(tester, 'g2j').value, !active);
        expect(switchOf(tester, 'g2j').onChanged, isNotNull);

        await tester.tap(find.byTooltip('Tải lại'));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('channelsError')), findsNothing);
        expect(switchOf(tester, 'g2j').value, written ? active : !active);
      });
    }
  }

  testWidgets('tắt kênh đã ghi nhưng tải lại lỗi: công tắc theo máy chủ', (
    tester,
  ) async {
    final api = _OfflineAfterToggle()..channelList.add(g2j);
    await pump(tester, api);
    await tester.tap(find.byKey(const ValueKey('active-g2j')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirmDisable')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('channelsError')), findsOneWidget);
    expect(switchOf(tester, 'g2j').value, isFalse);
  });

  testWidgets('lượt bật/tắt cũ xong muộn không mở khoá lượt đang chạy', (
    tester,
  ) async {
    final api = _SlowReload()
      ..channelList.addAll(const [
        g2j,
        Channel(
          code: 'ez',
          name: 'EZ',
          hasExternalCode: true,
          isActive: false,
          system: false,
        ),
      ]);
    await pump(tester, api);
    await tester.tap(find.byKey(const ValueKey('active-g2j')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirmDisable')));
    await tester.pumpAndSettle();
    // Lần tải sau khi tắt còn treo; đổi tên kênh tạo một lần tải mới hơn.
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('channel-g2j')),
        matching: find.byTooltip('Đổi tên'),
      ),
    );
    await tester.pumpAndSettle();
    await fill(tester, name: 'G2J mới');
    api.write = Completer<void>();
    await tester.tap(find.byKey(const ValueKey('active-ez')));
    await tester.pump();

    api.reload.complete();
    await tester.pump();

    expect(switchOf(tester, 'ez').onChanged, isNull);
    api.write!.complete();
    await tester.pumpAndSettle();
  });

  testWidgets('lượt cũ cùng kênh xong muộn không mở khoá lượt đang chạy', (
    tester,
  ) async {
    final api = _SlowReload()..channelList.add(g2j);
    await pump(tester, api);
    await tester.tap(find.byKey(const ValueKey('active-g2j')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirmDisable')));
    await tester.pumpAndSettle();
    // Lần tải sau khi tắt còn treo; đổi tên tạo một lần tải mới hơn.
    await tester.tap(find.byTooltip('Đổi tên'));
    await tester.pumpAndSettle();
    await fill(tester, name: 'G2J mới');
    api.write = Completer<void>();
    await tester.tap(find.byKey(const ValueKey('active-g2j')));
    await tester.pump();

    api.reload.complete();
    await tester.pump();

    expect(switchOf(tester, 'g2j').onChanged, isNull);
    api.write!.complete();
    await tester.pumpAndSettle();
    expect(switchOf(tester, 'g2j').onChanged, isNotNull);
  });
}
