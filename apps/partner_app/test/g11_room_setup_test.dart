import 'dart:async';
import 'dart:convert';

import 'package:flutter/rendering.dart';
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

const _vipType = {
  'roomTypeId': 't2',
  'code': 'DELUXE',
  'name': 'Phòng hạng sang',
  'rate': null,
};
const _vipLabel = 'Phòng hạng sang (DELUXE)';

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

Future<void> _pickType(WidgetTester tester, String label) async {
  await tester.ensureVisible(find.byKey(const ValueKey('roomType')));
  await tester.tap(find.byKey(const ValueKey('roomType')));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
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
    expect(find.text('Phòng 102'), findsOneWidget);
    expect(_canSubmit(tester), isFalse);
    await _tap(tester, 'roomActive');
    expect(find.textContaining('Lưu là ngừng phòng'), findsOneWidget);
    await tester.tap(find.text('Huỷ'));
    await tester.pumpAndSettle();
    expect(server.posts, isEmpty);

    await _tap(tester, 'room-${r102.id}');
    await _tap(tester, 'roomActive');
    await _tap(tester, 'setupSubmit');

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
    await _tap(tester, 'roomActive');
    expect(find.textContaining('Lưu là bật lại'), findsOneWidget);
    await _tap(tester, 'setupSubmit');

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
      await _tap(tester, 'roomActive');
      await _tap(tester, 'setupSubmit');

      expect(find.text(message), findsOneWidget);
      expect(find.text('Phòng 102'), findsOneWidget);
    });
  }

  testWidgets('đang ngừng phòng thì khoá nút; hết giờ thì tải lại và báo', (
    tester,
  ) async {
    final server = _Server()..post = () => Completer<http.Response>().future;
    await _open(tester, server);
    await _tap(tester, 'room-${r102.id}');
    await _tap(tester, 'roomActive');
    await tester.tap(find.byKey(const ValueKey('setupSubmit')));
    await tester.pump();

    expect(_canSubmit(tester), isFalse);
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Phòng 102'), findsOneWidget);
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

  testWidgets('rộng 320 chữ to gấp đôi: hộp thoại sửa phòng không tràn', (
    tester,
  ) async {
    final server = _Server()
      ..types.add(_vipType)
      ..post = () async => _json({
        'statusCode': 409,
        'message':
            'Phòng đã có lượt ở nên không đổi hạng được (giữ đúng số liệu cũ '
            'và tồn phòng); có thể ngừng phòng này và thêm phòng mới ở hạng kia',
        'errorCode': 'room_has_stays',
      }, 409);
    await _open(tester, server, size: const Size(320, 568), textScale: 2);
    await tester.ensureVisible(find.byKey(ValueKey('room-${r102.id}')));
    await tester.pumpAndSettle();
    await _tap(tester, 'room-${r102.id}');
    await _pickType(tester, _vipLabel);
    await tester.ensureVisible(find.byKey(const ValueKey('roomActive')));
    await tester.tap(find.byKey(const ValueKey('roomActive')));
    await tester.pumpAndSettle();
    await _tap(tester, 'setupSubmit');

    expect(find.byKey(const ValueKey('setupError')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('sửa mã: viết hoa, chỉ gửi code; mã sai thì chưa lưu được', (
    tester,
  ) async {
    final server = _Server();
    final (desk, _) = await _open(tester, server);
    server.post = () async {
      desk.roomList[1] = Room(id: r102.id, code: 'A-02', type: r102.type);
      return _json({});
    };
    await _tap(tester, 'room-${r102.id}');
    await _type(tester, 'setupCode', 'a-');
    expect(_canSubmit(tester), isFalse);
    await _type(tester, 'setupCode', '102');
    expect(_canSubmit(tester), isFalse);
    await _type(tester, 'setupCode', 'a-02');
    await _tap(tester, 'setupSubmit');

    expect(server.posts.single.$1, '/hotel/rooms/${r102.id}');
    expect(server.posts.single.$2, {'code': 'A-02'});
    expect(find.text('Đã lưu phòng A-02'), findsOneWidget);
    expect(find.widgetWithText(ActionChip, 'A-02'), findsOneWidget);
  });

  testWidgets('đổi hạng: chỉ gửi roomTypeId', (tester) async {
    final server = _Server()
      ..types.add(_vipType)
      ..post = () async => _json({});
    await _open(tester, server);
    await _tap(tester, 'room-${r102.id}');
    await _pickType(tester, _vipLabel);
    expect(find.textContaining('chưa từng có lượt ở'), findsOneWidget);
    await _tap(tester, 'setupSubmit');

    expect(server.posts.single.$2, {'roomTypeId': 't2'});
    expect(find.text('Đã lưu phòng 102'), findsOneWidget);
  });

  for (final (code, message) in [
    ('room_code_taken', 'Mã phòng đã có (kể cả phòng đang ngừng)'),
    ('room_has_stays', 'Phòng đã có lượt ở nên không đổi hạng được'),
    ('room_locked', 'Phòng đang khoá bán app, hãy mở khoá trước khi đổi hạng'),
  ]) {
    testWidgets('sửa phòng bị $code: báo trong hộp thoại, giữ chữ', (
      tester,
    ) async {
      final server = _Server()
        ..post = () async => _json({
          'statusCode': 409,
          'message': message,
          'errorCode': code,
        }, 409);
      await _open(tester, server);
      await _tap(tester, 'room-${r102.id}');
      await _type(tester, 'setupCode', '105');
      await _tap(tester, 'setupSubmit');

      expect(find.text(message), findsOneWidget);
      expect(find.widgetWithText(TextField, '105'), findsOneWidget);
      await _type(tester, 'setupCode', '106');
      expect(find.byKey(const ValueKey('setupError')), findsNothing);
      expect(_canSubmit(tester), isTrue);
    });
  }

  testWidgets('room_changed: đóng hộp thoại, tải lại rồi báo', (tester) async {
    final server = _Server()
      ..post = () async => _json({
        'statusCode': 409,
        'message': 'Phòng vừa được người khác sửa, hãy thử lại',
        'errorCode': 'room_changed',
      }, 409);
    await _open(tester, server);
    await _tap(tester, 'room-${r102.id}');
    await _type(tester, 'setupCode', '105');
    await _tap(tester, 'setupSubmit');

    expect(find.byKey(const ValueKey('setupCode')), findsNothing);
    expect(find.text('Chưa lưu'), findsOneWidget);
    expect(
      find.text('Phòng vừa được người khác sửa, hãy thử lại'),
      findsOneWidget,
    );
  });

  testWidgets('đổi mã gặp 504 mà máy chủ đã lưu: báo đã đổi', (tester) async {
    final server = _Server();
    final (desk, _) = await _open(tester, server);
    server.post = () async {
      desk.roomList[1] = Room(id: r102.id, code: '105', type: r102.type);
      return http.Response('<html>', 504);
    };
    await _tap(tester, 'room-${r102.id}');
    await _type(tester, 'setupCode', '105');
    await _tap(tester, 'setupSubmit');

    expect(find.textContaining('phòng 105 đã đổi'), findsOneWidget);
  });

  testWidgets('mô tả và tiện ích: chỉ gửi trường đã đổi', (tester) async {
    final server = _Server()
      ..types[0] = {
        ..._standardType,
        'description': 'Phòng gọn',
        'amenities': ['TV'],
      };
    await _open(tester, server);
    expect(find.text('Phòng gọn'), findsOneWidget);
    expect(find.text('Tiện ích: TV'), findsOneWidget);
    server.post = () async {
      server.types[0] = {
        ...server.types[0],
        'amenities': ['TV', 'Wi-Fi', 'Ghế dài'],
      };
      return _json({});
    };

    await _tap(tester, 'info-t1');
    expect(_canSubmit(tester), isFalse);
    await tester.ensureVisible(find.text('Wi-Fi'));
    await tester.tap(find.text('Wi-Fi'));
    await tester.pump();
    // Mục gõ chưa bấm thêm vẫn được lưu.
    await _type(tester, 'typeAmenity', ' Ghế dài ');
    await _tap(tester, 'setupSubmit');

    expect(server.method, 'PATCH');
    expect(server.posts.single.$1, '/hotel/room-types/t1');
    expect(server.posts.single.$2, {
      'amenities': ['TV', 'Wi-Fi', 'Ghế dài'],
      'expected': {
        'description': 'Phòng gọn',
        'amenities': ['TV'],
      },
    });
    expect(find.text('Tiện ích: TV, Wi-Fi, Ghế dài'), findsOneWidget);
  });

  testWidgets('mô tả và tiện ích: máy chủ từ chối thì giữ chữ, không tràn', (
    tester,
  ) async {
    final server = _Server();
    server.post = () async => _json({'message': 'Mô tả quá dài'}, 400);
    await _open(tester, server, size: const Size(320, 560), textScale: 2);

    await tester.ensureVisible(find.byKey(const ValueKey('info-t1')));
    await _tap(tester, 'info-t1');
    await _type(tester, 'typeDescription', 'Yên tĩnh');
    await _tap(tester, 'setupSubmit');

    expect(server.posts.single.$2, {
      'description': 'Yên tĩnh',
      'expected': {'description': '', 'amenities': <String>[]},
    });
    expect(find.text('Mô tả quá dài'), findsOneWidget);
    expect(find.text('Yên tĩnh'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('mô tả và tiện ích: giới hạn theo điểm mã như máy chủ', (
    tester,
  ) async {
    await _open(tester, _Server());
    await _tap(tester, 'info-t1');
    for (final (key, max) in [('typeDescription', 500), ('typeAmenity', 40)]) {
      // Cờ là 1 ký tự hiển thị, 2 điểm mã.
      await _type(tester, key, '🇻🇳' * (max ~/ 2 + 1));
      final field = tester.widget<TextField>(find.byKey(ValueKey(key)));
      expect(field.controller!.text, '🇻🇳' * (max ~/ 2));
      expect(find.text('$max/$max'), findsOneWidget);
    }
  });

  testWidgets('mô tả và tiện ích: người khác vừa sửa thì tải lại và báo', (
    tester,
  ) async {
    final server = _Server();
    server.post = () async {
      server.types[0] = {..._standardType, 'description': 'Của người khác'};
      return _json({
        'message': 'Vừa được sửa từ nơi khác',
        'errorCode': 'room_type_info_changed',
      }, 409);
    };
    await _open(tester, server);

    await _tap(tester, 'info-t1');
    await _type(tester, 'typeDescription', 'Của tôi');
    await _tap(tester, 'setupSubmit');

    expect(find.byKey(const ValueKey('typeDescription')), findsNothing);
    expect(find.text('Chưa lưu'), findsOneWidget);
    expect(find.text('Vừa được sửa từ nơi khác'), findsOneWidget);
    expect(find.text('Của người khác'), findsOneWidget);
  });

  testWidgets('tiện ích đang gõ khi đã đủ 20 mục: báo, không lưu', (
    tester,
  ) async {
    final server = _Server()
      ..types[0] = {
        ..._standardType,
        'amenities': [for (var i = 0; i < 19; i++) 'muc $i'],
      };
    await _open(tester, server);
    await _tap(tester, 'info-t1');
    await _type(tester, 'typeAmenity', 'Ghế dài');
    // Bấm gợi ý làm đủ 20 khi còn chữ đang gõ.
    await tester.ensureVisible(find.widgetWithText(ActionChip, 'Wi-Fi'));
    await tester.tap(find.widgetWithText(ActionChip, 'Wi-Fi'));
    await tester.pump();

    expect(find.textContaining('mục đang gõ chưa được thêm'), findsOneWidget);
    expect(_canSubmit(tester), isFalse);

    await tester.ensureVisible(find.byKey(const ValueKey('typeAmenity')));
    await _type(tester, 'typeAmenity', '');
    expect(find.textContaining('mục đang gõ chưa được thêm'), findsNothing);
    expect(_canSubmit(tester), isTrue);
    expect(server.posts, isEmpty);
  });

  for (final (size, keyboard) in const [
    (Size(360, 780), 300.0),
    (Size(780, 360), 200.0),
    (Size(1280, 800), 0.0),
  ]) {
    testWidgets(
      '${size.width.toInt()}x${size.height.toInt()} chữ 1,5: hộp mô tả '
      '20 tiện ích dài, có bàn phím',
      (tester) async {
        final amenities = [
          for (var i = 10; i < 30; i++)
            'Tiện ích số $i rất dài '.padRight(40, 'm'),
        ];
        final server = _Server()
          ..types[0] = {
            ..._standardType,
            'description': 'Mô tả dài. ' * 45,
            'amenities': amenities,
          };
        await _open(tester, server, size: size, textScale: 1.5);
        expect(tester.takeException(), isNull);
        await tester.ensureVisible(find.byKey(const ValueKey('info-t1')));
        await tester.pumpAndSettle();
        await _tap(tester, 'info-t1');
        expect(tester.takeException(), isNull);

        // Nhãn dài phải đọc được hết, không bị cắt một dòng.
        final label = find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text(amenities.last),
        );
        final paragraph = tester.renderObject<RenderParagraph>(
          find.descendant(of: label, matching: find.byType(RichText)),
        );
        expect(paragraph.didExceedMaxLines, isFalse);
        // Đủ rộng để đọc (không bị nút bỏ ép còn một cột hẹp), và cao hơn một dòng
        // khi không vừa.
        expect(paragraph.size.width, greaterThan(150));
        if (paragraph.getMaxIntrinsicWidth(double.infinity) >
            paragraph.size.width) {
          expect(paragraph.size.height, greaterThan(40));
        }
        expect(find.byTooltip('Bỏ ${amenities.last}'), findsOneWidget);

        tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
        await tester.pumpAndSettle();
        for (final key in ['typeDescription', 'typeAmenity']) {
          await tester.ensureVisible(find.byKey(ValueKey(key)));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }
        // Đủ 20 nên ô thêm tiện ích khoá; sửa mô tả rồi lưu.
        await tester.ensureVisible(
          find.byKey(const ValueKey('typeDescription')),
        );
        await _type(tester, 'typeDescription', 'Mới ' * 100);
        expect(
          find.byKey(const ValueKey('setupSubmit')).hitTestable(),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }
}
