import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:partner_app/data/api_client.dart';
import 'package:partner_app/data/payments_api.dart';

void main() {
  test('mã yêu cầu là UUID v4', () {
    final id = newRequestId(Random(1));
    expect(
      RegExp(
        r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
      ).hasMatch(id),
      isTrue,
    );
    expect(newRequestId(), isNot(newRequestId()));
  });

  test('đọc giá thật và khoản thu, gửi đúng đường dẫn và body', () async {
    final sent = <String>[];
    final api = HttpPaymentsApi(
      ApiClient(
        Uri.parse('http://x/'),
        client: MockClient((req) async {
          sent.add('${req.method} ${req.url.path} ${req.body}');
          if (req.method == 'GET') {
            return http.Response(
              jsonEncode({
                'price': {
                  'listPriceVnd': 500000,
                  'hotelDiscountVnd': null,
                  'channelDiscountVnd': 50000,
                  'guestTotalVnd': 450000,
                },
                'payments': [
                  {
                    'id': 'p1',
                    'kind': 'booking',
                    'method': 'cash',
                    'amountVnd': 200000,
                    'correctsId': null,
                    'requestId': 'r',
                    'createdAt': '2026-12-16T09:00:00.000Z',
                  },
                ],
                'collected': {'bookingVnd': 200000, 'extraVnd': 0},
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          return http.Response(
            '{}',
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      ),
    );
    final data = await api.list('b1');
    expect(data.price.hotelDiscountVnd, isNull);
    expect(data.price.guestTotalVnd, 450000);
    expect(data.payments.single.method, 'cash');
    expect(data.collectedBookingVnd, 200000);

    await api.setPrice(
      'b1',
      listPriceVnd: 500000,
      hotelDiscountVnd: null,
      channelDiscountVnd: 0,
      expected: const BookingPrice(
        listPriceVnd: 400000,
        hotelDiscountVnd: null,
        channelDiscountVnd: null,
        guestTotalVnd: null,
      ),
    );
    await api.record(
      'b1',
      requestId: 'r1',
      kind: 'extra',
      method: 'banking',
      amountVnd: 1000,
    );
    await api.correct(
      'b1',
      requestId: 'r2',
      correctsId: 'p1',
      method: 'cash',
      amountVnd: 1000,
    );
    expect(sent[1], contains('PUT /bookings/b1/price'));
    expect(sent[1], contains('"hotelDiscountVnd":null'));
    expect(
      sent[1],
      contains(
        '"expected":{"listPriceVnd":400000,"hotelDiscountVnd":null,'
        '"channelDiscountVnd":null}',
      ),
    );
    expect(sent[2], contains('POST /bookings/b1/payments {'));
    expect(sent[3], contains('POST /bookings/b1/payments/corrections'));
    expect(sent[3], contains('"correctsId":"p1"'));
  });

  test('phản hồi sai dạng thì báo lỗi chưa rõ kết quả', () async {
    final api = HttpPaymentsApi(
      ApiClient(
        Uri.parse('http://x/'),
        client: MockClient(
          (_) async => http.Response(
            '{"price":{}}',
            200,
            headers: {'content-type': 'application/json'},
          ),
        ),
      ),
    );
    await expectLater(
      api.list('b1'),
      throwsA(isA<ApiException>().having((e) => e.outcomeUnknown, 'u', true)),
    );
  });
}
