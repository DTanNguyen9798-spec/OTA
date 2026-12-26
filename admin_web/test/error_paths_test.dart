import 'dart:convert';

import 'package:admin_web/data/admin_api.dart';
import 'package:admin_web/data/api_client.dart';
import 'package:admin_web/data/session.dart';
import 'package:admin_web/ui/areas_screen.dart';
import 'package:admin_web/ui/channels_screen.dart';
import 'package:admin_web/ui/login_screen.dart';
import 'package:admin_web/ui/settings_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'fakes.dart';

const offline = ApiException('Mất mạng');

ApiClient client(Future<http.Response> Function(http.Request) handler) =>
    ApiClient(Uri.parse('https://api.test/api/'), client: MockClient(handler));

http.Response jsonResponse(Object? body, [int status = 200]) =>
    http.Response.bytes(utf8.encode(jsonEncode(body)), status);

class BrokenStorage extends MemoryStorage {
  @override
  Future<void> write(String value) async => throw StateError('quota');
}

/// Ghi mất mạng, rồi đọc lại cũng mất mạng.
class OfflineAfterWriteApi extends FakeAdminApi {
  @override
  Future<bool> setGuestAppAnonymous(bool anonymous) async {
    failNext = offline;
    throw offline;
  }
}

Future<void> show(WidgetTester tester, Widget screen) async {
  await tester.pumpWidget(MaterialApp(home: Scaffold(body: screen)));
  await tester.pumpAndSettle();
}

Future<void> tap(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  group('thông báo lỗi của ApiClient', () {
    final cases = <(int, Object?, String)>[
      (429, {'message': 'x'}, 'Thử quá nhiều lần, đợi một lúc rồi thử lại.'),
      (503, {'message': 'x'}, 'Máy chủ đang lỗi, thử lại sau ít phút.'),
      // Đúng chuỗi máy chủ trả khi `@Can` chặn.
      (403, {'message': 'Forbidden'}, 'Tài khoản không có quyền làm việc này.'),
      (
        403,
        {'message': 'Forbidden resource'},
        'Tài khoản không có quyền làm việc này.',
      ),
      (
        400,
        {
          'message': ['a', 'b'],
        },
        'a\nb',
      ),
      (404, null, 'Máy chủ từ chối yêu cầu (mã 404).'),
    ];
    for (final (status, body, message) in cases) {
      test('mã $status: ${body ?? 'không có nội dung'}', () async {
        final api = client((_) async => jsonResponse(body, status));
        await expectLater(
          api.get('x'),
          throwsA(
            isA<ApiException>()
                .having((e) => e.message, 'message', message)
                .having(
                  (e) => e.outcomeUnknown,
                  'outcomeUnknown',
                  status >= 500,
                ),
          ),
        );
      });
    }

    test('2xx trả HTML: không rõ kết quả', () async {
      final api = client((_) async => http.Response('<html>', 200));
      await expectLater(
        api.get('x'),
        throwsA(
          isA<ApiException>()
              .having((e) => e.isInvalidResponse, 'invalid', isTrue)
              .having((e) => e.outcomeUnknown, 'outcomeUnknown', isTrue),
        ),
      );
    });

    test('401 muộn của phiên cũ không đá phiên mới', () async {
      late final ApiClient api;
      var kicked = false;
      api = client((_) async {
        api.token = 'pa_new';
        return jsonResponse(null, 401);
      });
      api
        ..token = 'pa_old'
        ..onUnauthorized = () => kicked = true;
      await expectLater(api.get('x'), throwsA(isA<ApiException>()));
      expect(kicked, isFalse);
    });
  });

  group('phiên đăng nhập', () {
    test('phiên lưu hỏng: ra màn đăng nhập và xoá', () async {
      final storage = MemoryStorage('không phải json');
      final auth = AuthController(
        api: client((_) async => fail('không được gọi máy chủ')),
        storage: storage,
      );
      await auth.restore();
      expect(auth.status, AuthStatus.signedOut);
      expect(storage.value, isNull);
    });

    test('không lưu được phiên vẫn đăng nhập', () async {
      final auth = AuthController(
        api: client(
          (_) async => jsonResponse({
            'code': 'QTHT',
            'displayName': 'Quản trị',
            'expiresAt': '2099-01-01T00:00:00.000Z',
          }),
        ),
        storage: BrokenStorage(),
      );
      await auth.login('pa_x');
      expect(auth.status, AuthStatus.signedIn);
    });

    testWidgets('màn không kết nối: Đăng xuất thoát được', (tester) async {
      final auth = AuthController(
        api: client((_) async => jsonResponse(null, 500)),
        storage: MemoryStorage(),
      );
      await show(tester, UnreachableScreen(auth: auth));
      await tap(tester, find.text('Đăng xuất'));
      expect(auth.status, AuthStatus.signedOut);
    });
  });

  group('lưu mà mất mạng: nhắc tải lại trước khi bấm lại', () {
    const hint = 'Đóng hộp thoại để xem đã lưu chưa.';

    testWidgets('khu vực', (tester) async {
      final api = FakeAdminApi();
      await show(tester, AreasScreen(api: api));
      await tap(tester, find.byKey(const ValueKey('addArea')));
      await tester.enterText(find.byKey(const ValueKey('areaName')), 'Quận 1');
      api.failNext = offline;
      await tap(tester, find.byKey(const ValueKey('saveArea')));
      expect(find.text('Mất mạng\n$hint'), findsOneWidget);
    });

    testWidgets('kênh', (tester) async {
      final api = FakeAdminApi();
      await show(tester, ChannelsScreen(api: api));
      await tap(tester, find.byKey(const ValueKey('addChannel')));
      await tester.enterText(find.byKey(const ValueKey('channelCode')), 'ota');
      await tester.enterText(find.byKey(const ValueKey('channelName')), 'OTA');
      api.failNext = offline;
      await tap(tester, find.byKey(const ValueKey('saveChannel')));
      expect(find.text('Mất mạng\n$hint'), findsOneWidget);
    });

    testWidgets('bật kênh', (tester) async {
      final api = FakeAdminApi()
        ..channelList.add(
          const Channel(
            code: 'ota',
            name: 'OTA',
            hasExternalCode: false,
            isActive: false,
            system: false,
          ),
        );
      await show(tester, ChannelsScreen(api: api));
      api.failNext = offline;
      await tap(tester, find.byKey(const ValueKey('active-ota')));
      expect(
        find.text('Mất mạng\nTải lại danh sách để xem đã lưu chưa.'),
        findsOneWidget,
      );
    });

    testWidgets('cài đặt, đọc lại cũng mất mạng: ẩn công tắc', (tester) async {
      final api = OfflineAfterWriteApi()..anonymous = false;
      await show(tester, SettingsScreen(api: api));
      await tap(tester, find.byKey(const ValueKey('guestAppAnonymous')));
      expect(find.byKey(const ValueKey('guestAppAnonymous')), findsNothing);
      expect(find.text('Thử lại'), findsOneWidget);
    });
  });
}
