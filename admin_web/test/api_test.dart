import 'dart:async';
import 'dart:convert';

import 'package:admin_web/config.dart';
import 'package:admin_web/data/admin_api.dart';
import 'package:admin_web/data/api_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

final base = Uri.parse('https://api.example/api/');

http.Response reply(Object? body, [int status = 200]) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  status,
  headers: {'content-type': 'application/json'},
);

(HttpAdminApi, List<http.Request>) apiWith(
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
  )..token = 'pa_x';
  return (HttpAdminApi(client), sent);
}

void main() {
  test('lỗi kiểm dữ liệu: bỏ tên trường kỹ thuật', () async {
    final api = HttpAdminApi(
      ApiClient(
        Uri.parse('http://x/api/'),
        client: MockClient(
          (_) async => http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'message': ['phone: Số điện thoại sai', 'Lưu ý: giữ nguyên'],
              }),
            ),
            400,
          ),
        ),
      ),
    );
    await expectLater(
      api.setHotelLocation('KSA', null, phone: '1'),
      throwsA(
        isA<ApiException>().having(
          (e) => e.message,
          'message',
          'Số điện thoại sai\nLưu ý: giữ nguyên',
        ),
      ),
    );
  });

  group('resolveApiBaseUrl', () {
    final page = Uri.parse('http://localhost:8080/#/');

    test('đường dẫn tương đối tính theo trang (proxy lúc dev)', () {
      expect(
        resolveApiBaseUrl('/api', web: true, release: false, page: page),
        Uri.parse('http://localhost:8080/api/'),
      );
    });

    test('bản phát hành bắt buộc https trừ localhost', () {
      expect(
        resolveApiBaseUrl(
          'http://api.example',
          web: true,
          release: true,
          page: page,
        ),
        isNull,
      );
      expect(
        resolveApiBaseUrl(
          'https://api.example',
          web: true,
          release: true,
          page: page,
        ),
        Uri.parse('https://api.example/'),
      );
    });

    test('trống: null', () {
      expect(
        resolveApiBaseUrl(' ', web: true, release: false, page: page),
        isNull,
      );
    });
  });

  group('HttpAdminApi', () {
    test('đọc và đổi nút ẩn danh app Khách, gửi token Bearer', () async {
      final (api, sent) = apiWith(
        (r) => reply({'anonymous': r.method == 'GET'}),
      );
      expect(await api.guestAppAnonymous(), isTrue);
      expect(await api.setGuestAppAnonymous(false), isFalse);
      expect(sent.map((r) => '${r.method} ${r.url.path}'), [
        'GET /api/platform/guest-privacy',
        'PATCH /api/platform/guest-privacy',
      ]);
      expect(jsonDecode(sent[1].body), {'anonymous': false});
      expect(sent[0].headers['authorization'], 'Bearer pa_x');
    });

    test('khu vực: danh sách, thêm, sửa chỉ gửi trường đổi', () async {
      final area = {'id': 'a1', 'name': 'Quận 1', 'sortOrder': 1};
      final (api, sent) = apiWith(
        (r) => reply(r.method == 'GET' ? [area] : area),
      );
      final list = await api.areas();
      expect(list.single.name, 'Quận 1');
      expect(list.single.sortOrder, 1);
      await api.createArea(name: 'Quận 1', sortOrder: 1);
      await api.updateArea('a1', sortOrder: 2);
      await api.deleteArea('a1');
      expect(sent.map((r) => '${r.method} ${r.url.path}'), [
        'GET /api/platform/areas',
        'POST /api/platform/areas',
        'PATCH /api/platform/areas/a1',
        'DELETE /api/platform/areas/a1',
      ]);
      expect(sent[3].body, isEmpty);
      expect(jsonDecode(sent[1].body), {'name': 'Quận 1', 'sortOrder': 1});
      expect(jsonDecode(sent[2].body), {'sortOrder': 2});
    });

    test('kênh: danh sách, thêm, sửa chỉ gửi trường đổi', () async {
      final channel = {
        'code': 'g2j',
        'name': 'G2J',
        'hasExternalCode': true,
        'isActive': true,
        'system': false,
      };
      final (api, sent) = apiWith(
        (r) => reply(r.method == 'GET' ? [channel] : channel),
      );
      final list = await api.channels();
      expect(list.single.code, 'g2j');
      expect(list.single.hasExternalCode, isTrue);
      expect(list.single.system, isFalse);
      // Máy chủ bản cũ chưa gửi `isMessaging`.
      expect(list.single.isMessaging, isFalse);
      expect(
        Channel.fromJson({...channel, 'isMessaging': true}).isMessaging,
        isTrue,
      );
      await api.createChannel(
        code: 'traveloka',
        name: 'Traveloka',
        hasExternalCode: true,
        isMessaging: true,
      );
      await api.updateChannel('g2j', isActive: false);
      await api.updateChannel('g2j', name: 'G2J mới');
      expect(sent.map((r) => '${r.method} ${r.url.path}'), [
        'GET /api/platform/channels',
        'POST /api/platform/channels',
        'PATCH /api/platform/channels/g2j',
        'PATCH /api/platform/channels/g2j',
      ]);
      expect(jsonDecode(sent[1].body), {
        'code': 'traveloka',
        'name': 'Traveloka',
        'hasExternalCode': true,
        'isMessaging': true,
      });
      expect(jsonDecode(sent[2].body), {'isActive': false});
      expect(jsonDecode(sent[3].body), {'name': 'G2J mới'});
    });

    test('điều khoản kênh: đọc, thêm gửi đủ trường kể cả null', () async {
      final terms = {
        'channelCode': 'g2j',
        'channelName': 'G2J',
        'effectiveFrom': '2026-12-18',
        'commissionBps': 1620,
        'serviceFeeVnd': 15000.0,
        'settlementCycle': null,
        'freeCancelMinutes': null,
        'current': false,
      };
      final (api, sent) = apiWith(
        (r) => reply(
          r.method == 'GET'
              ? {
                  'hotelCode': 'MAU',
                  'hotelName': 'Mẫu',
                  'today': '2026-12-17',
                  'terms': [terms],
                }
              : terms,
        ),
      );
      final list = await api.channelTerms('MAU');
      expect(list.today, '2026-12-17');
      final first = list.terms.single;
      expect(first.commissionBps, 1620);
      expect(first.serviceFeeVnd, 15000);
      expect(first.settlementCycle, isNull);
      expect(first.freeCancelMinutes, isNull);
      await api.createChannelTerms(
        'MAU',
        channelCode: 'g2j',
        effectiveFrom: '2026-12-18',
        commissionBps: 1620,
        serviceFeeVnd: null,
        settlementCycle: null,
        freeCancelMinutes: 0,
      );
      expect(sent.map((r) => '${r.method} ${r.url.path}'), [
        'GET /api/platform/hotels/MAU/channel-terms',
        'POST /api/platform/hotels/MAU/channel-terms',
      ]);
      expect(jsonDecode(sent[1].body), {
        'channelCode': 'g2j',
        'effectiveFrom': '2026-12-18',
        'commissionBps': 1620,
        'serviceFeeVnd': null,
        'settlementCycle': null,
        'freeCancelMinutes': 0,
      });
    });

    test('lỗi máy chủ: hiện thông báo tiếng Việt của máy chủ', () async {
      final (api, _) = apiWith(
        (_) => reply({'message': 'Tên khu vực đã có'}, 409),
      );
      await expectLater(
        api.createArea(name: 'Quận 1', sortOrder: 0),
        throwsA(
          isA<ApiException>()
              .having((e) => e.message, 'message', 'Tên khu vực đã có')
              .having((e) => e.statusCode, 'status', 409),
        ),
      );
    });

    test('mất mạng: lỗi không rõ kết quả', () async {
      final (api, _) = apiWith((_) => throw http.ClientException('x'));
      await expectLater(
        api.setGuestAppAnonymous(true),
        throwsA(
          isA<ApiException>().having((e) => e.outcomeUnknown, 'unknown', true),
        ),
      );
    });
  });
}
