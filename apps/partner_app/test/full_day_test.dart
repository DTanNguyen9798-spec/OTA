import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:partner_app/data/front_desk_store.dart';
import 'package:partner_app/data/models.dart';
import 'package:partner_app/ui/full_day_banner.dart';

import 'fake_api.dart';

void main() {
  final now = DateTime(2026, 12, 21, 9);
  final today = DateTime(2026, 12, 21);
  DateTime on(int day, int hour) => DateTime(2026, 12, day, hour);

  Stay typed(
    String id,
    StayType stayType,
    DateTime startsAt,
    DateTime endsAt, {
    RoomType type = standard,
    StayStatus status = StayStatus.reserved,
  }) => Stay(
    id: id,
    type: type,
    stayType: stayType,
    startsAt: startsAt,
    endsAt: endsAt,
    status: status,
  );

  // Hạng Standard có 2 phòng (102, 202) trong FakeApi.
  Stay day(String id, {int from = 21, int to = 22, StayStatus? status}) =>
      typed(
        id,
        StayType.day,
        on(from, 14),
        on(to, 12),
        status: status ?? StayStatus.reserved,
      );
  Stay hour(String id, {int date = 21, RoomType type = standard}) =>
      typed(id, StayType.hour, on(date, 10), on(date, 12), type: type);

  Future<FrontDeskStore> load(
    List<Booking> bookings, {
    List<Room>? rooms,
  }) async {
    final store = FrontDeskStore(
      FakeApi(bookings: bookings, rooms: rooms),
      clock: () => now,
    );
    addTearDown(store.dispose);
    await store.refresh();
    return store;
  }

  test('lượt theo ngày lấp hết hạng và còn khách giờ thì cảnh báo', () async {
    final store = await load([
      booking('a', [day('a1'), day('a2')], nickname: 'Mây'),
      booking('b', [hour('b1')]),
    ]);
    final alerts = store.fullDays;
    expect(alerts, hasLength(1));
    expect(alerts.single.date, today);
    expect(alerts.single.type, standard);
    expect(alerts.single.dayStays, 2);
    expect(alerts.single.totalRooms, 2);
    expect(alerts.single.otherStays, 1);
  });

  test(
    'chưa lấp hết hạng hoặc không có khách giờ/đêm thì không cảnh báo',
    () async {
      expect(
        (await load([
          booking('a', [day('a1')]),
          booking('b', [hour('b1')]),
        ])).fullDays,
        isEmpty,
      );
      expect(
        (await load([
          booking('a', [day('a1'), day('a2')]),
        ])).fullDays,
        isEmpty,
      );
      // Khách giờ khác hạng hoặc khác ngày không tính.
      expect(
        (await load([
          booking('a', [day('a1'), day('a2')]),
          booking('b', [hour('b1', type: deluxe)]),
          booking('c', [hour('c1', date: 23)]),
        ])).fullDays,
        isEmpty,
      );
    },
  );

  test('không đếm đơn đã huỷ, hết hạn, lượt đã trả, huỷ, không đến', () async {
    final store = await load([
      booking('a', [day('a1')]),
      booking('b', [day('b1')], status: BookingStatus.cancelled),
      booking('c', [day('c1')], status: BookingStatus.expired),
      booking('d', [day('d1', status: StayStatus.checkedOut)]),
      booking('e', [day('e1', status: StayStatus.noShow)]),
      booking('f', [hour('f1')]),
      booking('g', [hour('g1')], status: BookingStatus.cancelled),
    ]);
    expect(store.fullDays, isEmpty);
  });

  test('đơn đang giữ và khách đang ở đều đếm', () async {
    final store = await load([
      booking('a', [day('a1')], status: BookingStatus.held),
      booking('b', [day('b1', status: StayStatus.checkedIn)]),
      booking('c', [
        typed('c1', StayType.night, on(21, 22), on(22, 12)),
      ], status: BookingStatus.held),
    ]);
    expect(store.fullDays.single.otherStays, 1);
  });

  test(
    'lượt nhiều ngày chiếm mọi ngày tới trước ngày ra; ngày đã qua bỏ',
    () async {
      final store = await load([
        booking('a', [
          day('a1', from: 20, to: 24),
          day('a2', from: 20, to: 24),
        ]),
        booking('b', [hour('b1', date: 20)]),
        booking('c', [hour('c1', date: 23)]),
        booking('d', [hour('d1', date: 24)]),
      ]);
      expect(
        [for (final a in store.fullDays) a.date],
        [DateTime(2026, 12, 23)],
      );
    },
  );

  test('phòng ngừng dùng không tính vào số phòng của hạng', () async {
    final store = await load(
      [
        booking('a', [day('a1')]),
        booking('b', [hour('b1')]),
      ],
      rooms: [
        r101,
        r102,
        const Room(id: 'r202', code: '202', type: standard, active: false),
      ],
    );
    expect(store.fullDays.single.totalRooms, 1);
  });

  testWidgets('banner hiện ngày, hạng, số đếm, không hiện tên khách', (
    tester,
  ) async {
    final store = await load([
      booking('a', [day('a1'), day('a2')], nickname: 'Mây'),
      booking('b', [hour('b1')], nickname: 'Gió'),
    ]);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: FullDayBanner(store: store)),
      ),
    );
    expect(find.text('Full Day (1)'), findsOneWidget);
    expect(
      find.text('21/12 · Standard · theo ngày 2/2 · còn 1 giờ/đêm'),
      findsOneWidget,
    );
    expect(find.textContaining('Mây'), findsNothing);
    expect(find.textContaining('Gió'), findsNothing);
  });

  testWidgets('không có cảnh báo thì banner trống', (tester) async {
    final store = await load([
      booking('b', [hour('b1')]),
    ]);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: FullDayBanner(store: store)),
      ),
    );
    expect(find.textContaining('Full Day'), findsNothing);
  });
}
