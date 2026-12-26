import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:partner_app/data/api_client.dart';
import 'package:partner_app/data/cash_shift_api.dart';
import 'package:partner_app/data/channel_closing_api.dart';
import 'package:partner_app/data/daily_report_api.dart';
import 'package:partner_app/data/front_desk_api.dart';
import 'package:partner_app/data/front_desk_store.dart';
import 'package:partner_app/data/guest_lookup_api.dart';
import 'package:partner_app/data/hotel_settings_api.dart';
import 'package:partner_app/data/hotel_time.dart';
import 'package:partner_app/data/inbound_emails_api.dart';
import 'package:partner_app/data/models.dart';
import 'package:partner_app/data/payment_reviews_api.dart';
import 'package:partner_app/data/payments_api.dart';
import 'package:partner_app/data/room_rates_api.dart';
import 'package:partner_app/data/room_sales_api.dart';
import 'package:partner_app/data/room_setup_api.dart';
import 'package:partner_app/data/settlements_api.dart';
import 'package:partner_app/data/staff_api.dart';
import 'package:partner_app/data/stay_guest_api.dart';
import 'package:partner_app/demo/demo_app.dart';
import 'package:partner_app/demo/demo_backend.dart';

void main() {
  DemoBackend backend() => DemoBackend(
    jsonDecode(File('assets/demo/demo_data.json').readAsStringSync())
        as Map<String, Object?>,
  );

  Future<DemoBackend> open(WidgetTester tester, Size size) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final server = backend();
    await tester.pumpWidget(createDemoApp('', backend: server));
    await settle(tester);
    return server;
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  }

  test(
    'dọn 0 phút: trả muộn như trước câu 103, gửi lại lệnh trả không đổi gì',
    () async {
      final server = backend();
      final client = ApiClient(
        Uri.parse('https://demo.invalid/'),
        client: MockClient(server.handle),
      );
      await HttpHotelSettingsApi(client).updateCleaningMinutes(0);
      final store = FrontDeskStore(
        HttpFrontDeskApi(client),
        payments: HttpPaymentsApi(client),
        role: () => 'owner',
      );
      await store.refresh();
      Room room(String code) => store.rooms.firstWhere((r) => r.code == code);
      final late = store.currentStay(room('502'))!;
      expect(late.isOverdue(store.now), isTrue);
      expect(await store.checkOut(late), isFalse);
      final vacated = store.bookings
          .expand((b) => [...b.stays, ...b.vacated])
          .firstWhere((s) => s.id == late.id);
      // Phòng trống từ giờ ra hẹn (không giữ thêm), vẫn nhắc "Chưa dọn", không dọn gấp.
      expect(vacated.occupiedUntil!.isAtSameMomentAs(late.endsAt), isTrue);
      expect(store.stateOf(room('502')), RoomState.uncleaned);
      expect(store.canWalkIn(room('502')), isTrue);
      expect(store.needsRushCleaning(room('502')), isFalse);
      final checkedOutAt = vacated.checkedOutAt;
      expect(await HttpFrontDeskApi(client).checkOut(late.id), isFalse);
      await store.refresh();
      expect(
        store.bookings
            .expand((b) => [...b.stays, ...b.vacated])
            .firstWhere((s) => s.id == late.id)
            .checkedOutAt,
        checkedOutAt,
      );
      expect(server.unhandled, isEmpty);
    },
  );

  test('thao tác đổi trạng thái trong bộ nhớ, JSON đọc được', () async {
    final server = backend();
    final client = ApiClient(
      Uri.parse('https://demo.invalid/'),
      client: MockClient(server.handle),
    );
    final store = FrontDeskStore(
      HttpFrontDeskApi(client),
      payments: HttpPaymentsApi(client),
      role: () => 'owner',
    );
    await store.refresh();
    expect(store.loadError, isNull);
    expect(store.rooms, hasLength(18));
    Room room(String code) => store.rooms.firstWhere((r) => r.code == code);
    expect(store.stateOf(room('502')), RoomState.overdue);
    expect(store.stateOf(room('304')), RoomState.cleaning);
    expect(store.endingSoon, hasLength(2));

    final fresh = store.newBookings.single;
    await store.acknowledge(fresh);
    expect(store.newBookings, isEmpty);

    final awaiting = store.nextStay(room('201'))!;
    await store.checkIn(awaiting, room('201'));
    expect(store.stateOf(room('201')), RoomState.occupied);
    expect(await store.checkOut(store.currentStay(room('201'))!), isFalse);
    // Câu 101: A: chưa bấm "Đã dọn xong" thì nhắc "Chưa dọn"; bấm rồi thì còn giữ phút dọn.
    expect(store.stateOf(room('201')), RoomState.uncleaned);
    await store.markCleaned(room('201'));
    expect(store.stateOf(room('201')), RoomState.cleaning);
    expect(room('201').cleaning, isNull);

    // Đơn G2J hôm qua quầy quên nhận phòng: Chủ bấm "Khách đã ở xong".
    final missed = store.bookings
        .expand((b) => b.stays)
        .firstWhere(store.canCompleteMissedStay);
    final stayedIn = store.roomsForStayed(missed).first;
    // Danh sách quầy chỉ giữ 24 giờ: sau 11:00 thì đơn đã chốt rời danh sách, nên mở riêng.
    final opened = store.openBooking(store.bookingOf(missed).id);
    await store.reloadOpened(opened);
    await store.completeMissedStay(missed, stayedIn, reason: 'Quên nhận');
    final done = store.bookingOf(missed).stays.single;
    expect(done.status, StayStatus.checkedOut);
    expect(done.roomCode, stayedIn.code);
    expect(done.checkedInAt, missed.startsAt);
    expect(done.checkedOutAt, missed.endsAt);
    store.closeBooking(opened);
    expect(
      store.bookings.expand((b) => b.stays).where(store.canCompleteMissedStay),
      isEmpty,
    );

    await store.walkIn(room('204'), stayType: StayType.hour);
    expect(store.stateOf(room('204')), RoomState.occupied);
    await store.moveRoom(store.currentStay(room('204'))!, room('402'));
    expect(store.stateOf(room('402')), RoomState.occupied);
    expect(store.stateOf(room('204')), RoomState.uncleaned);
    await store.extend(
      store.currentStay(room('402'))!,
      store.extensionEnd(store.currentStay(room('402'))!),
    );

    final held = await store.holdChannelBooking(
      channel: store.entryChannels!.firstWhere((c) => c.code == 'g2j'),
      roomTypeIds: ['rt-std'],
      stayType: StayType.hour,
      startsAt: hotelNow().add(const Duration(hours: 5)),
      endsAt: hotelNow().add(const Duration(hours: 7)),
    );
    await store.confirmHeld(held.bookingId, externalCode: 'G2J-1');
    expect(store.booking(held.bookingId)!.externalCode, 'G2J-1');

    final payments = store.payments!;
    final booking = store.bookingOf(store.currentStay(room('402'))!);
    final before = await payments.list(booking.id);
    await payments.setPrice(
      booking.id,
      listPriceVnd: 500000,
      hotelDiscountVnd: 0,
      channelDiscountVnd: 0,
      expected: before.price,
    );
    await payments.record(
      booking.id,
      requestId: newRequestId(),
      kind: 'booking',
      method: 'banking',
      amountVnd: 500000,
    );
    final after = await payments.list(booking.id);
    expect(after.price.guestTotalVnd, 500000);
    expect(after.collectedBookingVnd, 500000);
    await payments.correct(
      booking.id,
      requestId: newRequestId(),
      correctsId: after.payments.single.id,
      method: 'cash',
      amountVnd: 100000,
    );
    // Hoàn tiền mặt vào két đang mở; phiếu kết ca kèm khoản đó và mã đơn.
    final shifts = HttpCashShiftApi(client);
    final slip = await shifts.close(
      requestId: newRequestId(),
      openingCashVnd: 100000,
      countedCashVnd: 0,
      seen: await shifts.current(),
      note: 'Khớp',
    );
    expect(slip.note, 'Khớp');
    final cash = await shifts.payments(slip.id);
    expect(cash.single.amountVnd, -100000);
    expect(cash.single.bookingCode, booking.code);
    expect(await shifts.payments(slip.id, after: cash.single.id), isEmpty);

    final reviews = HttpPaymentReviewsApi(client);
    final queue = await reviews.queue();
    expect(queue.items, isNotEmpty);
    await reviews.approve(
      requestId: newRequestId(),
      items: [
        ReviewDecision(
          paymentId: queue.items.first.paymentId,
          receivedVnd: queue.items.first.expectedVnd,
          outcome: 'matched',
          expectedReviewedAt: null,
          expectedVnd: queue.items.first.expectedVnd,
        ),
      ],
    );
    await reviews.queue(status: 'reviewed');

    final rates = HttpRoomRatesApi(client);
    final type = (await rates.roomRates()).first;
    await rates.updateRoomRate(type.roomTypeId, type.rate!, expected: null);
    await rates.createRateRule(
      RateRuleInput(
        roomTypeId: type.roomTypeId,
        name: 'Cuối tuần',
        weekdays: [6, 7],
        rate: type.rate!,
      ),
    );
    final rule = (await rates.rateRules()).single;
    await rates.updateRateRule(
      rule.id,
      rule,
      expectedUpdatedAt: rule.updatedAt,
    );
    await rates.deleteRateRule(rule.id, expectedUpdatedAt: rule.updatedAt);
    await rates.deleteRoomRate(type.roomTypeId, expected: type.rate!);

    final closing = HttpChannelClosingApi(client);
    await closing.thresholds();
    expect((await closing.updateThreshold('zalo', 100)).threshold, 100);
    expect(await closing.closeAlerts(), isNotEmpty);

    final settings = HttpHotelSettingsApi(client);
    final rules = await settings.bookingRules();
    await settings.updateBookingRules(maxHours: rules.maxHours);
    await settings.updateCleaningMinutes(await settings.cleaningMinutes());
    await settings.guestPrivacy();
    await settings.updateGuestPrivacy(anonymous: false);
    await settings.alertContacts();
    await settings.addAlertContact(label: 'Ca đêm', phone: '000000');
    await settings.removeAlertContact(
      (await settings.alertContacts()).contacts.single.id,
    );
    await settings.updateAlertEnabled(enabled: true);
    await settings.updateAlertDailyLimit(10);
    await settings.ackStats(days: 30);
    final month = hotelNow().toIso8601String().substring(0, 7);
    await settings.lateAcks(month);
    final areas = await settings.areas();
    await settings.assignHotelArea(areas.last.id);
    await settings.unassignHotelArea();
    await settings.hotelArea();
    await settings.nonRefundableChannels();
    await settings.updateNonRefundableChannel('g2j', enabled: false);

    final sales = HttpRoomSalesApi(client);
    await sales.lockRoom(room('503').id);
    expect((await sales.roomLocks()).single.roomCode, '503');
    await sales.unlockRoom(room('503').id);
    await sales.setSaleCap(
      roomTypeId: 'rt-std',
      startsAt: hotelNow(),
      endsAt: hotelNow().add(const Duration(days: 1)),
      rooms: 3,
    );
    await sales.saleCaps();

    final settlements = HttpSettlementsApi(client);
    await settlements.g2j(month: month, half: 1);
    await settlements.g2j(month: month, half: 2);
    await settlements.channels(from: '$month-01', to: '$month-28');
    final period = (await settlements.periods(month: month)).first;
    await settlements.lockPeriod(period);
    await settlements.unlockPeriod(period, reason: 'thử');

    // Đơn hai hôm trước: không có trong danh sách của quầy, mở riêng rồi sửa được.
    final old = store.openBooking('bk-18');
    await store.reloadOpened(old);
    expect(old.booking!.code, 'MV7L4R');
    expect(store.bookings.map((b) => b.id), isNot(contains('bk-18')));
    await store.setCancelledBy(old.booking!, CancelledBy.hotel);
    expect(old.booking!.cancelledBy, CancelledBy.hotel);
    store.closeBooking(old);

    final staff = HttpStaffApi(client);
    await staff.list();
    final added = await staff.create(
      code: 'LT3',
      displayName: 'Lễ tân mới',
      role: 'receptionist',
    );
    await staff.update(added.staff.id, isActive: false);
    await staff.resetPassword(added.staff.id);
    await staff.revokeSessions(added.staff.id);
    await staff.setPermission(
      added.staff.id,
      'approve_payments',
      granted: true,
    );
    await staff.setPermission(
      added.staff.id,
      'approve_payments',
      granted: false,
    );
    await staff.auditLog();

    final guests = HttpStayGuestApi(client);
    final stayId = store.currentStay(room('101'))!.id;
    final guest = await guests.create(stayId, {
      for (final f in stayGuestFields) f: null,
    });
    await guests.list(stayId);
    await guests.view(guest.id);
    await guests.update(guest.id, guest.profile);
    await guests.declare(guest.id);
    await guests.pending();
    await guests.pending(past: true);
    await guests.delete(guest.id);

    await HttpGuestLookupApi(client).search('mèo');
    final mail = HttpInboundEmailsApi(client);
    await mail.raw((await mail.list()).items.first.id);
    await mail.markHandled((await mail.list()).items.first.id);
    await mail.list(handled: true);

    expect(server.unhandled, isEmpty);
    store.dispose();
  });

  testWidgets('mở thẳng vào app, đi qua các màn không lỗi', (tester) async {
    // Cao hơn vì sơ đồ phòng có thêm hàng lọc và giờ ra.
    final server = await open(tester, const Size(1400, 1400));
    expect(find.text(demoBannerText), findsOneWidget);
    expect(find.text('Lễ tân · Khách sạn mẫu'), findsOneWidget);
    for (final label in [
      'Quá giờ',
      'Sắp hết giờ',
      'Chưa dọn',
      'Giữ giờ dọn',
      'Chờ khách',
      'Đã dọn xong',
    ]) {
      expect(find.text(label), findsWidgets, reason: label);
    }

    for (final tab in ['Đơn', 'Theo giờ', 'Phòng']) {
      await tester.tap(find.text(tab).last);
      await settle(tester);
      expect(tester.takeException(), isNull, reason: tab);
    }

    for (final key in [
      'roomSales',
      'channelBooking',
      'guestLookup',
      'stayDeclarations',
      'hotelSettings',
      'roomRates',
      'staffManage',
      'paymentReviews',
      'inboundEmails',
      'dailyReport',
      'cashShift',
      'cashShifts',
      'settlements',
      'auditLog',
    ]) {
      await tester.tap(find.byKey(ValueKey(key)));
      await settle(tester);
      expect(tester.takeException(), isNull, reason: key);
      expect(find.textContaining('Dữ liệu từ máy chủ'), findsNothing);
      tester
          .state<NavigatorState>(find.byType(Navigator).first)
          .popUntil((route) => route.isFirst);
      await settle(tester);
    }
    expect(server.unhandled, isEmpty);
    await close(tester);
  });

  test(
    'báo cáo ngày: không đến theo giờ hẹn sớm nhất, bỏ đơn có khách đến',
    () async {
      Map<String, Object?> stay(String start, String end, String status) => {
        'type': 'STANDARD',
        'start': start,
        'end': end,
        'status': status,
      };
      final data = jsonDecode(
        File('assets/demo/demo_data.json').readAsStringSync(),
      ) as Map<String, Object?>;
      data['bookings'] = [
        {
          'code': 'A',
          'channel': 'zalo',
          'stays': [
            stay('D-1 01:00', 'D-1 03:00', 'no_show'),
            stay('D-2 23:00', 'D-1 01:00', 'no_show'),
          ],
        },
        {
          'code': 'B',
          'channel': 'zalo',
          'stays': [
            stay('D-2 09:00', 'D-2 10:00', 'no_show'),
            {...stay('D-2 09:00', 'D-2 10:00', 'checked_out'), 'room': '101'},
          ],
        },
      ];
      final api = HttpDailyReportApi(
        ApiClient(
          Uri.parse('https://demo.invalid/'),
          client: MockClient(DemoBackend(data).handle),
        ),
      );
      String day(int back) => hotelNow()
          .subtract(Duration(days: back))
          .toIso8601String()
          .substring(0, 10);
      expect((await api.daily(day(2))).noShow, 1);
      expect((await api.daily(day(1))).noShow, 0);
    },
  );

  test('mô tả hạng: bản đang thấy đã cũ thì 409', () async {
    final api = HttpRoomSetupApi(
      ApiClient(
        Uri.parse('https://demo.invalid/'),
        client: MockClient(backend().handle),
      ),
    );
    final seen = (await api.roomTypes()).first;
    await api.updateRoomTypeInfo(seen: seen, description: 'Người thứ nhất');
    // Gửi lại đúng nội dung đã lưu thì không 409.
    await api.updateRoomTypeInfo(seen: seen, description: 'Người thứ nhất');
    await expectLater(
      api.updateRoomTypeInfo(seen: seen, description: 'Người thứ hai'),
      throwsA(
        isA<ApiException>().having(
          (e) => e.errorCode,
          'errorCode',
          roomTypeInfoChanged,
        ),
      ),
    );
    expect((await api.roomTypes()).first.description, 'Người thứ nhất');
  });

  testWidgets('bấm dòng đối soát thì mở chi tiết đơn', (tester) async {
    final server = await open(tester, const Size(1400, 1400));
    await tester.tap(find.byKey(const ValueKey('settlements')));
    await settle(tester);
    // Đơn MT6P2V ra hôm nay nên kỳ mặc định luôn có ít nhất một dòng.
    final line = find.byWidgetPredicate(
      (w) =>
          w is InkWell &&
          w.key is ValueKey<String> &&
          (w.key! as ValueKey<String>).value.startsWith('line-'),
    );
    await tester.tap(line.first);
    await settle(tester);
    expect(find.byKey(const ValueKey('booking-menu')), findsOneWidget);
    expect(tester.takeException(), isNull);
    expect(server.unhandled, isEmpty);
    await close(tester);
  });

  testWidgets('điện thoại: nhận đơn và mở phòng', (tester) async {
    final server = await open(tester, const Size(390, 800));
    expect(tester.takeException(), isNull);
    await tester.tap(find.textContaining('Nhận đơn').first);
    await settle(tester);
    expect(find.textContaining('Nhận đơn'), findsNothing);
    final tile = find.byKey(const ValueKey('room-403'));
    // Sơ đồ chỉ dựng ô gần màn hình: cuộn tới phòng cần mở.
    await tester.scrollUntilVisible(
      tile,
      100,
      scrollable: find
          .ancestor(
            of: find.byKey(const ValueKey('room-status-filters')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await settle(tester);
    await tester.tap(tile);
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(server.unhandled, isEmpty);
    await close(tester);
  });
}

/// Có đồng hồ đếm giây nên không dùng `pumpAndSettle`.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}
