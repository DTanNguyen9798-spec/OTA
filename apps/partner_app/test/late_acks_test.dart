import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:partner_app/data/api_client.dart';
import 'package:partner_app/data/hotel_settings_api.dart';
import 'package:partner_app/ui/late_acks_screen.dart';

class _Fake implements HotelSettingsApi {
  _Fake(this.handler);

  Future<List<LateAckStaff>> Function(String month) handler;
  final months = <String>[];

  @override
  Future<List<LateAckStaff>> lateAcks(String month) {
    months.add(month);
    return handler(month);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _staff = [
  LateAckStaff(
    staffCode: 'LT01',
    acknowledged: 4,
    late: 1,
    lateOrders: [
      LateAckOrder(
        bookingCode: 'OTA-AAAA',
        waitingSince: '2026-12-05 21:03:00',
        acknowledgedAt: '2026-12-05 21:04:15',
        waitedSeconds: 75,
      ),
    ],
  ),
  LateAckStaff(staffCode: 'QL01', acknowledged: 2, late: 0, lateOrders: []),
];

Future<void> _open(WidgetTester tester, _Fake api) async {
  await tester.pumpWidget(
    MaterialApp(
      home: LateAcksScreen(api: api, now: DateTime.utc(2026, 12, 20)),
    ),
  );
  await tester.pumpAndSettle();
}

Finder _key(String k) => find.byKey(ValueKey(k));

void main() {
  test('đọc đúng đường dẫn và số', () async {
    late Uri seen;
    final api = HttpHotelSettingsApi(
      ApiClient(
        Uri.parse('https://api.example/'),
        client: MockClient((request) async {
          seen = request.url;
          return http.Response(
            '{"month":"2026-12","timezone":"Asia/Ho_Chi_Minh","staff":['
            '{"staffCode":"LT01","acknowledged":3,"late":1,"lateOrders":['
            '{"bookingCode":"OTA-1","waitingSince":"2026-12-01 08:00:00",'
            '"acknowledgedAt":"2026-12-01 08:01:01","waitedSeconds":61}]}]}',
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      ),
    );
    final staff = await api.lateAcks('2026-12');
    expect(seen.path, '/hotel/ack-stats/late');
    expect(seen.queryParameters, {'month': '2026-12'});
    expect(staff.single.late, 1);
    expect(staff.single.lateOrders.single.waitedSeconds, 61);
  });

  testWidgets('hiện số theo lễ tân, mở ra thấy từng đơn', (tester) async {
    final api = _Fake((_) async => _staff);
    await _open(tester, api);
    expect(api.months, ['2026-12']);
    expect(find.text('Trễ 1/4 đơn đã nhận (25%)'), findsOneWidget);
    expect(find.text('Trễ 0/2 đơn đã nhận (0%)'), findsOneWidget);
    expect(find.text('OTA-AAAA'), findsNothing);
    await tester.tap(find.text('LT01'));
    await tester.pumpAndSettle();
    expect(find.text('OTA-AAAA'), findsOneWidget);
    expect(find.text('1 phút 15 giây'), findsOneWidget);
    expect(
      find.text('Chờ từ 05/12 21:03:00, nhận 05/12 21:04:15'),
      findsOneWidget,
    );
  });

  testWidgets('đổi tháng: phản hồi cũ về sau không đè tháng mới', (
    tester,
  ) async {
    final slow = Completer<List<LateAckStaff>>();
    final api = _Fake(
      (month) => month == '2026-12' ? slow.future : Future.value(const []),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: LateAcksScreen(api: api, now: DateTime.utc(2026, 12, 20)),
      ),
    );
    await tester.tap(_key('prevMonth'));
    await tester.pumpAndSettle();
    slow.complete(_staff);
    await tester.pumpAndSettle();
    expect(api.months, ['2026-12', '2026-11']);
    expect(find.text('Tháng 11/2026'), findsOneWidget);
    expect(find.text('LT01'), findsNothing);
    expect(find.text('Chưa ai nhận đơn nào trong tháng này.'), findsOneWidget);
  });

  testWidgets('dữ liệu sai dạng thì vẫn thử lại được', (tester) async {
    final api = _Fake(
      (_) async => [
        LateAckStaff.fromJson(const {'staffCode': 'LT01', 'late': 'x'}),
      ],
    );
    await _open(tester, api);
    expect(_key('lateAcksError'), findsOneWidget);
    api.handler = (_) async => _staff;
    await tester.tap(_key('reload'));
    await tester.pumpAndSettle();
    expect(_key('lateAcksError'), findsNothing);
    expect(find.text('LT01'), findsOneWidget);
  });

  testWidgets('lỗi thì báo và thử lại được', (tester) async {
    final api = _Fake(
      (_) async => throw const ApiException('Mất mạng', statusCode: 503),
    );
    await _open(tester, api);
    expect(find.text('Mất mạng'), findsOneWidget);
    api.handler = (_) async => _staff;
    await tester.tap(find.text('Thử lại'));
    await tester.pumpAndSettle();
    expect(find.text('Mất mạng'), findsNothing);
    expect(find.text('LT01'), findsOneWidget);
  });
}
