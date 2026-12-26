/// Máy chủ giả trong bộ nhớ cho bản xem thử: trả JSON đúng dạng backend thật,
/// chỉ kiểm sơ sài. Mọi dữ liệu là bịa. Tải lại trang là về dữ liệu ban đầu.
library;

import 'dart:convert';

import 'package:http/http.dart' as http;

typedef Json = Map<String, Object?>;

class _Fail implements Exception {
  const _Fail(this.status, this.message, [this.errorCode]);
  final int status;
  final String message;
  final String? errorCode;
}

const _notFound = _Fail(404, 'Không tìm thấy');

class DemoBackend {
  DemoBackend({DateTime? now}) : _start = (now ?? DateTime.now()).toUtc() {
    _seed();
  }

  final DateTime _start;
  int _serial = 0;
  bool _anonymous = true;

  final _areas = <Json>[];
  final _hotels = <Json>[];
  final _channels = <Json>[];
  final _senders = <Json>[];
  final _emails = <Json>[];
  final _audit = <Json>[]; // Mới nhất trước.
  final _terms = <String, List<Json>>{};
  final _roomTypes = <String, List<Json>>{};
  final _maps = <String, List<Json>>{};

  /// `MÃ_KS/MÃ_ĐƠN` → số lượt không đến; `null` = đơn không từ app Khách.
  final _guestBookings = <String, int?>{
    'MAU/MAU234': 3,
    'MAU/KHA567': 0,
    'MAU/CUA789': null,
    'MAY/MAY456': 2,
  };

  /// Đường dẫn chưa làm, để test phát hiện.
  final unhandled = <String>[];

  String _id(String prefix) => '$prefix-${++_serial}';
  String _ago(Duration d) => _start.subtract(d).toIso8601String();

  /// Ngày `YYYY-MM-DD` theo giờ Việt Nam, cách hôm nay [days] ngày.
  String _day([int days = 0]) => _start
      .add(Duration(hours: 7, days: days))
      .toIso8601String()
      .substring(0, 10);

  void _seed() {
    for (final (i, a) in const [
      ('Quận 1', 10.7758, 106.7009),
      ('Bình Thạnh', 10.8106, 106.7091),
      ('Gò Vấp', 10.8387, 106.6653),
      ('Thủ Đức', null, null),
    ].indexed) {
      _areas.add({
        'id': _id('area'),
        'name': a.$1,
        'sortOrder': (i + 1) * 10,
        'centerLat': a.$2,
        'centerLng': a.$3,
      });
    }

    for (final h in const [
      ('MAU', 'Khách sạn Mẫu', 'Quận 1', 10.7741, 106.7003, '12 Đường Ví Dụ'),
      ('MAY', 'Khách sạn Mây', 'Bình Thạnh', 10.8089, 106.7112, '34 Đường Thử'),
      ('LAXANH', 'Nhà nghỉ Lá Xanh', 'Gò Vấp', null, null, null),
      ('BIENXA', 'Khách sạn Biển Xa', null, null, null, null),
    ]) {
      _hotels.add({
        'code': h.$1,
        'name': h.$2,
        'areaName': h.$3,
        'lat': h.$4,
        'lng': h.$5,
        'address': h.$6 == null ? null : '${h.$6}, ${h.$3}, TP.HCM',
        'phone': h.$6 == null ? null : '02800000001',
      });
      _roomTypes[h.$1] = [
        {'code': 'STD', 'name': 'Phòng tiêu chuẩn'},
        {'code': 'DLX', 'name': 'Phòng cao cấp'},
        {'code': 'VIP', 'name': 'Phòng VIP có bồn tắm'},
      ];
      _terms[h.$1] = [];
      _maps[h.$1] = [];
    }

    for (final c in const [
      ('direct', 'App Khách', false, false, true, true),
      ('walk_in', 'Tại quầy', false, false, true, true),
      ('zalo', 'Zalo', false, true, true, false),
      ('facebook', 'Facebook', false, true, true, false),
      ('nghinhanh', 'Nghỉ Nhanh', true, false, true, false),
      ('phonggio', 'Phòng Giờ', true, false, true, false),
      ('cu', 'Kênh cũ', true, false, false, false),
    ]) {
      _channels.add({
        'code': c.$1,
        'name': c.$2,
        'hasExternalCode': c.$3,
        'isMessaging': c.$4,
        'isActive': c.$5,
        'system': c.$6,
      });
    }

    void term(
      String hotel,
      String channel,
      int days,
      int? bps,
      int? fee,
      String? cycle,
      int? cancel,
    ) {
      _terms[hotel]!.add({
        'channelCode': channel,
        'effectiveFrom': _day(days),
        'commissionBps': bps,
        'serviceFeeVnd': fee,
        'settlementCycle': cycle,
        'freeCancelMinutes': cancel,
      });
    }

    term('MAU', 'nghinhanh', -90, 1500, 5000, 'monthly', 60);
    term('MAU', 'nghinhanh', -20, 1620, 5000, 'semi_monthly', 60);
    term('MAU', 'nghinhanh', 10, 1700, 6000, 'semi_monthly', 30);
    term('MAU', 'phonggio', -45, 1200, null, 'monthly', null);
    term('MAY', 'phonggio', -30, 1000, 3000, 'monthly', 0);

    void map(String hotel, String channel, String external, String type) {
      _maps[hotel]!.add({
        'id': _id('map'),
        'channelCode': channel,
        'externalName': external,
        'roomTypeCode': type,
      });
    }

    map('MAU', 'nghinhanh', 'Standard Room', 'STD');
    map('MAU', 'nghinhanh', 'Deluxe Room', 'DLX');
    map('MAU', 'phonggio', 'Phòng VIP theo giờ', 'VIP');
    map('MAY', 'phonggio', 'Phòng đơn', 'STD');

    for (final s in const [
      ('nghinhanh', 'booking@nghinhanh.example.com', true),
      ('phonggio', 'don-hang@phonggio.example.com', true),
      ('cu', 'cu@kenhcu.example.com', false),
    ]) {
      _senders.add({
        'id': _id('sender'),
        'channelCode': s.$1,
        'address': s.$2,
        'dkimDomain': s.$2.split('@').last,
        'isActive': s.$3,
      });
    }

    void email(String reason, String sender, int minutes, [int? handled]) {
      _emails.add({
        'id': _id('mail'),
        'receivedAt': _ago(Duration(minutes: minutes)),
        'sender': sender,
        'messageId': 'mau-${_serial + 1000}@mail.example.com',
        'reason': reason,
        'handledAt': handled == null ? null : _ago(Duration(minutes: handled)),
      });
    }

    const a = 'booking@nghinhanh.example.com';
    const b = 'don-hang@phonggio.example.com';
    email('not_parsed', a, 14);
    email('no_hotel_code', b, 95);
    email('unknown_hotel_code', a, 310);
    email('ambiguous_hotel_code', b, 1500);
    email('not_parsed', b, 4000, 3900);

    // Đủ hơn một trang để thử nút "Xem cũ hơn".
    const actions = [
      ('area.updated', 'area', 'area-1'),
      ('channel.updated', 'channel', 'phonggio'),
      ('hotel.location_updated', 'hotel', 'MAU'),
      ('channel_terms.created', 'hotel', 'MAU'),
      ('guest_app.anonymous_updated', null, null),
      ('inbound_email.handled', 'inbound_email', 'mail-5'),
    ];
    for (var i = 0; i < 64; i++) {
      final e = actions[i % actions.length];
      _audit.add({
        'id': _id('audit'),
        'at': _ago(Duration(hours: 5 * i + 1)),
        'action': e.$1,
        'actorCode': i % 9 == 8 ? null : 'QTMAU',
        'targetType': e.$2,
        'targetId': e.$3,
      });
    }
  }

  void _log(String action, [String? type, String? target]) => _audit.insert(0, {
    'id': _id('audit'),
    'at': DateTime.now().toUtc().toIso8601String(),
    'action': action,
    'actorCode': 'QTMAU',
    'targetType': type,
    'targetId': target,
  });

  Future<http.Response> handle(http.Request request) async {
    try {
      final body = request.body.isEmpty
          ? <String, Object?>{}
          : jsonDecode(request.body) as Json;
      final path = request.url.pathSegments;
      final result = _route(request.method, path, request.url, body);
      return result == null ? http.Response('', 204) : _reply(200, result);
    } on _Fail catch (f) {
      return _reply(f.status, {
        'message': f.message,
        'errorCode': ?f.errorCode,
      });
    }
  }

  static http.Response _reply(int status, Object body) => http.Response.bytes(
    utf8.encode(jsonEncode(body)),
    status,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );

  Object? _route(String method, List<String> path, Uri url, Json body) {
    switch ((method, path)) {
      case ('GET', ['platform', 'me']):
        return {
          'code': 'QTMAU',
          'displayName': 'Quản trị mẫu',
          'expiresAt': '2999-01-01T00:00:00Z',
        };
      case ('POST', ['platform', 'logout']):
        return null;
      case ('GET', ['platform', 'guest-privacy']):
        return {'anonymous': _anonymous};
      case ('PATCH', ['platform', 'guest-privacy']):
        _anonymous = body['anonymous'] as bool;
        _log('guest_app.anonymous_updated');
        return {'anonymous': _anonymous};
      case ('POST', ['platform', 'guest-devices', 'unblock']):
        return _unblock(body);
      case ('GET', ['platform', 'audit-log']):
        final before = url.queryParameters['before'];
        final start = before == null
            ? 0
            : _audit.indexWhere((e) => e['id'] == before) + 1;
        final limit = int.parse(url.queryParameters['limit'] ?? '50');
        return _audit.skip(start).take(limit).toList();

      case ('GET', ['platform', 'areas']):
        return [..._areas]..sort((a, b) {
          final order = (a['sortOrder'] as int) - (b['sortOrder'] as int);
          return order != 0
              ? order
              : (a['name'] as String).compareTo(b['name'] as String);
        });
      case ('POST', ['platform', 'areas']):
        final area = {
          'id': _id('area'),
          'centerLat': null,
          'centerLng': null,
          ...body,
        };
        _areas.add(area);
        _log('area.created', 'area', area['id'] as String);
        return area;
      case ('PATCH', ['platform', 'areas', final id]):
        final area = _find(_areas, 'id', id);
        final oldName = area['name'];
        area.addAll(body);
        for (final hotel in _hotels) {
          if (hotel['areaName'] == oldName) hotel['areaName'] = area['name'];
        }
        _log('area.updated', 'area', id);
        return area;
      case ('DELETE', ['platform', 'areas', final id]):
        final area = _find(_areas, 'id', id);
        final used = _hotels.where((h) => h['areaName'] == area['name']).length;
        if (used > 0) {
          throw _Fail(
            409,
            'Khu vực đang có $used khách sạn gắn, hãy gỡ khu vực khỏi các '
                'khách sạn đó trước khi xoá',
            'area_in_use',
          );
        }
        _areas.remove(area);
        _log('area.deleted', 'area', id);
        return null;

      case ('GET', ['platform', 'hotels']):
        return [
          ..._hotels,
        ]..sort((a, b) => (a['name'] as String).compareTo(b['name'] as String));
      case ('PUT', ['platform', 'hotels', final code, 'location']):
        final hotel = _find(_hotels, 'code', code);
        if (body.containsKey('lat')) {
          hotel['lat'] = body['lat'];
          hotel['lng'] = body['lng'];
        }
        if (body['address'] case final String address) {
          hotel['address'] = address.isEmpty ? null : address;
        }
        if (body.containsKey('phone')) {
          final phone = body['phone'] as String?;
          hotel['phone'] = phone == null || phone.isEmpty ? null : phone;
        }
        _log('hotel.location_updated', 'hotel', code);
        return hotel;

      case ('GET', ['platform', 'channels']):
        return [..._channels]..sort((a, b) {
          if (a['isActive'] != b['isActive']) {
            return a['isActive'] == true ? -1 : 1;
          }
          return (a['name'] as String).toLowerCase().compareTo(
            (b['name'] as String).toLowerCase(),
          );
        });
      case ('POST', ['platform', 'channels']):
        if (_channels.any((c) => c['code'] == body['code'])) {
          throw const _Fail(409, 'Mã kênh đã có', 'channel_code_taken');
        }
        final channel = {...body, 'isActive': true, 'system': false};
        _channels.add(channel);
        _log('channel.created', 'channel', body['code'] as String);
        return channel;
      case ('PATCH', ['platform', 'channels', final code]):
        final channel = _find(_channels, 'code', code)..addAll(body);
        _log('channel.updated', 'channel', code);
        return channel;

      case ('GET', ['platform', 'hotels', final code, 'channel-terms']):
        final hotel = _find(_hotels, 'code', code);
        final rows = _terms[code]!;
        final sorted = [...rows]
          ..sort((a, b) {
            final byName = _channelName(a).compareTo(_channelName(b));
            return byName != 0
                ? byName
                : (b['effectiveFrom'] as String).compareTo(
                    a['effectiveFrom'] as String,
                  );
          });
        return {
          'hotelCode': code,
          'hotelName': hotel['name'],
          'today': _day(),
          'terms': [for (final row in sorted) _termJson(rows, row)],
        };
      case ('POST', ['platform', 'hotels', final code, 'channel-terms']):
        _find(_hotels, 'code', code);
        final rows = _terms[code]!;
        if ((body['effectiveFrom'] as String).compareTo(_day()) <= 0) {
          throw const _Fail(
            409,
            'Điều khoản mới chỉ áp dụng từ ngày mai trở đi',
            'terms_not_future',
          );
        }
        if (rows.any(
          (r) =>
              r['channelCode'] == body['channelCode'] &&
              r['effectiveFrom'] == body['effectiveFrom'],
        )) {
          throw const _Fail(
            409,
            'Kênh này đã có điều khoản từ ngày đó, hãy chọn ngày khác',
            'terms_date_taken',
          );
        }
        rows.add(body);
        _log('channel_terms.created', 'hotel', code);
        return _termJson(rows, body);

      case ('GET', ['platform', 'inbound-emails']):
        final handled = url.queryParameters['status'] == 'handled';
        return [
          for (final email in _emails)
            if ((email['handledAt'] != null) == handled) email,
        ];
      case ('GET', ['platform', 'inbound-emails', 'mailbox']):
        return {
          'stuck': false,
          'misconfigured': false,
          'lastReadAt': _ago(const Duration(minutes: 2)),
        };
      case ('POST', ['platform', 'inbound-emails', final id, 'handled']):
        _find(_emails, 'id', id)['handledAt'] ??= DateTime.now()
            .toUtc()
            .toIso8601String();
        _log('inbound_email.handled', 'inbound_email', id);
        return null;

      case ('GET', ['platform', 'hotels', final code, 'channel-room-map']):
        final hotel = _find(_hotels, 'code', code);
        final maps = [..._maps[code]!]
          ..sort((a, b) {
            final byName = _channelName(a).compareTo(_channelName(b));
            return byName != 0
                ? byName
                : (a['externalName'] as String).compareTo(
                    b['externalName'] as String,
                  );
          });
        return {
          'hotelCode': code,
          'hotelName': hotel['name'],
          'roomTypes': _roomTypes[code],
          'maps': [for (final row in maps) _mapJson(code, row)],
        };
      case ('POST', ['platform', 'hotels', final code, 'channel-room-map']):
        _find(_hotels, 'code', code);
        final name = (body['externalName'] as String).toLowerCase();
        if (_maps[code]!.any(
          (m) =>
              m['channelCode'] == body['channelCode'] &&
              (m['externalName'] as String).toLowerCase() == name,
        )) {
          throw const _Fail(
            409,
            'Tên hạng phòng này của kênh đã khai, hãy sửa dòng đang có',
            'room_name_taken',
          );
        }
        final row = {'id': _id('map'), ...body};
        _maps[code]!.add(row);
        _log('channel_room_map.created', 'hotel', code);
        return _mapJson(code, row);
      case (
        'PATCH',
        ['platform', 'hotels', final code, 'channel-room-map', final id],
      ):
        _find(_hotels, 'code', code);
        final row = _find(_maps[code]!, 'id', id)..addAll(body);
        _log('channel_room_map.updated', 'hotel', code);
        return _mapJson(code, row);
      case (
        'DELETE',
        ['platform', 'hotels', final code, 'channel-room-map', final id],
      ):
        _find(_hotels, 'code', code);
        _maps[code]!.remove(_find(_maps[code]!, 'id', id));
        _log('channel_room_map.deleted', 'hotel', code);
        return null;

      case ('GET', ['platform', 'channel-senders']):
        return [for (final s in _senders) _senderJson(s)]..sort((a, b) {
          final byName = _channelName(a).compareTo(_channelName(b));
          if (byName != 0) return byName;
          return a['isActive'] == b['isActive']
              ? 0
              : (a['isActive'] == true ? -1 : 1);
        });
      case ('POST', ['platform', 'channel-senders']):
        if (_senders.any(
          (s) =>
              s['channelCode'] == body['channelCode'] &&
              s['address'] == body['address'],
        )) {
          throw const _Fail(
            409,
            'Địa chỉ này của kênh đã khai, hãy sửa dòng đang có',
            'sender_taken',
          );
        }
        final sender = {'id': _id('sender'), ...body, 'isActive': true};
        _senders.add(sender);
        _log(
          'channel_sender.created',
          'channel',
          body['channelCode'] as String,
        );
        return _senderJson(sender);
      case ('PATCH', ['platform', 'channel-senders', final id]):
        final sender = _find(_senders, 'id', id)..addAll(body);
        _log(
          'channel_sender.updated',
          'channel',
          sender['channelCode'] as String,
        );
        return _senderJson(sender);
    }
    unhandled.add('$method ${url.path}');
    throw const _Fail(404, 'Bản xem thử chưa làm thao tác này');
  }

  Json _unblock(Json body) {
    final key = '${body['hotelCode']}/${body['bookingCode']}';
    if (!_guestBookings.containsKey(key)) {
      throw const _Fail(404, 'Không tìm thấy đơn', 'booking_not_found');
    }
    final noShows = _guestBookings[key];
    if (noShows == null) {
      throw const _Fail(
        409,
        'Đơn này không đặt từ app Khách nên không gắn với máy nào',
        'not_guest_app_booking',
      );
    }
    _guestBookings[key] = 0;
    _log(
      'guest_device.no_show_reset',
      'booking',
      body['bookingCode'] as String,
    );
    return {'noShows': noShows};
  }

  Json _find(List<Json> rows, String key, String value) =>
      rows.firstWhere((r) => r[key] == value, orElse: () => throw _notFound);

  String _channelName(Json row) =>
      _find(_channels, 'code', row['channelCode'] as String)['name'] as String;

  Json _senderJson(Json row) => {...row, 'channelName': _channelName(row)};

  Json _mapJson(String hotel, Json row) => {
    ...row,
    'channelName': _channelName(row),
    'roomTypeName': _find(
      _roomTypes[hotel]!,
      'code',
      row['roomTypeCode'] as String,
    )['name'],
  };

  /// `current` = dòng mới nhất của kênh đã tới ngày hiệu lực.
  Json _termJson(List<Json> rows, Json row) {
    String? latest;
    for (final other in rows) {
      final from = other['effectiveFrom'] as String;
      if (other['channelCode'] == row['channelCode'] &&
          from.compareTo(_day()) <= 0 &&
          (latest == null || from.compareTo(latest) > 0)) {
        latest = from;
      }
    }
    return {
      ...row,
      'channelName': _channelName(row),
      'current': row['effectiveFrom'] == latest,
    };
  }
}
