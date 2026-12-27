import 'dart:convert';

import 'package:admin_web/data/admin_api.dart';
import 'package:admin_web/data/api_client.dart';
import 'package:admin_web/ui/channel_senders_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'fakes.dart';

Future<void> tap(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Finder key(String value) => find.byKey(ValueKey(value));

Future<FakeAdminApi> pump(WidgetTester tester, {String g2jName = 'G2J'}) async {
  final api = FakeAdminApi()
    ..channelList.addAll([
      Channel(
        code: 'g2j',
        name: g2jName,
        hasExternalCode: true,
        isActive: true,
        system: false,
      ),
      const Channel(
        code: 'walk_in',
        name: 'Tại quầy',
        hasExternalCode: false,
        isActive: true,
        system: true,
      ),
    ]);
  await tester.pumpWidget(MaterialApp(home: ChannelSendersScreen(api: api)));
  await tester.pumpAndSettle();
  return api;
}

Future<void> add(WidgetTester tester, String address) async {
  await tap(tester, key('addSender'));
  await tap(tester, key('senderChannel'));
  expect(find.text('Tại quầy'), findsNothing);
  await tap(tester, find.text('G2J').last);
  await tester.enterText(key('senderAddress'), address);
  await tester.enterText(key('senderDomain'), 'Kenh.example');
  await tap(tester, key('saveSender'));
}

void main() {
  testWidgets('khai, đổi tên miền rồi tắt', (tester) async {
    final api = await pump(tester);
    expect(find.text('Chưa khai địa chỉ nào.'), findsOneWidget);
    expect(find.textContaining('chưa dùng để lọc thư'), findsOneWidget);

    await add(tester, ' Booking@kenh.example ');
    expect(
      api.calls,
      contains('create sender g2j booking@kenh.example kenh.example'),
    );
    expect(find.text('booking@kenh.example'), findsOneWidget);
    expect(find.text('G2J · DKIM kenh.example'), findsOneWidget);

    // Lưu mà không đổi gì: không gửi, khỏi đè phần người khác vừa sửa.
    await tap(tester, key('editSender-s1'));
    await tap(tester, key('saveSender'));
    expect(key('saveSender'), findsNothing);
    expect(api.calls.where((c) => c.startsWith('update sender')), isEmpty);

    await tap(tester, key('editSender-s1'));
    await tester.enterText(key('senderDomain'), 'mail.kenh.example');
    await tap(tester, key('saveSender'));
    expect(api.calls, contains('update sender s1 mail.kenh.example -'));

    await tap(tester, key('senderActive-s1'));
    expect(api.calls, contains('update sender s1 - false'));
    expect(
      find.text('G2J · DKIM mail.kenh.example · đang tắt'),
      findsOneWidget,
    );
  });

  testWidgets('điện thoại dọc, tên kênh dài: ô chọn kênh không tràn', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pump(
      tester,
      g2jName: 'Kênh có tên rất dài để thử ô chọn trên điện thoại dọc',
    );
    await tap(tester, key('addSender'));
    expect(key('senderChannel'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('thiếu kênh, địa chỉ, tên miền: báo lỗi, không gửi', (
    tester,
  ) async {
    final api = await pump(tester);
    await tap(tester, key('addSender'));
    await tap(tester, key('saveSender'));
    expect(find.text('Chọn kênh.'), findsOneWidget);
    await tap(tester, key('senderChannel'));
    await tap(tester, find.text('G2J').last);
    await tap(tester, key('saveSender'));
    expect(find.text('Nhập địa chỉ email người gửi.'), findsOneWidget);
    await tester.enterText(key('senderAddress'), 'a@kenh.example');
    await tap(tester, key('saveSender'));
    expect(find.text('Nhập tên miền DKIM.'), findsOneWidget);
    expect(api.calls.where((c) => c.startsWith('create')), isEmpty);
  });

  testWidgets('địa chỉ đã khai: giữ hộp thoại và báo lỗi của máy chủ', (
    tester,
  ) async {
    await pump(tester);
    await add(tester, 'booking@kenh.example');
    await add(tester, 'booking@kenh.example');
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.textContaining('đã khai'), findsOneWidget);
  });

  testWidgets('mất mạng khi lưu: đóng hộp thoại, tải lại, báo chưa rõ', (
    tester,
  ) async {
    final api = await pump(tester);
    api
      ..failNext = const ApiException('Mất mạng')
      ..failAfterWrite = true;
    await add(tester, 'booking@kenh.example');
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.textContaining('Không rõ thay đổi'), findsOneWidget);
    expect(find.text('booking@kenh.example'), findsOneWidget);
  });

  testWidgets('bật/tắt bị máy chủ từ chối: báo lỗi, giữ trạng thái cũ', (
    tester,
  ) async {
    final api = await pump(tester);
    await add(tester, 'booking@kenh.example');
    api.failNext = const ApiException('Bị từ chối', statusCode: 404);
    await tap(tester, key('senderActive-s1'));
    expect(find.text('Bị từ chối'), findsOneWidget);
    expect(tester.widget<Switch>(key('senderActive-s1')).value, isTrue);
  });

  testWidgets('dòng cũ của kênh hệ thống: chỉ tắt được, không bật hay sửa', (
    tester,
  ) async {
    final api = await pump(tester);
    api.senderList.add(
      const ChannelSender(
        id: 's1',
        channelCode: 'walk_in',
        channelName: 'Tại quầy',
        address: 'cu@kenh.example',
        dkimDomain: 'kenh.example',
        isActive: true,
      ),
    );
    await tap(tester, find.byTooltip('Tải lại'));
    expect(find.textContaining('chỉ tắt được'), findsOneWidget);
    expect(tester.widget<IconButton>(key('editSender-s1')).onPressed, isNull);

    await tap(tester, key('senderActive-s1'));
    // Tắt là không bật lại được nên hỏi lại.
    expect(api.calls, isNot(contains('update sender s1 - false')));
    await tap(tester, key('confirmDisableSender'));
    expect(api.calls, contains('update sender s1 - false'));
    final toggle = tester.widget<Switch>(key('senderActive-s1'));
    expect(toggle.value, isFalse);
    expect(toggle.onChanged, isNull);
  });

  test('gọi đúng đường dẫn và body, đọc phản hồi', () async {
    final sent = <http.Request>[];
    const row = {
      'id': 's1',
      'channelCode': 'g2j',
      'channelName': 'G2J',
      'address': 'booking@kenh.example',
      'dkimDomain': 'kenh.example',
      'isActive': true,
      'createdAt': '2026-12-23T02:00:00.000Z',
      'updatedAt': '2026-12-23T02:00:00.000Z',
    };
    final api = HttpAdminApi(
      ApiClient(
        Uri.parse('https://api.test/api/'),
        client: MockClient((request) async {
          sent.add(request);
          return http.Response.bytes(
            utf8.encode(jsonEncode(request.method == 'GET' ? [row] : row)),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }),
      ),
    );
    final data = await api.channelSenders();
    expect(data.single.address, 'booking@kenh.example');
    expect(data.single.isActive, isTrue);
    await api.createChannelSender(
      channelCode: 'g2j',
      address: 'booking@kenh.example',
      dkimDomain: 'kenh.example',
    );
    await api.updateChannelSender('s1', isActive: false);
    const base = '/api/platform/channel-senders';
    expect(sent.map((r) => '${r.method} ${r.url.path}'), [
      'GET $base',
      'POST $base',
      'PATCH $base/s1',
    ]);
    expect(jsonDecode(sent[1].body), {
      'channelCode': 'g2j',
      'address': 'booking@kenh.example',
      'dkimDomain': 'kenh.example',
    });
    expect(jsonDecode(sent[2].body), {'isActive': false});
  });
}
