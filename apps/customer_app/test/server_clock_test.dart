// Máy đặt sai giờ: đồng hồ chỉnh theo header `Date` của máy chủ.
import 'dart:convert';

import 'package:customer_app/app.dart';
import 'package:customer_app/core/clock.dart';
import 'package:customer_app/core/hotel_time.dart';
import 'package:customer_app/data/api/api_booking_repository.dart';
import 'package:customer_app/data/api/api_client.dart';
import 'package:customer_app/data/api/device_key.dart';
import 'package:customer_app/domain/stay_window.dart';
import 'package:customer_app/ui/format.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:http_parser/http_parser.dart';

import 'support.dart';

class _Store implements SecretStore {
  @override
  Future<String?> read(String key) async => 'A' * 43;

  @override
  Future<void> write(String key, String value) async {}
}

/// Giờ thật của máy chủ (cùng thời điểm với [testNow] theo giờ khách sạn).
final serverNow = testNow().subtract(hotelUtcOffset);

http.Response _json(Object? body, {DateTime? date, String? age}) =>
    http.Response.bytes(
      utf8.encode(jsonEncode(body)),
      200,
      headers: {if (date != null) 'date': formatHttpDate(date), 'age': ?age},
    );

void main() {
  late FakeClock device;
  late ServerClock clock;

  setUp(() {
    device = FakeClock(testNow());
    clock = ServerClock(device.call);
  });

  ApiClient client(http.Response Function(http.Request) reply) => ApiClient(
    baseUrl: Uri.parse('http://test'),
    client: MockClient((r) async => reply(r)),
    deviceKey: DeviceKey(_Store()),
    onServerTime: clock.observe,
  );

  test('lệch dưới 1 phút thì không bù', () {
    clock.observe(serverNow.add(const Duration(seconds: 59)));
    expect(clock(), device.now);
    clock.observe(serverNow.subtract(const Duration(seconds: 59)));
    expect(clock(), device.now);
  });

  test('lệch lớn thì bù, chỉnh lại giờ máy thì thôi bù', () {
    var changes = 0;
    clock.addListener(() => changes++);
    device.now = testNow().add(const Duration(hours: 3));

    clock.observe(serverNow);
    expect(clock(), testNow());
    device.advance(const Duration(minutes: 5));
    expect(clock(), testNow().add(const Duration(minutes: 5)));

    // Độ trễ mạng vài giây: không nhảy.
    clock.observe(serverNow.add(const Duration(minutes: 4, seconds: 57)));
    expect(changes, 1);

    device.now = testNow().add(const Duration(minutes: 6));
    clock.observe(serverNow.add(const Duration(minutes: 6)));
    expect(clock(), device.now);
    expect(changes, 2);
  });

  test('ApiClient đọc header Date, cộng Age', () async {
    device.now = testNow().subtract(const Duration(days: 1));
    await client((_) => _json(const [], date: serverNow, age: '600')).get('/x');
    expect(clock(), testNow().add(const Duration(minutes: 10)));
  });

  test('thiếu, sai định dạng hoặc trang HTML thì bỏ qua Date', () async {
    device.now = testNow().add(const Duration(hours: 2));
    await client((_) => _json(const [])).get('/x');
    await client((_) => http.Response('[]', 200, headers: {'date': 'hôm nay'}))
        .get('/x');
    await expectLater(
      client(
        (_) => http.Response(
          '<html>',
          200,
          headers: {'date': formatHttpDate(serverNow)},
        ),
      ).get('/x'),
      throwsA(anything),
    );
    expect(clock(), device.now);
  });

  test('đếm ngược giữ chỗ không bù hai lần', () async {
    device.now = testNow().add(const Duration(hours: 3));
    final repo = ApiBookingRepository(
      api: client(
        (_) => _json({
          'holdId': 'hold-1',
          'expiresAt': serverNow
              .add(const Duration(minutes: 9))
              .toIso8601String(),
          'serverTime': serverNow.toIso8601String(),
          'priceVnd': null,
        }, date: serverNow),
      ),
      clock: clock.call,
    );
    final hold = await repo.createHold(
      hotel: hotel('h1'),
      roomType: standard,
      window: defaultWindowFor(StayType.hour, testNow()),
    );
    expect(hold.expiresAt.difference(clock()), const Duration(minutes: 9));
    device.advance(const Duration(minutes: 9));
    expect(hold.isExpired(clock()), isTrue);
  });

  for (final skew in const [Duration(days: 1), Duration(hours: -5)]) {
    testWidgets('khung giờ mặc định theo giờ máy chủ, máy lệch $skew', (
      tester,
    ) async {
      device.now = testNow().add(skew);
      final searches = <Map<String, String>>[];
      final api = client((r) {
        if (r.url.path == '/public/hotels') {
          searches.add(r.url.queryParameters);
        }
        return _json(
          r.url.path == '/public/areas'
              ? [
                  {'id': 'area-1', 'name': 'Quận 1'},
                ]
              : const [],
          date: serverNow,
        );
      });
      await tester.pumpWidget(
        CustomerApp(
          repository: ApiBookingRepository(api: api, clock: clock.call),
          clock: clock.call,
          clockChanges: clock,
        ),
      );
      await settle(tester);

      final expected = defaultWindowFor(StayType.hour, testNow());
      expect(find.text(formatWindow(expected, testNow())), findsWidgets);
      expect(searches, isNotEmpty);
      expect(searches.last.values, contains(hotelIso(expected.start)));
    });
  }
}
