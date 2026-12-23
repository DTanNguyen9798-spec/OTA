import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:partner_app/data/front_desk_store.dart';
import 'package:partner_app/data/models.dart';
import 'package:partner_app/ui/full_day_banner.dart';

import 'fake_api.dart';

void main() {
  final now = DateTime.utc(2026, 12, 21, 9);
  DateTime at(int day, int hour) => DateTime.utc(2026, 12, day, hour);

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

  // Hạng Standard có 2 phòng (102, 202) trong FakeApi, Deluxe có 1 (101).
  Stay day(
    String id, {
    int from = 21,
    int to = 22,
    RoomType type = standard,
    StayStatus status = StayStatus.reserved,
  }) => typed(
    id,
    StayType.day,
    at(from, 14),
    at(to, 12),
    type: type,
    status: status,
  );
  Stay hour(
    String id, {
    int date = 21,
    RoomType type = standard,
    StayStatus status = StayStatus.reserved,
  }) => typed(
    id,
    StayType.hour,
    at(date, 10),
    at(date, 12),
    type: type,
    status: status,
  );

  Future<(FrontDeskStore, FakeApi)> load(
    List<Booking> bookings, {
    List<Room>? rooms,
  }) async {
    final api = FakeApi(bookings: bookings, rooms: rooms);
    final store = FrontDeskStore(api, clock: () => now);
    addTearDown(store.dispose);
    await store.refresh();
    return (store, api);
  }

  Future<List<FullDayAlert>> alertsOf(List<Booking> bookings) async =>
      (await load(bookings)).$1.fullDays;

  test('đơn theo ngày bằng số phòng của hạng, còn đơn giờ: cảnh báo', () async {
    final alerts = await alertsOf([
      booking('a', [day('a1'), day('a2')]),
      booking('b', [hour('b1')]),
    ]);
    expect(alerts, hasLength(1));
    final alert = alerts.single;
    expect(alert.date, DateTime.utc(2026, 12, 21));
    expect(alert.type, standard);
    expect(alert.dayStays, 2);
    expect(alert.totalRooms, 2);
    expect(alert.otherStays, 1);
  });

  test('đơn qua đêm cùng ngày cũng tính', () async {
    final alerts = await alertsOf([
      booking('a', [day('a1', type: deluxe)]),
      booking('b', [
        typed('b1', StayType.night, at(21, 22), at(22, 12), type: deluxe),
      ]),
    ]);
    expect(alerts.single.type, deluxe);
    expect(alerts.single.otherStays, 1);
  });

  test(
    'chưa đủ phòng, không có đơn giờ/đêm, khác hạng, khác ngày: không cảnh báo',
    () async {
      expect(
        await alertsOf([
          booking('a', [day('a1')]),
          booking('b', [hour('b1')]),
        ]),
        isEmpty,
      );
      expect(
        await alertsOf([
          booking('a', [day('a1'), day('a2')]),
        ]),
        isEmpty,
      );
      expect(
        await alertsOf([
          booking('a', [day('a1'), day('a2')]),
          booking('b', [hour('b1', type: deluxe)]),
          booking('c', [hour('c1', date: 23)]),
        ]),
        isEmpty,
      );
    },
  );

  test('đếm đơn đang giữ, đã xác nhận, đang ở', () async {
    final alerts = await alertsOf([
      booking('a', [day('a1')], status: BookingStatus.held),
      booking('b', [day('b1', status: StayStatus.checkedIn)]),
      booking('c', [hour('c1', status: StayStatus.checkedIn)]),
    ]);
    expect(alerts.single.dayStays, 2);
    expect(alerts.single.otherStays, 1);
  });

  test('không đếm đơn đã trả, đã huỷ, giữ chỗ hết hạn', () async {
    // Mỗi trường hợp thay một đơn theo ngày trong cặp lấp đầy: không còn đủ phòng.
    for (final excluded in [
      booking('x', [day('x1', status: StayStatus.checkedOut)]),
      booking('x', [day('x1')], status: BookingStatus.cancelled),
      booking('x', [day('x1', status: StayStatus.cancelled)]),
      booking('x', [day('x1')], status: BookingStatus.expired),
    ]) {
      expect(
        await alertsOf([
          booking('a', [day('a1')]),
          excluded,
          booking('b', [hour('b1')]),
        ]),
        isEmpty,
      );
    }
    // Đơn giờ đã trả hoặc đã huỷ cũng không tính.
    for (final excluded in [
      booking('y', [hour('y1', status: StayStatus.checkedOut)]),
      booking('y', [hour('y1')], status: BookingStatus.cancelled),
    ]) {
      expect(
        await alertsOf([
          booking('a', [day('a1'), day('a2')]),
          excluded,
        ]),
        isEmpty,
      );
    }
  });

  test(
    'đơn nhiều ngày chiếm từng ngày tới trước ngày ra; ngày đã qua bỏ',
    () async {
      final alerts = await alertsOf([
        booking('a', [
          day('a1', from: 20, to: 24),
          day('a2', from: 20, to: 24),
        ]),
        booking('b', [hour('b1', date: 20)]),
        booking('c', [hour('c1', date: 23)]),
        booking('d', [hour('d1', date: 24)]),
      ]);
      expect([for (final a in alerts) a.date], [DateTime.utc(2026, 12, 23)]);
    },
  );

  test('phòng ngừng dùng không tính vào số phòng của hạng', () async {
    final (store, _) = await load(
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

  test('cảnh báo không chặn giữ chỗ', () async {
    final (store, api) = await load([
      booking('a', [day('a1'), day('a2')]),
      booking('b', [hour('b1')]),
    ]);
    expect(store.fullDays, isNotEmpty);
    await store.holdChannelBooking(
      channel: zaloChannel,
      roomTypeIds: const ['rt-std'],
      stayType: StayType.hour,
      startsAt: at(21, 15),
      endsAt: at(21, 17),
    );
    expect(api.calls.where((c) => c.startsWith('hold ')), hasLength(1));
  });

  testWidgets('banner hiện ngày, hạng, số đếm; không hiện tên khách', (
    tester,
  ) async {
    final (store, _) = await load([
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
      find.text('21/12 · Standard · theo ngày 2/2 phòng · còn 1 đơn giờ/đêm'),
      findsOneWidget,
    );
    expect(find.textContaining('Mây'), findsNothing);
    expect(find.textContaining('Gió'), findsNothing);
  });

  testWidgets('không có cảnh báo thì banner trống', (tester) async {
    final (store, _) = await load([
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
