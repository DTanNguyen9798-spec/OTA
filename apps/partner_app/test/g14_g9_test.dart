import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:partner_app/data/api_client.dart';
import 'package:partner_app/data/front_desk_store.dart';
import 'package:partner_app/data/models.dart';
import 'package:partner_app/data/staff_api.dart';
import 'package:partner_app/ui/audit_log_screen.dart';
import 'package:partner_app/ui/booking_list.dart';
import 'package:partner_app/ui/room_board.dart';

import 'fake_api.dart';

/// Danh sách kênh treo từ lúc đặt [gate].
class _SlowChannels extends FakeApi {
  _SlowChannels({super.bookings});

  Completer<void>? gate;

  @override
  Future<List<SaleChannel>> channels() async {
    await gate?.future;
    return super.channels();
  }
}

class _Audit implements StaffApi {
  ApiException? failure;

  @override
  Future<List<AuditRecord>> auditLog({
    String? before,
    int limit = auditPageSize,
  }) async {
    if (failure case final failure?) throw failure;
    return [
      AuditRecord(id: '1', at: DateTime.utc(2026, 12, 12), action: 'viec.cu'),
    ];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final now = DateTime.utc(2026, 12, 12, 15);
  DateTime at(int minutes) => now.add(Duration(minutes: minutes));
  Finder key(String value) => find.byKey(ValueKey(value));

  Future<FrontDeskStore> open(
    WidgetTester tester,
    Widget Function(FrontDeskStore) screen,
    List<Booking> bookings,
  ) async {
    tester.view
      ..physicalSize = const Size(800, 1400)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = FrontDeskStore(FakeApi(bookings: bookings), clock: () => now);
    addTearDown(store.dispose);
    await store.refresh();
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: screen(store))));
    return store;
  }

  Widget board(FrontDeskStore store) => RoomBoard(store: store);

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Booking fresh(Room room) => booking('moi', [
    stay('n1', at(120), at(240), room: room),
  ], waitingSince: at(-1));

  testWidgets('ô trống có Đơn mới: chạm mở đơn mới, vãng lai ở nút phụ', (
    tester,
  ) async {
    await open(tester, board, [fresh(r202)]);

    await tap(tester, find.text('202'));
    expect(find.text('MA-moi · Zalo'), findsOneWidget);
    await tap(tester, find.byTooltip('Đóng'));

    await tap(tester, key('room-other-202'));
    expect(key('walk-in'), findsOneWidget);
  });

  testWidgets('ô đang ở có Đơn mới: vẫn mở được đơn đang ở', (tester) async {
    await open(tester, board, [
      booking('o', [
        stay('o1', at(-30), at(90), room: r101, status: StayStatus.checkedIn),
      ]),
      fresh(r101),
    ]);

    await tap(tester, find.text('101'));
    expect(find.text('MA-moi · Zalo'), findsOneWidget);
    await tap(tester, find.byTooltip('Đóng'));

    await tap(tester, find.text('Đơn đang ở'));
    expect(find.text('MA-o · Zalo'), findsOneWidget);
  });

  testWidgets('không có Đơn mới thì ô giữ việc cũ, không có nút phụ', (
    tester,
  ) async {
    await open(tester, board, []);
    expect(key('room-other-202'), findsNothing);
    await tap(tester, key('room-202'));
    expect(key('walk-in'), findsOneWidget);
  });

  testWidgets('bộ lọc không giấu phòng quá giờ, sắp hết giờ, khách chờ', (
    tester,
  ) async {
    await open(tester, board, [
      booking('q', [
        stay('q1', at(-90), at(-5), room: r101, status: StayStatus.checkedIn),
      ]),
      booking('s', [
        stay('s1', at(-60), at(10), room: r102, status: StayStatus.checkedIn),
      ]),
      booking('c', [stay('c1', at(-10), at(60), room: r202)]),
    ]);

    await tap(tester, key('room-filter-more'));
    await tap(tester, key('floor-2'));
    expect(key('room-101'), findsOneWidget);
    expect(key('room-102'), findsOneWidget);
    expect(key('room-202'), findsOneWidget);
    expect(key('room-filter-kept'), findsOneWidget);
  });

  testWidgets('số trên chip khớp số dòng của nhóm khi có đơn mới', (
    tester,
  ) async {
    await open(tester, (store) => BookingList(store: store), [
      booking('den', [stay('d1', at(60), at(180))]),
      fresh(r202),
    ]);

    expect(find.text('Sắp đến (1)'), findsNWidgets(2));
    expect(find.text('Đơn mới chờ nhận (1)'), findsOneWidget);
    expect(find.byType(ListTile), findsNWidgets(2));

    await tap(tester, find.text('Đang ở (0)'));
    expect(find.text('Không có khách đang ở'), findsOneWidget);
    expect(find.byType(ListTile), findsOneWidget);
  });

  test('thao tác quầy không chờ danh sách kênh tải chậm', () async {
    final api = _SlowChannels(bookings: [fresh(r202)]);
    final store = FrontDeskStore(api, clock: () => now);
    addTearDown(store.dispose);
    await store.refresh();
    api.gate = Completer<void>();

    await store.acknowledge(store.bookings.first);

    expect(store.busy, isFalse);
    api.gate!.complete();
  });

  testWidgets('nhật ký tải lại hỏng thì giữ danh sách đang hiện', (
    tester,
  ) async {
    final api = _Audit();
    await tester.pumpWidget(MaterialApp(home: AuditLogScreen(api: api)));
    await tester.pumpAndSettle();
    api.failure = const ApiException('Mất mạng');

    await tap(tester, find.byTooltip('Tải lại'));

    expect(find.text('viec.cu'), findsOneWidget);
    expect(key('auditStale'), findsOneWidget);
    api.failure = null;
    await tap(tester, find.text('Thử lại'));
    expect(key('auditStale'), findsNothing);
    expect(find.text('viec.cu'), findsOneWidget);
  });
}
