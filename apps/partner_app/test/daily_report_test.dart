import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:partner_app/data/api_client.dart';
import 'package:partner_app/data/daily_report_api.dart';
import 'package:partner_app/ui/daily_report_screen.dart';
import 'package:partner_app/ui/theme.dart';

Map<String, Object?> _json(String date, {num cash = 1540000.0}) => {
  'date': date,
  'today': '2026-12-24',
  'stays': {'checkedIn': 12, 'checkedOut': 9},
  'money': {
    'cash': {'receivedVnd': cash, 'reducedVnd': 50000},
    'banking': {
      'receivedVnd': 128300000,
      'reducedVnd': 20000,
      'unconfirmedVnd': 300000,
    },
  },
  'bookings': {'cancelled': 2, 'noShow': 1},
  'now': {'pendingReviews': 4},
};

class _Fake implements DailyReportApi {
  _Fake([this.handler]);

  final Future<DailyReport> Function(String date)? handler;
  final calls = <String>[];

  @override
  Future<DailyReport> daily(String date) {
    calls.add(date);
    return handler?.call(date) ??
        Future.value(DailyReport.fromJson(_json(date)));
  }
}

HttpDailyReportApi _http(
  Object? body, {
  int status = 200,
  void Function(Uri)? onUrl,
}) => HttpDailyReportApi(
  ApiClient(
    Uri.parse('https://api.example/'),
    client: MockClient((request) async {
      onUrl?.call(request.url);
      return http.Response.bytes(utf8.encode(jsonEncode(body)), status);
    }),
  ),
);

Future<void> _pump(
  WidgetTester tester,
  DailyReportApi api, {
  Size size = const Size(400, 1600),
  double textScale = 1,
  DateTime Function()? now,
}) async {
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildTheme(Brightness.light),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: DailyReportScreen(
        api: api,
        now: now ?? () => DateTime.utc(2026, 12, 24, 15),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Finder _key(String key) => find.byKey(ValueKey(key));

String _text(WidgetTester tester, String key) =>
    tester.widget<Text>(_key(key)).data!;

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.tap(_key(key));
  await tester.pumpAndSettle();
}

void main() {
  test('gọi đúng đường dẫn, đọc số kiểu float8', () async {
    Uri? asked;
    final r = await _http(
      _json('2026-12-23'),
      onUrl: (u) => asked = u,
    ).daily('2026-12-23');
    expect(asked!.path, '/reports/daily');
    expect(asked!.queryParameters, {'date': '2026-12-23'});
    expect(r.cash.receivedVnd, 1540000);
    expect(r.unfinished, isFalse);
  });

  test('thiếu số chưa xác nhận thì báo dữ liệu sai, không coi là 0', () {
    final json = _json('2026-12-23');
    ((json['money']! as Map)['banking']! as Map).remove('unconfirmedVnd');
    expect(
      _http(json).daily('2026-12-23'),
      throwsA(
        isA<ApiException>().having((e) => e.isInvalidResponse, 'invalid', true),
      ),
    );
  });

  testWidgets('hiện số kèm đơn vị, mốc ngày, không cộng tổng tiền', (
    tester,
  ) async {
    await _pump(tester, _Fake());
    expect(_text(tester, 'dayLabel'), 'Hôm nay, 24/12/2026');
    expect(_text(tester, 'dayHours'), '00:00–24:00 · chưa hết ngày');
    expect(_text(tester, 'checkedIn'), '12 phòng');
    expect(_text(tester, 'checkedOut'), '9 phòng');
    expect(_text(tester, 'cashReceived'), '1.540.000 đ');
    expect(_text(tester, 'cashReduced'), '50.000 đ');
    expect(_text(tester, 'bankingReceived'), '128.300.000 đ');
    expect(_text(tester, 'bankingUnconfirmed'), '300.000 đ');
    expect(_text(tester, 'bankingReduced'), '20.000 đ');
    expect(_text(tester, 'cancelled'), '2 đơn');
    expect(_text(tester, 'noShow'), '1 đơn');
    expect(_text(tester, 'pendingReviews'), '4 khoản');
    expect(
      find.textContaining(
        'Tiền ghi nhận trong ngày, không phải số đối soát, không gồm tiền '
        'kênh thu hộ',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('129.840.000'), findsNothing);
    for (final word in ['doanh thu', 'kết ca', 'quỹ', 'Tổng']) {
      expect(
        find.textContaining(RegExp(word, caseSensitive: false)),
        findsNothing,
        reason: word,
      );
    }
  });

  testWidgets('lùi, tới, về hôm nay; không tới được ngày mai', (tester) async {
    final api = _Fake();
    await _pump(tester, api);
    expect(tester.widget<IconButton>(_key('nextDay')).onPressed, isNull);
    expect(tester.widget<TextButton>(_key('goToday')).onPressed, isNull);
    await _tap(tester, 'prevDay');
    expect(_text(tester, 'dayLabel'), 'Thứ Tư, 23/12/2026');
    expect(_text(tester, 'dayHours'), '00:00–24:00');
    await _tap(tester, 'prevDay');
    await _tap(tester, 'nextDay');
    await _tap(tester, 'prevDay');
    await _tap(tester, 'goToday');
    expect(api.calls, [
      '2026-12-24',
      '2026-12-23',
      '2026-12-22',
      '2026-12-23',
      '2026-12-22',
      '2026-12-24',
    ]);
  });

  testWidgets('lùi qua đầu năm; màn mở qua nửa đêm thì tới được ngày mới', (
    tester,
  ) async {
    var now = DateTime.utc(2027, 1, 1, 23, 59);
    final api = _Fake();
    await _pump(tester, api, now: () => now);
    await _tap(tester, 'prevDay');
    expect(api.calls.last, '2026-12-31');
    now = DateTime.utc(2027, 1, 2, 0, 1);
    await _tap(tester, 'nextDay');
    await _tap(tester, 'nextDay');
    expect(api.calls.last, '2027-01-02');
  });

  testWidgets('đang tải thì không để số ngày cũ; phản hồi cũ về sau thì bỏ', (
    tester,
  ) async {
    final slow = Completer<DailyReport>();
    await _pump(
      tester,
      _Fake(
        (date) async => date == '2026-12-23'
            ? slow.future
            : DailyReport.fromJson(_json(date, cash: 111000)),
      ),
    );
    await tester.tap(_key('prevDay'));
    await tester.pump();
    expect(_key('cashReceived'), findsNothing);
    await _tap(tester, 'prevDay');
    slow.complete(DailyReport.fromJson(_json('2026-12-23', cash: 999000)));
    await tester.pumpAndSettle();
    expect(_text(tester, 'cashReceived'), '111.000 đ');
  });

  testWidgets('máy chủ cũ (404) thì nói cần cập nhật máy chủ', (tester) async {
    await _pump(
      tester,
      _http({
        'statusCode': 404,
        'message': 'Cannot GET /reports/daily',
      }, status: 404),
    );
    expect(
      _text(tester, 'dailyReportError'),
      'Máy chủ chưa có Báo cáo ngày. Cần cập nhật máy chủ rồi thử lại.',
    );
    expect(_key('cashReceived'), findsNothing);
  });

  testWidgets('lỗi thì bỏ số cũ, thử lại được', (tester) async {
    var fail = false;
    await _pump(
      tester,
      _Fake((date) async {
        if (fail) throw const ApiException('Mất mạng');
        return DailyReport.fromJson(_json(date));
      }),
    );
    fail = true;
    await _tap(tester, 'reload');
    expect(_text(tester, 'dailyReportError'), 'Mất mạng');
    expect(_key('cashReceived'), findsNothing);
    fail = false;
    await tester.tap(find.text('Thử lại'));
    await tester.pumpAndSettle();
    expect(_key('dailyReportError'), findsNothing);
    expect(_text(tester, 'cashReceived'), '1.540.000 đ');
  });

  for (final (size, scale) in const [
    (Size(320, 640), 1.0),
    (Size(320, 640), 1.3),
    (Size(320, 640), 2.0),
    (Size(390, 800), 1.3),
    (Size(800, 360), 1.0),
    (Size(800, 360), 1.3),
    (Size(740, 360), 2.0),
    (Size(1280, 800), 1.0),
  ]) {
    testWidgets('không tràn: $size, chữ $scale', (tester) async {
      await _pump(tester, _Fake(), size: size, textScale: scale);
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(_key('pendingReviews'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final width = size.width;
      for (final key in ['cashReceived', 'bankingReceived', 'goToday']) {
        final box = tester.getRect(_key(key));
        expect(box.left >= 0 && box.right <= width, isTrue, reason: key);
      }
    });
  }

  testWidgets('chữ to phải xuống dòng: nhãn canh trái, số canh phải', (
    tester,
  ) async {
    await _pump(tester, _Fake(), size: const Size(320, 2400), textScale: 1.5);
    final label = tester.getRect(find.text('Trong đó chưa xác nhận'));
    final value = tester.getRect(_key('bankingUnconfirmed'));
    expect(value.top, greaterThanOrEqualTo(label.bottom));
    expect(label.left, tester.getRect(find.text('Tiền mặt')).left);
    expect(
      tester.widget<Text>(_key('bankingUnconfirmed')).textAlign,
      TextAlign.end,
    );
    expect(value.right, tester.getRect(_key('checkedIn')).right);
  });

  testWidgets('màn rộng xếp hai cột, điện thoại dọc một cột', (tester) async {
    await _pump(tester, _Fake(), size: const Size(1280, 800));
    expect(
      tester.getTopLeft(_key('checkedIn')).dx,
      greaterThan(tester.getTopLeft(_key('cashReceived')).dx),
    );
    await _pump(tester, _Fake());
    expect(
      tester.getTopRight(_key('checkedIn')).dx,
      tester.getTopRight(_key('cashReceived')).dx,
    );
  });
}
