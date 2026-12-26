import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:partner_app/config.dart';
import 'package:partner_app/data/api_client.dart';
import 'package:partner_app/data/front_desk_api.dart';
import 'package:partner_app/data/models.dart';

final base = Uri.parse('https://api.example/');

http.Response reply(Object? body, [int status = 200]) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  status,
  headers: {'content-type': 'application/json'},
);

(ApiClient, List<http.Request>) clientWith(
  FutureOr<http.Response> Function(http.Request) handle,
) {
  final sent = <http.Request>[];
  final client = ApiClient(
    base,
    client: MockClient((request) async {
      sent.add(request);
      return handle(request);
    }),
    timeout: const Duration(milliseconds: 100),
  );
  return (client, sent);
}

Map<String, Object?> stayJson(String id, {String? movedFrom, String? status}) =>
    {
      'bookingRoomId': id,
      'roomTypeId': 't1',
      'roomTypeCode': 'STANDARD',
      'roomId': 'r1',
      'roomCode': '102',
      'movedFromId': movedFrom,
      'stayType': 'hour',
      'status': status ?? 'checked_in',
      'startsAt': '2026-12-12T05:00:00.000Z',
      'endsAt': '2026-12-12T07:00:00.000Z',
      'checkedInAt': '2026-12-12T05:00:00.000Z',
      'checkedOutAt': null,
    };

Map<String, Object?> bookingJson(String id, [List<Object?>? stays]) => {
  'bookingId': id,
  'code': 'K7M2QX',
  'channelCode': 'zalo',
  'channelName': 'Zalo',
  'externalCode': null,
  'guestNickname': 'Mây',
  'checkinCode': '012345',
  'quotedPriceVnd': 130000,
  'status': 'confirmed',
  'holdExpiresAt': null,
  'createdAt': '2026-12-12T04:00:00.000Z',
  'stays': stays ?? [stayJson('$id-1')],
};

Matcher apiError(int? status, [String? message]) => throwsA(
  isA<ApiException>()
      .having((e) => e.statusCode, 'statusCode', status)
      .having(
        (e) => e.message,
        'message',
        message == null ? anything : contains(message),
      ),
);

void main() {
  test('lỗi kiểm dữ liệu: bỏ tên trường kỹ thuật', () async {
    final (client, _) = clientWith(
      (_) => reply({
        'message': ['endsAt: Giờ ra không hợp lệ', 'Lưu ý: giữ nguyên'],
      }, 400),
    );
    await expectLater(
      client.get('x'),
      throwsA(
        isA<ApiException>().having(
          (e) => e.message,
          'message',
          'Giờ ra không hợp lệ\nLưu ý: giữ nguyên',
        ),
      ),
    );
  });

  test('bên huỷ đơn: gửi lúc huỷ, sửa sau, đọc lại', () async {
    final (client, sent) = clientWith((_) => reply(<String, Object?>{}));
    final api = HttpFrontDeskApi(client);
    await api.cancel('b1', by: CancelledBy.hotel);
    await api.setCancelledBy('b1', CancelledBy.guest);
    await api.setCancelledBy('b1', CancelledBy.guest, confirmEndedPeriod: true);
    expect(sent[1].url.path, '/bookings/b1/cancelled-by');
    expect(sent.map((r) => jsonDecode(r.body)), [
      {'cancelledBy': 'hotel'},
      {'cancelledBy': 'guest'},
      {'cancelledBy': 'guest', 'confirmEndedPeriod': true},
    ]);
  });

  test('gửi token, giờ kèm múi giờ và đúng đường dẫn', () async {
    final (client, sent) = clientWith((_) => reply(null, 204));
    client.token = 'T';
    final api = HttpFrontDeskApi(client);
    final end = DateTime.utc(2026, 12, 12, 14);

    await api.walkIn(roomId: 'r1', stayType: StayType.night, endsAt: end);
    await api.checkIn('s1', 'r1');
    await api.checkOut('s1');
    await api.move('s1', 'r2');
    await api.assign('s1', 'r2');
    await api.extend('s1', end);
    await api.markNoShow('s1');
    await api.confirm('b1', externalCode: 'AB1');
    await api.cancel('b1');
    await api.addExternalCode('b1', 'AB2');
    await api.amend('s1', reason: 'Khách báo nhầm giờ', endsAt: end);
    await api.amend(
      's1',
      reason: 'Sửa cả hai',
      startsAt: DateTime.utc(2026, 12, 12, 12),
      endsAt: end,
    );

    expect(sent.map((r) => '${r.method} ${r.url.path}'), [
      'POST /bookings/walk-in',
      'POST /booking-rooms/s1/check-in',
      'POST /booking-rooms/s1/check-out',
      'POST /booking-rooms/s1/move',
      'POST /booking-rooms/s1/assign',
      'POST /booking-rooms/s1/extend',
      'POST /booking-rooms/s1/no-show',
      'POST /bookings/b1/confirm',
      'POST /bookings/b1/cancel',
      'PUT /bookings/b1/external-code',
      'POST /booking-rooms/s1/amend',
      'POST /booking-rooms/s1/amend',
    ]);
    expect(sent.first.headers['authorization'], 'Bearer T');
    // Backend dùng strictObject: không có biệt danh thì không gửi khoá đó.
    expect(jsonDecode(sent.first.body), {
      'roomId': 'r1',
      'stayType': 'night',
      'endsAt': '2026-12-12T07:00:00.000Z',
    });
    expect(jsonDecode(sent[7].body), {'externalCode': 'AB1'});
    expect(jsonDecode(sent[9].body), {'externalCode': 'AB2'});
    // Giờ không đổi thì không gửi khoá đó.
    expect(jsonDecode(sent[10].body), {
      'reason': 'Khách báo nhầm giờ',
      'endsAt': '2026-12-12T07:00:00.000Z',
    });
    expect(jsonDecode(sent[11].body), {
      'reason': 'Sửa cả hai',
      'startsAt': '2026-12-12T05:00:00.000Z',
      'endsAt': '2026-12-12T07:00:00.000Z',
    });
  });

  test('đọc phòng, kể cả phòng ngừng dùng', () async {
    final (client, _) = clientWith(
      (_) => reply([
        {
          'roomId': 'r1',
          'code': '302',
          'roomTypeId': 't1',
          'roomTypeCode': 'DELUXE',
          'state': 'inactive',
          'current': null,
          'next': null,
        },
      ]),
    );

    final room = (await HttpFrontDeskApi(client).rooms()).single;

    expect((room.floor, room.type.label, room.active), (3, 'Deluxe', false));
  });

  test('tên khách: biệt danh, rồi họ tên nếu máy chủ gửi, rồi ẩn danh', () {
    Booking parse(Object? nickname, Object? fullName) => Booking.fromJson({
      ...bookingJson('a'),
      'guestNickname': nickname,
      'guestFullName': fullName,
      'guestAnonymous': fullName == null,
    });
    expect(parse('Mây', 'nguyen van a').guestLabel, 'Mây');
    expect(parse(null, 'nguyen van a').guestLabel, 'nguyen van a');
    expect(parse('  ', 'nguyen van a').guestLabel, 'nguyen van a');
    expect(parse(null, null).guestLabel, 'Khách ẩn danh');
    expect(parse(null, null).fullName, isNull);
  });

  test(
    'booking: hỏi theo giờ, đơn chưa chốt, đơn chờ nhận, gộp theo id',
    () async {
      final (client, sent) = clientWith((_) => reply([bookingJson('a')]));

      final bookings = await HttpFrontDeskApi(client)
          .bookings(DateTime.utc(2026, 12, 11), DateTime.utc(2026, 12, 13));

      expect(bookings.single.nickname, 'Mây');
      expect(bookings.single.checkinCode, '012345');
      expect(bookings.single.quotedPriceVnd, 130000);
      expect(bookings.single.stays.single.status, StayStatus.checkedIn);
      expect(sent.map((r) => r.url.queryParameters), [
        {
          'from': '2026-12-10T17:00:00.000Z',
          'to': '2026-12-12T17:00:00.000Z',
          'limit': '200',
        },
        {'unsettled': 'true', 'limit': '200'},
        {'awaitingAck': 'true', 'limit': '200'},
      ]);
    },
  );

  test('đủ một trang thì hỏi trang sau bằng id cuối', () async {
    final (client, sent) = clientWith((request) {
      final query = request.url.queryParameters;
      if (!query.containsKey('from')) return reply(<Object>[]);
      return reply([
        if (query['after'] == null)
          for (var i = 0; i < 200; i++) bookingJson('p$i')
        else
          bookingJson('last'),
      ]);
    });

    final bookings = await HttpFrontDeskApi(client)
        .bookings(DateTime.utc(2026, 12, 11), DateTime.utc(2026, 12, 13));

    expect(bookings, hasLength(201));
    expect(sent.map((r) => r.url.queryParameters['after']), contains('p199'));
  });

  test('tải một đơn theo id; 404 giữ nguyên mã lỗi', () async {
    final (client, sent) = clientWith((_) => reply(bookingJson('cu')));
    final booking = await HttpFrontDeskApi(client).bookingById('cu');
    expect(booking.id, 'cu');
    expect(sent.single.method, 'GET');
    expect(sent.single.url.path, endsWith('/bookings/cu'));

    final (missing, _) = clientWith(
      (_) => http.Response(
        '{"statusCode":404,"message":"Khong tim thay booking"}',
        404,
      ),
    );
    await expectLater(
      HttpFrontDeskApi(missing).bookingById('x'),
      throwsA(isA<ApiException>().having((e) => e.statusCode, 'mã', 404)),
    );
  });

  test('nhập đơn kênh: hỏi phòng trống và giữ chỗ đúng dạng máy chủ', () async {
    final (client, sent) = clientWith(
      (request) => request.method == 'GET'
          ? reply([
              {
                'roomTypeId': 't1',
                'code': 'STANDARD',
                'name': 'Standard',
                'available': 3,
              },
            ])
          : reply({
              'bookingId': 'b1',
              'code': 'K7M2QX',
              'holdExpiresAt': '2026-12-12T05:10:00.000Z',
            }, 201),
    );
    final api = HttpFrontDeskApi(client);
    final start = DateTime.utc(2026, 12, 12, 12);
    final end = DateTime.utc(2026, 12, 12, 14);

    final types = await api.availability(start, end);
    expect(types.single.roomTypeId, 't1');
    expect(types.single.available, 3);
    expect(sent.first.url.path, endsWith('/bookings/availability'));
    expect(sent.first.url.queryParameters, {
      'startsAt': '2026-12-12T05:00:00.000Z',
      'endsAt': '2026-12-12T07:00:00.000Z',
    });

    final held = await api.hold(
      channelCode: 'g2j',
      roomTypeIds: ['t1', 't1', 't2'],
      stayType: StayType.hour,
      startsAt: start,
      endsAt: end,
    );
    expect(held.bookingId, 'b1');
    expect(held.code, 'K7M2QX');
    expect(
      held.expiresAt!.isAtSameMomentAs(DateTime.utc(2026, 12, 12, 12, 10)),
      isTrue,
    );
    expect(sent.last.url.path, endsWith('/bookings'));
    // Không có biệt danh thì không gửi khoá đó (strictObject).
    expect(jsonDecode(sent.last.body), {
      'channelCode': 'g2j',
      'rooms': [
        for (final id in ['t1', 't1', 't2'])
          {
            'roomTypeId': id,
            'stayType': 'hour',
            'startsAt': '2026-12-12T05:00:00.000Z',
            'endsAt': '2026-12-12T07:00:00.000Z',
          },
      ],
    });
  });

  test(
    'bỏ giữ chỗ: POST release-hold không body, đọc trạng thái máy chủ trả',
    () async {
      final (client, sent) = clientWith(
        (_) => reply({'bookingId': 'b1', 'status': 'confirmed'}),
      );
      expect(
        await HttpFrontDeskApi(client).releaseHold('b1'),
        BookingStatus.confirmed,
      );
      expect(sent.single.method, 'POST');
      expect(sent.single.url.path, endsWith('/bookings/b1/release-hold'));
    },
  );

  test('gợi ý phòng đọc id phòng từ GET của lượt ở', () async {
    final (client, sent) = clientWith(
      (_) => reply([
        {'roomId': 'r1', 'roomCode': '102'},
      ]),
    );

    expect(await HttpFrontDeskApi(client).suggestedRoomIds('s1'), ['r1']);
    expect(sent.single.method, 'GET');
    expect(
      sent.single.url.path,
      endsWith('/booking-rooms/s1/room-suggestions'),
    );
  });

  test('gợi ý phòng: dòng lạ thì bỏ qua, không ném lỗi', () async {
    final (rows, _) = clientWith(
      (_) => reply([
        {'roomId': 'r1'},
        {'roomId': 7},
        'lạ',
        null,
        {'roomCode': '102'},
      ]),
    );
    expect(await HttpFrontDeskApi(rows).suggestedRoomIds('s1'), ['r1']);

    final (notList, _) = clientWith((_) => reply({'roomId': 'r1'}));
    expect(await HttpFrontDeskApi(notList).suggestedRoomIds('s1'), isEmpty);
  });

  test('nhận đơn gửi POST không body', () async {
    final (client, sent) = clientWith((_) => reply({'bookingId': 'a'}));

    await HttpFrontDeskApi(client).acknowledge('a');

    expect(sent.single.method, 'POST');
    expect(sent.single.url.path, endsWith('/bookings/a/acknowledge'));
    expect(sent.single.body, isEmpty);
  });

  test('kênh bán đọc từ GET /channels; đơn mang mã và tên kênh', () async {
    final (client, sent) = clientWith(
      (_) => reply([
        {'code': 'g2j', 'name': 'G2J', 'hasExternalCode': true},
        {'code': 'kynp', 'name': 'KYNP', 'hasExternalCode': false},
      ]),
    );

    final channels = await HttpFrontDeskApi(client).channels();

    expect(sent.single.method, 'GET');
    expect(sent.single.url.path, endsWith('/channels'));
    expect(
      [for (final c in channels) (c.code, c.name, c.hasExternalCode)],
      [('g2j', 'G2J', true), ('kynp', 'KYNP', false)],
    );
    final booking = Booking.fromJson(bookingJson('a'));
    expect((booking.channelCode, booking.channel), ('zalo', 'Zalo'));
  });

  test(
    'đánh dấu không hoàn tiền: đúng đường dẫn, đọc cờ và giờ xác nhận',
    () async {
      final (client, sent) = clientWith((_) => reply(null, 204));
      await HttpFrontDeskApi(client).setNonRefundable('b1', true);
      await HttpFrontDeskApi(client).setNonRefundable('b1', false);
      expect(sent.map((r) => '${r.method} ${r.url.path}'), [
        'PUT /bookings/b1/non-refundable',
        'PUT /bookings/b1/non-refundable',
      ]);
      expect(jsonDecode(sent[0].body), {'nonRefundable': true});
      expect(jsonDecode(sent[1].body), {'nonRefundable': false});

      final plain = Booking.fromJson(bookingJson('a'));
      expect((plain.nonRefundable, plain.confirmedAt), (false, null));
      final marked = Booking.fromJson({
        ...bookingJson('a'),
        'nonRefundable': true,
        'confirmedAt': '2026-12-12T04:00:00.000Z',
      });
      expect(marked.nonRefundable, isTrue);
      expect(marked.confirmedAt, DateTime.utc(2026, 12, 12, 11));

      // Cờ kênh nhắn tin: máy chủ cũ không gửi thì theo mã Zalo, Facebook.
      expect(plain.channelIsMessaging, isNull);
      Booking channel(String code, [bool? messaging]) => Booking.fromJson({
        ...bookingJson('a'),
        'channelCode': code,
        'channelIsMessaging': ?messaging,
      });
      expect(channel('tiktok', true).paysHotel, isTrue);
      expect(channel('tiktok', true).channelIsMessaging, isTrue);
      expect(channel('zalo', false).paysHotel, isFalse);
      expect(channel('zalo').paysHotel, isTrue);
      expect(channel('facebook').paysHotel, isTrue);
      expect(channel('tiktok').paysHotel, isFalse);
    },
  );

  test('lượt đã chuyển phòng không còn đếm là một phòng', () {
    final booking = Booking.fromJson(
      bookingJson('a', [
        stayJson('old', status: 'checked_out'),
        stayJson('new', movedFrom: 'old'),
      ]),
    );

    expect(booking.stays.map((s) => s.id), ['new']);
  });

  test('lời lỗi của máy chủ được giữ nguyên tiếng Việt', () async {
    final (client, _) = clientWith(
      (_) => reply({'message': 'Hạng phòng đã hết'}, 409),
    );

    await expectLater(client.get('rooms'), apiError(409, 'Hạng phòng đã hết'));
  });

  test('lỗi mạng, quá giờ chờ, trang HTML đều ra ApiException', () async {
    final (offline, _) = clientWith((_) => throw http.ClientException('x'));
    final (slow, _) = clientWith((_) => Completer<http.Response>().future);
    final (html, _) = clientWith((_) => http.Response('<html>', 200));
    final (proxy, _) = clientWith((_) => http.Response('<html>', 502));

    await expectLater(offline.get('rooms'), apiError(null));
    await expectLater(slow.get('rooms'), apiError(null));
    await expectLater(html.get('rooms'), apiError(200, 'không đọc được'));
    await expectLater(proxy.get('rooms'), apiError(502, 'Máy chủ đang lỗi'));
  });

  test('lệnh ghi gặp 502/503/504 của proxy thì chưa rõ kết quả', () async {
    for (final status in [502, 503, 504]) {
      for (final body in [
        http.Response('<html>', status),
        http.Response('', status),
        reply({'message': 'upstream timeout'}, status),
      ]) {
        final (client, _) = clientWith((_) => body);
        for (final call in <Future<Object?> Function()>[
          () => client.post('x', {'a': 1}),
          () => client.put('x', {'a': 1}),
          () => client.patch('x', {'a': 1}),
          () => client.delete('x'),
        ]) {
          await expectLater(
            call(),
            throwsA(
              isA<ApiException>()
                  .having((e) => e.statusCode, 'statusCode', status)
                  .having((e) => e.isNetwork, 'isNetwork', false)
                  .having((e) => e.outcomeUnknown, 'outcomeUnknown', true)
                  .having(
                    (e) => e.message,
                    'message',
                    isNot(contains('thử lại')),
                  ),
            ),
            reason: '$status ${body.body}',
          );
        }
      }
      // Đọc thì không ghi gì: vẫn là lỗi máy chủ thường.
      final (reader, _) = clientWith((_) => http.Response('<html>', status));
      await expectLater(
        reader.get('x'),
        throwsA(
          isA<ApiException>().having((e) => e.outcomeUnknown, 'unknown', false),
        ),
      );
    }
  });

  test('503 do backend trả (body Nest) là chắc chắn chưa ghi', () async {
    for (final body in <Map<String, Object?>>[
      {
        'statusCode': 503,
        'message': 'Máy chủ chưa bật mã hoá, chưa thêm số nhận tin được',
        'errorCode': 'field_encryption_unavailable',
      },
      {
        'statusCode': 503,
        'message': 'Chưa cấp được mã check-in, hãy thử lại',
        'error': 'Service Unavailable',
      },
    ]) {
      final (client, _) = clientWith((_) => reply(body, 503));
      await expectLater(
        client.post('x', {'a': 1}),
        throwsA(
          isA<ApiException>()
              .having((e) => e.statusCode, 'statusCode', 503)
              .having((e) => e.outcomeUnknown, 'outcomeUnknown', false)
              // Có mã lỗi: backend chủ động từ chối, màn ghi tiền bỏ lệnh.
              .having(
                (e) => e.moneyOutcomeUnknown,
                'moneyOutcomeUnknown',
                body['errorCode'] == null,
              ),
        ),
      );
    }
    // outcomeUnknown giữ như cũ cho màn không ghi tiền.
    final (failed, _) = clientWith((_) => http.Response('<html>', 500));
    await expectLater(
      failed.post('x', {'a': 1}),
      throwsA(
        isA<ApiException>().having((e) => e.outcomeUnknown, 'unknown', false),
      ),
    );
  });

  test('ghi tiền: 5xx không mã lỗi là chưa rõ, 4xx là chắc chắn chưa ghi', () {
    bool unknown(int? status, [String? code]) => ApiException(
      'x',
      statusCode: status,
      errorCode: code,
    ).moneyOutcomeUnknown;
    for (final status in [null, 500, 502, 503, 504]) {
      expect(unknown(status), isTrue, reason: '$status');
    }
    for (final status in [400, 401, 403, 404, 409, 429]) {
      expect(unknown(status), isFalse, reason: '$status');
    }
    expect(unknown(503, 'field_encryption_unavailable'), isFalse);
    expect(unknown(200, ApiException.invalidResponseCode), isTrue);
  });

  test('403 thiếu quyền báo bằng tiếng Việt', () async {
    final (client, _) = clientWith(
      (_) => http.Response('{"statusCode":403,"message":"Forbidden"}', 403),
    );
    await expectLater(
      client.get('x'),
      throwsA(
        isA<ApiException>().having(
          (e) => e.message,
          'message',
          'Tài khoản không có quyền làm việc này.',
        ),
      ),
    );
  });

  test('2xx mà body hỏng là lỗi dữ liệu, không phải lỗi mạng', () async {
    final bodies = <http.Response>[
      http.Response('<html>', 200),
      http.Response('{"rooms": [', 200),
      http.Response.bytes([0xff, 0xfe, 0x7b], 201),
    ];
    for (final body in bodies) {
      var kicked = 0;
      final (client, _) = clientWith((_) => body);
      client.token = 'T';
      client.onUnauthorized = () => kicked++;
      client.onPasswordChangeRequired = () => kicked++;

      await expectLater(
        client.get('rooms'),
        throwsA(
          isA<ApiException>()
              .having((e) => e.statusCode, 'statusCode', body.statusCode)
              .having((e) => e.isNetwork, 'isNetwork', false)
              .having((e) => e.isInvalidResponse, 'isInvalidResponse', true)
              .having((e) => e.outcomeUnknown, 'outcomeUnknown', true),
        ),
      );
      expect(client.token, 'T');
      expect(kicked, 0);
    }
  });

  test('lỗi mạng vẫn là lỗi mạng', () async {
    final (offline, _) = clientWith((_) => throw http.ClientException('x'));

    await expectLater(
      offline.get('rooms'),
      throwsA(
        isA<ApiException>()
            .having((e) => e.isNetwork, 'isNetwork', true)
            .having((e) => e.isInvalidResponse, 'isInvalidResponse', false)
            .having((e) => e.message, 'message', contains('Kiểm tra mạng')),
      ),
    );
  });

  test('401 kèm body hỏng vẫn đá phiên như cũ', () async {
    var kicked = 0;
    final (client, _) = clientWith((_) => http.Response('<html>', 401));
    client.token = 'T';
    client.onUnauthorized = () => kicked++;

    await expectLater(client.get('rooms'), apiError(401));
    expect(kicked, 1);
  });

  test('401 chỉ đá phiên khi token bị từ chối còn đang dùng', () async {
    var kicked = 0;
    final gate = Completer<http.Response>();
    final (client, _) = clientWith(
      (request) => request.url.path == '/slow'
          ? gate.future
          : reply({'message': 'x'}, 401),
    );
    client.onUnauthorized = () => kicked++;

    await expectLater(client.post('auth/login'), apiError(401));
    expect(kicked, 0);

    client.token = 'cu';
    final late = expectLater(client.get('slow'), apiError(401));
    client.token = 'moi';
    gate.complete(reply({'message': 'x'}, 401));
    await late;
    expect(kicked, 0);

    await expectLater(client.get('rooms'), apiError(401));
    expect(kicked, 1);
  });

  group('địa chỉ API', () {
    Uri? resolve(String setting, {bool web = false, bool release = false}) =>
        resolveApiBaseUrl(
          setting,
          web: web,
          release: release,
          page: Uri.parse('https://desk.example/app/'),
        );

    test('giữ đoạn đường dẫn, thêm "/" cuối', () {
      expect(
        '${resolve('https://x.example/v1')!.resolve('rooms')}',
        'https://x.example/v1/rooms',
      );
    });

    test('bản web nhận đường dẫn tương đối', () {
      expect('${resolve('/api/', web: true)}', 'https://desk.example/api/');
      expect(resolve('/api/'), isNull);
    });

    test('bỏ trống, sai, hay http ở bản phát hành đều bị từ chối', () {
      expect(resolve(''), isNull);
      expect(resolve('ftp://x'), isNull);
      expect(resolve('http://x.example', release: true), isNull);
      expect(resolve('http://x.example'), isNotNull);
    });
  });

  group('địa chỉ kênh báo đơn', () {
    String? resolve(String setting, String api, {bool release = false}) =>
        resolveFrontDeskUrl(
          setting,
          api: Uri.parse(api),
          release: release,
        )?.toString();

    test('suy ra từ địa chỉ API', () {
      expect(
        resolve('', 'https://x.example/api/'),
        'wss://x.example/api/front-desk',
      );
      expect(
        resolve('', 'http://10.0.2.2:3000/'),
        'ws://10.0.2.2:3000/front-desk',
      );
    });

    test('khai riêng thì dùng đúng, bản phát hành bắt buộc wss', () {
      const api = 'https://x.example/';
      expect(
        resolve('ws://localhost:3000/front-desk', api),
        'ws://localhost:3000/front-desk',
      );
      expect(resolve('https://x.example/front-desk', api), isNull);
      expect(resolve('ws://x.example/front-desk', api, release: true), isNull);
    });
  });

  test('chỉ đơn đang chờ nhận mới có awaitingAck', () {
    bool waiting(Object? ack) =>
        Booking.fromJson({...bookingJson('a'), 'ack': ack}).awaitingAck;

    expect(
      waiting({
        'status': 'waiting',
        'waitingSince': '2026-12-12T04:00:00.000Z',
      }),
      isTrue,
    );
    expect(waiting({'status': 'acknowledged'}), isFalse);
    expect(waiting(null), isFalse);
  });
}
