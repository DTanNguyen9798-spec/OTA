import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:partner_app/data/api_client.dart';
import 'package:partner_app/data/channel_closing_api.dart';
import 'package:partner_app/data/front_desk_store.dart';
import 'package:partner_app/data/session.dart';
import 'package:partner_app/ui/audit_log_screen.dart';
import 'package:partner_app/ui/home_shell.dart';
import 'package:partner_app/ui/hotel_settings_screen.dart';

import 'fake_api.dart';
import 'hotel_settings_test.dart' show FakeSettingsApi;

class _FakeClosing implements ChannelClosingApi {
  List<ChannelThreshold> list = const [
    ChannelThreshold(channelCode: 'g2j', channelName: 'G2J', threshold: 1),
    ChannelThreshold(
      channelCode: 'ezcloud',
      channelName: 'ezCloud',
      threshold: null,
    ),
  ];
  List<ChannelCloseAlert> alerts = [];
  Object? failAlerts;
  int alertLoads = 0;
  final calls = <String>[];

  @override
  Future<List<ChannelThreshold>> thresholds() async => list;

  @override
  Future<ChannelThreshold> updateThreshold(String code, int? threshold) async {
    calls.add('$code:$threshold');
    return ChannelThreshold(
      channelCode: code,
      channelName: list.firstWhere((t) => t.channelCode == code).channelName,
      threshold: threshold,
    );
  }

  @override
  Future<List<ChannelCloseAlert>> closeAlerts() async {
    alertLoads++;
    if (failAlerts != null) throw failAlerts!;
    return alerts;
  }
}

ChannelCloseAlert _alert(String name, DateTime firstAt) => ChannelCloseAlert(
  roomTypeId: name,
  roomTypeName: name,
  roomsLeft: 1,
  firstAt: firstAt,
  channelNames: const ['G2J', 'ezCloud'],
);

void main() {
  Finder key(String k) => find.byKey(ValueKey(k));
  final notice = key('channelCloseAlerts');
  final now = DateTime.utc(2026, 12, 24, 15);

  test('HTTP: đường dẫn, body và giờ khách sạn', () async {
    final seen = <String>[];
    final api = HttpChannelClosingApi(
      ApiClient(
        Uri.parse('https://api.example/'),
        client: MockClient((request) async {
          seen.add('${request.method} ${request.url.path} ${request.body}');
          final row = {
            'channelCode': 'g2j',
            'channelName': 'G2J',
            'threshold': null,
          };
          return http.Response(
            jsonEncode(switch (request.url.path) {
              '/hotel/channel-thresholds' => [row],
              '/hotel/channel-close-alerts' => [
                {
                  'roomTypeId': 'r',
                  'roomTypeCode': 'DLX',
                  'roomTypeName': 'Deluxe',
                  'roomsLeft': 1,
                  'firstAt': '2026-12-24T12:30:00.000Z',
                  'channels': [
                    {
                      'channelCode': 'g2j',
                      'channelName': 'G2J',
                      'threshold': 1,
                    },
                  ],
                },
              ],
              _ => row,
            }),
            200,
          );
        }),
      ),
    );

    expect((await api.thresholds()).single.threshold, isNull);
    await api.updateThreshold('g2j', null);
    final alert = (await api.closeAlerts()).single;

    expect(alert.firstAt, DateTime.utc(2026, 12, 24, 19, 30));
    expect(alert.channelNames, ['G2J']);
    expect(seen, [
      'GET /hotel/channel-thresholds ',
      'PUT /hotel/channel-thresholds/g2j {"threshold":null}',
      'GET /hotel/channel-close-alerts ',
    ]);
  });

  test('nhãn nhật ký', () {
    expect(
      auditActionLabels['hotel.channel_threshold_updated'],
      'Sửa ngưỡng đóng kênh',
    );
  });

  Future<void> openSettings(
    WidgetTester tester,
    _FakeClosing api, {
    required bool canManage,
  }) async {
    tester.view
      ..physicalSize = const Size(800, 4000)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: HotelSettingsScreen(
          api: FakeSettingsApi(),
          canManage: canManage,
          channelApi: api,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('quản lý sửa và xoá ngưỡng', (tester) async {
    final api = _FakeClosing();
    await openSettings(tester, api, canManage: true);

    await tester.enterText(key('threshold-ezcloud'), '2');
    await tester.tap(key('saveThreshold-ezcloud'));
    await tester.pumpAndSettle();
    await tester.enterText(key('threshold-g2j'), '');
    await tester.tap(key('saveThreshold-g2j'));
    await tester.pumpAndSettle();

    expect(api.calls, ['ezcloud:2', 'g2j:null']);
  });

  testWidgets('ngưỡng không đổi thì không gửi', (tester) async {
    final api = _FakeClosing();
    await openSettings(tester, api, canManage: true);

    await tester.tap(key('saveThreshold-g2j'));
    await tester.pumpAndSettle();
    await tester.tap(key('saveThreshold-ezcloud'));
    await tester.pumpAndSettle();

    expect(api.calls, isEmpty);
    expect(find.text('Chưa đổi gì nên không gửi.'), findsOneWidget);
    expect(find.text('Đã lưu ngưỡng'), findsNothing);
  });

  testWidgets('ngưỡng ngoài khoảng thì không gửi', (tester) async {
    final api = _FakeClosing();
    await openSettings(tester, api, canManage: true);

    await tester.enterText(key('threshold-g2j'), '1001');
    await tester.tap(key('saveThreshold-g2j'));
    await tester.pumpAndSettle();

    expect(find.text('Ngưỡng đóng kênh từ 0 đến 1000'), findsOneWidget);
    expect(api.calls, isEmpty);
  });

  testWidgets('người khác chỉ xem ngưỡng', (tester) async {
    await openSettings(tester, _FakeClosing(), canManage: false);

    expect(tester.widget<TextField>(key('threshold-g2j')).enabled, isFalse);
    expect(key('saveThreshold-g2j'), findsNothing);
  });

  Future<void> openShell(
    WidgetTester tester,
    _FakeClosing api, {
    String role = 'receptionist',
    void Function()? ring,
  }) async {
    final auth = AuthController(
      api: ApiClient(
        Uri.parse('https://api.example/'),
        client: MockClient(
          (_) async => http.Response(
            jsonEncode({
              'token': 't',
              'expiresAt': '2999-01-01T00:00:00Z',
              'staff': {
                'id': 's',
                'displayName': 'NV',
                'mustChangePassword': false,
                'role': role,
                'permissions': <String>[],
              },
            }),
            200,
          ),
        ),
      ),
      storage: MemoryStorage(),
    );
    await auth.login(hotelCode: 'H', staffCode: 'S', password: 'p');
    final fake = FakeApi()..bookingList.clear();
    final store = FrontDeskStore(fake, clock: () => now);
    await store.refresh();
    tester.view
      ..physicalSize = const Size(1600, 900)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: HomeShell(
          store: store,
          auth: auth,
          ring: ring ?? () {},
          channelClosingApi: api,
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('lễ tân thấy nhắc, bấm xem đủ, không chuông', (tester) async {
    var rings = 0;
    final api = _FakeClosing()
      ..alerts = [
        _alert('Deluxe', DateTime.utc(2026, 12, 24, 19, 30)),
        _alert('Phòng VIP', DateTime.utc(2026, 12, 25, 9)),
      ];
    await openShell(tester, api, ring: () => rings++);

    const first = 'Phòng Deluxe có lúc chỉ còn 1: đóng trên G2J, ezCloud (chạm ngưỡng từ 19:30)';
    expect(find.text(first), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    expect(rings, 0);

    await tester.tap(notice);
    await tester.pumpAndSettle();
    expect(find.text(first), findsNWidgets(2));
    expect(
      find.text('Phòng VIP có lúc chỉ còn 1: đóng trên G2J, ezCloud (chạm ngưỡng từ 09:00 25/12)'),
      findsOneWidget,
    );
  });

  testWidgets('tải lại theo nhịp; mất mạng giữ nhắc, 404 thì bỏ', (
    tester,
  ) async {
    final api = _FakeClosing();
    await openShell(tester, api);
    expect(notice, findsNothing);

    api.alerts = [_alert('Deluxe', now)];
    await tester.pump(refreshEvery);
    await tester.pump();
    expect(notice, findsOneWidget);

    api.failAlerts = const ApiException('Mất mạng');
    await tester.pump(refreshEvery);
    await tester.pump();
    expect(notice, findsOneWidget);
    expect(find.text('Mất mạng'), findsNothing);

    api.failAlerts = const ApiException('Not Found', statusCode: 404);
    await tester.pump(refreshEvery);
    await tester.pump();
    expect(notice, findsNothing);
    expect(find.text('Not Found'), findsNothing);
  });

  testWidgets('kế toán không tải cảnh báo', (tester) async {
    final api = _FakeClosing()..alerts = [_alert('Deluxe', now)];
    await openShell(tester, api, role: 'accountant');
    await tester.pump(refreshEvery);

    expect(api.alertLoads, 0);
    expect(notice, findsNothing);
  });
}
