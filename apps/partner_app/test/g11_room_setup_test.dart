import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:partner_app/data/api_client.dart';
import 'package:partner_app/data/front_desk_store.dart';
import 'package:partner_app/data/models.dart';
import 'package:partner_app/data/room_setup_api.dart';
import 'package:partner_app/data/session.dart';
import 'package:partner_app/ui/room_setup_screen.dart';
import 'package:partner_app/ui/theme.dart';

import 'fake_api.dart';

http.Response _json(Object body, [int status = 200]) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

const _standardType = {
  'roomTypeId': 't1',
  'code': 'STANDARD',
  'name': 'Phòng thường',
  'rate': null,
};

/// Máy chủ giả: ghi lại lệnh gửi, trả kết quả theo [post].
class _Server {
  final types = <Map<String, Object?>>[_standardType];
  final posts = <(String, Map<String, Object?>)>[];
  Future<http.Response> Function() post = () async => _json({}, 201);
  String? method;

  late final api = HttpRoomSetupApi(
    ApiClient(
      Uri.parse('https://api.example/'),
      timeout: const Duration(seconds: 2),
      client: MockClient((request) async {
        if (request.method == 'GET') {
          expect(request.url.path, '/hotel/room-rates');
          return _json(types);
        }
        method = request.method;
        posts.add((
          request.url.path,
          jsonDecode(request.body) as Map<String, Object?>,
        ));
        return post();
      }),
    ),
  );
}

Future<(FakeApi, FrontDeskStore)> _open(
  WidgetTester tester,
  _Server server, {
  Size size = const Size(400, 800),
  double textScale = 1,
}) async {
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final desk = FakeApi();
  final store = FrontDeskStore(desk, clock: () => DateTime.utc(2026, 12, 24));
  addTearDown(store.dispose);
  await store.refresh();
  await tester.pumpWidget(
    MaterialApp(
      theme: buildTheme(Brightness.light),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: RoomSetupScreen(api: server.api, desk: store),
    ),
  );
  await tester.pumpAndSettle();
  return (desk, store);
}

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.tap(find.byKey(ValueKey(key)));
  await tester.pumpAndSettle();
}

Future<void> _type(WidgetTester tester, String key, String text) async {
  await tester.enterText(find.byKey(ValueKey(key)), text);
  await tester.pump();
}

bool _canSubmit(WidgetTester tester) =>
    tester
        .widget<FilledButton>(find.byKey(const ValueKey('setupSubmit')))
        .onPressed !=
    null;

void main() {
  test('chỉ chủ và quản lý được thêm phòng', () {
    for (final (role, allowed) in [
      ('owner', true),
      ('manager', true),
      ('receptionist', false),
      ('accountant', false),
    ]) {
      final staff = Staff(
        displayName: 'A',
        mustChangePassword: false,
        role: role,
      );
      expect(staff.canManageRooms, allowed, reason: role);
    }
  });

  testWidgets('thêm hạng: viết hoa mã, gửi đúng trường rồi hiện hạng mới', (
    tester,
  ) async {
    final server = _Server();
    server.post = () async {
      server.types.add({'roomTypeId': 't2', 'code': 'VIP_1', 'name': 'Víp'});
      return _json({}, 201);
    };
    await _open(tester, server);
    await _tap(tester, 'addRoomType');

    await _type(tester, 'setupCode', '1vip');
    await _type(tester, 'setupName', 'Víp');
    expect(_canSubmit(tester), isFalse);

    await _type(tester, 'setupCode', 'vip_1');
    await _type(tester, 'setupName', '  Víp  ');
    await _tap(tester, 'setupSubmit');

    expect(server.posts.single.$1, '/hotel/room-types');
    expect(server.posts.single.$2, {'code': 'VIP_1', 'name': 'Víp'});
    expect(find.text('Víp (VIP_1)'), findsOneWidget);
    expect(find.text('Đã thêm hạng VIP_1'), findsOneWidget);
  });

  testWidgets('thêm phòng: tải lại sơ đồ phòng', (tester) async {
    final server = _Server();
    final (desk, store) = await _open(tester, server);
    server.post = () async {
      desk.roomList.add(const Room(id: 'r303', code: 'A-03', type: standard));
      return _json({}, 201);
    };
    await _tap(tester, 'addRoom-t1');
    await _type(tester, 'setupCode', 'a-');
    expect(_canSubmit(tester), isFalse);
    await _type(tester, 'setupCode', 'a-03');
    await _tap(tester, 'setupSubmit');

    expect(server.posts.single.$1, '/hotel/rooms');
    expect(server.posts.single.$2, {'roomTypeId': 't1', 'code': 'A-03'});
    expect(store.rooms.map((r) => r.code), contains('A-03'));
    expect(find.widgetWithText(ActionChip, 'A-03'), findsOneWidget);
  });

  testWidgets('trùng mã: báo trong hộp thoại, giữ chữ để sửa', (tester) async {
    final server = _Server()
      ..post = () async => _json({
        'statusCode': 409,
        'message': 'Mã phòng đã có (kể cả phòng đang ngừng)',
        'errorCode': 'room_code_taken',
      }, 409);
    await _open(tester, server);
    await _tap(tester, 'addRoom-t1');
    await _type(tester, 'setupCode', '101');
    await _tap(tester, 'setupSubmit');

    expect(
      find.text('Mã phòng đã có (kể cả phòng đang ngừng)'),
      findsOneWidget,
    );
    expect(find.widgetWithText(TextField, '101'), findsOneWidget);
    await _type(tester, 'setupCode', '102');
    expect(find.byKey(const ValueKey('setupError')), findsNothing);
    expect(_canSubmit(tester), isTrue);
  });

  testWidgets('đang gửi: không gửi lần hai, không đóng được; hết giờ thì báo '
      'chưa rõ', (tester) async {
    final server = _Server()..post = () => Completer<http.Response>().future;
    await _open(tester, server);
    await _tap(tester, 'addRoom-t1');
    await _type(tester, 'setupCode', '909');
    await tester.tap(find.byKey(const ValueKey('setupSubmit')));
    await tester.pump();

    expect(_canSubmit(tester), isFalse);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byKey(const ValueKey('setupCode')), findsOneWidget);
    expect(server.posts, hasLength(1));

    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('setupCode')), findsNothing);
    expect(find.text('Chưa biết đã thêm hay chưa'), findsOneWidget);
    expect(find.textContaining('chưa thấy phòng 909'), findsOneWidget);
  });

  testWidgets('proxy 504 mà máy chủ đã thêm: báo đã có sau khi tải lại', (
    tester,
  ) async {
    final server = _Server();
    final (desk, _) = await _open(tester, server);
    server.post = () async {
      desk.roomList.add(const Room(id: 'r909', code: '909', type: standard));
      return http.Response('<html>', 504);
    };
    await _tap(tester, 'addRoom-t1');
    await _type(tester, 'setupCode', '909');
    await _tap(tester, 'setupSubmit');

    expect(find.textContaining('đã có phòng 909'), findsOneWidget);
  });

  testWidgets('sửa tên hạng: PATCH đúng hạng, tên chưa đổi thì chưa lưu được', (
    tester,
  ) async {
    final server = _Server();
    server.post = () async {
      server.types[0] = {..._standardType, 'name': 'Phòng tiêu chuẩn'};
      return _json({});
    };
    await _open(tester, server);
    await _tap(tester, 'rename-t1');
    expect(find.byKey(const ValueKey('setupCode')), findsNothing);
    expect(_canSubmit(tester), isFalse);
    await _type(tester, 'setupName', '   ');
    expect(_canSubmit(tester), isFalse);

    await _type(tester, 'setupName', '  Phòng tiêu chuẩn ');
    await _tap(tester, 'setupSubmit');

    expect(server.method, 'PATCH');
    expect(server.posts.single.$1, '/hotel/room-types/t1');
    expect(server.posts.single.$2, {'name': 'Phòng tiêu chuẩn'});
    expect(find.text('Phòng tiêu chuẩn (STANDARD)'), findsOneWidget);
    expect(find.text('Đã đổi tên hạng'), findsOneWidget);
  });

  testWidgets('sửa tên gặp 504: tải lại rồi báo chưa thấy tên mới', (
    tester,
  ) async {
    final server = _Server()..post = () async => http.Response('<html>', 504);
    await _open(tester, server);
    await _tap(tester, 'rename-t1');
    await _type(tester, 'setupName', 'Khác');
    await _tap(tester, 'setupSubmit');

    expect(find.text('Chưa biết đã lưu hay chưa'), findsOneWidget);
    expect(find.textContaining('chưa thấy tên mới'), findsOneWidget);
  });

  testWidgets('ngừng phòng: hỏi trước, huỷ thì không gửi; phòng ngừng có '
      'biểu tượng và chữ', (tester) async {
    final server = _Server();
    final (desk, _) = await _open(tester, server);
    server.post = () async {
      desk.roomList[1] = Room(
        id: r102.id,
        code: r102.code,
        type: r102.type,
        active: false,
      );
      return _json({});
    };
    await _tap(tester, 'room-${r102.id}');
    expect(find.text('Ngừng phòng 102?'), findsOneWidget);
    await tester.tap(find.text('Huỷ'));
    await tester.pumpAndSettle();
    expect(server.posts, isEmpty);

    await _tap(tester, 'room-${r102.id}');
    await _tap(tester, 'toggleRoomSubmit');

    expect(server.method, 'PATCH');
    expect(server.posts.single.$1, '/hotel/rooms/${r102.id}');
    expect(server.posts.single.$2, {'isActive': false});
    expect(find.text('Đã ngừng phòng 102'), findsOneWidget);
    final chip = find.widgetWithText(ActionChip, '102 (ngừng)');
    expect(
      find.descendant(of: chip, matching: find.byIcon(Icons.block)),
      findsOneWidget,
    );
  });

  testWidgets('bật lại phòng: gửi isActive true', (tester) async {
    final server = _Server()..post = () async => _json({});
    final (desk, store) = await _open(tester, server);
    desk.roomList[1] = Room(
      id: r102.id,
      code: r102.code,
      type: r102.type,
      active: false,
    );
    await store.refresh();
    await tester.pumpAndSettle();
    await _tap(tester, 'room-${r102.id}');
    expect(find.text('Bật lại phòng 102?'), findsOneWidget);
    await _tap(tester, 'toggleRoomSubmit');

    expect(server.posts.single.$2, {'isActive': true});
    expect(find.text('Đã bật lại phòng 102'), findsOneWidget);
  });

  for (final (code, message) in [
    (
      'room_in_use',
      'Phòng đang có khách hoặc đã xếp cho đơn, hãy chuyển phòng trước',
    ),
    (
      'room_needed_for_bookings',
      'Còn đơn hoặc chỗ đang giữ cần đến phòng này, hãy xử lý các đơn đó trước',
    ),
  ]) {
    testWidgets('ngừng phòng bị $code: báo trong hộp thoại', (tester) async {
      final server = _Server()
        ..post = () async => _json({
          'statusCode': 409,
          'message': message,
          'errorCode': code,
        }, 409);
      await _open(tester, server);
      await _tap(tester, 'room-${r102.id}');
      await _tap(tester, 'toggleRoomSubmit');

      expect(find.text(message), findsOneWidget);
      expect(find.text('Ngừng phòng 102?'), findsOneWidget);
    });
  }

  testWidgets('đang ngừng phòng thì khoá nút; hết giờ thì tải lại và báo', (
    tester,
  ) async {
    final server = _Server()..post = () => Completer<http.Response>().future;
    await _open(tester, server);
    await _tap(tester, 'room-${r102.id}');
    await tester.tap(find.byKey(const ValueKey('toggleRoomSubmit')));
    await tester.pump();

    final button = tester.widget<FilledButton>(
      find.byKey(const ValueKey('toggleRoomSubmit')),
    );
    expect(button.onPressed, isNull);
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Ngừng phòng 102?'), findsOneWidget);
    expect(server.posts, hasLength(1));

    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();

    expect(find.text('Chưa biết đã lưu hay chưa'), findsOneWidget);
    expect(find.textContaining('phòng 102 chưa đổi'), findsOneWidget);
  });

  testWidgets('rộng 320 phóng chữ 1,3: màn và hộp thoại không tràn', (
    tester,
  ) async {
    await _open(tester, _Server(), size: const Size(320, 568), textScale: 1.3);
    expect(tester.takeException(), isNull);
    await _tap(tester, 'addRoomType');
    expect(tester.takeException(), isNull);
  });
}
