import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:partner_app/data/api_client.dart';
import 'package:partner_app/data/front_desk_store.dart';
import 'package:partner_app/data/session.dart';
import 'package:partner_app/push/push_service.dart';
import 'package:partner_app/ui/booking_list.dart';
import 'package:partner_app/ui/home_shell.dart';

import 'fake_api.dart';

class FakePlatform implements PushPlatform {
  bool configured = true;
  bool allowed = true;
  bool openedApp = false;
  String? token = 'fcm-token-may-quay-1234567890';
  final refresh = StreamController<String>.broadcast();
  final opened = StreamController<void>.broadcast();
  final foreground = StreamController<void>.broadcast();

  @override
  Future<bool> init() async {
    if (!configured) throw StateError('No Firebase App [DEFAULT]');
    return true;
  }

  int prompts = 0;

  @override
  Future<bool> requestPermission() async {
    prompts++;
    return allowed;
  }

  @override
  Future<bool> hasPermission() async => allowed;

  @override
  Future<String?> getToken() async => token;

  @override
  Stream<String> get onTokenRefresh => refresh.stream;

  @override
  Future<bool> openedFromNotification() async => openedApp;

  @override
  Stream<void> get onNotificationOpened => opened.stream;

  @override
  Stream<void> get onForegroundMessage => foreground.stream;
}

class Calls {
  final list = <String>[];
  int status = 204;

  /// Đặt thì yêu cầu kế tiếp chờ tới khi hoàn tất, với mã trả về đó.
  Completer<int>? hold;

  late final api = ApiClient(
    Uri.parse('https://api.example/'),
    client: MockClient((request) async {
      final body = request.body.isEmpty ? '' : ' ${request.body}';
      list.add('${request.method} ${request.url.path}$body');
      final held = hold;
      hold = null;
      return http.Response('', held == null ? status : await held.future);
    }),
  )..token = 'T';
}

void main() {
  late Calls calls;
  late FakePlatform platform;

  PushService service({PushPlatform? p}) => PushService(
    api: calls.api,
    platform: p ?? platform,
    platformName: 'android',
  );

  setUp(() {
    calls = Calls();
    platform = FakePlatform();
  });

  test('đăng ký token với máy chủ, xoá khi đăng xuất', () async {
    final push = service();
    await push.register();
    expect(push.registered, isTrue);
    expect(calls.list, [
      'PUT /device-tokens/current ${jsonEncode({'token': platform.token, 'platform': 'android'})}',
    ]);
    await push.unregister();
    expect(calls.list.last, 'DELETE /device-tokens/current');
    expect(push.registered, isFalse);
  });

  test('FCM đổi token thì báo lại máy chủ', () async {
    final push = service();
    await push.register();
    platform.refresh.add('fcm-token-moi-1234567890123');
    await pumpEventQueue();
    expect(calls.list.last, contains('fcm-token-moi-1234567890123'));
  });

  test(
    'đổi token mà gửi hỏng thì coi như chưa đăng ký, lần sau gửi lại',
    () async {
      final push = service();
      await push.register();
      calls.status = 500;
      platform.token = 'fcm-token-moi-1234567890123';
      platform.refresh.add(platform.token!);
      await pumpEventQueue();
      expect(push.registered, isFalse);
      calls.status = 204;
      await push.register();
      expect(push.registered, isTrue);
      expect(calls.list.last, contains('fcm-token-moi-1234567890123'));
    },
  );

  test('đổi token gửi hỏng rồi đăng xuất vẫn gỡ máy', () async {
    final push = service();
    await push.register();
    calls.status = 500;
    platform.refresh.add('fcm-token-moi-1234567890123');
    await pumpEventQueue();
    calls.status = 204;
    await push.unregister();
    expect(calls.list.last, 'DELETE /device-tokens/current');
  });

  test('đổi token khi lượt trước còn đang gửi: gửi lần lượt', () async {
    final push = service();
    final first = calls.hold = Completer<int>();
    final registering = push.register();
    await pumpEventQueue();
    platform.refresh.add('fcm-token-moi-1234567890123');
    await pumpEventQueue();
    expect(calls.list, hasLength(1));
    calls.status = 500;
    first.complete(204);
    await registering;
    await pumpEventQueue();
    expect(calls.list.last, contains('fcm-token-moi-1234567890123'));
    // Lượt cũ xong không che việc token mới gửi hỏng.
    expect(push.registered, isFalse);
  });

  test(
    'thiếu cấu hình Firebase, bản web, bị từ chối quyền: bỏ qua êm',
    () async {
      platform.configured = false;
      await service().init();
      await service().register();
      final web = PushService(api: calls.api, platformName: 'android');
      await web.init();
      await web.register();
      await web.unregister();
      platform
        ..configured = true
        ..allowed = false;
      await service().register();
      expect(calls.list, isEmpty);
    },
  );

  test('máy chủ lỗi khi đăng ký thì không làm hỏng đăng nhập', () async {
    calls.status = 500;
    final push = service();
    await push.register();
    expect(push.registered, isFalse);
    await push.unregister();
    expect(calls.list, hasLength(1));
  });

  test(
    'bấm thông báo (app tắt hẳn hoặc chạy nền) thì đòi mở tab đơn',
    () async {
      platform.openedApp = true;
      final push = service();
      await push.init();
      expect(push.takeOpenBookings(), isTrue);
      expect(push.takeOpenBookings(), isFalse);
      platform.opened.add(null);
      await pumpEventQueue();
      expect(push.wantsBookings, isTrue);
    },
  );

  test('tin tới lúc app đang mở thì tải lại', () async {
    var refreshed = 0;
    await service().init(onMessage: () => refreshed++);
    platform.foreground.add(null);
    await pumpEventQueue();
    expect(refreshed, 1);
  });

  test('đăng xuất gỡ máy trước khi gọi auth/logout', () async {
    final auth = AuthController(api: calls.api, storage: MemoryStorage());
    final push = service();
    auth.beforeLogout = push.unregister;
    await push.register();
    await auth.logout();
    expect(calls.list.skip(1), [
      'DELETE /device-tokens/current',
      'POST /auth/logout',
    ]);
  });

  testWidgets('bấm thông báo thì màn chính sang tab đơn', (tester) async {
    tester.view
      ..physicalSize = const Size(360, 740)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final now = DateTime.utc(2026, 12, 12, 15);
    final store = FrontDeskStore(FakeApi(), clock: () => now);
    await store.refresh();
    final push = service();
    await tester.runAsync(push.init);
    await tester.pumpWidget(
      MaterialApp(
        home: HomeShell(
          store: store,
          auth: AuthController(api: calls.api, storage: MemoryStorage()),
          ring: () {},
          push: push,
        ),
      ),
    );
    expect(find.byType(BookingList), findsNothing);
    platform.opened.add(null);
    await tester.pumpAndSettle();
    expect(find.byType(BookingList), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
