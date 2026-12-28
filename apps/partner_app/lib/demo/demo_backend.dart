/// Máy chủ giả trong bộ nhớ cho bản xem thử: trả JSON đúng dạng backend thật,
/// chỉ kiểm sơ sài. Tải lại trang là về dữ liệu ban đầu.
library;

import 'dart:convert';

import 'package:http/http.dart' as http;

import '../data/cash_shift_api.dart' show cashShiftChanged, cashShiftClosed;

typedef Json = Map<String, Object?>;

const _offset = Duration(hours: 7);
const _staffId = 'st-owner';
const _directPay = {'direct', 'walk_in', 'zalo', 'facebook'};

class _Fail implements Exception {
  const _Fail(this.status, this.message, [this.errorCode]);
  final int status;
  final String message;
  final String? errorCode;
}

class DemoBackend {
  DemoBackend(Json data, {DateTime? now}) {
    final real = (now ?? DateTime.now()).toUtc();
    // Làm tròn xuống 5 phút cho giờ đẹp.
    _base = DateTime.utc(
      real.year,
      real.month,
      real.day,
      real.hour,
      real.minute - real.minute % 5,
    );
    _load(data);
  }

  late final DateTime _base;
  int _serial = 0;

  String hotelName = '';
  int _cleaning = 15;
  final _types = <Json>[];
  final _rooms = <Json>[];
  final _channels = <Json>[];
  final _bookings = <Json>[];
  final _staff = <Json>[];
  final _emails = <Json>[];
  final _areas = <Json>[];
  final _audit = <Json>[];
  final _rules = <Json>[];
  final _locks = <String, Json>{};
  final _caps = <String, Json>{};
  final _periodLocks = <String, Json>{};
  final _reviews = <String, Json>{};
  final _guests = <String, List<Json>>{};
  final _contacts = <Json>[];
  final _requests = <String>{};
  final _nonRefundableOff = <String>{};
  Json _rulesOfBooking = {
    'maxHours': 6,
    'bookableDays': 7,
    'dayLastStartHour': 27,
  };
  bool _anonymous = false;
  bool _alertsEnabled = false;
  int? _dailyLimit;
  String? _areaId;

  /// Đường dẫn chưa làm, để test phát hiện.
  final unhandled = <String>[];

  String _iso(DateTime t) => t.toUtc().toIso8601String();
  String get _now => _iso(DateTime.now());
  String _newId(String prefix) => '$prefix-${++_serial}';

  /// Ngày `YYYY-MM-DD` theo giờ khách sạn.
  String _day(Object? iso) =>
      DateTime.parse(iso as String)
          .toUtc()
          .add(_offset)
          .toIso8601String()
          .substring(0, 10);

  /// Số phút tính từ lúc mở, hoặc "D+1 14:00" theo giờ khách sạn.
  DateTime _when(Object? spec) {
    if (spec is num) return _base.add(Duration(minutes: spec.toInt()));
    final match = RegExp(r'^D([+-]\d+) (\d\d):(\d\d)$')
        .firstMatch(spec as String)!;
    final today = _base.add(_offset);
    return DateTime.utc(
      today.year,
      today.month,
      today.day + int.parse(match[1]!),
      int.parse(match[2]!),
      int.parse(match[3]!),
    ).subtract(_offset);
  }

  static List<Json> _maps(Object? list) =>
      ((list as List<Object?>?) ?? const []).cast<Json>();

  void _load(Json data) {
    hotelName = data['hotelName'] as String;
    _cleaning = data['cleaningMinutes'] as int? ?? 15;
    _types.addAll(_maps(data['roomTypes']).map(Map.of));
    for (final r in _maps(data['rooms'])) {
      _rooms.add({
        'roomId': 'room-${r['code']}',
        'code': r['code'],
        'roomTypeCode': r['type'],
        'state': r['state'] ?? 'active',
      });
    }
    _channels.addAll(_maps(data['channels']).map(Map.of));
    for (final (i, b) in _maps(data['bookings']).indexed) {
      _loadBooking(i, b);
    }
    for (final s in _maps(data['staff'])) {
      _staff.add({
        'isActive': true,
        'mustChangePassword': false,
        'permissions': <String>[],
        ...s,
      });
    }
    for (final e in _maps(data['inboundEmails'])) {
      _emails.add({
        'id': _newId('mail'),
        'receivedAt': _iso(
          _base.subtract(Duration(minutes: e['minutesAgo'] as int)),
        ),
        'sender': e['sender'],
        'messageId': '<${_newId('msg')}@example.com>',
        'reason': e['reason'],
        'handledAt': null,
      });
    }
    _areas.addAll(_maps(data['areas']));
    _areaId = _areas.isEmpty ? null : _areas.first['id'] as String;
    for (final (i, action) in const [
      'auth.login',
      'booking.walk_in',
      'booking.checked_in',
      'payment.recorded',
      'booking.confirmed',
    ].indexed.toList().reversed) {
      _log(action, _base.subtract(Duration(minutes: 20 + i * 47)));
    }
  }

  void _loadBooking(int index, Json spec) {
    final channel = _channel(spec['channel'] as String);
    final status = spec['status'] as String? ?? 'confirmed';
    final stays = <Json>[];
    for (final (i, s) in _maps(spec['stays']).indexed) {
      final room = s['room'] == null
          ? null
          : _rooms.firstWhere((r) => r['code'] == s['room']);
      final start = _when(s['start']);
      final end = _when(s['end']);
      final state = s['status'] as String? ?? 'reserved';
      stays.add({
        'bookingRoomId': 'br-$index-$i',
        'roomTypeCode': s['type'] ?? room!['roomTypeCode'],
        'stayType': s['stayType'] ?? 'hour',
        'startsAt': _iso(start),
        'endsAt': _iso(end),
        'roomId': room?['roomId'],
        'roomCode': room?['code'],
        'status': state,
        'checkedInAt': state == 'checked_in' || state == 'checked_out'
            ? _iso(start)
            : null,
        'checkedOutAt': state == 'checked_out' ? _iso(end) : null,
        'occupiedUntil': _iso(end.add(Duration(minutes: _cleaning))),
      });
      // Phòng khách vừa trả mà chưa ai bấm "Đã dọn xong" (câu 101: A).
      if (room != null && state == 'checked_out' && s['uncleaned'] == true) {
        room['cleaning'] = {
          'bookingRoomId': 'br-$index-$i',
          'vacatedAt': _iso(end),
          'rush': false,
        };
      }
    }
    final starts = DateTime.parse(stays.first['startsAt'] as String);
    final created = starts.isBefore(_base)
        ? starts
        : _base.subtract(Duration(minutes: 30 + index));
    final booking = <String, Object?>{
      'bookingId': 'bk-$index',
      'code': spec['code'],
      'channelCode': channel['code'],
      'channelName': channel['name'],
      'channelIsMessaging': channel['isMessaging'],
      'createdAt': _iso(created),
      'status': status,
      'guestNickname': spec['nickname'],
      'guestFullName': null,
      'externalCode': spec['externalCode'],
      'ack': spec['waitingSeconds'] == null
          ? null
          : {
              'status': 'waiting',
              'waitingSince': _iso(
                DateTime.now().subtract(
                  Duration(seconds: spec['waitingSeconds'] as int),
                ),
              ),
            },
      'checkinCode': spec['checkinCode'],
      'quotedPriceVnd': null,
      'nonRefundable': spec['nonRefundable'] ?? false,
      'confirmedAt': status == 'held' ? null : _iso(created),
      'cancelledBy': spec['cancelledBy'],
      'cancelledAt': status == 'cancelled' ? _iso(created) : null,
      'stays': stays,
    };
    // Có khoá listPriceVnd (kể cả null: chưa có giá) thì không tự tính theo bảng giá.
    booking['price'] = spec.containsKey('listPriceVnd')
        ? _price(spec['listPriceVnd'] as int?, 0, 0)
        : _priceFor(stays);
    booking['payments'] = [
      for (final p in _maps(spec['payments']))
        {
          'id': _newId('pay'),
          'kind': p['kind'] ?? 'booking',
          'method': p['method'],
          'amountVnd': p['amountVnd'],
          'correctsId': null,
          'createdAt': _iso(created),
        },
    ];
    if (channel['code'] == 'direct') {
      booking['quotedPriceVnd'] = (booking['price'] as Json)['listPriceVnd'];
    }
    _bookings.add(booking);
  }

  Json _priceFor(List<Json> stays) {
    var total = 0;
    for (final s in stays) {
      final rate =
          _types.firstWhere((t) => t['code'] == s['roomTypeCode'])['rate']
              as Json?;
      if (rate == null) continue;
      total += switch (s['stayType']) {
        'night' => rate['nightVnd'] as int,
        'day' => rate['dayVnd'] as int,
        _ =>
          (rate['hourFirstVnd'] as int) +
              (rate['hourExtraVnd'] as int) *
                  ((_end(s).difference(_start(s)).inMinutes / 60).ceil() -
                          (rate['hourFirstHours'] as int))
                      .clamp(0, 24),
      };
    }
    return _price(total, 0, 0);
  }

  Json _price(int? list, int? hotel, int? channel) => {
    'listPriceVnd': list,
    'hotelDiscountVnd': hotel,
    'channelDiscountVnd': channel,
    'guestTotalVnd': list == null ? null : list - (hotel ?? 0) - (channel ?? 0),
  };

  DateTime _start(Json stay) => DateTime.parse(stay['startsAt'] as String);
  DateTime _end(Json stay) => DateTime.parse(stay['endsAt'] as String);

  Json _channel(String code) => _channels.firstWhere(
    (c) => c['code'] == code,
    orElse: () => throw const _Fail(400, 'Kênh không có.'),
  );

  Json _booking(String id) => _bookings.firstWhere(
    (b) => b['bookingId'] == id,
    orElse: () => throw const _Fail(404, 'Không tìm thấy đơn.'),
  );

  (Json, Json) _stay(String id) {
    for (final b in _bookings) {
      for (final s in _maps(b['stays'])) {
        if (s['bookingRoomId'] == id) return (b, s);
      }
    }
    throw const _Fail(404, 'Không tìm thấy lượt ở.');
  }

  /// Sửa mã, đổi hạng, ngừng hoặc bật lại; kiểm như máy chủ thật trước khi ghi.
  Json _updateRoom(String id, Json body) {
    final room = _room(id);
    final code = body['code'] as String? ?? room['code'];
    final active = body['isActive'] as bool? ?? room['state'] != 'inactive';
    final newType = body['roomTypeId'];
    final typeCode = newType == null
        ? room['roomTypeCode']
        : _types.firstWhere(
            (t) => t['id'] == newType,
            orElse: () => throw const _Fail(404, 'Không tìm thấy hạng phòng.'),
          )['code'];
    if (_rooms.any((r) => r != room && r['code'] == code)) {
      throw const _Fail(409, 'Mã phòng đã có (kể cả phòng đang ngừng)');
    }
    if (typeCode != room['roomTypeCode']) {
      if (_bookings.any(
        (b) => _maps(b['stays']).any((s) => s['roomId'] == id),
      )) {
        throw const _Fail(409, 'Phòng đã có lượt ở nên không đổi hạng được');
      }
      if (_locks.containsKey(id)) {
        throw const _Fail(
          409,
          'Phòng đang khoá bán app, hãy mở khoá trước khi đổi hạng',
        );
      }
    }
    final wasActive = room['state'] != 'inactive';
    if (wasActive && !active && _assigned(id)) {
      throw const _Fail(
        409,
        'Phòng đang có khách hoặc đã xếp cho đơn, hãy chuyển phòng trước',
      );
    }
    if (code != room['code']) {
      for (final b in _bookings) {
        for (final s in _maps(b['stays'])) {
          if (s['roomId'] == id) s['roomCode'] = code;
        }
      }
      _locks[id]?['roomCode'] = code;
      _log('room.code_updated');
    }
    if (typeCode != room['roomTypeCode']) _log('room.type_changed');
    if (active != wasActive) {
      _log(active ? 'room.activated' : 'room.deactivated');
    }
    room
      ..['code'] = code
      ..['roomTypeCode'] = typeCode
      ..['state'] = active ? 'active' : 'inactive';
    return {
      'id': id,
      'roomTypeId': _types.firstWhere((t) => t['code'] == typeCode)['id'],
      'code': code,
      'isActive': active,
    };
  }

  Json _room(Object? id) => _rooms.firstWhere(
    (r) => r['roomId'] == id,
    orElse: () => throw const _Fail(404, 'Không tìm thấy phòng.'),
  );

  void _log(String action, [DateTime? at, String? target]) => _audit.insert(0, {
    'id': '${++_serial}',
    'at': _iso(at ?? DateTime.now()),
    'action': action,
    'actorCode': 'CHU',
    'targetType': target == null ? null : 'booking',
    'targetId': target,
    'details': <String, Object?>{},
    'labels': {
      for (final b in _bookings)
        if (b['bookingId'] == target) target!: b['code'],
    },
  });

  Future<http.Response> handle(http.Request request) async {
    final path = request.url.pathSegments.where((s) => s.isNotEmpty).toList();
    final body = request.body.isEmpty
        ? <String, Object?>{}
        : jsonDecode(request.body) as Json;
    try {
      final result = _route(
        request.method,
        path,
        request.url.queryParameters,
        body,
      );
      return _json(result, result == null ? 204 : 200);
    } on _Fail catch (e) {
      return _json({
        'statusCode': e.status,
        'message': e.message,
        'errorCode': ?e.errorCode,
      }, e.status);
    }
  }

  http.Response _json(Object? data, int status) => http.Response.bytes(
    data == null ? const [] : utf8.encode(jsonEncode(data)),
    status,
    headers: const {'content-type': 'application/json; charset=utf-8'},
  );

  Object? _route(
    String method,
    List<String> path,
    Map<String, String> query,
    Json body,
  ) {
    switch ((method, path)) {
      case ('GET', ['auth', 'me']):
        return _me;
      case ('POST', ['auth', 'login']):
        return {
          'token': 'demo',
          'expiresAt': '2999-01-01T00:00:00Z',
          'staff': _me,
        };
      case ('POST', ['auth', 'logout' || 'change-password']):
        return null;
      case ('GET', ['rooms']):
        return _rooms;
      case ('POST', ['rooms', final id, 'cleaned']):
        return _markCleaned(id, body);
      case ('GET', ['channels']):
        return [
          for (final c in _channels)
            {
              ...c,
              'nonRefundableAllowed': !_nonRefundableOff.contains(c['code']),
            },
        ];
      case (_, ['bookings', ...final rest]):
        return _bookingRoute(method, rest, query, body);
      case (_, ['booking-rooms', final id, final action]):
        return _stayRoute(method, id, action, body);
      case (_, ['hotel', ...final rest]):
        return _hotelRoute(method, rest, query, body);
      case (_, ['cash-shifts', ...final rest]):
        return _cashShiftRoute(method, rest, query, body);
      case ('GET', ['reports', 'daily']):
        return _dailyReport(query['date']!);
      case (_, ['settlements', ...final rest]):
        return _settlementRoute(method, rest, query, body);
      case (_, ['staff', ...final rest]):
        return _staffRoute(method, rest, body);
      case (_, ['stay-guests', ...final rest]):
        return _guestRoute(method, rest, body);
      case ('GET', ['stay-declarations', 'pending']):
        return _pending(query['scope'] == 'past');
      case ('GET', ['audit-log']):
        final before = int.tryParse(query['before'] ?? '');
        return _audit
            .where(
              (a) => before == null || int.parse(a['id'] as String) < before,
            )
            .take(int.parse(query['limit'] ?? '50'))
            .toList();
      case ('GET', ['room-locks']):
        return _locks.values.toList();
      case ('PUT', ['room-locks', final id]):
        _locks[id] = {
          'roomId': id,
          'roomCode': _room(id)['code'],
          'lockedAt': _now,
          'lockedBy': {'displayName': hotelName},
        };
        _log('room.locked');
        return null;
      case ('DELETE', ['room-locks', final id]):
        _locks.remove(id);
        _log('room.unlocked');
        return null;
      case ('GET', ['sale-caps']):
        return {
          'today': _day(_now),
          'types': [
            for (final t in _types)
              {
                'roomTypeId': t['id'],
                'code': t['code'],
                'name': t['name'],
                'latest': _caps[t['id']],
                'enteredToday': _caps.containsKey(t['id']),
              },
          ],
        };
      case ('POST', ['sale-caps']):
        _caps[body['roomTypeId'] as String] = {
          'rooms': body['rooms'],
          'startsAt': body['startsAt'],
          'endsAt': body['endsAt'],
        };
        _log('room_type.sale_cap_set');
        return null;
      case ('GET', ['payment-reviews']):
        return _reviewQueue(query['status']);
      case ('POST', ['payment-reviews']):
        for (final item in _maps(body['items'])) {
          _reviews[item['paymentId'] as String] = {
            'status': 'reviewed',
            'outcome': item['outcome'],
            'receivedVnd': item['receivedVnd'],
            'reviewedAt': _now,
          };
        }
        _log('payment.reviewed');
        return <String, Object?>{};
      case ('GET', ['inbound-emails']):
        final handled = query['status'] == 'handled';
        return _emails
            .where((e) => (e['handledAt'] != null) == handled)
            .toList();
      case ('GET', ['inbound-emails', final id, 'raw']):
        final email = _emails.firstWhere(
          (e) => e['id'] == id,
          orElse: () => throw const _Fail(404, 'Không tìm thấy thư'),
        );
        _log('inbound_email.raw_viewed');
        return {
          'id': id,
          'content':
              'From: ${email['sender']}\nSubject: Thư mẫu\n\n'
              'Nội dung thư mẫu, không có khách thật.',
          'truncated': false,
          'expiresAt': _iso(DateTime.now().add(const Duration(days: 30))),
        };
      case ('POST', ['inbound-emails', final id, 'handled']):
        for (final e in _emails.where((e) => e['id'] == id)) {
          e['handledAt'] = _now;
        }
        _log('inbound_email.handled');
        return null;
      case ('GET', ['alert-contacts']):
        return {
          'contacts': _contacts,
          'maxContacts': 3,
          'encryptionAvailable': true,
        };
      case ('POST', ['alert-contacts']):
        // Không giữ số đầy đủ, như máy chủ thật.
        final phone = body['phone'] as String;
        _contacts.add({
          'id': _newId('contact'),
          'label': body['label'],
          'last3': phone.substring(phone.length < 3 ? 0 : phone.length - 3),
        });
        return null;
      case ('DELETE', ['alert-contacts', final id]):
        _contacts.removeWhere((c) => c['id'] == id);
        return null;
      case ('GET', ['areas']):
        return _areas;
      case ('POST', ['guest-lookup']):
        return _lookup(body['query'] as String);
      default:
        unhandled.add('$method ${path.join('/')}');
        if (method == 'GET') return <Object?>[];
        throw const _Fail(404, 'Bản xem thử chưa hỗ trợ thao tác này.');
    }
  }

  Json get _me => {
    'id': _staffId,
    'displayName': hotelName,
    'role': 'owner',
    'mustChangePassword': false,
    'permissions': <String>[],
  };

  Object? _bookingRoute(
    String method,
    List<String> path,
    Map<String, String> query,
    Json body,
  ) {
    switch ((method, path)) {
      case ('GET', []):
        return _listBookings(query);
      case ('GET', ['availability']):
        return _availability(
          DateTime.parse(query['startsAt']!),
          DateTime.parse(query['endsAt']!),
        );
      case ('GET', ['inventory']):
        return _inventory(
          DateTime.parse(query['startsAt']!),
          DateTime.parse(query['endsAt']!),
        );
      case ('GET', [final id]):
        return _bookingView(_booking(id));
      case ('POST', []):
        return _hold(body);
      case ('POST', ['walk-in']):
        return _walkIn(body);
      case ('GET', [final id, 'payments']):
        return _payments(_booking(id));
      case ('POST', [final id, 'payments']):
        return _pay(_booking(id), body);
      case ('POST', [final id, 'payments', 'corrections']):
        return _correct(_booking(id), body);
      case ('PUT', [final id, 'price']):
        final booking = _booking(id);
        booking['price'] = _price(
          body['listPriceVnd'] as int?,
          body['hotelDiscountVnd'] as int?,
          body['channelDiscountVnd'] as int?,
        );
        _log('booking.price_updated', null, id);
        return _payments(booking);
      case ('POST', [final id, 'acknowledge']):
        _booking(id)['ack'] = null;
        _log('booking.acknowledged', null, id);
        return null;
      case ('POST', [final id, 'confirm']):
        final booking = _booking(id);
        booking['status'] = 'confirmed';
        booking['confirmedAt'] ??= _now;
        booking['ack'] = null;
        booking['externalCode'] =
            body['externalCode'] ?? booking['externalCode'];
        _log('booking.confirmed', null, id);
        return null;
      case ('PUT', [final id, 'external-code']):
        _booking(id)['externalCode'] = body['externalCode'];
        _log('booking.external_code_added', null, id);
        return null;
      case ('PUT', [final id, 'non-refundable']):
        _booking(id)['nonRefundable'] = body['nonRefundable'];
        _log('booking.non_refundable_updated', null, id);
        return null;
      case ('PUT', [final id, 'cancelled-by']):
        _booking(id)['cancelledBy'] = body['cancelledBy'];
        _log('booking.cancelled_by_updated', null, id);
        return null;
      case ('POST', [final id, 'cancel']):
        _cancel(_booking(id), body['cancelledBy']);
        return null;
      case ('POST', [final id, 'release-hold']):
        final booking = _booking(id);
        if (booking['status'] == 'held') _cancel(booking, null);
        return {'status': booking['status']};
      default:
        unhandled.add('$method bookings/${path.join('/')}');
        throw const _Fail(404, 'Bản xem thử chưa hỗ trợ thao tác này.');
    }
  }

  void _cancel(Json booking, Object? by) {
    booking['status'] = 'cancelled';
    booking['cancelledBy'] = by;
    booking['cancelledAt'] = _now;
    booking['ack'] = null;
    for (final s in _maps(booking['stays'])) {
      s['status'] = 'cancelled';
    }
    _log('booking.cancelled', null, booking['bookingId'] as String);
  }

  List<Json> _listBookings(Map<String, String> query) {
    final now = DateTime.now();
    bool matches(Json b) {
      if (query['awaitingAck'] == 'true') return b['ack'] != null;
      final stays = _maps(b['stays']);
      if (query['unsettled'] == 'true') {
        return b['status'] == 'confirmed' &&
            stays.any(
              (s) =>
                  (s['status'] == 'reserved' || s['status'] == 'checked_in') &&
                  _end(s).isBefore(now),
            );
      }
      final from = DateTime.parse(query['from']!);
      final to = DateTime.parse(query['to']!);
      return stays.any((s) => _start(s).isBefore(to) && _end(s).isAfter(from));
    }

    return [
      for (final b in _bookings)
        if (matches(b)) _bookingView(b),
    ];
  }

  /// Đơn như máy chủ trả: giá thật và khoản thu ở route riêng.
  Json _bookingView(Json booking) => {...booking}
    ..remove('price')
    ..remove('payments');

  List<Json> _availability(DateTime from, DateTime to) => [
    for (final t in _types)
      {
        'roomTypeId': t['id'],
        'code': t['code'],
        'name': t['name'],
        'available': _free(t['code'], from, to),
      },
  ];

  /// Lưới mẫu: mỗi block 30 phút. Đã đặt = tổng − còn bán, nên hai số luôn khớp.
  List<Json> _inventory(DateTime from, DateTime to) => [
    for (final t in _types)
      for (
        var block = from.toUtc();
        block.isBefore(to.toUtc());
        block = block.add(const Duration(minutes: 30))
      )
        _inventoryCell(t, block),
  ];

  Json _inventoryCell(Json t, DateTime block) {
    final total = _rooms
        .where((r) => r['roomTypeCode'] == t['code'] && r['state'] == 'active')
        .length;
    final sellable = _free(
      t['code'],
      block,
      block.add(const Duration(minutes: 30)),
    );
    return {
      'roomTypeId': t['id'],
      'code': t['code'],
      'name': t['name'],
      'blockStart': block.toIso8601String(),
      'total': total,
      'booked': total - sellable,
      'held': 0,
      'blocked': 0,
      'overstay': 0,
      'sellable': sellable,
    };
  }

  int _free(Object? typeCode, DateTime from, DateTime to) {
    final total = _rooms
        .where((r) => r['roomTypeCode'] == typeCode && r['state'] == 'active')
        .length;
    var used = 0;
    for (final b in _bookings) {
      if (b['status'] != 'held' && b['status'] != 'confirmed') continue;
      for (final s in _maps(b['stays'])) {
        if (s['roomTypeCode'] == typeCode &&
            (s['status'] == 'reserved' || s['status'] == 'checked_in') &&
            _start(s).isBefore(to) &&
            _end(s).isAfter(from)) {
          used++;
        }
      }
    }
    return used >= total ? 0 : total - used;
  }

  Json _newBooking(String channelCode, Object? nickname, List<Json> stays) {
    final channel = _channel(channelCode);
    final id = _newId('bk');
    final booking = <String, Object?>{
      'bookingId': id,
      'code': 'MX${(1000 + _serial)}',
      'channelCode': channelCode,
      'channelName': channel['name'],
      'channelIsMessaging': channel['isMessaging'],
      'createdAt': _now,
      'status': 'held',
      'guestNickname': nickname,
      'guestFullName': null,
      'externalCode': null,
      'ack': null,
      'checkinCode': null,
      'quotedPriceVnd': null,
      'nonRefundable': false,
      'confirmedAt': null,
      'cancelledBy': null,
      'stays': stays,
      'price': _priceFor(stays),
      'payments': <Json>[],
    };
    _bookings.add(booking);
    return booking;
  }

  Json _newStay(
    Object? typeCode,
    Object? stayType,
    String startsAt,
    String endsAt,
  ) => {
    'bookingRoomId': _newId('br'),
    'roomTypeCode': typeCode,
    'stayType': stayType,
    'startsAt': startsAt,
    'endsAt': endsAt,
    'roomId': null,
    'roomCode': null,
    'status': 'reserved',
    'checkedInAt': null,
    'checkedOutAt': null,
    'occupiedUntil': _iso(
      DateTime.parse(endsAt).add(Duration(minutes: _cleaning)),
    ),
  };

  Json _hold(Json body) {
    final stays = <Json>[];
    final wanted = <Object?, int>{};
    for (final r in _maps(body['rooms'])) {
      final type = _types.firstWhere((t) => t['id'] == r['roomTypeId']);
      final count = wanted[type['code']] = (wanted[type['code']] ?? 0) + 1;
      final from = DateTime.parse(r['startsAt'] as String);
      final to = DateTime.parse(r['endsAt'] as String);
      if (_free(type['code'], from, to) < count) {
        throw const _Fail(409, 'Hạng phòng này đã hết trong khung giờ đó.');
      }
      stays.add(
        _newStay(
          type['code'],
          r['stayType'],
          r['startsAt'] as String,
          r['endsAt'] as String,
        ),
      );
    }
    final booking = _newBooking(
      body['channelCode'] as String,
      body['guestNickname'],
      stays,
    );
    _log('booking.held', null, booking['bookingId'] as String);
    return {
      'bookingId': booking['bookingId'],
      'code': booking['code'],
      'holdExpiresAt': _iso(DateTime.now().add(const Duration(minutes: 10))),
    };
  }

  /// Phòng đang có khách hoặc đã xếp cho lượt chưa kết thúc.
  bool _assigned(Object? roomId) => _bookings.any(
    (b) => _maps(b['stays']).any(
      (s) =>
          s['roomId'] == roomId &&
          (s['status'] == 'checked_in' || s['status'] == 'reserved'),
    ),
  );

  /// Trả phòng như máy chủ (câu 101, 103: A): phút dọn tính từ lúc trả thật; vướng lượt kế
  /// tiếp đã xếp vào phòng thì giữ như cũ (từ giờ ra hẹn) và báo dọn gấp. Phòng hiện
  /// "Chưa dọn" tới khi bấm "Đã dọn xong". Trả về `true` khi phải dọn gấp. Dọn 0 phút: trả
  /// muộn như trước câu 103 (phòng trống từ giờ ra hẹn), không bao giờ dọn gấp.
  bool _vacate(Json stay) {
    final now = DateTime.now();
    final end = DateTime.parse(stay['endsAt'] as String);
    final late = now.isAfter(end);
    final wanted = _cleaning == 0 && late
        ? end
        : now.add(Duration(minutes: _cleaning));
    final nextStays = [
      if (_cleaning > 0 && late)
        for (final b in _bookings)
          for (final s in _maps(b['stays']))
            if (!identical(s, stay) &&
                s['roomId'] == stay['roomId'] &&
                s['status'] == 'reserved' &&
                DateTime.parse(s['startsAt'] as String).isBefore(wanted))
              s,
    ];
    final blocked = nextStays.isNotEmpty;
    final until = blocked ? end.add(Duration(minutes: _cleaning)) : wanted;
    stay
      ..['status'] = 'checked_out'
      ..['checkedOutAt'] = _iso(now)
      ..['occupiedUntil'] = _iso(until);
    // Lượt cũ đã qua hết giờ hẹn mà chưa chốt: không ai tới nữa, không báo dọn gấp.
    final rush = nextStays.any(
      (s) => DateTime.parse(s['endsAt'] as String).isAfter(now),
    );
    _room(stay['roomId'])['cleaning'] = {
      'bookingRoomId': stay['bookingRoomId'],
      'vacatedAt': _iso(now),
      'rush': rush,
    };
    return rush;
  }

  Json _markCleaned(String roomId, Json body) {
    final room = _room(roomId);
    final cleaning = room['cleaning'] as Json?;
    if (cleaning == null) return {'roomId': roomId, 'cleanedAt': _now};
    if (cleaning['bookingRoomId'] != body['bookingRoomId']) {
      throw const _Fail(409, 'Phòng này vừa có lượt trả khác, hãy tải lại.');
    }
    room.remove('cleaning');
    _log('room.cleaned');
    return {...cleaning, 'roomId': roomId, 'cleanedAt': _now};
  }

  bool _occupied(Object? roomId) => _bookings.any(
    (b) =>
        _maps(b['stays'])
            .any((s) => s['roomId'] == roomId && s['status'] == 'checked_in'),
  );

  Json _walkIn(Json body) {
    final room = _room(body['roomId']);
    if (_occupied(room['roomId'])) {
      throw const _Fail(409, 'Phòng đang có khách.');
    }
    final stay = _newStay(
      room['roomTypeCode'],
      body['stayType'],
      _now,
      body['endsAt'] as String,
    );
    final booking = _newBooking('walk_in', body['guestNickname'], [stay]);
    booking['status'] = 'confirmed';
    booking['confirmedAt'] = _now;
    stay
      ..['roomId'] = room['roomId']
      ..['roomCode'] = room['code']
      ..['status'] = 'checked_in'
      ..['checkedInAt'] = _now;
    _log('booking.walk_in', null, booking['bookingId'] as String);
    return {'bookingId': booking['bookingId']};
  }

  Object? _stayRoute(String method, String id, String action, Json body) {
    if (action == 'guests') {
      if (method == 'GET') {
        _stay(id);
        return {
          'guests': [
            for (final g in _guests[id] ?? const <Json>[]) _summary(g),
          ],
        };
      }
      final guest = <String, Object?>{
        'id': _newId('guest'),
        'profile': body,
        'updatedAt': _now,
        'declaredAt': null,
        'declarationStatus': 'not_declared',
      };
      (_guests[id] ??= []).add(guest);
      _log('stay_guest.created');
      return guest;
    }
    final (booking, stay) = _stay(id);
    final bookingId = booking['bookingId'] as String;
    void place(Json target, Object? roomId) {
      final room = _room(roomId);
      target
        ..['roomId'] = room['roomId']
        ..['roomCode'] = room['code'];
    }

    void setEnd(String endsAt) {
      stay['endsAt'] = endsAt;
      stay['occupiedUntil'] = _iso(
        DateTime.parse(endsAt).add(Duration(minutes: _cleaning)),
      );
    }

    switch (action) {
      case 'room-suggestions':
        return <Object?>[];
      case 'assign':
        place(stay, body['roomId']);
        _log('booking.room_assigned', null, bookingId);
      case 'check-in':
        if (_occupied(body['roomId'])) {
          throw const _Fail(409, 'Phòng đang có khách.');
        }
        place(stay, body['roomId']);
        stay
          ..['status'] = 'checked_in'
          ..['checkedInAt'] = _now;
        _log('booking.checked_in', null, bookingId);
      case 'check-out' when stay['status'] == 'checked_out':
        // Gửi lại như máy chủ: không trả lại lần nữa; dọn gấp chỉ khi lượt này còn chưa dọn.
        final cleaning = _room(stay['roomId'])['cleaning'] as Json?;
        return {
          ...stay,
          'cleaningRush':
              cleaning?['bookingRoomId'] == stay['bookingRoomId'] &&
              cleaning?['rush'] == true,
        };
      case 'check-out':
        final rush = _vacate(stay);
        _log('booking.checked_out', null, bookingId);
        return {...stay, 'cleaningRush': rush};
      case 'move':
        if (_occupied(body['roomId'])) {
          throw const _Fail(409, 'Phòng đang có khách.');
        }
        if (stay['status'] != 'checked_in') {
          place(stay, body['roomId']);
        } else {
          final next = {
            ...stay,
            'bookingRoomId': _newId('br'),
            'movedFromId': id,
            'checkedInAt': _now,
          };
          place(next, body['roomId']);
          _vacate(stay);
          (booking['stays'] as List<Json>).add(next);
          if (_guests.remove(id) case final guests?) {
            _guests[next['bookingRoomId'] as String] = guests;
          }
        }
        _log('booking.guest_moved', null, bookingId);
      case 'extend':
        setEnd(body['endsAt'] as String);
        _log('booking.extended', null, bookingId);
      case 'no-show':
        stay['status'] = 'no_show';
        _log('booking.no_show', null, bookingId);
      case 'amend':
        if (body['startsAt'] case final String start) stay['startsAt'] = start;
        if (body['endsAt'] case final String end) setEnd(end);
        _log('booking.amended', null, bookingId);
      case 'stayed':
        // Như máy chủ: chỉ lượt chưa chốt, giờ ra đã qua; giờ vào/ra lấy theo đơn.
        if (stay['status'] != 'reserved' ||
            DateTime.parse(stay['endsAt'] as String).isAfter(DateTime.now())) {
          throw const _Fail(409, 'Lượt này không dùng "Khách đã ở xong" được.');
        }
        place(stay, body['roomId']);
        stay
          ..['status'] = 'checked_out'
          ..['checkedInAt'] = stay['startsAt']
          ..['checkedOutAt'] = stay['endsAt'];
        _log('booking.stay_completed', null, bookingId);
      default:
        unhandled.add('$method booking-rooms/$id/$action');
        throw const _Fail(404, 'Bản xem thử chưa hỗ trợ thao tác này.');
    }
    return null;
  }

  // ---- Tiền ----

  int _collected(Json booking, [String? kind]) =>
      _maps(booking['payments'])
          .where((p) => kind == null || p['kind'] == kind)
          .fold(0, (sum, p) => sum + (p['amountVnd'] as int));

  Json _payments(Json booking) => {
    'price': booking['price'],
    'payments': booking['payments'],
    'collected': {
      'bookingVnd': _collected(booking, 'booking'),
      'extraVnd': _collected(booking, 'extra'),
    },
  };

  Json _pay(Json booking, Json body) {
    if (_requests.add(body['requestId'] as String)) {
      final payment = <String, Object?>{
        'id': _newId('pay'),
        'kind': body['kind'],
        'method': body['method'],
        'amountVnd': body['amountVnd'],
        'correctsId': null,
        'createdAt': _now,
      };
      (booking['payments'] as List<Object?>).add(payment);
      _cashMoved(booking, payment);
      _log('payment.recorded', null, booking['bookingId'] as String);
    }
    return _payments(booking);
  }

  Json _correct(Json booking, Json body) {
    if (_requests.add(body['requestId'] as String)) {
      final original = _maps(booking['payments']).firstWhere(
        (p) => p['id'] == body['correctsId'],
        orElse: () => throw const _Fail(404, 'Không tìm thấy khoản thu.'),
      );
      final payment = <String, Object?>{
        'id': _newId('pay'),
        'kind': original['kind'],
        'method': body['method'],
        'amountVnd': -(body['amountVnd'] as int),
        'correctsId': original['id'],
        'createdAt': _now,
      };
      (booking['payments'] as List<Object?>).add(payment);
      _cashMoved(booking, payment);
      _log('payment.corrected', null, booking['bookingId'] as String);
    }
    return _payments(booking);
  }

  // ---- Kết ca (câu 102) ----
  // Tiền mặt có sẵn trong dữ liệu mẫu coi như ghi trước khi có Kết ca: không
  // vào két nào, như máy chủ thật.

  Json? _openShift;
  final _shiftCash = <String, List<Json>>{};
  final _shiftExpenses = <Json>[];
  final _closedShifts = <Json>[];
  int _shiftSeq = 0;

  Json get _meRef => {'code': 'CHU', 'displayName': hotelName};

  String _shiftOpen() =>
      (_openShift ??= {
            'id': _newId('shift'),
            'openedAt': _now,
            'seq': ++_shiftSeq,
          })['id']
          as String;

  void _cashMoved(Json booking, Json payment) {
    if (payment['method'] == 'cash') {
      _shiftCash.putIfAbsent(_shiftOpen(), () => []).add({
        'id': payment['id'],
        'bookingCode': booking['code'],
        'kind': payment['kind'],
        'amountVnd': payment['amountVnd'],
        'createdAt': payment['createdAt'],
      });
    }
  }

  ({int cashIn, int cashOut, int expenses}) _shiftSums(String? id) {
    var cashIn = 0;
    var cashOut = 0;
    for (final p in _shiftCash[id] ?? const <Json>[]) {
      final a = p['amountVnd'] as int;
      a > 0 ? cashIn += a : cashOut -= a;
    }
    final expenses = _shiftExpenses
        .where((e) => e['shiftId'] == id && e['voidedAt'] == null)
        .fold<int>(0, (sum, e) => sum + (e['amountVnd'] as int));
    return (cashIn: cashIn, cashOut: cashOut, expenses: expenses);
  }

  Json _expenseOut(Json e) => {...e}..remove('shiftId');

  List<Json> _expensesOf(String? id) => [
    for (final e in _shiftExpenses)
      if (e['shiftId'] == id) _expenseOut(e),
  ];

  Json _currentShift() {
    final open = _openShift;
    final sums = _shiftSums(open?['id'] as String?);
    return {
      'shift': open == null
          ? null
          : {'id': open['id'], 'openedAt': open['openedAt']},
      'previousClosedAt': _closedShifts.isEmpty
          ? null
          : _closedShifts.first['closedAt'],
      'cashInVnd': sums.cashIn,
      'cashOutVnd': sums.cashOut,
      'expensesVnd': sums.expenses,
      'expenses': open == null ? <Json>[] : _expensesOf(open['id'] as String),
    };
  }

  Json _closeShift(Json body) {
    final requestId = body['requestId'] as String;
    for (final s in _closedShifts) {
      if (s['requestId'] == requestId) return {...s}..remove('requestId');
    }
    final expected = body['expected'] as Json;
    final sums = _shiftSums(_openShift?['id'] as String?);
    if (_openShift?['id'] != expected['shiftId'] ||
        sums.cashIn != expected['cashInVnd'] ||
        sums.cashOut != expected['cashOutVnd'] ||
        sums.expenses != expected['expensesVnd']) {
      throw const _Fail(
        409,
        'Tiền trong két vừa đổi (có khoản mới, hoặc người khác vừa kết ca). '
        'Xem lại rồi kết ca',
        cashShiftChanged,
      );
    }
    final id = _shiftOpen();
    final open = _openShift!;
    _openShift = null;
    final opening = body['openingCashVnd'] as int;
    final counted = body['countedCashVnd'] as int;
    final expectedCash = opening + sums.cashIn - sums.cashOut - sums.expenses;
    final slip = <String, Object?>{
      'id': id,
      'seq': open['seq'],
      'openedAt': open['openedAt'],
      'closedAt': _now,
      'closedBy': _meRef,
      'openingCashVnd': opening,
      'cashInVnd': sums.cashIn,
      'cashOutVnd': sums.cashOut,
      'expensesVnd': sums.expenses,
      'expectedCashVnd': expectedCash,
      'countedCashVnd': counted,
      'differenceVnd': counted - expectedCash,
      'expenseCount': _shiftExpenses
          .where((e) => e['shiftId'] == id && e['voidedAt'] == null)
          .length,
      'note': (body['note'] as String?)?.trim(),
      'requestId': requestId,
    };
    _closedShifts.insert(0, slip);
    _log('cash_shift.closed');
    return {...slip}..remove('requestId');
  }

  Object? _cashShiftRoute(
    String method,
    List<String> path,
    Map<String, String> query,
    Json body,
  ) {
    switch ((method, path)) {
      case ('GET', ['current']):
        return _currentShift();
      case ('POST', ['current', 'expenses']):
        final requestId = body['requestId'] as String;
        for (final e in _shiftExpenses) {
          if (e['requestId'] == requestId) return _expenseOut(e);
        }
        final expense = <String, Object?>{
          'id': _newId('exp'),
          'shiftId': _shiftOpen(),
          'requestId': requestId,
          'amountVnd': body['amountVnd'],
          'reason': (body['reason'] as String).trim(),
          'createdAt': _now,
          'createdBy': _meRef,
          'voidedAt': null,
          'voidedBy': null,
        };
        _shiftExpenses.add(expense);
        _log('cash_shift.expense_recorded');
        return _expenseOut(expense);
      case ('POST', ['expenses', final id, 'void']):
        final expense = _shiftExpenses.firstWhere(
          (e) => e['id'] == id,
          orElse: () => throw const _Fail(404, 'Không tìm thấy khoản chi'),
        );
        if (expense['voidedAt'] == null) {
          if (expense['shiftId'] != _openShift?['id']) {
            throw const _Fail(
              409,
              'Ca này đã kết, không sửa được nữa',
              cashShiftClosed,
            );
          }
          expense
            ..['voidedAt'] = _now
            ..['voidedBy'] = _meRef;
          _log('cash_shift.expense_voided');
        }
        return _expenseOut(expense);
      case ('POST', ['current', 'close']):
        return _closeShift(body);
      case ('GET', []):
        final before = int.tryParse(query['before'] ?? '');
        return [
          for (final s in _closedShifts)
            if (before == null || (s['seq'] as int) < before)
              {...s}..remove('requestId'),
        ].take(int.parse(query['limit'] ?? '30')).toList();
      case ('GET', [final id]):
        final slip = _closedShifts.firstWhere(
          (s) => s['id'] == id,
          orElse: () => throw const _Fail(404, 'Không tìm thấy phiếu kết ca'),
        );
        return {...slip, 'expenses': _expensesOf(id)}..remove('requestId');
      case ('GET', [final id, 'payments']):
        if (!_closedShifts.any((s) => s['id'] == id)) {
          throw const _Fail(404, 'Không tìm thấy phiếu kết ca');
        }
        final all = _shiftCash[id] ?? const <Json>[];
        final after = query['after'];
        return all
            .skip(
              after == null ? 0 : all.indexWhere((p) => p['id'] == after) + 1,
            )
            .take(int.parse(query['limit'] ?? '50'))
            .toList();
    }
    unhandled.add('$method cash-shifts/${path.join('/')}');
    throw const _Fail(404, 'Demo chưa có đường dẫn này.');
  }

  List<Json> _reviewQueue(String? status) {
    final items = <Json>[];
    for (final b in _bookings) {
      for (final p in _maps(b['payments'])) {
        if (p['method'] != 'banking' || (p['amountVnd'] as int) <= 0) continue;
        final review = _reviews[p['id']];
        final state = review?['status'] ?? 'pending';
        final wanted = status == null
            ? state == 'pending' || state == 're_review'
            : state == status;
        if (!wanted) continue;
        items.add({
          'paymentId': p['id'],
          'bookingId': b['bookingId'],
          'bookingCode': b['code'],
          'channelCode': b['channelCode'],
          'externalCode': b['externalCode'],
          'kind': p['kind'],
          'status': state,
          'amountVnd': p['amountVnd'],
          'expectedVnd': p['amountVnd'],
          'recordedAt': p['createdAt'],
          'outcome': review?['outcome'],
          'receivedVnd': review?['receivedVnd'],
          'reviewedAt': review?['reviewedAt'],
        });
      }
    }
    return items;
  }

  /// Giờ hẹn sớm nhất trong các phòng không đến; `null` khi không có, hoặc khi
  /// có phòng khách đã đến.
  String? _noShowAt(Json booking) {
    final stays = _maps(booking['stays']);
    if (stays.any((s) => s['checkedInAt'] != null)) return null;
    final starts = [
      for (final s in stays)
        if (s['status'] == 'no_show') _start(s),
    ]..sort();
    return starts.isEmpty ? null : _iso(starts.first);
  }

  Json _dailyReport(String date) {
    final today = _day(_now);
    if (date.compareTo(today) > 0) {
      throw const _Fail(400, 'Chưa tới ngày này, chưa có báo cáo');
    }
    bool on(Object? iso) => iso != null && _day(iso) == date;
    final stays = [for (final b in _bookings) ..._maps(b['stays'])];
    final moved = {for (final s in stays) s['movedFromId']};
    final payments = [
      for (final b in _bookings)
        for (final p in _maps(b['payments']))
          if (on(p['createdAt'])) p,
    ];
    Json money(String method) {
      var received = 0;
      var reduced = 0;
      for (final p in payments.where((p) => p['method'] == method)) {
        final amount = p['amountVnd'] as int;
        amount > 0 ? received += amount : reduced -= amount;
      }
      return {'receivedVnd': received, 'reducedVnd': reduced};
    }

    return {
      'date': date,
      'today': today,
      'stays': {
        'checkedIn': stays
            .where((s) => s['movedFromId'] == null && on(s['checkedInAt']))
            .length,
        'checkedOut': stays
            .where(
              (s) =>
                  !moved.contains(s['bookingRoomId']) && on(s['checkedOutAt']),
            )
            .length,
      },
      'money': {
        'cash': money('cash'),
        'banking': {
          ...money('banking'),
          'unconfirmedVnd': payments
              .where(
                (p) =>
                    p['method'] == 'banking' &&
                    (p['amountVnd'] as int) > 0 &&
                    _reviews[p['id']]?['outcome'] != 'matched',
              )
              .fold<int>(0, (sum, p) => sum + (p['amountVnd'] as int)),
        },
      },
      'bookings': {
        'cancelled': _bookings
            .where(
              (b) =>
                  b['status'] == 'cancelled' &&
                  b['confirmedAt'] != null &&
                  on(b['cancelledAt']),
            )
            .length,
        'noShow': _bookings
            .where((b) => b['status'] != 'cancelled' && on(_noShowAt(b)))
            .length,
      },
      'now': {'pendingReviews': _reviewQueue(null).length},
    };
  }

  // ---- Đối soát (số minh hoạ, không phải quy tắc tính tiền thật) ----

  String _settleOn(Json booking) =>
      _day(_maps(booking['stays']).last['endsAt']);

  String _state(Json booking) {
    if (booking['status'] == 'held') return 'open';
    if (booking['status'] != 'confirmed') return 'not_counted';
    return _maps(booking['stays']).every((s) => s['status'] == 'checked_out')
        ? 'counted'
        : 'open';
  }

  int _listPrice(Json booking) =>
      (booking['price'] as Json)['listPriceVnd'] as int? ?? 0;

  int _commission(Json booking) =>
      _listPrice(booking) *
      (_channel(booking['channelCode'] as String)['commissionPercent']
              as int? ??
          0) ~/
      100;

  int _fee(Json booking) =>
      _channel(booking['channelCode'] as String)['serviceFeeVnd'] as int? ?? 0;

  int _unconfirmed(Json booking) => _maps(booking['payments'])
      .where(
        (p) =>
            p['method'] == 'banking' &&
            _reviews[p['id']]?['outcome'] != 'matched',
      )
      .length;

  Object? _settlementRoute(
    String method,
    List<String> path,
    Map<String, String> query,
    Json body,
  ) {
    switch ((method, path)) {
      case ('GET', ['g2j']):
        return _g2j(query['month']!, int.parse(query['half']!));
      case ('GET', ['channels']):
        return _channelReport(query['from']!, query['to']!);
      case ('GET', ['locks']):
        return _periods(query['month']!);
      case ('POST', ['locks']):
        _periodLocks['${body['channelCode']}|${body['from']}'] = {
          'lockedAt': _now,
          'lockedBy': 'CHU',
        };
        _log('settlement.locked');
        return null;
      case ('POST', ['locks', 'unlock']):
        _periodLocks.remove('${body['channelCode']}|${body['from']}');
        _log('settlement.unlocked');
        return null;
      default:
        unhandled.add('$method settlements/${path.join('/')}');
        throw const _Fail(404, 'Bản xem thử chưa hỗ trợ thao tác này.');
    }
  }

  (String, String) _half(String month, int half) {
    final year = int.parse(month.substring(0, 4));
    final m = int.parse(month.substring(5));
    final last = DateTime.utc(year, m + 1, 0).day;
    return half == 1
        ? ('$month-01', '$month-15')
        : ('$month-16', '$month-$last');
  }

  bool _within(String day, String from, String to) =>
      day.compareTo(from) >= 0 && day.compareTo(to) <= 0;

  Json _g2j(String month, int half) {
    final (from, to) = _half(month, half);
    final lines = <Json>[];
    final sums = <String, int>{};
    var count = 0;
    var open = 0;
    var skipped = 0;
    var unconfirmed = 0;
    for (final b in _bookings) {
      if (b['channelCode'] != 'g2j' || !_within(_settleOn(b), from, to)) {
        continue;
      }
      final state = _state(b);
      final counted = state == 'counted';
      final base = _listPrice(b);
      final hotel = _collected(b, 'booking');
      final commission = _commission(b);
      final fee = _fee(b);
      final debt = base - hotel;
      final values = {
        'commissionBaseVnd': base,
        'debtVnd': debt,
        'commissionVnd': commission,
        'serviceFeeVnd': fee,
        'channelNetVnd': debt - commission - fee,
      };
      if (counted) {
        count++;
        values.forEach((k, v) => sums[k] = (sums[k] ?? 0) + v);
        if (_unconfirmed(b) > 0) unconfirmed++;
      } else if (state == 'open') {
        open++;
      } else {
        skipped++;
      }
      lines.add({
        'bookingId': b['bookingId'],
        'bookingCode': b['code'],
        'externalCode': b['externalCode'],
        'bookingStatus': b['status'],
        'nonRefundable': b['nonRefundable'],
        'state': state,
        'settleOn': _settleOn(b),
        ...values,
        'hotelCollectedVnd': hotel,
        'extraCollectedVnd': _collected(b, 'extra'),
        'bankingUnconfirmed': _unconfirmed(b),
        'inTotals': counted,
      });
    }
    return {
      'period': {'month': month, 'half': half, 'from': from, 'to': to},
      'termsCycle': 'half_month',
      'totals': {
        'bookings': count,
        for (final k in const [
          'commissionBaseVnd',
          'debtVnd',
          'commissionVnd',
          'serviceFeeVnd',
          'channelNetVnd',
        ])
          k: sums[k] ?? 0,
      },
      'pending': {
        'needsReview': 0,
        'open': open,
        'notCounted': skipped,
        'extraNotCommissionedVnd': 0,
        'bookingsWithUnconfirmedBanking': unconfirmed,
      },
      'lines': lines,
      'notes': ['Số liệu mẫu, chỉ để xem giao diện.'],
    };
  }

  Json _recorded(Iterable<Json> bookings) {
    final counted = bookings.where((b) => b['status'] == 'confirmed').toList();
    int sum(int Function(Json) f) => counted.fold(0, (s, b) => s + f(b));
    return {
      'bookings': counted.length,
      'valueVnd': sum(_listPrice),
      'hotelCollectedVnd': sum((b) => _collected(b, 'booking')),
      'extraCollectedVnd': sum((b) => _collected(b, 'extra')),
      'bookingsWithUnconfirmedBanking': counted
          .where((b) => _unconfirmed(b) > 0)
          .length,
      'open': bookings.where((b) => b['status'] == 'held').length,
      'notCounted': bookings.where((b) => b['status'] == 'cancelled').length,
      'needsReview': 0,
    };
  }

  Json _channelReport(String from, String to) {
    final inRange = _bookings
        .where((b) => _within(_day(b['createdAt']), from, to))
        .toList();
    Json? settled(String code) {
      if (_directPay.contains(code)) return null;
      final done = _bookings
          .where(
            (b) =>
                b['channelCode'] == code &&
                _within(_settleOn(b), from, to) &&
                _state(b) == 'counted',
          )
          .toList();
      int sum(int Function(Json) f) => done.fold(0, (s, b) => s + f(b));
      return {
        'bookings': done.length,
        'commissionVnd': sum(_commission),
        'serviceFeeVnd': sum(_fee),
        'channelNetVnd': sum(
          (b) =>
              _listPrice(b) -
              _collected(b, 'booking') -
              _commission(b) -
              _fee(b),
        ),
        'missingTerms': 0,
        'open': 0,
        'needsReview': 0,
        'bookingsWithUnconfirmedBanking': done
            .where((b) => _unconfirmed(b) > 0)
            .length,
      };
    }

    return {
      'totals': _recorded(inRange),
      'channels': [
        for (final c in _channels)
          if (inRange.any((b) => b['channelCode'] == c['code']))
            {
              'channelCode': c['code'],
              'channelName': c['name'],
              'recorded': _recorded(
                inRange.where((b) => b['channelCode'] == c['code']).toList(),
              ),
              'settled': settled(c['code'] as String),
            },
      ],
    };
  }

  List<Json> _periods(String month) => [
    for (final c in _channels)
      if (!_directPay.contains(c['code']))
        for (final half in const [1, 2])
          () {
            final (from, to) = _half(month, half);
            final mine = _bookings.where(
              (b) =>
                  b['channelCode'] == c['code'] &&
                  _within(_settleOn(b), from, to),
            );
            final lock = _periodLocks['${c['code']}|$from'];
            return <String, Object?>{
              'channelCode': c['code'],
              'channelName': c['name'],
              'from': from,
              'to': to,
              'ended': to.compareTo(_day(_now)) < 0,
              'counted': mine.where((b) => _state(b) == 'counted').length,
              'open': mine.where((b) => _state(b) == 'open').length,
              'needsReview': 0,
              'missingTerms': 0,
              'lockedAt': lock?['lockedAt'],
              'lockedBy': lock?['lockedBy'],
            };
          }(),
  ];

  // ---- Cài đặt khách sạn ----

  Json get _alertSettings {
    final limit = _dailyLimit ?? 50;
    return {
      'enabled': _alertsEnabled,
      'dailyLimit': _dailyLimit,
      'defaultDailyLimit': 50,
      'effectiveDailyLimit': limit,
      'usedToday': 0,
      'limitReached': _alertsEnabled && limit == 0,
      'providerConfigured': false,
    };
  }

  Json get _area {
    final area = _areas.where((a) => a['id'] == _areaId).firstOrNull;
    return {'areaId': area?['id'], 'areaName': area?['name']};
  }

  Json _typeRate(Json type) => {
    'roomTypeId': type['id'],
    'code': type['code'],
    'name': type['name'],
    'description': type['description'] ?? '',
    'amenities': type['amenities'] ?? const <Object?>[],
    'rate': type['rate'],
  };

  Json _nonRefundable(Json channel) => {
    'code': channel['code'],
    'name': channel['name'],
    'isActive': true,
    'enabled': !_nonRefundableOff.contains(channel['code']),
  };

  Json _threshold(Json channel) => {
    'channelCode': channel['code'],
    'channelName': channel['name'],
    'threshold': channel['threshold'],
  };

  Object? _hotelRoute(
    String method,
    List<String> path,
    Map<String, String> query,
    Json body,
  ) {
    Json type(String id) => _types.firstWhere((t) => t['id'] == id);
    switch ((method, path)) {
      case ('GET', ['booking-rules']):
        return _rulesOfBooking;
      case ('PATCH', ['booking-rules']):
        _log('hotel.booking_rules_updated');
        return _rulesOfBooking = {..._rulesOfBooking, ...body};
      case ('GET', ['cleaning']):
        return {'cleaningMinutes': _cleaning};
      case ('PATCH', ['cleaning']):
        _cleaning = body['cleaningMinutes'] as int;
        _log('hotel.cleaning_minutes_updated');
        return {'cleaningMinutes': _cleaning};
      case ('GET', ['guest-privacy']):
        return {'anonymous': _anonymous, 'guestAppAnonymous': false};
      case ('PATCH', ['guest-privacy']):
        _anonymous = body['anonymous'] as bool;
        _log('hotel.guest_anonymous_updated');
        return {'anonymous': _anonymous, 'guestAppAnonymous': false};
      case ('GET', ['alert-settings']):
        return _alertSettings;
      case ('PATCH', ['alert-settings']):
        if (body['enabled'] case final bool enabled) _alertsEnabled = enabled;
        if (body.containsKey('dailyLimit')) {
          _dailyLimit = body['dailyLimit'] as int?;
        }
        _log('hotel.alert_settings_updated');
        return _alertSettings;
      case ('GET', ['ack-stats']):
        return _ackStats(int.parse(query['days'] ?? '7'));
      case ('GET', ['ack-stats', 'late']):
        final day = _day(_base.toIso8601String());
        return {
          'staff': [
            if (query['month'] == day.substring(0, 7))
              {
                'staffCode': 'LT2',
                'acknowledged': 14,
                'late': 1,
                'lateOrders': [
                  {
                    'bookingCode': 'MT6P2V',
                    'waitingSince': '$day 01:12:05',
                    'acknowledgedAt': '$day 01:13:40',
                    'waitedSeconds': 95,
                  },
                ],
              },
          ],
        };
      case ('GET', ['area']):
        return _area;
      case ('PUT', ['area']):
        _areaId = body['areaId'] as String;
        _log('hotel.area_assigned');
        return _area;
      case ('DELETE', ['area']):
        _areaId = null;
        _log('hotel.area_unassigned');
        return _area;
      case ('GET', ['non-refundable-channels']):
        return [
          for (final c in _channels)
            if (c['code'] != 'direct' && c['code'] != 'walk_in')
              _nonRefundable(c),
        ];
      case ('PUT', ['non-refundable-channels', final code]):
        body['enabled'] == true
            ? _nonRefundableOff.remove(code)
            : _nonRefundableOff.add(code);
        _log('hotel.non_refundable_channel_updated');
        return _nonRefundable(_channel(code));
      case ('GET', ['channel-thresholds']):
        return [
          for (final c in _channels)
            if (c['code'] != 'direct' && c['code'] != 'walk_in') _threshold(c),
        ];
      case ('PUT', ['channel-thresholds', final code]):
        final channel = _channel(code)..['threshold'] = body['threshold'];
        _log('hotel.channel_threshold_updated');
        return _threshold(channel);
      case ('GET', ['channel-close-alerts']):
        return _closeAlerts();
      case ('PATCH', ['rooms', final id]):
        return _updateRoom(id, body);
      case ('PATCH', ['room-types', final id]):
        final t = type(id);
        if (body['expected'] case final Map<String, Object?> expected) {
          final now = <String, Object?>{
            'description': t['description'] ?? '',
            'amenities': t['amenities'] ?? const <Object?>[],
          };
          // So JSON để so được cả danh sách.
          String json(Map<String, Object?> m, String key) => jsonEncode(m[key]);
          final changes = ['name', 'description', 'amenities'].any(
            (k) =>
                body.containsKey(k) && json(body, k) != json({...t, ...now}, k),
          );
          if (changes &&
              now.keys.any((k) => json(expected, k) != json(now, k))) {
            throw const _Fail(
              409,
              'Mô tả hoặc tiện ích vừa được sửa từ nơi khác. Xem nội dung mới '
                  'rồi nhập lại',
              'room_type_info_changed',
            );
          }
        }
        for (final key in const ['name', 'description', 'amenities']) {
          if (body.containsKey(key)) t[key] = body[key];
        }
        _log('room_type.updated');
        return _typeRate(t);
      case ('GET', ['room-rates']):
        return _types.map(_typeRate).toList();
      case ('PUT', ['room-rates', final id]):
        final t = type(id)..['rate'] = ({...body}..remove('expected'));
        _log('hotel.room_rate_updated');
        return _typeRate(t);
      case ('DELETE', ['room-rates', final id]):
        final t = type(id)..['rate'] = null;
        _log('hotel.room_rate_deleted');
        return _typeRate(t);
      case ('GET', ['rate-rules']):
        return _rules;
      case ('POST', ['rate-rules']):
        _rules.add({...body, 'id': _newId('rule'), 'updatedAt': _now});
        _log('hotel.rate_rule_created');
        return _rules.last;
      case ('PUT', ['rate-rules', final id]):
        final i = _rules.indexWhere((r) => r['id'] == id);
        if (i < 0) throw const _Fail(404, 'Không tìm thấy giá riêng.');
        _rules[i] = {
          ...body..remove('expectedUpdatedAt'),
          'id': id,
          'updatedAt': _now,
        };
        _log('hotel.rate_rule_updated');
        return _rules[i];
      case ('DELETE', ['rate-rules', final id]):
        _rules.removeWhere((r) => r['id'] == id);
        _log('hotel.rate_rule_deleted');
        return null;
      default:
        unhandled.add('$method hotel/${path.join('/')}');
        if (method == 'GET') return <Object?>[];
        throw const _Fail(404, 'Bản xem thử chưa hỗ trợ thao tác này.');
    }
  }

  List<Json> _closeAlerts() {
    final now = DateTime.now();
    final alerts = <Json>[];
    for (final t in _types) {
      final left = _free(t['code'], now, now.add(const Duration(hours: 1)));
      final channels = [
        for (final c in _channels)
          if (c['threshold'] case final int limit when left <= limit)
            {'channelCode': c['code'], 'channelName': c['name']},
      ];
      if (channels.isEmpty) continue;
      alerts.add({
        'roomTypeId': t['id'],
        'roomTypeName': t['name'],
        'roomsLeft': left,
        'firstAt': _iso(now),
        'channels': channels,
      });
    }
    return alerts;
  }

  Json _ackStats(int days) {
    final daily = [
      for (var i = days - 1; i >= 0; i--)
        <String, Object?>{
          'day': _day(_iso(_base.subtract(Duration(days: i)))),
          'orders': 8 + i % 4,
          'acknowledgedInTime': 7 + i % 4,
          'acknowledgedLate': 1,
          'notAcknowledged': 0,
          'messages': i % 2,
        },
    ];
    int sum(String key) => daily.fold(0, (s, d) => s + (d[key] as int));
    return {
      'daily': daily,
      'totals': {
        for (final key in const [
          'orders',
          'acknowledgedInTime',
          'acknowledgedLate',
          'notAcknowledged',
          'messages',
        ])
          key: sum(key),
      },
    };
  }

  // ---- Nhân viên ----

  Object? _staffRoute(String method, List<String> path, Json body) {
    Json find(String id) => _staff.firstWhere(
      (s) => s['id'] == id,
      orElse: () => throw const _Fail(404, 'Không tìm thấy nhân viên.'),
    );
    switch ((method, path)) {
      case ('GET', []):
        return _staff;
      case ('POST', []):
        final staff = <String, Object?>{
          ...body,
          'id': _newId('st'),
          'isActive': true,
          'mustChangePassword': true,
          'permissions': <String>[],
        };
        _staff.add(staff);
        _log('staff.created');
        return {'staff': staff, 'temporaryPassword': 'xem-thu-khong-dung'};
      case ('PATCH', [final id]):
        _log('staff.updated');
        return find(id)..addAll(body);
      case ('POST', [final id, 'reset-password']):
        find(id)['mustChangePassword'] = true;
        _log('staff.password_reset');
        return {'temporaryPassword': 'xem-thu-khong-dung'};
      case ('POST', [final id, 'revoke-sessions']):
        find(id);
        _log('staff.sessions_revoked');
        return {'revoked': 1};
      case ('PUT' || 'DELETE', [final id, 'permissions', final permission]):
        final staff = find(id);
        staff['permissions'] = [
          for (final p in staff['permissions'] as List<Object?>)
            if (p != permission) p,
          if (method == 'PUT') permission,
        ];
        _log(
          method == 'PUT'
              ? 'staff.permission_granted'
              : 'staff.permission_revoked',
        );
        return staff;
      default:
        unhandled.add('$method staff/${path.join('/')}');
        throw const _Fail(404, 'Bản xem thử chưa hỗ trợ thao tác này.');
    }
  }

  // ---- Hồ sơ lưu trú (chỉ nằm trong bộ nhớ) ----

  static const _guestFields = [
    'fullName',
    'birthDate',
    'gender',
    'documentType',
    'documentNumber',
    'nationality',
    'address',
    'phone',
  ];

  List<String> _missing(Json guest) {
    final profile = guest['profile'] as Json;
    return [
      for (final f in _guestFields)
        if (profile[f] == null) f,
    ];
  }

  Json _summary(Json guest) => {
    'id': guest['id'],
    'missingFields': _missing(guest),
    'declarationStatus': guest['declarationStatus'],
    'declaredAt': guest['declaredAt'],
    'updatedAt': guest['updatedAt'],
  };

  Object? _guestRoute(String method, List<String> path, Json body) {
    final id = path.isEmpty ? '' : path.first;
    final guest = _guests.values
        .expand((g) => g)
        .where((g) => g['id'] == id)
        .firstOrNull;
    if (guest == null) throw const _Fail(404, 'Không tìm thấy hồ sơ.');
    switch ((method, path.length)) {
      case ('GET', 1):
        _log('stay_guest.viewed');
        return guest;
      case ('PUT', 1):
        guest['profile'] = {...body}..remove('expectedUpdatedAt');
        guest['updatedAt'] = _now;
        if (guest['declarationStatus'] == 'declared') {
          guest['declarationStatus'] = 'outdated';
        }
        _log('stay_guest.updated');
        return guest;
      case ('DELETE', 1):
        for (final list in _guests.values) {
          list.remove(guest);
        }
        _log('stay_guest.deleted');
        return null;
      case ('POST', 2):
        guest['declarationStatus'] = 'declared';
        guest['declaredAt'] = _now;
        _log('stay_guest.declared');
        return _summary(guest);
      default:
        throw const _Fail(404, 'Bản xem thử chưa hỗ trợ thao tác này.');
    }
  }

  Json _pending(bool past) {
    final stays = <Json>[];
    for (final b in _bookings) {
      for (final s in _maps(b['stays'])) {
        if (s['status'] != (past ? 'checked_out' : 'checked_in')) continue;
        final guests = _guests[s['bookingRoomId']] ?? const <Json>[];
        final waiting = [
          for (final (i, g) in guests.indexed)
            if (g['declarationStatus'] != 'declared')
              {..._summary(g), 'position': i + 1},
        ];
        if (guests.isNotEmpty && waiting.isEmpty) continue;
        stays.add({
          'bookingRoomId': s['bookingRoomId'],
          'bookingCode': b['code'],
          'roomCode': s['roomCode'],
          'checkedInAt': s['checkedInAt'],
          'checkedOutAt': s['checkedOutAt'],
          'guestCount': guests.length,
          'guests': waiting,
        });
      }
    }
    return {'stays': stays, 'truncated': false};
  }

  Json _lookup(String query) {
    final text = query.trim().toLowerCase();
    _log('guest_lookup.searched');
    return {
      'results': [
        for (final b in _bookings)
          if (text.isNotEmpty &&
              (b['guestNickname'] as String? ?? '').toLowerCase().contains(
                text,
              ))
            {
              'bookingId': b['bookingId'],
              'bookingCode': b['code'],
              'guestNickname': b['guestNickname'],
              'guestFullName': null,
              'guestAnonymous': _anonymous,
              'lastStayAt': _maps(b['stays']).last['startsAt'],
              'roomCode': _maps(b['stays']).last['roomCode'],
              'matchedBy': ['nickname'],
              'stayGuestIds': <String>[],
            },
      ],
      'truncated': false,
    };
  }
}
