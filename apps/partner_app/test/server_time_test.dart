import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:http_parser/http_parser.dart';
import 'package:partner_app/data/api_client.dart';
import 'package:partner_app/data/hotel_time.dart';

void main() {
  Duration skew() => hotelNow().difference(toHotelTime(DateTime.now()));

  // Độ lệch dùng chung cả app: trả về 0 sau mỗi test.
  tearDown(() => observeServerTime(DateTime.now()));

  test('máy quầy sai giờ thì bù theo giờ máy chủ, lệch nhỏ thì không', () {
    observeServerTime(DateTime.now().add(const Duration(seconds: 20)));
    expect(skew().inSeconds, 0);

    observeServerTime(DateTime.now().add(const Duration(minutes: 45)));
    expect(skew().inMinutes, closeTo(45, 1));

    observeServerTime(DateTime.now());
    expect(skew().inSeconds, 0);
  });

  Future<List<DateTime>> seen(http.Response response) async {
    final times = <DateTime>[];
    final api = ApiClient(
      Uri.parse('http://may-chu/'),
      client: MockClient((_) async => response),
      onServerTime: times.add,
    );
    try {
      await api.get('x');
    } on ApiException {
      // Chỉ xét giờ đọc được.
    }
    return times;
  }

  final sent = DateTime.utc(2026, 12, 23, 8);

  test('đọc giờ từ header Date của phản hồi JSON, cộng tuổi cache', () async {
    final headers = {'date': formatHttpDate(sent), 'age': '60'};
    for (final status in [200, 409]) {
      expect(await seen(http.Response('{}', status, headers: headers)), [
        sent.add(const Duration(minutes: 1)),
      ]);
    }
  });

  test('không tin giờ của trang HTML hay header hỏng', () async {
    final date = formatHttpDate(sent);
    for (final response in [
      http.Response('<html>', 502, headers: {'date': date}),
      http.Response('<html>', 200, headers: {'date': date}),
      http.Response('{}', 200, headers: {'date': 'hong'}),
      http.Response('{}', 200, headers: {'date': date, 'age': '-5'}),
      http.Response('{}', 200),
    ]) {
      expect(await seen(response), isEmpty);
    }
  });
}
