import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:partner_app/data/api_client.dart';
import 'package:partner_app/data/front_desk_store.dart';
import 'package:partner_app/data/room_sales_api.dart';
import 'package:partner_app/data/room_sales_store.dart';
import 'package:partner_app/data/session.dart';
import 'package:partner_app/ui/audit_log_screen.dart';
import 'package:partner_app/ui/home_shell.dart';
import 'package:partner_app/ui/room_sales_screen.dart';
import 'package:partner_app/ui/room_setup_screen.dart';

import 'fake_api.dart';

/// DỮ LIỆU GIẢ.
class FakeSales implements RoomSalesApi {
  final calls = <String>[];
  final locked = <String, String>{};
  final sent = <({DateTime startsAt, DateTime endsAt, int rooms})>[];
  bool entered = false;
  int? latest = 3;
  ApiException? writeFailure;

  @override
  Future<List<RoomLock>> roomLocks() async => [
    for (final e in locked.entries)
      RoomLock(roomId: e.key, roomCode: e.value, lockedByName: 'Hà'),
  ];

  Future<void> _record(String call, void Function() apply) async {
    calls.add(call);
    if (writeFailure case final failure?) throw failure;
    apply();
  }

  @override
  Future<RoomLockResult> lockRoom(String roomId) async {
    final had = locked.containsKey(roomId);
    await _record('lock $roomId', () => locked[roomId] = roomId.substring(1));
    return RoomLockResult(
      created: !had,
      lockedAt: DateTime.utc(2026, 12, 12, 9, 30),
    );
  }

  @override
  Future<void> undoRoomLock(String roomId, DateTime lockedAt) =>
      _record('undo $roomId', () => locked.remove(roomId));

  @override
  Future<void> unlockRoom(String roomId) =>
      _record('unlock $roomId', () => locked.remove(roomId));

  @override
  Future<SaleCaps> saleCaps() async => SaleCaps(
    today: DateTime.utc(2026, 12, 12),
    types: [
      SaleCapType(
        roomTypeId: 'rt-std',
        code: 'STANDARD',
        name: 'Standard',
        latest: latest == null
            ? null
            : SaleCap(
                rooms: latest!,
                startsAt: DateTime.utc(2026, 12, 11, 8),
                endsAt: DateTime.utc(2026, 12, 12),
              ),
        enteredToday: entered,
      ),
    ],
  );

  @override
  Future<void> setSaleCap({
    required String roomTypeId,
    required DateTime startsAt,
    required DateTime endsAt,
    required int rooms,
  }) => _record('cap $roomTypeId $rooms', () {
    sent.add((startsAt: startsAt, endsAt: endsAt, rooms: rooms));
    latest = rooms;
    entered = true;
  });
}

void main() {
  final now = DateTime.utc(2026, 12, 12, 15);
  const reminder = ValueKey('saleCapReminder');
  const lockedBanner = ValueKey('lockedRooms');
  const submit = ValueKey('capSubmit-rt-std');
  const field = ValueKey('capRooms-rt-std');

  Future<void> open(
    WidgetTester tester,
    FakeSales sales, {
    String role = 'receptionist',
    Size size = const Size(600, 1000),
    FakeApi? desk,
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = FrontDeskStore(desk ?? FakeApi(), clock: () => now);
    await store.refresh();
    final staff = {
      'displayName': 'Hà',
      'mustChangePassword': false,
      'role': role,
    };
    final auth = AuthController(
      api: ApiClient(
        Uri.parse('https://api.example/'),
        client: MockClient(
          (request) async => http.Response.bytes(
            utf8.encode(
              jsonEncode(
                request.url.path == '/auth/login'
                    ? {
                        'token': 't',
                        'expiresAt': '2027-01-01T00:00:00Z',
                        'staff': staff,
                      }
                    : staff,
              ),
            ),
            200,
          ),
        ),
      ),
      storage: MemoryStorage(),
    );
    await auth.login(hotelCode: 'MAU', staffCode: 'a', password: 'x');
    await tester.pumpWidget(
      MaterialApp(
        home: HomeShell(
          store: store,
          auth: auth,
          ring: () {},
          roomSalesApi: sales,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Key key) async {
    await tester.ensureVisible(find.byKey(key));
    await tester.tap(find.byKey(key));
    await tester.pumpAndSettle();
  }

  Future<void> back(WidgetTester tester) async {
    await tester.pageBack();
    await tester.pumpAndSettle();
  }

  testWidgets('một chạm khoá, một chạm mở; màn chính báo phòng đang khoá', (
    tester,
  ) async {
    final sales = FakeSales();
    await open(tester, sales);
    expect(find.byKey(lockedBanner), findsNothing);

    await tap(tester, const ValueKey('roomSales'));
    await tap(tester, const ValueKey('lock-r101'));
    expect(sales.calls, ['lock r101']);
    expect(find.text('101 · đang khoá'), findsOneWidget);
    await back(tester);
    // Hai lời nhắc (phòng khoá, số mở bán) gộp một dòng.
    await tap(tester, const ValueKey('reminders'));
    expect(find.text('App đang ngừng bán phòng 101'), findsOneWidget);

    await tap(tester, lockedBanner);
    await tap(tester, const ValueKey('lock-r101'));
    expect(sales.calls, ['lock r101', 'unlock r101']);
    expect(find.text('101 · đang khoá'), findsNothing);
  });

  testWidgets('điền sẵn số lần trước, xác nhận tới hết hôm nay, hết nhắc', (
    tester,
  ) async {
    final sales = FakeSales();
    await open(tester, sales);
    expect(find.byKey(reminder), findsOneWidget);
    expect(find.textContaining('đã trừ khách đang ở'), findsOneWidget);

    await tap(tester, reminder);
    expect(tester.widget<TextField>(find.byKey(field)).controller!.text, '3');
    await tap(tester, submit);

    expect(sales.sent.single, (
      startsAt: now,
      endsAt: DateTime.utc(2026, 12, 13),
      rooms: 3,
    ));
    await back(tester);
    expect(find.byKey(reminder), findsNothing);
  });

  testWidgets('chưa nhập lần nào thì để trống và không gửi', (tester) async {
    final sales = FakeSales()..latest = null;
    await open(tester, sales);
    await tap(tester, reminder);
    await tap(tester, submit);

    expect(sales.calls, isEmpty);
    expect(find.text('Từ 0 đến 1000'), findsOneWidget);
  });

  testWidgets('chưa rõ kết quả: báo, tải lại, vẫn còn nhắc', (tester) async {
    final sales = FakeSales()..writeFailure = const ApiException('Mất mạng');
    await open(tester, sales);
    await tap(tester, reminder);
    await tap(tester, submit);

    expect(find.text('Chưa biết đã lưu hay chưa'), findsOneWidget);
    await tester.tap(find.text('Đã hiểu'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('staleSales')), findsNothing);
    expect(find.text('Hôm nay chưa nhập'), findsOneWidget);
  });

  testWidgets('điện thoại hẹp: màn bán trên app không tràn', (tester) async {
    final sales = FakeSales()..locked['r101'] = '101';
    await open(tester, sales, size: const Size(360, 740));
    await tap(tester, const ValueKey('reminders'));
    await tap(tester, reminder);

    expect(tester.takeException(), isNull);
  });

  testWidgets('khách sạn mới chưa có phòng: Quản lý được chỉ chỗ thêm phòng', (
    tester,
  ) async {
    await open(
      tester,
      FakeSales(),
      role: 'manager',
      desk: FakeApi(rooms: []),
    );
    expect(find.text('Khách sạn chưa có phòng nào'), findsOneWidget);
    await tap(tester, const ValueKey('addFirstRooms'));
    expect(find.byType(RoomSetupScreen), findsOneWidget);
  });

  testWidgets('khách sạn mới chưa có phòng: lễ tân chỉ thấy lời nhắn', (
    tester,
  ) async {
    await open(tester, FakeSales(), desk: FakeApi(rooms: []));
    expect(find.byKey(const ValueKey('addFirstRooms')), findsNothing);
    expect(find.textContaining('Chủ hoặc Quản lý thêm phòng'), findsOneWidget);
  });

  testWidgets('chưa có phòng thì màn khoá phòng không báo là lỗi tải', (
    tester,
  ) async {
    final desk = FrontDeskStore(FakeApi(rooms: []), clock: () => now);
    await desk.refresh();
    final sales = RoomSalesStore(FakeSales());
    await tester.pumpWidget(
      MaterialApp(
        home: RoomSalesScreen(sales: sales, desk: desk),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Chưa có phòng nào.'), findsOneWidget);
    expect(find.text('Chưa tải được danh sách phòng.'), findsNothing);
  });

  testWidgets('kế toán không thấy', (tester) async {
    final sales = FakeSales()..locked['r101'] = '101';
    await open(tester, sales, role: 'accountant');

    expect(find.byKey(const ValueKey('roomSales')), findsNothing);
    expect(find.byKey(reminder), findsNothing);
    expect(find.byKey(lockedBanner), findsNothing);
  });

  test('nhật ký có tên tiếng Việt', () {
    for (final action in [
      'room.locked',
      'room.unlocked',
      'room_type.sale_cap_set',
    ]) {
      expect(auditActionLabels, contains(action));
    }
  });

  test('gọi đúng đường dẫn và body', () async {
    final seen = <String>[];
    final api = HttpRoomSalesApi(
      ApiClient(
        Uri.parse('https://api.example/'),
        client: MockClient((request) async {
          seen.add('${request.method} ${request.url.path} ${request.body}');
          if (request.method == 'PUT') {
            return http.Response(
              '{"roomId":"r1","created":true,"lockedAt":"2026-12-12T09:00:00+07:00"}',
              200,
            );
          }
          return http.Response('{}', 200);
        }),
      ),
    );
    final made = await api.lockRoom('r1');
    expect(made.created, isTrue);
    expect(made.lockedAt, DateTime.utc(2026, 12, 12, 9));
    await api.undoRoomLock('r1', made.lockedAt!);
    await api.unlockRoom('r1');
    await api.setSaleCap(
      roomTypeId: 't',
      startsAt: DateTime.utc(2026, 12, 12, 15),
      endsAt: DateTime.utc(2026, 12, 13),
      rooms: 2,
    );
    expect(seen, [
      'PUT /room-locks/r1 {}',
      'POST /room-locks/r1/undo {"lockedAt":"2026-12-12T02:00:00.000Z"}',
      'DELETE /room-locks/r1 ',
      'POST /sale-caps {"roomTypeId":"t",'
          '"startsAt":"2026-12-12T08:00:00.000Z",'
          '"endsAt":"2026-12-12T17:00:00.000Z","rooms":2}',
    ]);
  });
}
