import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:partner_app/data/api_client.dart';
import 'package:partner_app/data/session.dart';

import 'fake_api.dart';

final now = DateTime.utc(2026, 12, 12, 8);

String saved({int hours = 1}) => jsonEncode({
  'token': 'T',
  'expiresAt': now.add(Duration(hours: hours)).toIso8601String(),
});

/// Máy chủ giả: chỉ các đường dẫn đăng nhập.
class Server {
  bool temporary = false;
  bool offline = false;
  bool revoked = false;
  final paths = <String>[];

  late final client = ApiClient(
    Uri.parse('https://api.example/'),
    client: MockClient((request) async {
      paths.add(request.url.path);
      if (offline) throw http.ClientException('x');
      final staff = {'displayName': 'Lan', 'mustChangePassword': temporary};
      http.Response reply(Object body, [int status = 200]) =>
          http.Response.bytes(utf8.encode(jsonEncode(body)), status);
      final path = request.url.path;
      if (path == '/auth/login') {
        final body = jsonDecode(request.body) as Map<String, Object?>;
        if (body['password'] != 'dung') {
          return reply({'message': 'Sai thông tin đăng nhập'}, 401);
        }
        return reply({
          'token': 'T',
          'expiresAt': now.add(const Duration(hours: 12)).toIso8601String(),
          'staff': staff,
        });
      }
      if (revoked) return reply({'message': 'x'}, 401);
      if (path == '/auth/me') return reply(staff);
      return http.Response('', 204);
    }),
  );
}

void main() {
  late Server server;
  late MemoryStorage storage;

  AuthController auth([String? session]) {
    storage = MemoryStorage(session);
    return AuthController(
      api: server.client,
      storage: storage,
      clock: () => now,
    );
  }

  Future<void> login(AuthController auth, [String password = 'dung']) =>
      auth.login(hotelCode: ' MAU ', staffCode: 'LAN', password: password);

  setUp(() => server = Server());

  test('đăng nhập: lưu token, không lưu mật khẩu', () async {
    final controller = auth();
    await login(controller);

    expect(controller.status, AuthStatus.signedIn);
    expect(controller.staff!.displayName, 'Lan');
    expect(storage.value, contains('"token":"T"'));
    expect(storage.value, isNot(contains('dung')));
  });

  test('sai mật khẩu: báo lỗi, không lưu gì', () async {
    final controller = auth();

    await expectLater(login(controller, 'sai'), throwsA(isA<ApiException>()));
    expect(storage.value, isNull);
  });

  test('mật khẩu tạm phải đổi rồi mới vào', () async {
    server.temporary = true;
    final controller = auth();
    await login(controller);
    expect(controller.status, AuthStatus.passwordChange);

    await controller.changePassword(current: 'dung', next: 'matkhaumoi');
    expect(controller.status, AuthStatus.signedIn);
  });

  test('mở lại app: phiên còn hạn thì vào thẳng', () async {
    final controller = auth(saved());
    await controller.restore();

    expect(controller.status, AuthStatus.signedIn);
    expect(server.client.token, 'T');
  });

  test('phiên hết hạn trên máy: xoá, không gọi máy chủ', () async {
    final controller = auth(saved(hours: -1));
    await controller.restore();

    expect(controller.status, AuthStatus.signedOut);
    expect(controller.notice, sessionExpiredNotice);
    expect(storage.value, isNull);
    expect(server.paths, isEmpty);
  });

  test('máy chủ từ chối token: về đăng nhập và xoá phiên', () async {
    server.revoked = true;
    final controller = auth(saved());
    await controller.restore();

    expect(controller.status, AuthStatus.signedOut);
    expect(controller.notice, sessionExpiredNotice);
    expect(storage.value, isNull);
  });

  test('mất mạng lúc mở app: giữ phiên để thử lại', () async {
    server.offline = true;
    final controller = auth(saved());
    await controller.restore();
    expect(controller.status, AuthStatus.unreachable);
    expect(storage.value, isNotNull);

    server.offline = false;
    await controller.restore();
    expect(controller.status, AuthStatus.signedIn);
  });

  test('phiên lưu bị hỏng thì đăng nhập lại', () async {
    final controller = auth('rác');
    await controller.restore();

    expect(controller.status, AuthStatus.signedOut);
  });

  test('đăng xuất được cả khi mất mạng', () async {
    final controller = auth();
    await login(controller);
    server.offline = true;

    await controller.logout();

    expect(server.paths.last, '/auth/logout');
    expect(controller.status, AuthStatus.signedOut);
    expect(server.client.token, isNull);
    expect(storage.value, isNull);
  });
}
