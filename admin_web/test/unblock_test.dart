import 'dart:async';
import 'dart:convert';

import 'package:admin_web/data/admin_api.dart';
import 'package:admin_web/data/api_client.dart';
import 'package:admin_web/ui/unblock_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'fakes.dart';

const button = ValueKey('unblock');
const confirm = ValueKey('confirmUnblock');

Future<FakeAdminApi> pump(WidgetTester tester) async {
  final api = FakeAdminApi()
    ..guestBookings.addAll({'KSA/ABC234': 3, 'KSA/QQQ222': null});
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(body: UnblockScreen(api: api)),
    ),
  );
  return api;
}

Future<void> fill(WidgetTester tester, String hotel, String booking) async {
  await tester.enterText(find.byKey(const ValueKey('unblockHotelCode')), hotel);
  await tester.enterText(
    find.byKey(const ValueKey('unblockBookingCode')),
    booking,
  );
}

Future<void> tap(WidgetTester tester, Key key) async {
  await tester.tap(find.byKey(key));
  await tester.pumpAndSettle();
}

Future<void> send(WidgetTester tester, String hotel, String booking) async {
  await fill(tester, hotel, booking);
  await tap(tester, button);
  await tap(tester, confirm);
}

bool enabled(WidgetTester tester) =>
    tester.widget<FilledButton>(find.byKey(button)).onPressed != null;

void main() {
  testWidgets('xác nhận rồi mới gửi, chuẩn hoá mã, hiện số lượt đã xoá', (
    tester,
  ) async {
    final api = await pump(tester);
    await fill(tester, ' ksa ', 'abc234');
    await tap(tester, button);
    expect(find.text('Mở chặn máy này?'), findsOneWidget);
    expect(
      find.textContaining('Trạng thái đơn, tiền và báo cáo không đổi'),
      findsOneWidget,
    );
    expect(api.calls, isEmpty);
    await tap(tester, confirm);
    expect(api.calls, ['unblock KSA ABC234']);
    expect(
      find.text(
        'Đã xoá 3 lượt không đến của máy đã đặt đơn ABC234 (khách sạn KSA).',
      ),
      findsOneWidget,
    );

    // Gửi lại: máy không còn lượt nào.
    await tap(tester, button);
    await tap(tester, confirm);
    expect(find.textContaining('không có gì để xoá'), findsOneWidget);
  });

  testWidgets('huỷ ở hộp xác nhận thì không gửi', (tester) async {
    final api = await pump(tester);
    await fill(tester, 'KSA', 'ABC234');
    await tap(tester, button);
    await tester.tap(find.text('Huỷ'));
    await tester.pumpAndSettle();
    expect(api.calls, isEmpty);
    expect(enabled(tester), isTrue);
  });

  testWidgets('mã sai dạng: báo lỗi, không hỏi, không gửi', (tester) async {
    final api = await pump(tester);
    for (final (hotel, booking) in [
      ('', 'ABC234'),
      ('1A', 'ABC234'),
      ('KSA', 'ABC23'),
      ('KSA', 'ABC1O0'),
    ]) {
      await fill(tester, hotel, booking);
      await tap(tester, button);
      expect(find.byKey(const ValueKey('unblockError')), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
    }
    expect(api.calls, isEmpty);
  });

  testWidgets('404 và 409 báo bằng lời dễ hiểu', (tester) async {
    await pump(tester);
    await send(tester, 'KSA', 'ZZZ999');
    expect(find.textContaining('Không tìm thấy đơn này'), findsOneWidget);
    await send(tester, 'KSA', 'QQQ222');
    expect(find.textContaining('không đặt từ app Khách'), findsOneWidget);
    expect(find.byKey(const ValueKey('unblockResult')), findsNothing);
  });

  testWidgets('mất mạng: nói chưa rõ đã mở chặn chưa', (tester) async {
    final api = await pump(tester);
    api
      ..failNext = const ApiException('Mất mạng')
      ..failAfterWrite = true;
    await send(tester, 'KSA', 'ABC234');
    expect(find.textContaining('Chưa rõ đã mở chặn chưa'), findsOneWidget);
    expect(find.byKey(const ValueKey('unblockResult')), findsNothing);
    expect(enabled(tester), isTrue);
  });

  testWidgets('lỗi không phải ApiException: báo ra, mở lại nút', (
    tester,
  ) async {
    final api = await pump(tester);
    api.failNext = TypeError();
    await send(tester, 'KSA', 'ABC234');
    expect(tester.takeException(), isA<TypeError>());
    expect(find.textContaining('Có lỗi không mong đợi'), findsOneWidget);
    expect(enabled(tester), isTrue);
  });

  testWidgets('đang gửi thì khoá nút và Enter, chỉ gửi một lần', (
    tester,
  ) async {
    final api = await pump(tester);
    api.hold = Completer<void>();
    await send(tester, 'KSA', 'ABC234');
    expect(enabled(tester), isFalse);
    await tester.tap(find.byKey(button), warnIfMissed: false);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    api.hold!.complete();
    await tester.pumpAndSettle();
    expect(api.calls, ['unblock KSA ABC234']);
    expect(enabled(tester), isTrue);
  });

  test('gọi đúng đường dẫn và body, đọc số lượt', () async {
    late http.Request sent;
    final api = HttpAdminApi(
      ApiClient(
        Uri.parse('https://api.test/api/'),
        client: MockClient((request) async {
          sent = request;
          return http.Response(
            jsonEncode({
              'bookingId': 'b1',
              'noShows': 2,
              'resetAt': '2026-12-21T03:00:00.000Z',
            }),
            200,
          );
        }),
      ),
    );
    expect(
      await api.unblockGuestDevice(hotelCode: 'KSA', bookingCode: 'ABC234'),
      2,
    );
    expect(sent.method, 'POST');
    expect(sent.url.path, '/api/platform/guest-devices/unblock');
    expect(jsonDecode(sent.body), {
      'hotelCode': 'KSA',
      'bookingCode': 'ABC234',
    });
  });
}
