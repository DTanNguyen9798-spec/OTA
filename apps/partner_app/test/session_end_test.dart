import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:partner_app/data/api_client.dart';
import 'package:partner_app/data/front_desk_store.dart';
import 'package:partner_app/data/hotel_time.dart';
import 'package:partner_app/data/session.dart';
import 'package:partner_app/main.dart';
import 'package:partner_app/push/push_service.dart';
import 'package:partner_app/ui/desk_action.dart';
import 'package:partner_app/ui/home_shell.dart';

import 'fake_api.dart';
import 'push_service_test.dart' show FakePlatform;

const _warning = 'Chưa đăng nhập, đơn mới sẽ không kêu';
const _noPush = 'Máy này không nhận thông báo khi tắt màn hình';

/// Phiên hết giữa ca: nhắc trước, reo ở màn đăng nhập. DỮ LIỆU GIẢ.
void main() {
  final start = DateTime.utc(2026, 12, 12, 8);
  final expiresAt = start.add(const Duration(hours: 12));
  late DateTime clock;
  late int rings;
  late bool revoked;
  late bool offline;
  late int pushStatus;
  late String role;
  late FakeApi api;
  late AuthController auth;
  Finder key(String value) => find.byKey(ValueKey(value));

  setUp(() {
    clock = start;
    rings = 0;
    revoked = false;
    offline = false;
    pushStatus = 204;
    role = 'receptionist';
    api = FakeApi();
  });

  http.Response json(Object body, [int status = 200]) =>
      http.Response.bytes(utf8.encode(jsonEncode(body)), status);

  ApiClient client() => ApiClient(
    Uri.parse('https://api.example/'),
    client: MockClient((request) async {
      if (offline) throw http.ClientException('x');
      final staff = {
        'displayName': 'Lan',
        'mustChangePassword': false,
        'role': role,
      };
      switch (request.url.path) {
        case '/auth/login':
          revoked = false;
          return json({
            'token': 'T$clock',
            'expiresAt': clock.add(const Duration(hours: 12)).toIso8601String(),
            'staff': staff,
          });
        case _ when revoked:
          return json({'message': 'x'}, 401);
        case '/auth/me':
          return json(staff);
        case '/device-tokens/current':
          return http.Response('', pushStatus);
        case '/auth/logout':
          return http.Response('', 204);
        default:
          return json(<Object>[]);
      }
    }),
  );

  String saved(DateTime expires) =>
      jsonEncode({'token': 'T', 'expiresAt': expires.toIso8601String()});

  Future<void> openApp(
    WidgetTester tester, {
    String? session,
    PushPlatform? push,
    Size size = const Size(390, 844),
    double textScale = 1,
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final http = client();
    auth = AuthController(
      api: http,
      storage: MemoryStorage(session ?? saved(expiresAt)),
      clock: () => clock,
    );
    unawaited(auth.restore());
    await tester.pumpWidget(
      PartnerApp(
        auth: auth,
        ring: () => rings++,
        push: push == null
            ? null
            : PushService(api: http, platform: push, platformName: 'android'),
        createDesk: () => FrontDeskStore(api, clock: () => start),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> login(WidgetTester tester) async {
    await tester.enterText(key('hotel-code'), 'MAU');
    await tester.enterText(key('staff-code'), 'LAN');
    await tester.enterText(key('password'), 'mat-khau-test');
    await tester.ensureVisible(key('login'));
    await tester.tap(key('login'));
    await tester.pumpAndSettle();
  }

  group('nhắc trước', () {
    testWidgets('từ 30 phút cuối, đếm lùi, phiên mới thì mất', (tester) async {
      await openApp(tester);
      clock = expiresAt.subtract(const Duration(minutes: 31));
      await tester.pump(const Duration(seconds: 1));
      expect(key('sessionEnding'), findsNothing);

      clock = expiresAt.subtract(const Duration(minutes: 25));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Phiên đăng nhập còn 25 phút'), findsOneWidget);

      clock = expiresAt.subtract(const Duration(seconds: 20));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Phiên đăng nhập sắp hết'), findsOneWidget);

      await tester.tap(key('signInAgain'));
      await tester.pumpAndSettle();
      expect(auth.status, AuthStatus.signedIn);
      await tester.tap(key('confirm'));
      await tester.pumpAndSettle();
      // Người dùng tự bấm: không reo.
      expect(auth.status, AuthStatus.signedOut);
      expect(find.text(_warning), findsNothing);
      await login(tester);
      expect(find.byType(HomeShell), findsOneWidget);
      expect(key('sessionEnding'), findsNothing);
      expect(rings, 0);
    });

    testWidgets('đồng hồ máy chạy nhanh, máy chủ vẫn nhận: không nhắc mãi', (
      tester,
    ) async {
      await openApp(tester);
      clock = expiresAt.add(const Duration(minutes: 5));
      await tester.pump(const Duration(seconds: 1));
      expect(auth.status, AuthStatus.signedIn);
      expect(key('sessionEnding'), findsNothing);
    });

    test('độ lệch đo từ trước không làm xoá phiên còn hạn', () async {
      addTearDown(() => observeServerTime(DateTime.now()));
      final real = DateTime.now();
      // Đo lúc máy chậm 13 giờ; sau đó đồng hồ được chỉnh đúng.
      observeServerTime(real.add(const Duration(hours: 13)));
      final controller = AuthController(
        api: client(),
        storage: MemoryStorage(
          saved(real.toUtc().add(const Duration(hours: 12))),
        ),
      );
      await controller.restore();
      expect(controller.status, AuthStatus.signedIn);
    });

    test('mặc định đã bù theo giờ máy chủ', () async {
      addTearDown(() => observeServerTime(DateTime.now()));
      final real = DateTime.now();
      // Máy chậm 11 giờ 45: giờ máy thì còn 12 giờ, thật ra còn 15 phút.
      observeServerTime(real.add(const Duration(hours: 11, minutes: 45)));
      final controller = AuthController(
        api: client(),
        storage: MemoryStorage(
          saved(real.toUtc().add(const Duration(hours: 12))),
        ),
      );
      await controller.restore();
      expect(controller.sessionLeft!.inMinutes, closeTo(15, 1));
      await controller.logout();
      expect(controller.sessionLeft, isNull);
    });

    testWidgets('đang mất mạng thì không mời thoát ra', (tester) async {
      await openApp(tester);
      clock = expiresAt.subtract(const Duration(minutes: 10));
      api.loadFailure = const ApiException('Mất kết nối');
      await tester.pump(refreshEvery);
      await tester.pump(const Duration(seconds: 1));
      expect(key('sessionEnding'), findsOneWidget);
      expect(key('signInAgain'), findsNothing);
    });
  });

  group('phiên tự hết', () {
    Future<void> expire(WidgetTester tester) async {
      revoked = true;
      clock = expiresAt.add(const Duration(seconds: 1));
      await tester.pump(refreshEvery);
      await tester.pumpAndSettle();
      expect(key('login'), findsOneWidget);
    }

    testWidgets('reo lặp tới khi chạm; dòng chữ còn tới khi đăng nhập', (
      tester,
    ) async {
      await openApp(tester);
      await expire(tester);
      expect(find.text(_warning), findsOneWidget);
      expect(find.text(sessionExpiredNotice), findsOneWidget);
      final before = rings;
      expect(before, greaterThan(0));
      await tester.pump(const Duration(seconds: 9));
      expect(rings, before + 3);

      // Chạm chỗ trống cũng tắt.
      await tester.tapAt(const Offset(5, 5));
      final touched = rings;
      await tester.pump(const Duration(seconds: 30));
      expect(rings, touched);
      expect(find.text(_warning), findsOneWidget);

      await login(tester);
      expect(find.byType(HomeShell), findsOneWidget);
      expect(auth.expiredOnDuty, isFalse);

      // Phiên sau bấm đăng xuất thì không reo.
      await auth.logout();
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 9));
      expect(find.text(_warning), findsNothing);
      expect(rings, touched);
    });

    testWidgets('gỡ màn thì hết reo', (tester) async {
      await openApp(tester);
      await expire(tester);
      final before = rings;
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 9));
      expect(rings, before);
    });

    testWidgets('bấm đăng xuất đúng lúc phiên đã hết: không reo', (
      tester,
    ) async {
      await openApp(tester);
      // Gỡ máy khỏi danh sách nhận tin bị 401 giữa lúc đăng xuất.
      auth.beforeLogout = () => auth.api.delete('device-tokens/current');
      revoked = true;
      await auth.logout();
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 9));
      expect(key('login'), findsOneWidget);
      expect(find.text(_warning), findsNothing);
      expect(rings, 0);
    });

    for (final (name, expires, isRevoked) in [
      ('quá hạn từ lâu', -1, false),
      ('đã bị thu hồi', 5, true),
    ]) {
      testWidgets('mở app với phiên $name: không reo', (tester) async {
        revoked = isRevoked;
        await openApp(
          tester,
          session: saved(start.add(Duration(hours: expires))),
        );
        await tester.pump(const Duration(seconds: 9));
        expect(find.text(sessionExpiredNotice), findsOneWidget);
        expect(find.text(_warning), findsNothing);
        expect(rings, 0);
      });
    }

    testWidgets('hết hạn lúc đang chờ máy chủ: reo', (tester) async {
      offline = true;
      await openApp(tester);
      expect(auth.status, AuthStatus.unreachable);
      clock = expiresAt.add(const Duration(minutes: 1));
      await tester.pump(const Duration(seconds: 15));
      await tester.pumpAndSettle();
      expect(find.text(_warning), findsOneWidget);
      expect(rings, greaterThan(0));
    });

    testWidgets('bấm "Thử lại" rồi bị từ chối phiên: cũng reo', (tester) async {
      offline = true;
      await openApp(tester);
      offline = false;
      revoked = true;
      await tester.tap(find.text('Thử lại'));
      await tester.pumpAndSettle();
      expect(find.text(_warning), findsOneWidget);
      expect(rings, greaterThan(0));
    });

    testWidgets('hộp báo lỗi đè lên màn đăng nhập: bấm "Đã hiểu" cũng tắt', (
      tester,
    ) async {
      await openApp(tester);
      await expire(tester);
      unawaited(
        showDeskError(tester.state(find.byType(Navigator)), 'Hết phiên'),
      );
      await tester.pumpAndSettle();
      final before = rings;
      await tester.pump(const Duration(seconds: 3));
      expect(rings, before + 1);
      await tester.tap(find.text('Đã hiểu'));
      await tester.pumpAndSettle();
      final touched = rings;
      await tester.pump(const Duration(seconds: 9));
      expect(rings, touched);
      expect(find.text(_warning), findsOneWidget);
    });

    testWidgets('gõ bàn phím rời cũng tắt', (tester) async {
      await openApp(tester);
      await expire(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      final touched = rings;
      await tester.pump(const Duration(seconds: 9));
      expect(rings, touched);
    });

    testWidgets('kế toán không nhận đơn: không reo', (tester) async {
      role = 'accountant';
      await openApp(tester);
      unawaited(auth.expireSession());
      await tester.pumpAndSettle();
      expect(key('login'), findsOneWidget);
      expect(find.text(_warning), findsNothing);
      expect(rings, 0);
    });
  });

  group('không nhận được thông báo đẩy', () {
    testWidgets('bị từ chối quyền thì báo; bật lại, mở lại app thì mất', (
      tester,
    ) async {
      final platform = FakePlatform()..allowed = false;
      await openApp(tester, push: platform);
      await tester.pump(const Duration(seconds: 1));
      expect(find.text(_noPush), findsOneWidget);
      expect(find.textContaining('mục Thông báo'), findsOneWidget);

      Future<void> resume() async {
        for (final state in [
          AppLifecycleState.inactive,
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(state);
        }
        await tester.pump(const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 1));
      }

      platform.allowed = true;
      await resume();
      expect(find.text(_noPush), findsNothing);

      // Tắt trong cài đặt máy sau khi đã đăng ký được.
      platform.allowed = false;
      await resume();
      expect(find.text(_noPush), findsOneWidget);
      platform.allowed = true;
      await resume();
      expect(find.text(_noPush), findsNothing);
    });

    testWidgets('đăng ký hỏng thì báo, nhịp sau được thì tự mất', (
      tester,
    ) async {
      pushStatus = 500;
      await openApp(tester, push: FakePlatform());
      await tester.pump(const Duration(seconds: 1));
      expect(find.text(_noPush), findsOneWidget);
      expect(find.textContaining('App đang tự thử lại'), findsOneWidget);

      pushStatus = 204;
      await tester.pump(refreshEvery);
      await tester.pump(const Duration(seconds: 1));
      expect(find.text(_noPush), findsNothing);
    });

    testWidgets('FCM treo thì coi như hỏng và thử lại được', (tester) async {
      final platform = _HangingPlatform();
      await openApp(tester, push: platform);
      await tester.pump(const Duration(seconds: 31));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text(_noPush), findsOneWidget);
      platform.hang = false;
      await tester.pump(refreshEvery);
      await tester.pump(const Duration(seconds: 1));
      expect(find.text(_noPush), findsNothing);
    });

    testWidgets('bản web, chưa cấu hình Firebase: không báo', (tester) async {
      await openApp(tester, push: FakePlatform()..configured = false);
      await tester.pump(refreshEvery);
      expect(find.byType(HomeShell), findsOneWidget);
      expect(find.text(_noPush), findsNothing);

      final web = PushService(api: client()..token = 'T', platformName: 'x');
      await web.register();
      await web.checkPermission();
      expect(web.problem, isNull);
    });
  });

  for (final size in [const Size(740, 360), const Size(320, 640)]) {
    for (final scale in [1.0, 2.0]) {
      testWidgets('$size chữ x$scale: đủ cảnh báo không tràn', (tester) async {
        api.bookingList.add(
          booking('new', [
            stay('s1', start, start.add(const Duration(hours: 2))),
          ], waitingSince: start),
        );
        await openApp(
          tester,
          push: FakePlatform()..allowed = false,
          size: size,
          textScale: scale,
        );
        clock = expiresAt.subtract(const Duration(minutes: 25));
        await tester.pump(const Duration(seconds: 1));
        expect(tester.takeException(), isNull);
        // Chữ x2: riêng khung đơn mới (đứng đầu) đã cao hơn vùng thông báo.
        if (scale == 1) {
          expect(key('acknowledge').hitTestable(), findsOneWidget);
        }
        for (final part in [
          key('acknowledge'),
          key('signInAgain'),
          find.text(_noPush),
        ]) {
          await tester.ensureVisible(part);
          await tester.pump();
          expect(part.hitTestable(), findsOneWidget);
        }

        unawaited(auth.expireSession());
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text(_warning).hitTestable(), findsOneWidget);
      });
    }
  }
}

class _HangingPlatform extends FakePlatform {
  bool hang = true;

  @override
  Future<String?> getToken() =>
      hang ? Completer<String?>().future : super.getToken();
}
