import 'dart:async';
import 'dart:convert';

import 'package:customer_app/data/api/api_client.dart';
import 'package:customer_app/data/api/api_config.dart';
import 'package:customer_app/domain/exceptions.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

ApiClient client(
  Future<http.Response> Function(http.Request) handler, {
  String base = 'http://may-chu.test/api/',
  Duration timeout = const Duration(seconds: 1),
}) => ApiClient(
  baseUrl: Uri.parse(base),
  client: MockClient(handler),
  timeout: timeout,
);

http.Response json(Object body, int status) =>
    http.Response.bytes(utf8.encode(jsonEncode(body)), status);

void main() {
  test('địa chỉ API: trống là chưa cấu hình, sai thì báo ngay', () {
    expect(apiBaseUrl(''), isNull);
    expect(apiBaseUrl('http://10.0.2.2:3000')!.port, 3000);
    expect(() => apiBaseUrl('10.0.2.2:3000'), throwsFormatException);
    expect(() => apiBaseUrl('/api'), throwsFormatException);
  });

  test('bản release bắt buộc API_BASE_URL https', () {
    expect(() => apiBaseUrl('', true), throwsFormatException);
    expect(
      () => apiBaseUrl('http://may-chu.test', true),
      throwsFormatException,
    );
    expect(apiBaseUrl('https://may-chu.test', true)!.host, 'may-chu.test');
  });

  test('nối đường dẫn sau địa chỉ gốc và đọc /health', () async {
    late Uri called;
    final api = client((r) async {
      called = r.url;
      return json({'status': 'ok'}, 200);
    });
    expect(await api.health(), isTrue);
    expect(called.toString(), 'http://may-chu.test/api/health');
  });

  test('lỗi 4xx giữ câu báo của backend, 5xx thì không', () async {
    Future<ServerException> errorFor(int status) async {
      try {
        await client((_) async => json({'message': 'Đã hết phòng'}, status))
            .post('/x');
      } on ServerException catch (e) {
        return e;
      }
      throw StateError('phải ném ServerException');
    }

    final conflict = await errorFor(409);
    expect(conflict.statusCode, 409);
    expect(conflict.message, 'Đã hết phòng');
    expect(conflict.errorCode, isNull);
    await expectLater(
      client(
        (_) async => json({'message': 'Hết', 'errorCode': 'sold_out'}, 409),
      ).post('/x'),
      throwsA(
        isA<ServerException>().having((e) => e.errorCode, 'code', 'sold_out'),
      ),
    );
    expect((await errorFor(500)).message, isNot('Đã hết phòng'));
    // Câu của bộ giới hạn tần suất là tiếng Anh, app tự viết câu khác.
    expect((await errorFor(429)).message, contains('quá nhanh'));
  });

  test('mất mạng và quá thời gian chờ đều là lỗi mạng', () async {
    await expectLater(
      client((r) async => throw http.ClientException('x', r.url)).get('/x'),
      throwsA(isA<NetworkException>()),
    );
    await expectLater(
      client(
        (_) => Completer<http.Response>().future,
        timeout: const Duration(milliseconds: 10),
      ).get('/x'),
      throwsA(isA<NetworkException>()),
    );
  });

  test('phản hồi không phải JSON không làm app vỡ', () async {
    await expectLater(
      client((_) async => http.Response('<html>', 502)).get('/x'),
      throwsA(isA<ServerException>()),
    );
  });

  test('429 với thân HTML vẫn báo thao tác quá nhanh', () async {
    await expectLater(
      client((_) async => http.Response('<html>Too Many</html>', 429))
          .get('/x'),
      throwsA(
        isA<ServerException>()
            .having((e) => e.statusCode, 'status', 429)
            .having((e) => e.message, 'message', contains('quá nhanh')),
      ),
    );
  });

  test('4xx không phải JSON báo lỗi yêu cầu, không báo máy chủ lỗi', () async {
    await expectLater(
      client((_) async => http.Response('<html>Forbidden</html>', 403))
          .get('/x'),
      throwsA(
        isA<ServerException>()
            .having((e) => e.statusCode, 'status', 403)
            .having((e) => e.message, 'message', contains('Yêu cầu')),
      ),
    );
  });
}
