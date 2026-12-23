import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:partner_app/data/api_client.dart';
import 'package:partner_app/data/session.dart';
import 'package:partner_app/ui/login_screen.dart';
import 'package:material_ui/material_ui.dart';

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

  /// Trả 200 nhưng JSON sai dạng: đăng nhập có token mà thiếu staff.
  bool badShape = false;

  /// Trả 200 có token và hạn đúng nhưng thiếu staff.
  bool missingStaff = false;

  /// Giữ phản hồi đổi mật khẩu tới khi test hoàn tất.
  Completer<http.Response>? changeGate;

  /// Giữ phản hồi `auth/me` tới khi test hoàn tất.
  Completer<http.Response>? meGate;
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
        if (badShape) return reply({'token': 'T', 'expiresAt': 'x'});
        if (missingStaff) {
          return reply({
            'token': 'T',
            'expiresAt': now.add(const Duration(hours: 12)).toIso8601String(),
          });
        }
        return reply({
          'token': 'T',
          'expiresAt': now.add(const Duration(hours: 12)).toIso8601String(),
          'staff': staff,
        });
      }
      if (revoked) return reply({'message': 'x'}, 401);
      if (path == '/auth/me') {
        if (meGate != null) return meGate!.future;
        return reply(badShape ? {'displayName': 1} : staff);
      }
      if (path == '/auth/change-password' && changeGate != null) {
        return changeGate!.future;
      }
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

  test('đổi xong trong lúc đang đăng xuất thì không vào lại', () async {
    server
      ..temporary = true
      ..changeGate = Completer();
    final controller = auth();
    await login(controller);
    final change = controller.changePassword(
      current: 'dung',
      next: 'matkhaumoi',
    );
    final hook = Completer<void>();
    controller.beforeLogout = () => hook.future;
    final leaving = controller.logout();
    server.changeGate!.complete(http.Response('', 204));
    await change;
    expect(controller.status, AuthStatus.passwordChange);
    hook.complete();
    await leaving;
    expect(controller.status, AuthStatus.signedOut);
  });

  test('khôi phục xong trong lúc đang đăng xuất thì không vào app', () async {
    server.meGate = Completer();
    final controller = auth(saved());
    final restoring = controller.restore();
    await pumpEventQueue();
    final hook = Completer<void>();
    controller.beforeLogout = () => hook.future;
    final leaving = controller.logout();
    server.meGate!.complete(
      http.Response('{"displayName":"Lan","mustChangePassword":false}', 200),
    );
    await restoring;
    expect(controller.status, AuthStatus.starting);
    hook.complete();
    await leaving;
    expect(controller.status, AuthStatus.signedOut);
  });

  test('đổi mật khẩu chưa rõ kết quả lúc đang đăng xuất: vẫn nhắc', () async {
    server
      ..temporary = true
      ..changeGate = Completer();
    final controller = auth();
    await login(controller);
    final change = controller.changePassword(
      current: 'dung',
      next: 'matkhaumoi',
    );
    final hook = Completer<void>();
    controller.beforeLogout = () => hook.future;
    final leaving = controller.logout();
    // Yêu cầu đổi mật khẩu phải tới máy chủ giả rồi mới báo lỗi được.
    await pumpEventQueue();
    server.changeGate!.completeError(http.ClientException('x'));
    await expectLater(change, throwsA(isA<ApiException>()));
    hook.complete();
    await leaving;
    expect(controller.status, AuthStatus.signedOut);
    expect(controller.notice, passwordMaybeChangedNotice);
  });

  group('đăng xuất trong lúc chờ đổi mật khẩu', () {
    late AuthController controller;
    late Future<void> change;

    setUp(() async {
      server
        ..temporary = true
        ..changeGate = Completer();
      controller = auth();
      await login(controller);
      change = controller.changePassword(current: 'dung', next: 'matkhaumoi');
      await controller.logout();
    });

    test('đổi xong thì vẫn ở màn đăng nhập', () async {
      server.changeGate!.complete(http.Response('', 204));
      await change;
      expect(controller.status, AuthStatus.signedOut);
      expect(controller.staff, isNull);
      expect(server.client.token, isNull);
    });

    test('đã vào phiên khác thì không đụng phiên đó', () async {
      await login(controller);
      expect(controller.status, AuthStatus.passwordChange);
      server.changeGate!.complete(http.Response('', 204));
      await change;
      expect(controller.status, AuthStatus.passwordChange);
    });

    test('lỗi muộn cũng không đụng phiên khác', () async {
      await login(controller);
      server
        ..temporary = false
        ..changeGate!.completeError(http.ClientException('x'));
      await expectLater(change, throwsA(isA<ApiException>()));
      expect(controller.status, AuthStatus.passwordChange);
      expect(server.paths, isNot(contains('/auth/me')));
      // Phiên mới đăng xuất cũng không bị nhắc nhầm.
      await controller.logout();
      expect(controller.notice, isNull);
    });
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

  test(
    'đăng nhập mà máy chủ trả sai dạng: báo lỗi, không nửa đăng nhập',
    () async {
      server.badShape = true;
      final controller = auth();
      await expectLater(
        login(controller),
        throwsA(
          isA<ApiException>().having(
            (e) => e.isInvalidResponse,
            'invalid',
            isTrue,
          ),
        ),
      );
      expect(controller.status, isNot(AuthStatus.signedIn));
      expect(controller.staff, isNull);
      expect(server.client.token, isNull);
      expect(storage.value, isNull);
    },
  );

  test(
    'đăng nhập có token, hạn đúng mà thiếu staff: không nửa đăng nhập',
    () async {
      server.missingStaff = true;
      final controller = auth();
      await expectLater(
        login(controller),
        throwsA(
          isA<ApiException>().having(
            (e) => e.isInvalidResponse,
            'invalid',
            isTrue,
          ),
        ),
      );
      expect(controller.status, isNot(AuthStatus.signedIn));
      expect(controller.staff, isNull);
      expect(server.client.token, isNull);
      expect(storage.value, isNull);
    },
  );

  test('mở lại mà máy chủ trả sai dạng: giữ phiên, thử lại được', () async {
    server.badShape = true;
    final controller = auth(saved());
    await controller.restore();
    expect(controller.status, AuthStatus.unreachable);
    expect(controller.notice, contains('Dữ liệu từ máy chủ không đúng'));
    expect(storage.value, isNotNull);

    server.badShape = false;
    await controller.restore();
    expect(controller.status, AuthStatus.signedIn);
  });

  test('mở lại sai dạng rồi tự đăng xuất được', () async {
    server.badShape = true;
    final controller = auth(saved());
    await controller.restore();
    await controller.logout();
    expect(controller.status, AuthStatus.signedOut);
    expect(storage.value, isNull);
  });

  testWidgets('màn đăng nhập: máy chủ trả sai dạng thì báo lỗi, mở lại nút', (
    tester,
  ) async {
    server.badShape = true;
    final controller = auth();
    await tester.pumpWidget(MaterialApp(home: LoginScreen(auth: controller)));
    await tester.enterText(find.byKey(const ValueKey('hotel-code')), 'MAU');
    await tester.enterText(find.byKey(const ValueKey('staff-code')), 'LAN');
    await tester.enterText(find.byKey(const ValueKey('password')), 'dung');
    await tester.tap(find.byKey(const ValueKey('login')));
    await tester.pumpAndSettle();
    expect(
      find.text('Dữ liệu từ máy chủ không đúng. Thử lại sau.'),
      findsOneWidget,
    );
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('login')))
          .onPressed,
      isNotNull,
    );
    expect(server.client.token, isNull);
  });
}
