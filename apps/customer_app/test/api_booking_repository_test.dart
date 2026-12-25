import 'dart:async';
import 'dart:convert';

import 'package:customer_app/core/hotel_time.dart';
import 'package:customer_app/data/api/api_booking_repository.dart';
import 'package:customer_app/data/api/api_client.dart';
import 'package:customer_app/data/api/device_key.dart';
import 'package:customer_app/domain/exceptions.dart';
import 'package:customer_app/domain/models.dart';
import 'package:customer_app/domain/stay_window.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'support.dart';

/// Mã máy cố định cho test (43 ký tự base64url như backend đòi).
const deviceKey = 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA';

class _Store implements SecretStore {
  @override
  Future<String?> read(String key) async => deviceKey;

  @override
  Future<void> write(String key, String value) async {}
}

/// Máy chủ giả: ghi lại mọi lời gọi, trả lời theo [reply].
class FakeServer {
  final requests = <http.Request>[];
  late Future<http.Response> Function(http.Request) reply;

  Future<http.Response> handle(http.Request r) {
    requests.add(r);
    return reply(r);
  }

  http.Request get last => requests.last;
  Map<String, Object?> get lastBody =>
      jsonDecode(last.body) as Map<String, Object?>;
}

http.Response json(Object? body, [int status = 200]) =>
    http.Response.bytes(utf8.encode(jsonEncode(body)), status);

http.Response error(int status, String code, [String message = 'Lỗi']) =>
    json({'statusCode': status, 'message': message, 'errorCode': code}, status);

const hotelJson = {
  'id': 'hotel-1',
  'name': 'Khách sạn Mẫu',
  'areaId': 'area-1',
  'areaName': 'Quận 1',
  'distanceKm': null,
  'stayTypes': ['hour', 'night', 'day'],
  'rules': {'maxHours': 8, 'bookableDays': 3, 'dayLastStartHour': 27},
  'fromPriceVnd': null,
  'roomsLeft': 4,
};

Map<String, Object?> bookingJson({
  String status = 'confirmed',
  String stayStatus = 'reserved',
  String? nickname = 'Mây Trắng',
  String? areaName = 'Quận 1',
}) => {
  'id': 'booking-1',
  'code': '7K4M2P',
  'checkinCode': '482917',
  'hotelId': 'hotel-1',
  'hotelName': 'Khách sạn Mẫu',
  'areaName': areaName,
  'roomTypeId': 'rt-1',
  'roomTypeName': 'Phòng đôi',
  'stayType': 'hour',
  'startsAt': '2026-12-14T13:30:00.000Z',
  'endsAt': '2026-12-14T15:30:00.000Z',
  'priceVnd': null,
  'nickname': nickname,
  'status': status,
  'stayStatus': stayStatus,
};

void main() {
  late FakeClock clock;
  late FakeServer server;
  late ApiBookingRepository repo;
  late StayWindow window;
  const hotel = Hotel(
    id: 'hotel-1',
    name: 'Khách sạn Mẫu',
    areaId: 'area-1',
    areaName: 'Quận 1',
    stayTypes: {StayType.hour},
  );
  const roomType = RoomType(id: 'rt-1', name: 'Phòng đôi');

  setUp(() {
    clock = FakeClock(testNow());
    server = FakeServer();
    repo = ApiBookingRepository(
      api: ApiClient(
        baseUrl: Uri.parse('http://may-chu.test'),
        client: MockClient(server.handle),
        deviceKey: DeviceKey(_Store()),
      ),
      clock: clock.call,
    );
    window = defaultWindowFor(StayType.hour, clock.now);
  });

  test('giờ theo khách sạn +07:00, không theo múi giờ của máy', () {
    expect(
      hotelIso(DateTime.utc(2026, 12, 14, 20, 30)),
      '2026-12-14T20:30:00+07:00',
    );
    // 17:00 UTC là 00:00 hôm sau ở khách sạn, máy ở múi giờ nào cũng vậy.
    expect(
      toHotelTime(DateTime.utc(2026, 12, 14, 17)),
      DateTime.utc(2026, 12, 15),
    );
    expect(
      parseHotelTime('2026-12-14T13:30:00.000Z'),
      DateTime.utc(2026, 12, 14, 20, 30),
    );
    expect(
      parseHotelTime('2026-12-14T22:30:00+09:00'),
      DateTime.utc(2026, 12, 14, 20, 30),
    );
  });

  test('địa chỉ, toạ độ, số điện thoại: đọc khi có, máy chủ cũ thiếu trường vẫn chạy', () async {
    server.reply = (_) async => json([
      hotelJson,
      {
        ...hotelJson,
        'address': '1 Đường Mẫu',
        'lat': 10.5,
        'lng': 106,
        'phone': '02800000011',
      },
      {...hotelJson, 'phone': '*100#'},
    ]);
    final list = await repo.searchHotels(areaId: 'area-1', window: window);
    expect(list[0].hotel.place.directionsUrl, isNull);
    final place = list[1].hotel.place;
    expect(place.address, '1 Đường Mẫu');
    expect(place.coordinates, '10.5,106.0');
    expect(list.map((l) => l.hotel.place.phone), [null, '02800000011', null]);

    server.reply = (_) async => json([
      bookingJson(),
      {
        ...bookingJson(),
        'hotelAddress': '2 Đường Mẫu',
        'hotelLat': null,
        'hotelPhone': '19000000',
      },
    ]);
    final bookings = await repo.bookings();
    expect(bookings[0].place.directionsUrl, isNull);
    expect(bookings[1].place.address, '2 Đường Mẫu');
    expect(bookings.map((b) => b.place.phone), [null, '19000000']);
  });

  test('tìm phòng: gửi đúng tham số, mã máy chỉ ở header, giá và '
      'khoảng cách null giữ là null', () async {
    server.reply = (_) async => json([hotelJson]);
    final list = await repo.searchHotels(areaId: 'area-1', window: window);

    final q = server.last.url.queryParameters;
    expect(server.last.url.path, '/public/hotels');
    expect(q['areaId'], 'area-1');
    expect(q['stayType'], 'hour');
    expect(q['startsAt'], '2026-12-14T20:30:00+07:00');
    expect(q['endsAt'], '2026-12-14T22:30:00+07:00');
    expect(server.last.headers[ApiClient.deviceKeyHeader], deviceKey);
    expect(server.last.url.toString(), isNot(contains(deviceKey)));

    final l = list.single;
    expect(l.hotel.name, 'Khách sạn Mẫu');
    expect(l.hotel.stayTypes, {StayType.hour, StayType.night, StayType.day});
    expect(l.hotel.rules.maxHours, 8);
    expect(l.distanceKm, isNull);
    expect(l.fromPrice, isNull);
    expect(l.roomsLeft, 4);
  });

  test('khu vực và hạng phòng theo roomTypeId + tên của khách sạn', () async {
    server.reply = (r) async => r.url.path == '/public/areas'
        ? json([
            {'id': 'area-1', 'name': 'Quận 1'},
          ])
        : json([
            {
              'roomTypeId': 'rt-1',
              'name': 'Phòng đôi',
              'description': '',
              'amenities': ['Wi-Fi', 'Ghế dài', ' ', 1],
              'roomsLeft': 0,
              'priceVnd': null,
            },
          ]);
    expect((await repo.areas()).single.name, 'Quận 1');
    expect(server.last.headers[ApiClient.deviceKeyHeader], isNull);

    final offer = (await repo.offers(
      hotelId: 'hotel-1',
      window: window,
    )).single;
    expect(server.last.url.path, '/public/hotels/hotel-1/offers');
    expect(server.last.headers[ApiClient.deviceKeyHeader], deviceKey);
    expect(offer.roomType, roomType);
    expect(offer.roomType.name, 'Phòng đôi');
    expect(offer.price, isNull);
    expect(offer.description, isEmpty);
    expect(offer.amenities, ['Wi-Fi', 'Ghế dài']);
    expect(offer.roomsLeft, 0);
  });

  test('errorCode của backend thành lỗi của app', () async {
    Future<void> expectError(
      http.Response response,
      Future<Object?> Function() call,
      Matcher matcher,
    ) async {
      server.reply = (_) async => response;
      await expectLater(call(), throwsA(matcher));
    }

    Future<Object?> offers() => repo.offers(hotelId: 'x', window: window);
    Future<Object?> hold() =>
        repo.createHold(hotel: hotel, roomType: roomType, window: window);
    Future<Object?> confirm() =>
        repo.confirmHold(holdId: 'h', nickname: 'Mây Trắng');
    Future<Object?> cancel() => repo.cancelBooking('b');

    await expectError(
      error(404, 'hotel_not_found'),
      offers,
      isA<HotelNotFoundException>(),
    );
    await expectError(
      error(400, 'invalid_window'),
      offers,
      isA<InvalidWindowException>(),
    );
    await expectError(error(409, 'sold_out'), hold, isA<SoldOutException>());
    await expectError(
      error(400, 'invalid_window'),
      hold,
      isA<InvalidWindowException>(),
    );
    await expectError(
      error(409, 'hold_expired'),
      confirm,
      isA<HoldExpiredException>(),
    );
    await expectError(
      json({'statusCode': 404, 'message': 'Không tìm thấy đơn'}, 404),
      confirm,
      isA<HoldExpiredException>(),
    );
    await expectError(
      error(400, 'invalid_nickname', 'Biệt danh không được chứa số điện thoại'),
      confirm,
      isA<InvalidNicknameException>().having(
        (e) => e.message,
        'message',
        contains('số điện thoại'),
      ),
    );
    await expectError(
      error(409, 'not_cancellable'),
      cancel,
      isA<BookingNotCancellableException>(),
    );
    await expectError(
      json({'statusCode': 404, 'message': 'Không tìm thấy đơn'}, 404),
      cancel,
      isA<BookingNotFoundException>(),
    );
  });

  group('giữ chỗ bị chặn hoặc cần xác thực', () {
    Future<Object?> hold() =>
        repo.createHold(hotel: hotel, roomType: roomType, window: window);

    Future<void> expectHoldError(http.Response response, Matcher matcher) {
      server.reply = (_) async => response;
      return expectLater(hold(), throwsA(matcher));
    }

    test('booking_restricted: báo lịch sự, không nói lý do', () async {
      await expectHoldError(
        error(403, 'booking_restricted'),
        isA<BookingRestrictedException>().having(
          (e) => e.message,
          'message',
          contains('liên hệ trực tiếp khách sạn'),
        ),
      );
    });

    test('too_many_bookings: hiện nguyên câu của máy chủ', () async {
      await expectHoldError(
        error(409, 'too_many_bookings', 'Bạn đang có 3 đơn chưa nhận phòng.'),
        isA<BookingException>().having(
          (e) => e.message,
          'message',
          'Bạn đang có 3 đơn chưa nhận phòng.',
        ),
      );
    });

    test('verification_required kèm OTP', () async {
      await expectHoldError(
        json({
          'statusCode': 403,
          'message':
              'Để đặt phòng trên app, bạn vui lòng xác thực bằng mã OTP.',
          'errorCode': 'verification_required',
          'verification': {'kind': 'otp'},
        }, 403),
        isA<VerificationRequiredException>()
            .having((e) => e.kind, 'kind', VerificationKind.otp)
            .having((e) => e.amountVnd, 'amountVnd', isNull)
            .having((e) => e.message, 'message', contains('mã OTP')),
      );
    });

    test('verification_required kèm cọc: giữ số cọc', () async {
      await expectHoldError(
        json({
          'statusCode': 403,
          'message': 'Để đặt phòng trên app, bạn vui lòng đặt cọc trước.',
          'errorCode': 'verification_required',
          'verification': {'kind': 'deposit', 'amountVnd': 100000},
        }, 403),
        isA<VerificationRequiredException>()
            .having((e) => e.kind, 'kind', VerificationKind.deposit)
            .having((e) => e.amountVnd, 'amountVnd', 100000)
            .having((e) => e.message, 'message', contains('đặt cọc')),
      );
    });

    test('verification_required thiếu hoặc lạ trường verification', () async {
      await expectHoldError(
        error(403, 'verification_required'),
        isA<VerificationRequiredException>().having(
          (e) => e.kind,
          'kind',
          VerificationKind.unknown,
        ),
      );
      await expectHoldError(
        json({
          'statusCode': 403,
          'message': 'Lỗi',
          'errorCode': 'verification_required',
          'verification': {'kind': 'chua-biet'},
        }, 403),
        isA<VerificationRequiredException>().having(
          (e) => e.kind,
          'kind',
          VerificationKind.unknown,
        ),
      );
    });

    test('verification_unavailable (503): báo thử lại, biết chắc chưa giữ '
        'chỗ', () async {
      server.reply = (_) async => error(503, 'verification_unavailable');
      try {
        await hold();
        fail('phải ném lỗi');
      } on VerificationUnavailableException catch (e) {
        expect(outcomeUnknown(e), isFalse);
        expect(e.message, contains('thử lại'));
      }
    });
  });

  test('giữ chỗ gửi mã máy ở header, đếm ngược theo giờ máy chủ', () async {
    // Đồng hồ máy chủ nhanh hơn máy khách 1 giờ 3 phút.
    final serverNow = clock.now.add(const Duration(hours: 1, minutes: 3));
    server.reply = (_) async => json({
      'holdId': 'hold-1',
      'expiresAt': serverNow
          .add(const Duration(minutes: 9, seconds: 30))
          .subtract(hotelUtcOffset)
          .toIso8601String(),
      'serverTime': serverNow.subtract(hotelUtcOffset).toIso8601String(),
      'priceVnd': null,
    });
    final h = await repo.createHold(
      hotel: hotel,
      roomType: roomType,
      window: window,
    );

    expect(server.last.method, 'POST');
    expect(server.last.url.path, '/public/holds');
    expect(server.last.headers[ApiClient.deviceKeyHeader], deviceKey);
    expect(server.last.url.toString(), isNot(contains(deviceKey)));
    expect(server.lastBody, {
      'hotelId': 'hotel-1',
      'roomTypeId': 'rt-1',
      'stayType': 'hour',
      'startsAt': hotelIso(window.start),
      'endsAt': hotelIso(window.end),
    });

    expect(h.remaining(clock.now), const Duration(minutes: 9, seconds: 30));
    expect(h.price, isNull);
    expect(h.hotelName, 'Khách sạn Mẫu');
    expect(h.roomType.name, 'Phòng đôi');
    clock.advance(const Duration(minutes: 9, seconds: 30));
    expect(h.isExpired(clock.now), isTrue);
  });

  test(
    'giữ lại đúng chỗ cũ trong lúc lệnh nhả đang chạy: chờ nhả xong mới giữ, '
    'màn cũ nhả không huỷ chỗ của màn mới',
    () async {
      final log = <String>[];
      final gate = Completer<void>();
      server.reply = (r) async {
        log.add(r.method);
        if (r.method == 'DELETE') {
          await gate.future;
          return http.Response('', 204);
        }
        final now = clock.now.subtract(hotelUtcOffset);
        return json({
          'holdId': 'hold-1',
          'expiresAt': now.add(const Duration(minutes: 10)).toIso8601String(),
          'serverTime': now.toIso8601String(),
          'priceVnd': null,
        });
      };
      Future<Hold> hold() =>
          repo.createHold(hotel: hotel, roomType: roomType, window: window);

      await hold();
      final releasing = repo.releaseHold('hold-1');
      await pumpEventQueue();
      final again = hold();
      await pumpEventQueue();
      expect(log, ['POST', 'DELETE']);
      gate.complete();
      await releasing;
      await again;
      expect(log, ['POST', 'DELETE', 'POST']);

      // Màn thứ hai giữ cùng chỗ: chỉ lần nhả cuối mới gửi lệnh.
      await hold();
      await repo.releaseHold('hold-1');
      expect(log.where((m) => m == 'DELETE'), hasLength(1));
      await repo.releaseHold('hold-1');
      expect(log.where((m) => m == 'DELETE'), hasLength(2));
    },
  );

  test('nhả chỗ gọi DELETE; 404 coi như đã nhả', () async {
    server.reply = (_) async => http.Response('', 204);
    await repo.releaseHold('hold-1');
    expect(server.last.method, 'DELETE');
    expect(server.last.url.path, '/public/holds/hold-1');
    expect(server.last.headers[ApiClient.deviceKeyHeader], deviceKey);

    server.reply = (_) async => json({'message': 'Không tìm thấy đơn'}, 404);
    await repo.releaseHold('hold-2');
  });

  test(
    'xác nhận mất phản hồi: bấm lại được, không bao giờ nhả chỗ đó',
    () async {
      final changes = <void>[];
      final sub = repo.changes.listen(changes.add);
      addTearDown(sub.cancel);

      server.reply = (r) async => throw http.ClientException('mất mạng', r.url);
      await expectLater(
        repo.confirmHold(holdId: 'hold-1', nickname: ' Mây Trắng '),
        throwsA(isA<NetworkException>()),
      );
      expect(server.lastBody, {'nickname': 'Mây Trắng'});
      await pumpEventQueue();
      expect(changes, hasLength(1), reason: 'Đơn của tôi phải tải lại');

      // Rời màn hoặc hết giờ sau đó: không gửi lệnh nhả chỗ.
      final before = server.requests.length;
      await repo.releaseHold('hold-1');
      expect(server.requests, hasLength(before));

      // Bấm lại bị chặn giữa đường (429): vẫn chưa rõ, vẫn không nhả.
      server.reply = (_) async => json({'message': 'Quá nhiều'}, 429);
      await expectLater(
        repo.confirmHold(holdId: 'hold-1', nickname: 'Mây Trắng'),
        throwsA(isA<BookingException>()),
      );
      await repo.releaseHold('hold-1');
      expect(server.last.url.path, '/public/holds/hold-1/confirm');

      // Bấm lại: máy chủ trả đúng đơn đã có.
      server.reply = (_) async => json(bookingJson(areaName: null));
      final b = await repo.confirmHold(holdId: 'hold-1', nickname: 'Mây Trắng');
      expect(server.last.url.path, '/public/holds/hold-1/confirm');
      expect(b.code, '7K4M2P');
      expect(b.status, BookingStatus.confirmed);
      expect(b.areaName, isNull);
      expect(b.price, isNull);
      expect(b.window.type, StayType.hour);
      expect(b.window.start, DateTime.utc(2026, 12, 14, 20, 30));
      expect(b.window.end, DateTime.utc(2026, 12, 14, 22, 30));

      // Đã thành đơn thì càng không nhả.
      await repo.releaseHold('hold-1');
      expect(server.last.url.path, '/public/holds/hold-1/confirm');
    },
  );

  test('xác nhận bị từ chối chắc chắn thì nhả chỗ được', () async {
    server.reply = (_) async => error(409, 'hold_expired');
    await expectLater(
      repo.confirmHold(holdId: 'hold-1', nickname: 'Mây Trắng'),
      throwsA(isA<HoldExpiredException>()),
    );
    server.reply = (_) async => http.Response('', 204);
    await repo.releaseHold('hold-1');
    expect(server.last.method, 'DELETE');
  });

  test('biệt danh sai bị chặn trước khi gửi', () async {
    server.reply = (_) async => fail('không được gọi máy chủ');
    await expectLater(
      repo.confirmHold(holdId: 'hold-1', nickname: '0901 234 567'),
      throwsA(isA<InvalidNicknameException>()),
    );
    expect(server.requests, isEmpty);
  });

  test('đơn của tôi: trạng thái đơn và lượt ở của backend', () async {
    server.reply = (_) async => json([
      bookingJson(stayStatus: 'checked_in'),
      bookingJson(stayStatus: 'no_show'),
      bookingJson(stayStatus: 'checked_out'),
      bookingJson(
        status: 'cancelled',
        stayStatus: 'cancelled',
        nickname: null,
        areaName: null,
      ),
    ]);
    final list = await repo.bookings();
    expect(server.last.headers[ApiClient.deviceKeyHeader], deviceKey);
    // Sau giờ ra của đơn mẫu.
    final now = DateTime.utc(2026, 12, 14, 23);

    final [inStay, noShow, out, cancelled] = list;
    expect(inStay.isInProgress(now), isTrue);
    expect(inStay.canCancel(now), isFalse);
    expect(noShow.bucket(now), BookingBucket.done);
    expect(noShow.label(now), 'Không đến');
    expect(out.label(now), 'Đã trả phòng');
    expect(cancelled.bucket(now), BookingBucket.cancelled);
    expect(cancelled.nickname, isNull);
    expect(inStay.areaName, 'Quận 1');
    expect(cancelled.areaName, isNull);

    // Chưa nhận phòng, chưa qua giờ ra: huỷ được kể cả đã tới giờ vào.
    final reserved = (await () async {
      server.reply = (_) async => json([bookingJson()]);
      return repo.bookings();
    }()).single;
    final duringWindow = DateTime.utc(2026, 12, 14, 21);
    expect(reserved.canCancel(duringWindow), isTrue);
    expect(reserved.isInProgress(duringWindow), isFalse);
  });

  test('huỷ đơn trả đơn đã huỷ và báo danh sách đổi', () async {
    final changes = <void>[];
    final sub = repo.changes.listen(changes.add);
    addTearDown(sub.cancel);
    server.reply = (_) async =>
        json(bookingJson(status: 'cancelled', stayStatus: 'cancelled'));
    final b = await repo.cancelBooking('booking-1');
    expect(server.last.url.path, '/public/bookings/booking-1/cancel');
    expect(b.isCancelled, isTrue);
    await pumpEventQueue();
    expect(changes, hasLength(1));
  });

  test('phản hồi sai dạng thành lỗi máy chủ, không làm vỡ app', () async {
    server.reply = (_) async => json({'khong': 'phai danh sach'});
    await expectLater(repo.bookings(), throwsA(isA<ServerException>()));
    // Một đơn sai dạng không làm mất các đơn còn lại.
    server.reply = (_) async => json([
      bookingJson(status: 'held'),
      {'id': 1},
      bookingJson(),
    ]);
    expect(await repo.bookings(), hasLength(1));
  });

  test(
    'đơn có trạng thái lượt ở lạ bị bỏ qua, không hiện trong danh sách',
    () async {
      server.reply = (_) async =>
          json([bookingJson(stayStatus: 'trang_thai_la'), bookingJson()]);
      final list = await repo.bookings();
      expect(list, hasLength(1));
      expect(list.single.stayStatus, StayStatus.reserved);

      server.reply = (_) async =>
          json([bookingJson(stayStatus: 'trang_thai_la')]);
      expect(await repo.bookings(), isEmpty);
    },
  );

  test('lỗi không lộ mã máy hay biệt danh', () async {
    final errors = <Object>[];
    for (final reply in <Future<http.Response> Function(http.Request)>[
      (r) async => throw http.ClientException('x $deviceKey', r.url),
      (_) async => json({'message': 'Mây Trắng $deviceKey'}, 500),
      (_) async => http.Response('<html>', 502),
    ]) {
      server.reply = reply;
      try {
        await repo.confirmHold(holdId: 'hold-1', nickname: 'Mây Trắng');
      } catch (e) {
        errors.add(e);
      }
    }
    expect(errors, hasLength(3));
    for (final e in errors) {
      expect(e.toString(), isNot(contains(deviceKey)));
      expect(e.toString(), isNot(contains('Mây Trắng')));
    }
  });

  for (final status in [400, 401, 422, 429]) {
    test(
      'xác nhận bị $status: chắc chắn chưa thành đơn, nhả chỗ được',
      () async {
        final changes = <void>[];
        final sub = repo.changes.listen(changes.add);
        addTearDown(sub.cancel);
        server.reply = (_) async => json({'message': 'Bị từ chối'}, status);
        await expectLater(
          repo.confirmHold(holdId: 'hold-1', nickname: 'Mây Trắng'),
          throwsA(
            isA<BookingException>().having(outcomeUnknown, 'chưa rõ', isFalse),
          ),
        );
        await pumpEventQueue();
        expect(changes, isEmpty);
        server.reply = (_) async => http.Response('', 204);
        await repo.releaseHold('hold-1');
        expect(server.last.method, 'DELETE');
      },
    );
  }

  test('xác nhận thành công mà phản hồi sai dạng: vẫn báo danh sách đổi, '
      'không nhả chỗ', () async {
    final changes = <void>[];
    final sub = repo.changes.listen(changes.add);
    addTearDown(sub.cancel);
    server.reply = (_) async => json({'khong': 'phai don'});
    await expectLater(
      repo.confirmHold(holdId: 'hold-1', nickname: 'Mây Trắng'),
      throwsA(isA<ServerException>().having(outcomeUnknown, 'chưa rõ', isTrue)),
    );
    await pumpEventQueue();
    expect(changes, hasLength(1));
    final before = server.requests.length;
    await repo.releaseHold('hold-1');
    expect(server.requests, hasLength(before));

    server.reply = (_) async => json({'khong': 'phai don'});
    await expectLater(
      repo.cancelBooking('booking-1'),
      throwsA(isA<ServerException>()),
    );
    await pumpEventQueue();
    expect(changes, hasLength(2));
  });

  test('biệt danh có ký tự điều khiển bị chặn trước khi gửi', () async {
    server.reply = (_) async => fail('không được gọi máy chủ');
    for (final name in ['Mây\nTrắng', 'Mây\tTrắng', 'Mây\u0000']) {
      await expectLater(
        repo.confirmHold(holdId: 'hold-1', nickname: name),
        throwsA(isA<InvalidNicknameException>()),
      );
    }
    expect(server.requests, isEmpty);
  });

  test('kho mã máy lỗi thành lỗi của app, không kèm lỗi gốc', () async {
    final broken = ApiBookingRepository(
      api: ApiClient(
        baseUrl: Uri.parse('http://may-chu.test'),
        client: MockClient(server.handle),
        deviceKey: DeviceKey(_BrokenStore()),
      ),
      clock: clock.call,
    );
    await expectLater(
      broken.bookings(),
      throwsA(
        isA<DeviceKeyException>().having(
          (e) => e.toString(),
          'text',
          isNot(contains('keystore')),
        ),
      ),
    );
    expect(server.requests, isEmpty);

    // Tìm phòng không cần mã máy: vẫn chạy, chỉ là không kèm mã.
    server.reply = (_) async => json([hotelJson]);
    expect(
      await broken.searchHotels(areaId: 'area-1', window: window),
      hasLength(1),
    );
    expect(server.last.headers[ApiClient.deviceKeyHeader], isNull);
  });

  test('quy tắc ô chọn giờ: mức rộng nhất của khách sạn đã tải', () async {
    expect((await repo.searchRules()).maxHours, 8);
    server.reply = (_) async => json([
      hotelJson,
      {
        ...hotelJson,
        'id': 'hotel-2',
        'rules': {'maxHours': 12, 'bookableDays': 7, 'dayLastStartHour': 22},
      },
    ]);
    await repo.searchHotels(areaId: 'area-1', window: window);
    final rules = await repo.searchRules();
    expect(rules.maxHours, 12);
    expect(rules.bookableDays, 7);
    expect(rules.dayLastStartHour, 27);
  });

  test(
    'quy tắc ô chọn giờ: mức mặc định lấy từ /public/rules, nhớ sau lần đầu',
    () async {
      server.reply = (_) async =>
          json({'maxHours': 10, 'bookableDays': 5, 'dayLastStartHour': 26});
      final rules = await repo.searchRules();
      expect(server.last.url.path, '/public/rules');
      expect(rules.maxHours, 10);
      expect(rules.bookableDays, 5);
      expect(rules.dayLastStartHour, 26);
      await repo.searchRules();
      expect(server.requests, hasLength(1));
    },
  );

  test('quy tắc ô chọn giờ: backend cũ chưa có route thì dùng mức ghi cứng, thử lại lần sau', () async {
    server.reply = (_) async => error(404, 'NOT_FOUND');
    final rules = await repo.searchRules();
    expect(rules.maxHours, const BookingRules().maxHours);
    server.reply = (_) async => json({'maxHours': 10});
    expect((await repo.searchRules()).maxHours, 10);
    expect(server.requests, hasLength(2));
  });

  test(
    'quy tắc ô chọn giờ: giá trị 0, âm hoặc quá lớn thì rơi về mặc định',
    () async {
      server.reply = (_) async =>
          json({'maxHours': 0, 'bookableDays': -3, 'dayLastStartHour': 999});
      final rules = await repo.searchRules();
      const d = BookingRules();
      expect(rules.maxHours, d.maxHours);
      expect(rules.bookableDays, d.bookableDays);
      expect(rules.dayLastStartHour, d.dayLastStartHour);
    },
  );

  test('bản nối API không phải dữ liệu mẫu', () {
    expect(repo.isSample, isFalse);
  });
}

class _BrokenStore implements SecretStore {
  @override
  Future<String?> read(String key) async => throw Exception('keystore hỏng');

  @override
  Future<void> write(String key, String value) async {}
}
