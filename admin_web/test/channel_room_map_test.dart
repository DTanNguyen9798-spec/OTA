import 'dart:convert';

import 'package:admin_web/data/admin_api.dart';
import 'package:admin_web/data/api_client.dart';
import 'package:admin_web/ui/channel_room_map_screen.dart';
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

Future<FakeAdminApi> pump(WidgetTester tester) async {
  final api = FakeAdminApi()
    ..channelList.addAll(const [
      Channel(
        code: 'g2j',
        name: 'G2J',
        hasExternalCode: true,
        isActive: true,
        system: false,
      ),
      Channel(
        code: 'walk_in',
        name: 'Tại quầy',
        hasExternalCode: false,
        isActive: true,
        system: true,
      ),
    ])
    ..roomMaps['KSA'] = HotelChannelRoomMap(
      hotelCode: 'KSA',
      hotelName: 'Khách sạn A',
      roomTypes: const [
        (code: 'STD', name: 'Thường'),
        (code: 'VIP', name: 'Víp'),
      ],
      maps: [],
    );
  await tester.pumpWidget(MaterialApp(home: ChannelRoomMapScreen(api: api)));
  await tester.enterText(key('mapHotelCode'), 'ksa');
  await tap(tester, key('loadMap'));
  return api;
}

Future<void> add(WidgetTester tester, String name, String roomType) async {
  await tap(tester, key('addMap'));
  await tap(tester, key('mapChannel'));
  expect(find.text('Tại quầy'), findsNothing);
  await tap(tester, find.text('G2J').last);
  await tester.enterText(key('mapExternalName'), name);
  await tap(tester, key('mapRoomType'));
  await tap(tester, find.text(roomType).last);
  await tap(tester, key('saveMap'));
}

void main() {
  testWidgets('khai, đổi hạng phòng rồi xoá', (tester) async {
    final api = await pump(tester);
    expect(find.text('Chưa khai tên hạng phòng nào.'), findsOneWidget);

    await add(tester, ' Deluxe ', 'Thường (STD)');
    expect(api.calls, contains('create map KSA g2j Deluxe STD'));
    expect(find.text('Deluxe › Thường (STD)'), findsOneWidget);

    // Lưu mà không đổi gì: không gửi, khỏi đè phần người khác vừa sửa.
    await tap(tester, key('editMap-m1'));
    await tap(tester, key('saveMap'));
    expect(key('saveMap'), findsNothing);
    expect(api.calls.where((c) => c.startsWith('update map')), isEmpty);

    await tap(tester, key('editMap-m1'));
    await tap(tester, key('mapRoomType'));
    await tap(tester, find.text('Víp (VIP)').last);
    await tap(tester, key('saveMap'));
    expect(api.calls, contains('update map KSA m1 VIP'));
    expect(find.text('Deluxe › Víp (VIP)'), findsOneWidget);

    await tap(tester, key('deleteMap-m1'));
    await tap(tester, key('confirmDeleteMap'));
    expect(api.calls, contains('delete map KSA m1'));
    expect(find.text('Chưa khai tên hạng phòng nào.'), findsOneWidget);
  });

  testWidgets('tên đã khai: giữ hộp thoại và báo lỗi của máy chủ', (
    tester,
  ) async {
    await pump(tester);
    await add(tester, 'Deluxe', 'Thường (STD)');
    await add(tester, 'deluxe', 'Víp (VIP)');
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
    // Lỗi chỉ ném ở lần ghi: các lần đọc trước đó đã xong.
    await add(tester, 'Deluxe', 'Thường (STD)');
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.textContaining('Không rõ thay đổi'), findsOneWidget);
    expect(find.text('Deluxe › Thường (STD)'), findsOneWidget);
  });

  test('gọi đúng đường dẫn và body, đọc phản hồi', () async {
    final sent = <http.Request>[];
    const row = {
      'id': 'm1',
      'channelCode': 'g2j',
      'channelName': 'G2J',
      'externalName': 'Deluxe',
      'roomTypeCode': 'STD',
      'roomTypeName': 'Thường',
    };
    final api = HttpAdminApi(
      ApiClient(
        Uri.parse('https://api.test/api/'),
        client: MockClient((request) async {
          sent.add(request);
          return http.Response.bytes(
            utf8.encode(
              jsonEncode(
                request.method == 'GET'
                    ? {
                        'hotelCode': 'KSA',
                        'hotelName': 'A',
                        'roomTypes': [
                          {'code': 'STD', 'name': 'Thường'},
                        ],
                        'maps': [row],
                      }
                    : row,
              ),
            ),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }),
      ),
    );
    final data = await api.channelRoomMap('KSA');
    expect(data.roomTypes.single.name, 'Thường');
    expect(data.maps.single.externalName, 'Deluxe');
    await api.createChannelRoomMap(
      'KSA',
      channelCode: 'g2j',
      externalName: 'Deluxe',
      roomTypeCode: 'STD',
    );
    await api.updateChannelRoomMap('KSA', 'm1', roomTypeCode: 'VIP');
    await api.deleteChannelRoomMap('KSA', 'm1');
    const base = '/api/platform/hotels/KSA/channel-room-map';
    expect(sent.map((r) => '${r.method} ${r.url.path}'), [
      'GET $base',
      'POST $base',
      'PATCH $base/m1',
      'DELETE $base/m1',
    ]);
    expect(jsonDecode(sent[1].body), {
      'channelCode': 'g2j',
      'externalName': 'Deluxe',
      'roomTypeCode': 'STD',
    });
    expect(jsonDecode(sent[2].body), {'roomTypeCode': 'VIP'});
  });
}
