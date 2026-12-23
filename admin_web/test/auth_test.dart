import 'dart:async';
import 'dart:convert';

import 'package:admin_web/data/api_client.dart';
import 'package:admin_web/data/session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'fakes.dart';

final now = DateTime.utc(2026, 12, 15, 8);
const goodToken = 'pa_dung';

/// Máy chủ giả: chỉ `/platform/me` và `/platform/logout`.
class Server {
  bool offline = false;
  bool revoked = false;

  /// Trả 200 nhưng JSON sai dạng.
  bool badShape = false;
  final requests = <String>[];

  late final client = ApiClient(
    Uri.parse('https://api.example/'),
    client: MockClient((request) async {
      requests.add(
        '${request.method} ${request.url.path} '
        '${request.headers['authorization']}',
      );
      if (offline) throw http.ClientException('x');
      http.Response reply(Object body, [int status = 200]) =>
          http.Response.bytes(utf8.encode(jsonEncode(body)), status);
      final ok = request.headers['authorization'] == 'Bearer $goodToken';
      if (!ok || revoked) return reply({'message': 'Unauthorized'}, 401);
      if (request.url.path == '/platform/me') {
        if (badShape) return reply({'code': 1});
        return reply({
          'code': 'QTHT',
          'displayName': 'Quản trị',
          'expiresAt': now.add(const Duration(hours: 12)).toIso8601String(),
        });
      }
      return http.Response('', 204);
    }),
  );
}

String saved(String token, {int hours = 1}) => jsonEncode({
  'token': token,
  'expiresAt': now.add(Duration(hours: hours)).toIso8601String(),
});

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

  setUp(() => server = Server());

  test('đăng nhập bằng token đúng: vào, lưu token và hạn', () async {
    final a = auth();
    await a.login('  $goodToken \n');
    expect(a.status, AuthStatus.signedIn);
    expect(a.admin!.displayName, 'Quản trị');
    expect(server.client.token, goodToken);
    final stored = jsonDecode(storage.value!) as Map<String, Object?>;
    expect(stored['token'], goodToken);
  });

  test('token sai: báo lỗi, không lưu, không giữ token', () async {
    final a = auth();
    await a.restore();
    await expectLater(
      a.login('pa_sai'),
      throwsA(isA<ApiException>().having((e) => e.statusCode, 'status', 401)),
    );
    expect(a.status, AuthStatus.signedOut);
    expect(a.notice, isNull);
    expect(server.client.token, isNull);
    expect(storage.value, isNull);
  });

  test('không có tiền tố pa_ (vd. token nhân viên): chặn, không gửi', () async {
    final a = auth();
    await expectLater(a.login('token-nhan-vien'), throwsA(isA<ApiException>()));
    expect(server.requests, isEmpty);
  });

  test('mở lại trang: phiên lưu còn hạn thì hỏi máy chủ rồi vào', () async {
    final a = auth(saved(goodToken));
    await a.restore();
    expect(a.status, AuthStatus.signedIn);
  });

  test('phiên lưu đã hết hạn: ra màn đăng nhập, không gọi máy chủ', () async {
    final a = auth(saved(goodToken, hours: -1));
    await a.restore();
    expect(a.status, AuthStatus.signedOut);
    expect(a.notice, sessionExpiredNotice);
    expect(server.requests, isEmpty);
    expect(storage.value, isNull);
  });

  test('phiên bị thu hồi trên máy chủ: ra màn đăng nhập, xoá token', () async {
    server.revoked = true;
    final a = auth(saved(goodToken));
    await a.restore();
    expect(a.status, AuthStatus.signedOut);
    expect(a.notice, sessionExpiredNotice);
    expect(storage.value, isNull);
  });

  test('mất mạng lúc mở lại: màn không kết nối, giữ token', () async {
    server.offline = true;
    final a = auth(saved(goodToken));
    await a.restore();
    expect(a.status, AuthStatus.unreachable);
    expect(storage.value, isNotNull);
  });

  test('đăng xuất: gọi thu hồi phiên rồi xoá token', () async {
    final a = auth();
    await a.login(goodToken);
    await a.logout();
    expect(server.requests.last, 'POST /platform/logout Bearer $goodToken');
    expect(a.status, AuthStatus.signedOut);
    expect(server.client.token, isNull);
    expect(storage.value, isNull);
  });

  test('đăng xuất lúc mất mạng vẫn thoát được', () async {
    final a = auth();
    await a.login(goodToken);
    server.offline = true;
    await a.logout();
    expect(a.status, AuthStatus.signedOut);
  });

  test('đang làm việc mà máy chủ trả 401: về màn đăng nhập', () async {
    final a = auth();
    await a.login(goodToken);
    server.revoked = true;
    await expectLater(
      server.client.get('platform/areas'),
      throwsA(isA<ApiException>()),
    );
    expect(a.status, AuthStatus.signedOut);
    expect(a.notice, sessionExpiredNotice);
  });

  test('đăng nhập mà máy chủ trả sai dạng: báo lỗi, không giữ token', () async {
    final a = auth();
    await a.restore();
    server.badShape = true;
    await expectLater(
      a.login(goodToken),
      throwsA(
        isA<ApiException>().having(
          (e) => e.isInvalidResponse,
          'invalid',
          isTrue,
        ),
      ),
    );
    expect(a.status, AuthStatus.signedOut);
    expect(server.client.token, isNull);
    expect(storage.value, isNull);
  });

  test('mở lại mà máy chủ trả sai dạng: giữ phiên, thử lại được', () async {
    server.badShape = true;
    final a = auth(saved(goodToken));
    await a.restore();
    expect(a.status, AuthStatus.unreachable);
    expect(a.notice, contains('Dữ liệu từ máy chủ không đúng'));
    expect(storage.value, isNotNull);

    server.badShape = false;
    await a.restore();
    expect(a.status, AuthStatus.signedIn);
  });

  test('mở lại sai dạng rồi tự đăng xuất được', () async {
    server.badShape = true;
    final a = auth(saved(goodToken));
    await a.restore();
    await a.logout();
    expect(a.status, AuthStatus.signedOut);
    expect(server.client.token, isNull);
    expect(storage.value, isNull);
  });

  test('tab cũ bị 401 không xoá phiên mới do tab khác vừa lưu', () async {
    server = Server();
    final controller = auth(saved(goodToken));
    await controller.restore();
    final other = saved('pa_tab_khac', hours: 12);
    storage.value = other;
    server.revoked = true;

    await expectLater(
      controller.api.get('platform/me'),
      throwsA(isA<ApiException>()),
    );
    await pumpEventQueue();

    expect(controller.status, AuthStatus.signedOut);
    expect(storage.value, other);
  });

  test('đăng xuất về muộn không đá phiên mới đăng nhập', () async {
    final release = Completer<void>();
    var revoked = false;
    final api = ApiClient(
      Uri.parse('https://api.example/'),
      client: MockClient((request) async {
        if (request.url.path == '/platform/logout') {
          await release.future;
          return http.Response('', 204);
        }
        if (revoked &&
            request.headers['authorization'] == 'Bearer $goodToken') {
          return http.Response('', 401);
        }
        return http.Response(
          jsonEncode({
            'code': 'QTHT',
            'displayName': 'QT',
            'expiresAt': now.add(const Duration(hours: 12)).toIso8601String(),
          }),
          200,
        );
      }),
    );
    final storage = MemoryStorage(saved(goodToken));
    final controller = AuthController(
      api: api,
      storage: storage,
      clock: () => now,
    );
    await controller.restore();

    final loggingOut = controller.logout();
    revoked = true;
    await expectLater(api.get('platform/me'), throwsA(isA<ApiException>()));
    await controller.login('pa_moi');
    release.complete();
    await loggingOut;

    expect(controller.status, AuthStatus.signedIn);
    expect(api.token, 'pa_moi');
    expect(storage.value, contains('pa_moi'));
  });

  test('thử lại khi tab khác đã xoá phiên: bỏ luôn token', () async {
    server = Server()..offline = true;
    final a = auth(saved(goodToken));
    await a.restore();
    storage.value = null;

    await a.restore();

    expect(a.status, AuthStatus.signedOut);
    expect(a.api.token, isNull);
  });

  test(
    'đăng xuất rồi thử lại ngay: /me về sau khi đã thoát thì không vào',
    () async {
      final logoutReply = Completer<void>();
      final meReply = Completer<void>();
      var offline = true;
      final api = ApiClient(
        Uri.parse('https://api.example/'),
        client: MockClient((request) async {
          if (offline) throw http.ClientException('x');
          if (request.url.path == '/platform/logout') {
            await logoutReply.future;
            return http.Response('', 204);
          }
          await meReply.future;
          return http.Response(
            jsonEncode({
              'code': 'QTHT',
              'displayName': 'QT',
              'expiresAt': now.add(const Duration(hours: 12)).toIso8601String(),
            }),
            200,
          );
        }),
      );
      final controller = AuthController(
        api: api,
        storage: MemoryStorage(saved(goodToken)),
        clock: () => now,
      );
      await controller.restore();
      expect(controller.status, AuthStatus.unreachable);
      offline = false;

      final loggingOut = controller.logout();
      final retrying = controller.restore();
      await pumpEventQueue();
      logoutReply.complete();
      await loggingOut;
      meReply.complete();
      await retrying;

      expect(controller.status, AuthStatus.signedOut);
      expect(controller.admin, isNull);
      expect(api.token, isNull);
    },
  );
}
