import 'package:customer_app/data/api/api_client.dart';
import 'package:customer_app/data/api/device_key.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class MemoryStore implements SecretStore {
  final values = <String, String>{};
  int writes = 0;
  bool broken = false;

  @override
  Future<String?> read(String key) async {
    if (broken) throw Exception('kho hỏng');
    return values[key];
  }

  @override
  Future<void> write(String key, String value) async {
    writes++;
    values[key] = value;
  }
}

void main() {
  test('sinh một lần, đủ dài, lần mở app sau vẫn là mã đó', () async {
    final store = MemoryStore();
    final key = DeviceKey(store);
    final results = await Future.wait([key.value(), key.value()]);
    expect(results[0], results[1]);
    expect(results[0], matches(RegExp(r'^[A-Za-z0-9_-]{43}$')));
    expect(store.writes, 1);
    expect(await DeviceKey(store).value(), results[0]);
    expect(await DeviceKey(MemoryStore()).value(), isNot(results[0]));
  });

  test('đọc kho lỗi thì không sinh mã đè, và thử lại được', () async {
    final store = MemoryStore()..broken = true;
    final key = DeviceKey(store);
    await expectLater(key.value(), throwsException);
    expect(store.writes, 0);
    store.broken = false;
    expect(await key.value(), isNotEmpty);
  });

  test('mã chỉ gửi trong header khi lời gọi cần định danh', () async {
    final seen = <http.Request>[];
    final key = DeviceKey(MemoryStore());
    final api = ApiClient(
      baseUrl: Uri.parse('https://may-chu.test'),
      deviceKey: key,
      client: MockClient((r) async {
        seen.add(r);
        return http.Response('{}', 200);
      }),
    );
    await api.get('/health');
    await api.get('/x', identify: true);
    await api.post('/x', identify: true);

    final value = await key.value();
    expect(seen[0].headers, isNot(contains(ApiClient.deviceKeyHeader)));
    for (final r in seen.skip(1)) {
      expect(r.headers[ApiClient.deviceKeyHeader], value);
      expect(r.url.toString(), isNot(contains(value)));
    }
  });
}
