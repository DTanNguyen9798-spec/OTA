import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:partner_app/data/api_client.dart';
import 'package:partner_app/data/front_desk_store.dart';
import 'package:partner_app/data/models.dart';
import 'package:partner_app/data/session.dart';
import 'package:partner_app/push/push_service.dart';
import 'package:partner_app/ui/booking_list.dart';
import 'package:partner_app/ui/home_shell.dart';
import 'package:partner_app/ui/login_screen.dart';
import 'package:partner_app/ui/pop_block.dart';
import 'package:partner_app/ui/room_board.dart';

import 'fake_api.dart';
import 'push_service_test.dart' show Calls, FakePlatform;

/// Máy chủ `auth/me` bật tắt được mạng, giữ được câu trả lời.
class _Server {
  bool offline = true;
  Completer<void>? gate;
  final paths = <String>[];

  late final api = ApiClient(
    Uri.parse('https://api.example/'),
    client: MockClient((request) async {
      paths.add(request.url.path);
      if (gate case final gate?) await gate.future;
      if (offline) throw http.ClientException('x');
      if (request.url.path != '/auth/me') return http.Response('', 204);
      return http.Response(
        jsonEncode({'displayName': 'Lan', 'mustChangePassword': false}),
        200,
      );
    }),
  );

  int get asked => paths.where((p) => p == '/auth/me').length;

  late final auth = AuthController(
    api: api,
    storage: MemoryStorage(
      jsonEncode({'token': 'T', 'expiresAt': '2099-01-01T00:00:00Z'}),
    ),
  );
}

/// Kho khoá đọc chậm.
class _SlowStorage extends MemoryStorage {
  final gate = Completer<String?>();

  @override
  Future<String?> read() => gate.future;
}

final _now = DateTime.utc(2026, 12, 12, 15);
DateTime _at(int minutes) => _now.add(Duration(minutes: minutes));

Stay _out(
  String id,
  Room room, {
  required int left,
  required int until,
  StayStatus status = StayStatus.checkedOut,
}) => Stay(
  id: id,
  type: standard,
  stayType: StayType.hour,
  startsAt: _at(-120),
  endsAt: _at(left),
  roomId: room.id,
  roomCode: room.code,
  status: status,
  checkedInAt: _at(-120),
  checkedOutAt: _at(left),
  occupiedUntil: _at(until),
);

Future<FrontDeskStore> _store(List<Booking> bookings) async {
  final store = FrontDeskStore(FakeApi(bookings: bookings), clock: () => _now);
  await store.refresh();
  return store;
}

void _phone(WidgetTester tester) {
  tester.view
    ..physicalSize = const Size(360, 740)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Future<void> _resume(WidgetTester tester) async {
  for (final state in [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
  await tester.pump();
}

void main() {
  group('mở app lúc mất mạng', () {
    Future<_Server> open(WidgetTester tester) async {
      final server = _Server();
      await server.auth.restore();
      await tester.pumpWidget(
        MaterialApp(home: UnreachableScreen(auth: server.auth)),
      );
      return server;
    }

    testWidgets('tự thử lại theo nhịp, có mạng thì vào', (tester) async {
      final server = await open(tester);
      expect(server.auth.status, AuthStatus.unreachable);
      await tester.pump(retryEvery);
      expect(server.asked, 2);
      expect(server.auth.status, AuthStatus.unreachable);

      server.offline = false;
      await tester.pump(retryEvery);
      await tester.pump();
      expect(server.auth.status, AuthStatus.signedIn);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('mở lại app thì thử ngay, không gọi chồng', (tester) async {
      final server = await open(tester);
      server.gate = Completer();
      await tester.pump(retryEvery);
      await _resume(tester);
      await _resume(tester);
      expect(server.asked, 2);

      server.offline = false;
      server.gate!.complete();
      await tester.pump();
      expect(server.auth.status, AuthStatus.signedIn);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('bỏ màn thì dừng thử lại', (tester) async {
      final server = await open(tester);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(retryEvery * 3);
      await _resume(tester);
      expect(server.asked, 1);
    });

    test('đăng xuất trong lúc đang thử lại thì không vào lại', () async {
      final server = _Server();
      await server.auth.restore();
      server
        ..offline = false
        ..gate = Completer();
      final retry = server.auth.restore(quiet: true);
      await pumpEventQueue();
      final logout = server.auth.logout();
      server.gate!.complete();
      await Future.wait([retry, logout]);
      expect(server.auth.status, AuthStatus.signedOut);
    });
  });

  test(
    'đăng xuất lúc đang đọc phiên đã lưu thì token cũ không về lại',
    () async {
      final server = _Server()..offline = false;
      final storage = _SlowStorage();
      final auth = AuthController(api: server.api, storage: storage);
      final restoring = auth.restore();
      await auth.logout();
      storage.gate.complete(
        jsonEncode({'token': 'T', 'expiresAt': '2099-01-01T00:00:00Z'}),
      );
      await restoring;
      expect(auth.status, AuthStatus.signedOut);
      expect(server.api.token, isNull);
      expect(server.asked, 0);
    },
  );

  group('đăng ký thông báo đẩy hỏng thì thử lại', () {
    late Calls calls;
    late FakePlatform platform;

    setUp(() {
      calls = Calls()..status = 500;
      platform = FakePlatform();
    });

    PushService service() => PushService(
      api: calls.api,
      platform: platform,
      platformName: 'android',
    );

    test('token mới vẫn được gửi dù lần đầu hỏng; hỏi quyền một lần', () async {
      final push = service();
      await Future.wait([push.register(), push.register()]);
      expect(calls.list, hasLength(1));
      calls.status = 204;
      platform.refresh.add('fcm-token-moi-1234567890123');
      await pumpEventQueue();
      expect(push.registered, isTrue);

      // Phiên mới thì đăng ký của phiên cũ không tính nữa.
      calls.api.token = 'T2';
      expect(push.registered, isFalse);
      await push.register();
      expect(push.registered, isTrue);
      expect(platform.prompts, 1);
    });

    Future<PushService> shell(WidgetTester tester, String role) async {
      _phone(tester);
      final auth = AuthController(api: calls.api, storage: MemoryStorage());
      final loginApi = ApiClient(
        Uri.parse('https://api.example/'),
        client: MockClient(
          (request) async => http.Response(
            jsonEncode({
              'token': 'T',
              'expiresAt': '2099-01-01T00:00:00Z',
              'staff': {
                'displayName': 'Lan',
                'mustChangePassword': false,
                'role': role,
              },
            }),
            200,
          ),
        ),
      );
      final signedIn = AuthController(api: loginApi, storage: auth.storage);
      await signedIn.login(hotelCode: 'MAU', staffCode: 'L', password: 'x');
      calls.api.token = 'T';
      final push = PushService(
        api: calls.api,
        platform: platform,
        platformName: 'android',
      );
      await tester.pumpWidget(
        MaterialApp(
          home: HomeShell(
            store: await _store([]),
            auth: signedIn,
            ring: () {},
            push: push,
          ),
        ),
      );
      return push;
    }

    int sends() => calls.list.where((c) => c.startsWith('PUT')).length;

    testWidgets('theo nhịp và khi mở lại app, tới khi được thì thôi', (
      tester,
    ) async {
      final push = await shell(tester, 'receptionist');
      await tester.pump(refreshEvery);
      expect(sends(), 1);
      await _resume(tester);
      expect(sends(), 2);
      calls.status = 204;
      await tester.pump(refreshEvery);
      expect(push.registered, isTrue);
      final done = sends();
      await tester.pump(refreshEvery);
      await _resume(tester);
      expect(sends(), done);
      expect(platform.prompts, 1);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('kế toán không đăng ký', (tester) async {
      await shell(tester, 'accountant');
      await tester.pump(refreshEvery);
      await _resume(tester);
      expect(sends(), 0);
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('giờ dọn phòng', () {
    test('lượt đã trả còn chiếm phòng tới hết giờ dọn', () async {
      final waiting = stay('w1', _at(10), _at(70));
      final later = stay('l1', _at(20), _at(80));
      final store = await _store([
        booking('a', [_out('a1', r102, left: -10, until: 20)]),
        booking('b', [waiting, later]),
      ]);
      expect(store.stateOf(r102), RoomState.cleaning);
      expect(store.roomsFor(waiting, forCheckIn: false), isNot(contains(r102)));
      expect(store.roomsFor(later, forCheckIn: false), contains(r102));
      expect(store.roomsFor(later, forCheckIn: true), isNot(contains(r102)));
    });

    test('dọn xong thì trống, khách đến muộn nhận được', () async {
      final late = stay('w1', _at(-30), _at(60));
      final store = await _store([
        booking('a', [_out('a1', r102, left: -20, until: -5)]),
        booking('b', [late]),
      ]);
      expect(store.stateOf(r102), RoomState.free);
      expect(store.roomsFor(late, forCheckIn: true), contains(r102));
    });

    test('giờ dọn của chính lượt đang xếp không được đè lượt sau', () async {
      final mine = Stay(
        id: 'm1',
        type: standard,
        stayType: StayType.hour,
        startsAt: _at(0),
        endsAt: _at(60),
        occupiedUntil: _at(90),
      );
      final store = await _store([
        booking('a', [stay('a1', _at(75), _at(120), room: r102)]),
        booking('b', [mine]),
      ]);
      expect(store.roomsFor(mine, forCheckIn: false), isNot(contains(r102)));
    });

    testWidgets('phòng cũ sau khi chuyển khách: "Giữ giờ dọn", bấm xem đơn', (
      tester,
    ) async {
      _phone(tester);
      Map<String, Object?> json(String id, String room, String status) => {
        'bookingRoomId': id,
        'roomTypeCode': 'STANDARD',
        'stayType': 'hour',
        'roomId': room,
        'status': status,
        'startsAt': '2026-12-12T13:00:00+07:00',
        'endsAt': '2026-12-12T18:00:00+07:00',
        'checkedInAt': '2026-12-12T13:00:00+07:00',
        if (status == 'checked_out') ...{
          'checkedOutAt': '2026-12-12T14:50:00+07:00',
          'occupiedUntil': '2026-12-12T15:20:00+07:00',
        },
      };
      final moved = Booking.fromJson({
        'bookingId': 'a',
        'code': 'MA-a',
        'channelName': 'Zalo',
        'createdAt': '2026-12-12T12:00:00+07:00',
        'status': 'confirmed',
        'stays': [
          json('a1', 'r102', 'checked_out'),
          {...json('a2', 'r202', 'checked_in'), 'movedFromId': 'a1'},
        ],
      });
      expect(moved.stays, hasLength(1));
      final store = await _store([moved]);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: RoomBoard(store: store)),
        ),
      );
      // Máy chủ chưa báo "Chưa dọn" (dữ liệu trước câu 101): còn giữ phút dọn.
      expect(find.text('Giữ giờ dọn'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('room-102')));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsOneWidget);
    });
  });

  group('bấm thông báo đơn mới khi đang ở chỗ khác', () {
    const newBookings = ValueKey('openNewBookings');
    late FakePlatform platform;

    Future<void> open(WidgetTester tester) async {
      _phone(tester);
      platform = FakePlatform();
      final calls = Calls();
      final push = PushService(
        api: calls.api,
        platform: platform,
        platformName: 'android',
      );
      await tester.runAsync(push.init);
      await tester.pumpWidget(
        MaterialApp(
          home: HomeShell(
            store: await _store([]),
            auth: AuthController(api: calls.api, storage: MemoryStorage()),
            ring: () {},
            push: push,
          ),
        ),
      );
    }

    Future<void> menu(WidgetTester tester, String key) async {
      await tester.tap(find.byKey(const ValueKey('moreActions')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey(key)));
      await tester.pumpAndSettle();
    }

    Future<void> notify(WidgetTester tester) async {
      platform.opened.add(null);
      await tester.pumpAndSettle();
    }

    testWidgets('màn chỉ xem cũng không tự đóng, bấm nút mới đóng', (
      tester,
    ) async {
      await open(tester);
      await menu(tester, 'roomRates');
      await notify(tester);
      expect(find.text('Bảng giá phòng'), findsOneWidget);
      await tester.tap(find.byKey(newBookings));
      await tester.pumpAndSettle();
      expect(find.byType(BookingList), findsOneWidget);
      expect(find.byKey(newBookings), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('màn đang chặn đóng: giữ màn, báo lý do', (tester) async {
      await open(tester);
      String? reason;
      late StateSetter set;
      unawaited(
        Navigator.of(tester.element(find.byType(HomeShell))).push(
          MaterialPageRoute<void>(
            builder: (_) => StatefulBuilder(
              builder: (context, setState) {
                set = setState;
                setPopBlockReason(context, reason);
                return const PopScope(
                  canPop: false,
                  child: Scaffold(body: Text('màn bận')),
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await notify(tester);
      await tester.tap(find.byKey(newBookings));
      await tester.pumpAndSettle();
      expect(find.text('màn bận'), findsOneWidget);
      expect(find.byKey(newBookings), findsOneWidget);
      expect(find.text('Đang gửi, chờ xong rồi bấm lại'), findsOneWidget);

      set(() => reason = 'Còn lượt treo');
      await tester.pump();
      await tester.tap(find.byKey(newBookings));
      await tester.pumpAndSettle();
      expect(find.text('Còn lượt treo'), findsOneWidget);
      expect(find.text('Đang gửi, chờ xong rồi bấm lại'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('hộp thoại: giữ nguyên, bấm nút mới đóng', (tester) async {
      await open(tester);
      await menu(tester, 'logout');
      await notify(tester);
      expect(find.text('Đăng xuất?'), findsOneWidget);
      await tester.tap(find.byKey(newBookings));
      await tester.pumpAndSettle();
      expect(find.text('Đăng xuất?'), findsNothing);
      expect(find.byKey(newBookings), findsNothing);
      expect(find.byType(BookingList), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('màn đang chặn đóng: bấm nút cũng giữ nguyên', (tester) async {
      await open(tester);
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      unawaited(
        navigator.push(
          MaterialPageRoute<void>(
            builder: (_) =>
                const PopScope(canPop: false, child: Text('đang gửi')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await notify(tester);
      await tester.tap(find.byKey(newBookings));
      await tester.pumpAndSettle();
      expect(find.text('đang gửi'), findsOneWidget);
      expect(find.byKey(newBookings), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('form: không đóng, tự quay lại thì nút biến mất', (
      tester,
    ) async {
      await open(tester);
      await menu(tester, 'hotelSettings');
      await notify(tester);
      expect(find.byKey(newBookings), findsOneWidget);
      expect(find.byType(BookingList), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(find.byKey(newBookings), findsNothing);
      expect(find.byType(BookingList), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  });
}
