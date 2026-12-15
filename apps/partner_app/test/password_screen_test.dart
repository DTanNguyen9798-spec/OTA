import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:partner_app/data/api_client.dart';
import 'package:partner_app/data/session.dart';
import 'package:partner_app/ui/password_screen.dart';

import 'fake_api.dart';

const tooShort = 'Mật khẩu mới phải có ít nhất 8 ký tự.';
const mismatch = 'Hai lần nhập mật khẩu mới không giống nhau.';

/// Máy chủ giả: chỉ đường dẫn đổi mật khẩu.
class Server {
  int status = 204;
  String? message;
  bool offline = false;
  Completer<void>? gate;
  final paths = <String>[];
  final bodies = <Object?>[];

  late final client = ApiClient(
    Uri.parse('https://api.example/'),
    client: MockClient((request) async {
      paths.add(request.url.path);
      bodies.add(jsonDecode(request.body));
      if (gate != null) await gate!.future;
      if (offline) throw http.ClientException('x');
      if (message == null) return http.Response('', status);
      return http.Response.bytes(
        utf8.encode(jsonEncode({'message': message})),
        status,
      );
    }),
  )..token = 'T';
}

void main() {
  late Server server;
  late AuthController auth;

  setUp(() {
    server = Server();
    auth = AuthController(api: server.client, storage: MemoryStorage());
  });

  Future<void> submit(
    WidgetTester tester, {
    required String next,
    String? repeat,
  }) async {
    Future<void> type(String key, String text) =>
        tester.enterText(find.byKey(ValueKey(key)), text);
    await type('current-password', 'mattamcu');
    await type('new-password', next);
    await type('repeat-password', repeat ?? next);
    await tester.tap(find.byKey(const ValueKey('change-password')));
    await tester.pumpAndSettle();
  }

  Future<void> open(WidgetTester tester) =>
      tester.pumpWidget(MaterialApp(home: PasswordScreen(auth: auth)));

  FilledButton button(WidgetTester tester) =>
      tester.widget(find.byKey(const ValueKey('change-password')));

  testWidgets('mật khẩu mới dưới 8 ký tự: báo lỗi, không gửi', (tester) async {
    await open(tester);
    await submit(tester, next: '1234567');

    expect(find.text(tooShort), findsOneWidget);
    expect(server.paths, isEmpty);
    expect(button(tester).onPressed, isNotNull);
  });

  testWidgets('nhập lại không khớp: báo lỗi, không gửi', (tester) async {
    await open(tester);
    await submit(tester, next: 'matkhaumoi', repeat: 'matkhaumoj');

    expect(find.text(mismatch), findsOneWidget);
    expect(server.paths, isEmpty);
    expect(button(tester).onPressed, isNotNull);
  });

  testWidgets('vừa ngắn vừa không khớp: chỉ báo độ dài', (tester) async {
    await open(tester);
    await submit(tester, next: 'ngan', repeat: 'khac');

    expect(find.text(tooShort), findsOneWidget);
    expect(find.text(mismatch), findsNothing);
    expect(server.paths, isEmpty);
  });

  testWidgets('đúng 8 ký tự: sửa xong thì gửi, hết báo lỗi', (tester) async {
    await open(tester);
    await submit(tester, next: '1234567');
    await submit(tester, next: '12345678');

    expect(server.paths, ['/auth/change-password']);
    expect(server.bodies.single, {
      'currentPassword': 'mattamcu',
      'newPassword': '12345678',
    });
    expect(find.text(tooShort), findsNothing);
    expect(auth.status, AuthStatus.signedIn);
  });

  testWidgets('máy chủ từ chối: hiện lời báo, bấm lại được', (tester) async {
    server
      ..status = 400
      ..message = 'Mật khẩu mới phải khác mật khẩu cũ';
    await open(tester);
    await submit(tester, next: 'matkhaumoi');

    expect(find.text('Mật khẩu mới phải khác mật khẩu cũ'), findsOneWidget);
    expect(button(tester).onPressed, isNotNull);
    expect(auth.status, isNot(AuthStatus.signedIn));
    expect(server.client.token, 'T');

    server
      ..status = 204
      ..message = null;
    await submit(tester, next: 'matkhaukhac');

    expect(find.text('Mật khẩu mới phải khác mật khẩu cũ'), findsNothing);
    expect(auth.status, AuthStatus.signedIn);
  });

  testWidgets('máy chủ lỗi 500: báo câu chung, không lộ chi tiết', (
    tester,
  ) async {
    server
      ..status = 500
      ..message = 'Internal server error';
    await open(tester);
    await submit(tester, next: 'matkhaumoi');

    expect(find.text('Máy chủ đang lỗi, thử lại sau ít phút.'), findsOneWidget);
    expect(find.text('Internal server error'), findsNothing);
    expect(button(tester).onPressed, isNotNull);
  });

  testWidgets('mất mạng: báo lỗi kết nối, bấm lại được', (tester) async {
    server.offline = true;
    await open(tester);
    await submit(tester, next: 'matkhaumoi');

    expect(
      find.text('Không kết nối được máy chủ. Kiểm tra mạng rồi thử lại.'),
      findsOneWidget,
    );
    expect(button(tester).onPressed, isNotNull);
  });

  testWidgets('đang gửi thì khoá nút, không gửi hai lần', (tester) async {
    server.gate = Completer<void>();
    await open(tester);
    Future<void> type(String key, String text) =>
        tester.enterText(find.byKey(ValueKey(key)), text);
    await type('current-password', 'mattamcu');
    await type('new-password', 'matkhaumoi');
    await type('repeat-password', 'matkhaumoi');

    // Hai lần chạm liền nhau, nút chưa kịp vẽ lại để khoá.
    await tester.tap(find.byKey(const ValueKey('change-password')));
    await tester.tap(find.byKey(const ValueKey('change-password')));
    await tester.pump();

    expect(server.paths, hasLength(1));
    expect(button(tester).onPressed, isNull);

    server.gate!.complete();
    await tester.pumpAndSettle();
    expect(button(tester).onPressed, isNotNull);
  });
}
