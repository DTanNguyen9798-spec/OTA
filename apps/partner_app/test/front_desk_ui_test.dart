import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:partner_app/data/api_client.dart';
import 'package:partner_app/data/front_desk_channel.dart';
import 'package:partner_app/data/front_desk_store.dart';
import 'package:partner_app/data/models.dart';
import 'package:partner_app/data/session.dart';
import 'package:partner_app/main.dart';

import 'fake_api.dart';

void main() {
  final now = DateTime.utc(2026, 12, 12, 15);
  late FakeApi api;
  late FrontDeskStore store;
  late AuthController auth;
  late int rings;
  late List<FakeLink> links;

  DateTime at(int minutes) => now.add(Duration(minutes: minutes));
  Finder key(String value) => find.byKey(ValueKey(value));

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<http.Response> server(http.Request request) async {
    if (request.url.path != '/auth/login') return http.Response('', 204);
    return http.Response.bytes(
      utf8.encode(
        jsonEncode({
          'token': 'T',
          'expiresAt': at(600).toIso8601String(),
          'staff': {'displayName': 'Lan', 'mustChangePassword': false},
        }),
      ),
      200,
    );
  }

  Future<void> open(
    WidgetTester tester, {
    Size size = const Size(360, 740),
    FakeApi? fake,
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    api =
        fake ??
        FakeApi(
          bookings: [
            booking('a', [stay('a1', at(30), at(150))], nickname: 'Mây'),
          ],
        );
    auth = AuthController(
      api: ApiClient(
        Uri.parse('https://api.example/'),
        client: MockClient(server),
      ),
      storage: MemoryStorage(),
    );
    await auth.restore();
    rings = 0;
    links = [];
    await tester.pumpWidget(
      PartnerApp(
        auth: auth,
        createDesk: () => store = FrontDeskStore(api, clock: () => now),
        createChannel: (desk) => FrontDeskChannel(
          url: Uri.parse('wss://api.example/front-desk'),
          token: () => auth.api.token,
          onChange: desk.refresh,
          onSessionEnded: auth.expireSession,
          connect: (_) {
            final link = FakeLink();
            links.add(link);
            return link;
          },
        ),
        ring: () => rings++,
      ),
    );
    await tester.enterText(key('hotel-code'), 'MAU');
    await tester.enterText(key('staff-code'), 'LAN');
    await tester.enterText(key('password'), 'mat-khau-test');
    await tap(tester, key('login'));
  }

  for (final (name, size) in [
    ('điện thoại', const Size(360, 740)),
    ('tablet', const Size(1180, 820)),
  ]) {
    testWidgets('$name: đăng nhập, check-in rồi trả phòng', (tester) async {
      await open(tester, size: size);
      await tap(tester, find.text('Đơn'));
      await tap(tester, find.textContaining('MA-a'));
      await tap(tester, find.text('Check-in'));
      await tap(tester, key('pick-102'));
      await tap(tester, key('pick-room'));
      expect(store.stateOf(r102), RoomState.occupied);

      await tap(tester, find.text('Trả phòng'));
      await tap(tester, key('confirm'));
      expect(api.calls, ['checkIn a1 r102', 'checkOut a1']);
    });
  }

  testWidgets('lịch và đồng hồ có sẵn hiện tiếng Việt', (tester) async {
    await open(tester);
    final words = MaterialLocalizations.of(tester.element(find.text('Đơn')));
    expect(words.datePickerHelpText, 'Chọn ngày');
    expect(words.cancelButtonLabel, 'Huỷ');
    // Tuần bắt đầu từ thứ Hai.
    expect(words.firstDayOfWeekIndex, 1);
  });

  testWidgets('máy chủ từ chối thì hiện lời báo', (tester) async {
    await open(tester);
    api.actionFailure = const ApiException(
      'Phòng đang có khách chưa trả',
      statusCode: 409,
    );
    await tap(tester, key('room-102'));
    await tap(tester, key('walk-in'));

    expect(find.text('Phòng đang có khách chưa trả'), findsOneWidget);
    await tap(tester, find.text('Đã hiểu'));
    // Hộp khách vãng lai còn đó để chọn lại.
    expect(key('walk-in'), findsOneWidget);
  });

  testWidgets('chạm phòng trống để nhận khách vãng lai', (tester) async {
    await open(tester);
    await tap(tester, key('room-102'));
    await tester.enterText(key('nickname'), 'Na');
    await tap(tester, key('walk-in'));

    expect(api.calls, ['walkIn r102 hour Na']);
    expect(key('walk-in'), findsNothing);
    expect(find.text('Đang ở'), findsWidgets);
  });

  testWidgets('tìm theo mã check-in, bỏ qua đơn đã huỷ', (tester) async {
    await open(
      tester,
      fake: FakeApi(
        bookings: [
          booking('moi', [stay('m1', at(30), at(90))], checkinCode: '012345'),
          booking(
            'huy',
            [stay('h1', at(30), at(90), status: StayStatus.cancelled)],
            status: BookingStatus.cancelled,
            checkinCode: '012345',
          ),
          // Mới giữ chỗ: chưa có mã.
          booking('giu', [
            stay('g1', at(30), at(90)),
          ], status: BookingStatus.held),
        ],
      ),
    );
    await tap(tester, find.text('Đơn'));
    await tester.enterText(find.byType(TextField), '012 345');
    await tester.pumpAndSettle();

    expect(find.textContaining('MA-moi'), findsOneWidget);
    expect(find.textContaining('MA-huy'), findsNothing);
    expect(find.textContaining('MA-giu'), findsNothing);
    await tap(tester, find.textContaining('MA-moi'));
    expect(find.text('Mã check-in: 012345'), findsOneWidget);
  });

  testWidgets('xác nhận đơn đang giữ chỗ', (tester) async {
    await open(
      tester,
      fake: FakeApi(
        bookings: [
          booking('h', [
            stay('h1', at(30), at(90)),
          ], status: BookingStatus.held),
        ],
      ),
    );
    await tap(tester, find.text('Đơn'));
    await tap(tester, find.textContaining('MA-h'));
    expect(find.text('Check-in'), findsNothing);

    await tap(tester, find.text('Xác nhận đơn'));
    await tap(tester, key('confirm'));
    expect(api.calls, ['confirm h null']);
  });

  testWidgets('mất mạng lúc đầu: báo lỗi, thử lại thì hiện phòng', (
    tester,
  ) async {
    await open(
      tester,
      fake: FakeApi()..loadFailure = const ApiException('Không kết nối được'),
    );
    expect(find.text('Không kết nối được'), findsOneWidget);

    api.loadFailure = null;
    await tap(tester, find.text('Thử lại'));
    expect(key('room-101'), findsOneWidget);
  });

  testWidgets('hết hạn mức tin: báo quầy tin nhắn dự phòng đang tắt', (
    tester,
  ) async {
    final fake = FakeApi()..limitReached = true;
    await open(tester, fake: fake);
    expect(key('backupAlertsPaused'), findsOneWidget);
    expect(find.textContaining('Chuông vẫn reo'), findsOneWidget);
  });

  testWidgets('chưa hết hạn mức thì không báo', (tester) async {
    await open(tester);
    expect(key('backupAlertsPaused'), findsNothing);
  });

  testWidgets('khách sạn chưa có phòng', (tester) async {
    await open(tester, fake: FakeApi(rooms: []));
    expect(find.text('Khách sạn chưa có phòng nào'), findsOneWidget);
  });

  FakeApi waitingOrder() => FakeApi(
    bookings: [
      booking('a', [stay('a1', at(30), at(150))], waitingSince: at(-2)),
    ],
  );

  testWidgets('đơn chờ từ trước khi mở app vẫn reo tới khi nhận', (
    tester,
  ) async {
    await open(tester, fake: waitingOrder());
    await tester.pump(const Duration(seconds: 7));
    expect(rings, greaterThanOrEqualTo(2));
    // Tính từ `waitingSince`, không phải giờ tạo đơn.
    expect(find.text('Đã chờ 02:00'), findsOneWidget);

    await tap(tester, key('acknowledge'));
    expect(api.calls, ['acknowledge a']);
    expect(key('acknowledge'), findsNothing);
    final before = rings;
    await tester.pump(const Duration(seconds: 7));
    expect(rings, before);
  });

  testWidgets('nhận đơn đã huỷ: hiện lời báo rồi tải lại', (tester) async {
    await open(tester, fake: waitingOrder());
    api.actionFailure = const ApiException(
      'Booking đã huỷ hoặc hết hạn giữ chỗ',
      statusCode: 409,
    );
    api.bookingList.clear();

    await tap(tester, key('acknowledge'));

    expect(find.text('Booking đã huỷ hoặc hết hạn giữ chỗ'), findsOneWidget);
    await tap(tester, find.text('Đã hiểu'));
    expect(key('acknowledge'), findsNothing);
  });

  testWidgets('đăng xuất về màn đăng nhập, đóng mọi hộp thoại', (tester) async {
    await open(tester);
    await tap(tester, key('room-101'));

    await auth.logout();
    await tester.pumpAndSettle();

    expect(key('login'), findsOneWidget);
    expect(key('walk-in'), findsNothing);
  });

  testWidgets('kênh báo đơn: đơn mới thì reo, đăng xuất thì đóng', (
    tester,
  ) async {
    await open(tester, fake: FakeApi(bookings: []));
    expect(links.single.sent.single, contains('"token":"T"'));

    api.bookingList.add(
      booking('b', [stay('b1', at(30), at(90))], waitingSince: now),
    );
    links.single.order('booking.confirmed', '1', bookingId: 'b');
    // Không cho đồng hồ chạy: tab ẩn thì nhịp đếm 1 giây có thể trễ cả phút.
    for (var i = 0; i < 5; i++) {
      await tester.pump();
    }
    expect(rings, 1);
    await tester.pump(const Duration(seconds: 2));
    expect(find.textContaining('Đơn mới MA-b'), findsOneWidget);
    expect(rings, 1);
    // Vẫn kêu lại mỗi 3 giây.
    await tester.pump(const Duration(seconds: 1));
    expect(rings, 2);

    // Máy khác nhận đơn b đúng lúc đơn c tới: số chờ không tăng vẫn kêu ngay.
    api.bookingList
      ..clear()
      ..add(booking('c', [stay('c1', at(30), at(90))], waitingSince: now));
    links.single.order('booking.confirmed', '2', bookingId: 'c');
    for (var i = 0; i < 5; i++) {
      await tester.pump();
    }
    expect(rings, 3);

    await auth.logout();
    await tester.pumpAndSettle();
    expect(links.single.closedByApp, isTrue);
  });

  testWidgets('kênh báo hết phiên thì về màn đăng nhập', (tester) async {
    await open(tester);

    links.single.serverClose(4401, 'session_ended');
    await tester.pumpAndSettle();

    expect(key('login'), findsOneWidget);
    expect(find.text(sessionExpiredNotice), findsOneWidget);
    await tester.pump(const Duration(minutes: 1));
    expect(links, hasLength(1));
  });
}
