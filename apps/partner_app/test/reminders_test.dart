import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:partner_app/data/api_client.dart';
import 'package:partner_app/data/channel_closing_api.dart';
import 'package:partner_app/data/front_desk_store.dart';
import 'package:partner_app/data/inbound_emails_api.dart';
import 'package:partner_app/data/models.dart';
import 'package:partner_app/data/session.dart';
import 'package:partner_app/ui/home_shell.dart';

import 'fake_api.dart';
import 'room_sales_test.dart' show FakeSales;

/// DỮ LIỆU GIẢ.
class _Closing implements ChannelClosingApi {
  @override
  Future<List<ChannelCloseAlert>> closeAlerts() async => [
    ChannelCloseAlert(
      roomTypeId: 'r',
      roomTypeName: 'Deluxe',
      roomsLeft: 1,
      firstAt: DateTime.utc(2026, 12, 12, 19, 30),
      channelNames: const ['G2J', 'ezCloud'],
    ),
  ];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Emails implements InboundEmailsApi {
  @override
  Future<InboundEmailList> list({bool handled = false}) async => (
    items: [
      InboundEmail(
        id: 'e1',
        receivedAt: DateTime.utc(2026, 12, 12),
        sender: null,
        messageId: 'm1',
        reason: 'unknown',
        handledAt: null,
      ),
    ],
    truncated: false,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final now = DateTime.utc(2026, 12, 12, 15);
  Finder key(String k) => find.byKey(ValueKey(k));

  Future<void> open(WidgetTester tester, Size size, double textScale) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final api = FakeApi(
      bookings: [
        booking('new', [
          stay('s1', now, now.add(const Duration(hours: 2))),
        ], waitingSince: now),
        // Deluxe chỉ có một phòng: kín theo ngày mà còn đơn giờ là Full Day.
        booking('day', [
          Stay(
            id: 'd1',
            type: deluxe,
            stayType: StayType.day,
            startsAt: DateTime.utc(2026, 12, 13, 14),
            endsAt: DateTime.utc(2026, 12, 14, 12),
            status: StayStatus.reserved,
          ),
        ]),
        booking('hour', [
          Stay(
            id: 'h1',
            type: deluxe,
            stayType: StayType.hour,
            startsAt: DateTime.utc(2026, 12, 13, 8),
            endsAt: DateTime.utc(2026, 12, 13, 10),
            status: StayStatus.reserved,
          ),
        ]),
        booking('in', [
          stay(
            's2',
            now.subtract(const Duration(hours: 2)),
            now.add(const Duration(minutes: 10)),
            room: r101,
            status: StayStatus.checkedIn,
          ),
        ]),
      ],
    )..limitReached = true;
    final store = FrontDeskStore(api, clock: () => now);
    await store.refresh();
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
                'role': 'owner',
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
    await tester.pumpWidget(
      MaterialApp(
        home: HomeShell(
          store: store,
          auth: auth,
          ring: () {},
          isAlarmReady: () => false,
          roomSalesApi: FakeSales()..locked['r102'] = '102',
          channelClosingApi: _Closing(),
          inboundEmailsApi: _Emails(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  for (final (size, scale) in [
    (const Size(390, 844), 1.0),
    (const Size(320, 640), 1.3),
  ]) {
    testWidgets('$size chữ x$scale: gọn, không tràn, đủ lời nhắc', (
      tester,
    ) async {
      await open(tester, size, scale);

      expect(tester.takeException(), isNull);
      expect(key('acknowledge').hitTestable(), findsOneWidget);
      // Sơ đồ phòng còn thấy mà chưa phải chạm gì.
      expect(key('room-status-filters').hitTestable(), findsOneWidget);
      if (scale == 1) {
        expect(key('endingSoon-101').hitTestable(), findsOneWidget);
        expect(key('room-101').hitTestable(), findsOneWidget);
      }
      expect(key('endingSoon-101'), findsOneWidget);
      expect(key('backupAlertsPaused'), findsOneWidget);
      // Chuông tắt và hai cảnh báo bán trùng thấy được mà không chạm gì.
      final bell = find.text('Chuông đang tắt. Chạm vào màn hình để bật.');
      final fullDay = key('fullDay-DELUXE-20261213');
      expect(bell, findsOneWidget);
      expect(fullDay, findsOneWidget);
      expect(key('channelCloseAlerts'), findsOneWidget);
      if (scale == 1) {
        expect(bell.hitTestable(), findsOneWidget);
        expect(fullDay.hitTestable(), findsOneWidget);
        expect(key('channelCloseAlerts').hitTestable(), findsOneWidget);
      }
      if (scale > 1) {
        // Nút xuống dưới chữ nên banner không còn cao chiếm hết khu lời nhắc.
        expect(bell.hitTestable(), findsOneWidget);
        expect(
          tester.getTopLeft(key('acknowledge')).dy,
          greaterThan(tester.getTopLeft(find.textContaining('Đã chờ')).dy),
        );
      }
      expect(find.textContaining('3 lời nhắc'), findsOneWidget);
      expect(key('lockedRooms'), findsNothing);

      await tester.ensureVisible(key('reminders'));
      await tester.pumpAndSettle();
      await tester.tap(key('reminders'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      for (final k in [
        'channelCloseAlerts',
        'fullDay-DELUXE-20261213',
        'lockedRooms',
        'saleCapReminder',
        'waitingEmails',
      ]) {
        await tester.ensureVisible(key(k));
        await tester.pumpAndSettle();
        expect(key(k).hitTestable(), findsOneWidget, reason: k);
      }
    });
  }

  testWidgets('nền dòng lời nhắc bị cắt theo khung cuộn', (tester) async {
    await open(tester, const Size(844, 370), 1);
    // ListTile vẽ nền lên Material gần nhất; Material đó phải nằm trong khung
    // cuộn, không thì nền tràn xuống đè sơ đồ phòng.
    final material = find
        .ancestor(of: key('reminders'), matching: find.byType(Material))
        .first;
    expect(
      find.descendant(of: key('notices'), matching: material),
      findsOneWidget,
    );
  });

  testWidgets('màn ngang thấp: thông báo nhường chỗ cho sơ đồ', (tester) async {
    await open(tester, const Size(844, 370), 1);
    expect(tester.takeException(), isNull);
    expect(key('acknowledge').hitTestable(), findsOneWidget);
    // 370 trừ thanh trên 56 còn 314, thông báo tối đa 40%.
    expect(tester.getSize(key('notices')).height, lessThanOrEqualTo(314 * 0.4));
  });

  // Lễ tân phải nhận đơn trong vài giây: xoay ngang, chữ to vẫn không phải cuộn.
  for (final size in [const Size(844, 370), const Size(640, 360)]) {
    testWidgets('$size chữ x2: thấy trọn nút Nhận đơn mà không cuộn', (
      tester,
    ) async {
      await open(tester, size, 2);
      expect(tester.takeException(), isNull);
      final frame = tester.getRect(key('notices'));
      final button = tester.getRect(key('acknowledge'));
      expect(button.top, greaterThanOrEqualTo(frame.top));
      expect(button.bottom, lessThanOrEqualTo(frame.bottom));
      expect(key('acknowledge').hitTestable(), findsOneWidget);
    });
  }
}
