import 'dart:convert';

import 'package:admin_web/data/api_client.dart';
import 'package:admin_web/data/session.dart';
import 'package:admin_web/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'fakes.dart';

void main() {
  testWidgets(
    'đăng nhập bằng token, vào Cài đặt, sang Khu vực, Kênh, đăng xuất',
    (tester) async {
      final paths = <String>[];
      final client = ApiClient(
        Uri.parse('https://api.example/'),
        client: MockClient((request) async {
          paths.add('${request.method} ${request.url.path}');
          if (request.headers['authorization'] != 'Bearer pa_dung') {
            return http.Response.bytes(utf8.encode('{"message":"x"}'), 401);
          }
          if (request.url.path == '/platform/me') {
            return http.Response.bytes(
              utf8.encode(
                jsonEncode({
                  'code': 'QTHT',
                  'displayName': 'Quản trị',
                  'expiresAt': '2099-01-01T00:00:00.000Z',
                }),
              ),
              200,
            );
          }
          return http.Response('', 204);
        }),
      );
      final auth = AuthController(api: client, storage: MemoryStorage());
      final api = FakeAdminApi();
      await auth.restore();
      await tester.pumpWidget(AdminApp(auth: auth, api: api));
      await tester.pumpAndSettle();
      expect(
        MaterialLocalizations.of(
          tester.element(find.byKey(const ValueKey('token'))),
        ).cancelButtonLabel,
        'Huỷ',
      );

      await tester.enterText(find.byKey(const ValueKey('token')), 'pa_sai');
      await tester.tap(find.text('Đăng nhập'));
      await tester.pumpAndSettle();
      expect(
        find.text('Token sai, hết hạn hoặc đã bị thu hồi.'),
        findsOneWidget,
      );

      await tester.enterText(find.byKey(const ValueKey('token')), 'pa_dung');
      await tester.tap(find.text('Đăng nhập'));
      await tester.pumpAndSettle();
      expect(find.text('Quản trị (QTHT)'), findsOneWidget);
      expect(
        find.text('Ẩn danh thông tin khách trong app Khách'),
        findsOneWidget,
      );

      await tester.tap(find.text('Khu vực'));
      await tester.pumpAndSettle();
      expect(find.text('Chưa có khu vực nào.'), findsOneWidget);

      await tester.tap(find.text('Kênh'));
      await tester.pumpAndSettle();
      expect(find.text('Chưa có kênh nào.'), findsOneWidget);

      await tester.tap(find.text('Mở chặn'));
      await tester.pumpAndSettle();
      expect(find.text('Mở chặn máy đặt ảo'), findsOneWidget);

      // Mục cuối: cửa sổ thấp phải cuộn menu mới thấy.
      await tester.ensureVisible(find.text('Người gửi kênh'));
      await tester.tap(find.text('Người gửi kênh'));
      await tester.pumpAndSettle();
      expect(find.text('Chưa khai địa chỉ nào.'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('logout')));
      await tester.pumpAndSettle();
      // Thu hồi token không hoàn tác được nên hỏi lại.
      expect(paths, isNot(contains('POST /platform/logout')));
      await tester.tap(find.byKey(const ValueKey('confirmLogout')));
      await tester.pumpAndSettle();
      expect(paths.last, 'POST /platform/logout');
      expect(find.byKey(const ValueKey('token')), findsOneWidget);
      expect(auth.status, AuthStatus.signedOut);
    },
  );

  testWidgets('đăng nhập mà máy chủ trả sai dạng: báo lỗi, bấm lại được', (
    tester,
  ) async {
    final client = ApiClient(
      Uri.parse('https://api.example/'),
      client: MockClient(
        (request) async => http.Response.bytes(utf8.encode('{"code":1}'), 200),
      ),
    );
    final auth = AuthController(api: client, storage: MemoryStorage());
    await auth.restore();
    await tester.pumpWidget(AdminApp(auth: auth, api: FakeAdminApi()));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const ValueKey('token')), 'pa_dung');
    await tester.tap(find.text('Đăng nhập'));
    await tester.pumpAndSettle();
    expect(
      find.text('Dữ liệu từ máy chủ không đúng. Thử lại sau.'),
      findsOneWidget,
    );
    expect(client.token, isNull);
    expect(auth.status, AuthStatus.signedOut);
    final button = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Đăng nhập'),
    );
    expect(button.onPressed, isNotNull);
  });
}
