import 'dart:convert';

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
}) => {
  'id': 'booking-1',
  'code': '7K4M2P',
  'checkinCode': '482917',
  'hotelId': 'hotel-1',
  'hotelName': 'Khách sạn Mẫu',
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

  test('giờ gửi đi có múi giờ và đọc lại đúng thời điểm', () {
    final sent = isoWithOffset(window.start);
    expect(
      sent,
      matches(RegExp(r'^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d[+-]\d\d:\d\d$')),
    );
    expect(DateTime.parse(sent).isAtSameMomentAs(window.start), isTrue);
    final utc = DateTime.utc(2026, 12, 14, 13, 30);
    expect(DateTime.parse(isoWithOffset(utc)).isAtSameMomentAs(utc), isTrue);
  });

  test('tìm phòng: gửi đúng tham số, không gửi mã máy, giá và '
      'khoảng cách null giữ là null', () async {
    server.reply = (_) async => json([hotelJson]);
    final list = await repo.searchHotels(areaId: 'area-1', window: window);

    final q = server.last.url.queryParameters;
    expect(server.last.url.path, '/public/hotels');
    expect(q['areaId'], 'area-1');
    expect(q['stayType'], 'hour');
    expect(
      DateTime.parse(q['startsAt']!).isAtSameMomentAs(window.start),
      isTrue,
    );
    expect(q['endsAt'], isoWithOffset(window.end));
    expect(server.last.headers[ApiClient.deviceKeyHeader], isNull);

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
              'amenities': ['wifi', 'chua-biet'],
              'roomsLeft': 0,
              'priceVnd': null,
            },
          ]);
    expect((await repo.areas()).single.name, 'Quận 1');

    final offer = (await repo.offers(
      hotelId: 'hotel-1',
      window: window,
    )).single;
    expect(server.last.url.path, '/public/hotels/hotel-1/offers');
    expect(offer.roomType, roomType);
    expect(offer.roomType.name, 'Phòng đôi');
    expect(offer.price, isNull);
    expect(offer.description, isEmpty);
    expect(offer.amenities, [Amenity.wifi]);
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

  test('giữ chỗ gửi mã máy ở header, đếm ngược theo giờ máy chủ', () async {
    // Đồng hồ máy chủ nhanh hơn máy khách 1 giờ 3 phút.
    final serverNow = clock.now.add(const Duration(hours: 1, minutes: 3));
    server.reply = (_) async => json({
      'holdId': 'hold-1',
      'expiresAt': serverNow
          .add(const Duration(minutes: 9, seconds: 30))
          .toUtc()
          .toIso8601String(),
      'serverTime': serverNow.toUtc().toIso8601String(),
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
      'startsAt': isoWithOffset(window.start),
      'endsAt': isoWithOffset(window.end),
    });

    expect(h.remaining(clock.now), const Duration(minutes: 9, seconds: 30));
    expect(h.price, isNull);
    expect(h.hotelName, 'Khách sạn Mẫu');
    expect(h.roomType.name, 'Phòng đôi');
    clock.advance(const Duration(minutes: 9, seconds: 30));
    expect(h.isExpired(clock.now), isTrue);
  });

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

      // Bấm lại: máy chủ trả đúng đơn đã có.
      server.reply = (_) async => json(bookingJson());
      final b = await repo.confirmHold(holdId: 'hold-1', nickname: 'Mây Trắng');
      expect(server.last.url.path, '/public/holds/hold-1/confirm');
      expect(b.code, '7K4M2P');
      expect(b.status, BookingStatus.confirmed);
      expect(b.areaName, isNull);
      expect(b.price, isNull);
      expect(b.window.type, StayType.hour);
      expect(b.window.start, DateTime.utc(2026, 12, 14, 13, 30).toLocal());
      expect(b.window.start.isUtc, isFalse);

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
      bookingJson(status: 'cancelled', stayStatus: 'cancelled', nickname: null),
    ]);
    final list = await repo.bookings();
    expect(server.last.headers[ApiClient.deviceKeyHeader], deviceKey);
    // Sau giờ ra của đơn mẫu.
    final now = DateTime.utc(2026, 12, 14, 16).toLocal();

    final [inStay, noShow, out, cancelled] = list;
    expect(inStay.isInProgress(now), isTrue);
    expect(inStay.canCancel(now), isFalse);
    expect(noShow.bucket(now), BookingBucket.done);
    expect(noShow.label(now), 'Không đến');
    expect(out.label(now), 'Đã trả phòng');
    expect(cancelled.bucket(now), BookingBucket.cancelled);
    expect(cancelled.nickname, isNull);

    // Chưa nhận phòng, chưa qua giờ ra: huỷ được kể cả đã tới giờ vào.
    final reserved = (await () async {
      server.reply = (_) async => json([bookingJson()]);
      return repo.bookings();
    }()).single;
    final duringWindow = DateTime.utc(2026, 12, 14, 14).toLocal();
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
    server.reply = (_) async => json([bookingJson(status: 'held')]);
    await expectLater(repo.bookings(), throwsA(isA<ServerException>()));
  });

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
}
