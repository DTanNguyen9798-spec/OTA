import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:partner_app/data/api_client.dart';
import 'package:partner_app/data/front_desk_store.dart';
import 'package:partner_app/data/models.dart';

import 'fake_api.dart';

/// Test tự quyết lúc nào từng lần tải trả về.
class _SlowApi extends FakeApi {
  final pending = <Completer<List<Booking>>>[];

  @override
  Future<List<Booking>> bookings(DateTime from, DateTime to) {
    pending.add(Completer());
    return pending.last.future;
  }
}

void main() {
  final noon = DateTime.utc(2026, 12, 12, 12);
  late DateTime now;

  DateTime at(int minutes) => noon.add(Duration(minutes: minutes));

  Future<(FrontDeskStore, FakeApi)> load(
    List<Booking> bookings, {
    List<Room>? rooms,
  }) async {
    final api = FakeApi(bookings: bookings, rooms: rooms);
    final store = FrontDeskStore(api, clock: () => now);
    await store.refresh();
    return (store, api);
  }

  setUp(() => now = noon);

  test('tin nhắn dự phòng hết hạn mức: tải lỗi thì giữ giá trị cũ', () async {
    final (store, api) = await load([]);
    expect(store.backupAlertsPaused, isFalse);
    api.limitReached = true;
    await store.refresh();
    expect(store.backupAlertsPaused, isTrue);
    api.alertStatusFailure = const ApiException('403', statusCode: 403);
    api.limitReached = false;
    await store.refresh();
    expect(store.backupAlertsPaused, isTrue);
    expect(store.loadError, isNull);
    api.alertStatusFailure = null;
    await store.refresh();
    expect(store.backupAlertsPaused, isFalse);
  });

  test('trạng thái phòng theo giờ hiện tại', () async {
    const closed = Room(id: 'r303', code: '303', type: standard, active: false);
    final (store, _) = await load(
      [
        booking('a', [
          stay('a1', at(0), at(60), room: r102, status: StayStatus.checkedIn),
        ]),
        booking('b', [stay('b1', at(30), at(90), room: r202)]),
      ],
      rooms: [r101, r102, r202, closed],
    );

    expect(store.stateOf(r101), RoomState.free);
    expect(store.stateOf(r102), RoomState.occupied);
    expect(store.stateOf(closed), RoomState.inactive);
    now = at(61);
    expect(store.stateOf(r102), RoomState.overdue);
    expect(store.stateOf(r202), RoomState.awaiting);
  });

  test('lọc phòng: trùng giờ thì ẩn, nối giờ được, cùng hạng trước', () async {
    final overlapping = stay('x1', at(119), at(200));
    final following = stay('y1', at(120), at(200));
    final (store, _) = await load([
      booking('a', [stay('a1', at(0), at(120), room: r102)]),
      booking('x', [overlapping]),
      booking('y', [following]),
    ]);

    List<String> codes(Stay s) =>
        store.roomsFor(s, forCheckIn: false).map((r) => r.code).toList();
    expect(codes(overlapping), ['202', '101']);
    expect(codes(following), ['102', '202', '101']);
  });

  test('đơn đang giữ chỗ chỉ xác nhận hoặc huỷ được', () async {
    final s = stay('h1', at(0), at(60));
    final held = booking('h', [s], status: BookingStatus.held);
    final (store, _) = await load([held]);

    expect(store.canCheckIn(s), isFalse);
    expect(store.canAssign(s), isFalse);
    expect(store.canConfirm(held), isTrue);
    // Khách đang giữ trên app Khách: chỉ khách xác nhận được.
    final byGuest = booking(
      'g',
      [s],
      status: BookingStatus.held,
      channelCode: 'direct',
    );
    expect(store.canConfirm(byGuest), isFalse);
    expect(store.canCancel(held), isTrue);
  });

  test('giờ ra khi thêm giờ luôn vượt qua bây giờ', () async {
    final s = stay('a1', at(0), at(60), status: StayStatus.checkedIn);
    final (store, _) = await load([
      booking('a', [s]),
    ]);

    expect(store.extensionEnd(s), at(120));
    now = at(150);
    expect(store.extensionEnd(s), at(180));
  });

  test('giờ ra mặc định của qua đêm và theo ngày là 12:00', () async {
    final (store, _) = await load([]);
    now = DateTime.utc(2026, 12, 12, 23);
    expect(store.walkInEnd(StayType.night), DateTime.utc(2026, 12, 13, 12));
    now = DateTime.utc(2026, 12, 13, 2);
    expect(store.walkInEnd(StayType.night), DateTime.utc(2026, 12, 13, 12));
    now = DateTime.utc(2026, 12, 13, 11);
    expect(store.walkInEnd(StayType.day), DateTime.utc(2026, 12, 14, 12));
  });

  test('tải chồng nhau: lần trước vẫn hiện, về muộn thì không đè', () async {
    final api = _SlowApi();
    final store = FrontDeskStore(api, clock: () => now);
    final loads = [store.refresh(), store.refresh(), store.refresh()];
    List<Booking> only(String id) => [
      booking(id, [stay('${id}1', at(0), at(60))]),
    ];

    api.pending[1].complete(only('hai'));
    await loads[1];
    expect(store.bookings.single.id, 'hai');

    api.pending[0].complete(only('mot'));
    await loads[0];
    expect(store.bookings.single.id, 'hai');

    api.pending[2].complete(only('ba'));
    await loads[2];
    expect(store.bookings.single.id, 'ba');
  });

  test('tải lỗi thì giữ dữ liệu cũ và báo lỗi', () async {
    final (store, api) = await load([
      booking('a', [stay('a1', at(0), at(60))]),
    ]);

    api.loadFailure = const ApiException('Mất mạng');
    await store.refresh();

    expect(store.loadError, 'Mất mạng');
    expect(store.bookings, hasLength(1));
  });

  group('kênh bán', () {
    Booking of(String? channelCode) =>
        booking('a', [stay('a1', at(0), at(60))], channelCode: channelCode);

    test('lấy từ máy chủ: kênh mới thêm hiện, kênh tắt biến mất', () async {
      final (store, api) = await load([]);
      expect(store.channels!.map((c) => c.code), ['g2j', 'zalo']);
      expect(store.channelHasExternalCode(of('g2j')), isTrue);
      expect(store.channelHasExternalCode(of('zalo')), isFalse);

      api.channelList
        ..removeWhere((c) => c.code == 'g2j')
        ..add(
          const SaleChannel(code: 'kynp', name: 'KYNP', hasExternalCode: true),
        );
      await store.refresh();

      expect(store.channels!.map((c) => c.code), ['zalo', 'kynp']);
      expect(store.channelHasExternalCode(of('kynp')), isTrue);
      // Kênh đã tắt: chưa biết, để quầy vẫn nhập được mã cho đơn cũ.
      expect(store.channelHasExternalCode(of('g2j')), isNull);
      expect(store.channelHasExternalCode(of(null)), isNull);
    });

    test('kênh Chủ tắt không hoàn tiền: không đánh dấu thêm, vẫn bỏ được', () async {
      final api = FakeApi(
        channels: [
          SaleChannel.fromJson(const {
            'code': 'g2j',
            'name': 'G2J',
            'hasExternalCode': true,
            'nonRefundableAllowed': false,
          }),
          zaloChannel,
        ],
      );
      final store = FrontDeskStore(
        api,
        clock: () => now,
        role: () => 'receptionist',
      );
      addTearDown(store.dispose);
      await store.refresh();
      Booking marked(String code) => Booking(
        id: 'a',
        code: 'MA-a',
        channel: code,
        channelCode: code,
        createdAt: at(0),
        nonRefundable: true,
        stays: [stay('a1', at(0), at(60))],
      );
      expect(store.canMarkNonRefundable(of('g2j')), isFalse);
      expect(store.canMarkNonRefundable(marked('g2j')), isTrue);
      expect(store.canMarkNonRefundable(marked('direct')), isFalse);
      expect(store.canMarkNonRefundable(of('zalo')), isTrue);
      // Kênh không còn trong danh sách: chưa biết, máy chủ kiểm.
      expect(store.canMarkNonRefundable(of('kynp')), isTrue);
    });

    test('tải kênh hỏng: không báo lỗi, quầy vẫn có phòng và đơn', () async {
      final api = FakeApi(bookings: [of('g2j')])
        ..channelFailure = const ApiException('Mất mạng');
      final store = FrontDeskStore(api, clock: () => now);
      await store.refresh();

      expect(store.channels, isNull);
      expect(store.loadError, isNull);
      expect(store.rooms, isNotEmpty);
      expect(store.bookings, hasLength(1));
      expect(store.channelHasExternalCode(store.bookings.single), isNull);

      // Đã có danh sách thì lần hỏng sau giữ danh sách cũ.
      api.channelFailure = null;
      await store.refresh();
      api.channelFailure = const ApiException('Mất mạng');
      await store.refresh();
      expect(store.channels!.map((c) => c.code), ['g2j', 'zalo']);
    });
  });

  test('thao tác bị từ chối: báo đúng lời máy chủ rồi tải lại', () async {
    final s = stay('a1', at(0), at(60));
    final (store, api) = await load([
      booking('a', [s]),
    ]);
    api.actionFailure = const ApiException('Phòng đã kín', statusCode: 409);
    api.bookingList.clear();

    await expectLater(
      store.checkIn(s, r102),
      throwsA(
        isA<FrontDeskException>().having(
          (e) => e.message,
          'message',
          'Phòng đã kín',
        ),
      ),
    );
    expect(store.bookings, isEmpty);
    expect(store.busy, isFalse);
  });

  test('đang gửi thì không nhận thao tác thứ hai', () async {
    final s = stay('a1', at(0), at(60));
    final (store, api) = await load([
      booking('a', [s]),
    ]);

    final first = store.checkIn(s, r102);
    await expectLater(
      store.checkIn(s, r102),
      throwsA(isA<FrontDeskException>()),
    );
    await first;
    expect(api.calls, ['checkIn a1 r102']);
  });

  Booking waiting(String id, {int since = 0, int startsAt = 0}) => booking(id, [
    stay('${id}1', at(startsAt), at(startsAt + 60)),
  ], waitingSince: at(since));

  test(
    'đơn đang chờ nhận reo ngay lần tải đầu, chờ lâu nhất đứng đầu',
    () async {
      final (store, _) = await load([
        waiting('moi', since: -1),
        waiting('cu', since: -5, startsAt: 120),
        booking('quay', [stay('q1', at(0), at(60))]),
      ]);

      expect(store.newBookings.map((b) => b.id), ['cu', 'moi']);
    },
  );

  test('máy khác đã nhận thì tải lại là hết reo', () async {
    final (store, api) = await load([waiting('a')]);

    api.stopWaiting('a');
    await store.refresh();

    expect(store.newBookings, isEmpty);
  });

  test('nhận đơn: gửi lên máy chủ, tải lại hỏng cũng không reo tiếp', () async {
    final (store, api) = await load([waiting('a')]);
    api.loadFailure = const ApiException('Mất mạng');

    await store.acknowledge(store.newBookings.single);

    expect(api.calls, ['acknowledge a']);
    expect(store.newBookings, isEmpty);
  });

  test(
    'phản hồi không đọc được: nhắc xem lại, không coi là bị từ chối',
    () async {
      final s = stay('a1', at(0), at(60));
      final (store, api) = await load([
        booking('a', [s]),
      ]);
      api.actionFailure = const ApiException(
        'Máy chủ trả dữ liệu không đọc được.',
        statusCode: 200,
        errorCode: ApiException.invalidResponseCode,
      );

      await expectLater(
        store.checkIn(s, r102),
        throwsA(
          isA<FrontDeskException>().having(
            (e) => e.message,
            'message',
            allOf(contains('không đọc được'), contains('Chưa rõ')),
          ),
        ),
      );
    },
  );

  test('nhận đơn không gửi được thì vẫn reo', () async {
    final (store, api) = await load([waiting('a')]);
    api.actionFailure = const ApiException('Không kết nối được');

    await expectLater(
      store.acknowledge(store.newBookings.single),
      throwsA(isA<FrontDeskException>()),
    );

    expect(store.newBookings, hasLength(1));
  });

  group('sửa giờ lượt đã chốt', () {
    test('chỉ lượt đang ở, đã trả, không đến', () async {
      final (store, _) = await load([]);
      for (final status in StayStatus.values) {
        expect(
          store.canAmend(stay('a1', at(0), at(60), status: status)),
          {
            StayStatus.checkedIn,
            StayStatus.checkedOut,
            StayStatus.noShow,
          }.contains(status),
          reason: '$status',
        );
      }
    });

    test('chỉ gửi giờ đã đổi, lý do bỏ khoảng trắng thừa', () async {
      final s = stay('a1', at(-120), at(-60), status: StayStatus.checkedOut);
      final (store, api) = await load([
        booking('a', [s]),
      ]);

      await store.amendStay(
        s,
        reason: '  Khách ra sớm  ',
        startsAt: s.startsAt,
        endsAt: at(-90),
      );

      expect(api.calls, [
        'amend a1 Khách ra sớm null ${at(-90).toIso8601String()}',
      ]);
      expect(store.booking('a')!.stays.single.endsAt, at(-90));
    });

    test(
      'thiếu lý do, giờ chưa đổi, giờ ra không sau giờ vào: không gửi',
      () async {
        final s = stay('a1', at(-120), at(-60), status: StayStatus.noShow);
        final (store, api) = await load([
          booking('a', [s]),
        ]);

        for (final (reason, start, end, message) in [
          ('   ', s.startsAt, at(-30), 'lý do'),
          ('x' * 501, s.startsAt, at(-30), '500'),
          ('Nhầm', s.startsAt, s.endsAt, 'chưa đổi'),
          ('Nhầm', at(-60), at(-60), 'sau giờ vào'),
        ]) {
          await expectLater(
            store.amendStay(s, reason: reason, startsAt: start, endsAt: end),
            throwsA(
              isA<FrontDeskException>().having(
                (e) => e.message,
                'message',
                contains(message),
              ),
            ),
          );
        }
        expect(api.calls, isEmpty);
      },
    );

    test('mất mạng: báo chưa rõ kết quả, tải lại', () async {
      final s = stay('a1', at(-60), at(60), status: StayStatus.checkedIn);
      final (store, api) = await load([
        booking('a', [s]),
      ]);
      api
        ..actionFailure = const ApiException('Không kết nối được')
        ..failAfterWrite = true;

      await expectLater(
        store.amendStay(
          s,
          reason: 'Gia hạn',
          startsAt: s.startsAt,
          endsAt: at(120),
        ),
        throwsA(
          isA<FrontDeskException>()
              .having((e) => e.outcomeUnknown, 'outcomeUnknown', isTrue)
              .having((e) => e.message, 'message', contains('Chưa rõ')),
        ),
      );
      // Máy chủ đã ghi: danh sách tải lại thấy giờ mới.
      expect(store.booking('a')!.stays.single.endsAt, at(120));
      expect(store.busy, isFalse);
    });
  });
}
