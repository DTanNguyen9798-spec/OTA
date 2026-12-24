import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:partner_app/data/api_client.dart';
import 'package:partner_app/data/settlements_api.dart';
import 'package:partner_app/ui/channel_report_screen.dart';
import 'package:partner_app/ui/settlement_screen.dart';

Map<String, Object?> _recorded(num value) => {
  'bookings': 2,
  'valueVnd': value,
  'hotelCollectedVnd': 100000.0,
  'extraCollectedVnd': 0,
  'bookingsWithUnconfirmedBanking': 1,
  'open': 1,
  'notCounted': 0,
  'needsReview': 3,
};

Map<String, Object?> _settled({num? net, int missing = 0, int? bookings}) => {
  'bookings': bookings ?? (net == null ? 0 : 2),
  'commissionVnd': 61560,
  'serviceFeeVnd': 3000,
  'channelNetVnd': net,
  'missingTerms': missing,
  'open': 0,
  'needsReview': 0,
  'bookingsWithUnconfirmedBanking': 0,
};

Map<String, Object?> _report({num total = 970000.0}) => {
  'from': '2026-12-01',
  'to': '2026-12-31',
  'totals': _recorded(total),
  'channels': [
    {
      'channelCode': 'ez_agoda',
      'channelName': 'EZ Agoda',
      'recorded': _recorded(490000),
      'settled': _settled(missing: 1),
    },
    {
      'channelCode': 'g2j',
      'channelName': 'G2J',
      'recorded': _recorded(190000),
      'settled': _settled(net: -13780.0),
    },
    {
      'channelCode': 'walk_in',
      'channelName': 'Tại quầy',
      'recorded': _recorded(290000),
      'settled': null,
    },
  ],
};

class _Fake implements SettlementsApi {
  _Fake(this.handler);

  final Future<ChannelReport> Function(String from) handler;
  final calls = <String>[];

  @override
  Future<ChannelReport> channels({required String from, required String to}) {
    calls.add('$from/$to');
    return handler(from);
  }

  @override
  Future<G2jReport> g2j({required String month, required int half}) =>
      throw const ApiException('Không tải G2J', statusCode: null);

  @override
  Future<List<SettlementPeriod>> periods({required String month}) =>
      throw UnimplementedError();

  @override
  Future<void> lockPeriod(SettlementPeriod period) =>
      throw UnimplementedError();

  @override
  Future<void> unlockPeriod(
    SettlementPeriod period, {
    required String reason,
  }) => throw UnimplementedError();
}

Future<void> _pump(WidgetTester tester, Widget home) async {
  tester.view
    ..physicalSize = const Size(400, 2400)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(home: home));
  await tester.pumpAndSettle();
}

String _text(WidgetTester tester, String key) =>
    tester.widget<Text>(find.byKey(ValueKey(key))).data!;

HttpSettlementsApi _http(Object? body, [void Function(Uri)? onUrl]) =>
    HttpSettlementsApi(
      ApiClient(
        Uri.parse('https://api.example/'),
        client: MockClient((request) async {
          onUrl?.call(request.url);
          return http.Response.bytes(utf8.encode(jsonEncode(body)), 200);
        }),
      ),
    );

void main() {
  final now = DateTime.utc(2026, 12, 17);

  test('gọi đúng đường dẫn và đọc số kiểu float8', () async {
    Uri? asked;
    final r = await _http(
      _report(),
      (u) => asked = u,
    ).channels(from: '2026-12-01', to: '2026-12-31');
    expect(asked!.path, '/settlements/channels');
    expect(asked!.queryParameters, {'from': '2026-12-01', 'to': '2026-12-31'});
    expect(r.totals.valueVnd, 970000);
    expect(r.channels[0].settled!.channelNetVnd, isNull);
    expect(r.channels[1].settled!.channelNetVnd, -13780);
    expect(r.channels[2].settled, isNull);
  });

  test('dữ liệu thiếu thì báo dữ liệu sai', () {
    expect(
      _http({'channels': <Object>[]}).channels(from: 'a', to: 'b'),
      throwsA(
        isA<ApiException>().having(
          (e) => e.errorCode,
          'errorCode',
          ApiException.invalidResponseCode,
        ),
      ),
    );
  });

  testWidgets('hiện tổng, công nợ âm, kênh thiếu điều khoản, khách tại quầy', (
    tester,
  ) async {
    await _pump(
      tester,
      ChannelReportScreen(
        api: _Fake((_) async => ChannelReport.fromJson(_report())),
        now: now,
      ),
    );
    expect(_text(tester, 'value-all'), '970.000 đ');
    expect(_text(tester, 'net-ez_agoda'), 'Chưa biết');
    expect(find.textContaining('1 đơn kênh thiếu điều khoản'), findsOneWidget);
    expect(find.text('Công nợ ròng (khách sạn nợ kênh)'), findsOneWidget);
    expect(find.byKey(const ValueKey('net-walk_in')), findsNothing);
    expect(find.textContaining('không có công nợ kênh'), findsOneWidget);
    expect(find.text('Chưa tính: 1 chưa xong · 3 cần xem'), findsNWidgets(4));
    expect(find.textContaining('1 đơn còn chuyển khoản'), findsNWidgets(4));
    expect(find.textContaining('chưa tính VAT 8%'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets('công nợ chưa đủ đơn, hoặc chưa có đơn nào, thì nói rõ', (
    tester,
  ) async {
    Map<String, Object?> row(String code, Map<String, Object?> settled) => {
      'channelCode': code,
      'channelName': code,
      'recorded': _recorded(1000),
      'settled': settled,
    };
    final json = {
      ..._report(),
      'channels': [
        row('a', _settled(net: 5000, missing: 1)),
        row('b', _settled(net: 0, bookings: 0)),
      ],
    };
    await _pump(
      tester,
      ChannelReportScreen(
        api: _Fake((_) async => ChannelReport.fromJson(json)),
        now: now,
      ),
    );
    expect(
      find.text('Công nợ ròng (kênh trả khách sạn, chưa đủ đơn)'),
      findsOneWidget,
    );
    expect(_text(tester, 'net-b'), 'Chưa có đơn');
  });

  testWidgets('đổi tháng gọi đúng ngày đầu, ngày cuối', (tester) async {
    final api = _Fake((_) async => ChannelReport.fromJson(_report()));
    await _pump(tester, ChannelReportScreen(api: api, now: now));
    for (final key in ['nextMonth', 'nextMonth']) {
      await tester.tap(find.byKey(ValueKey(key)));
      await tester.pumpAndSettle();
    }
    expect(api.calls, [
      '2026-12-01/2026-12-31',
      '2027-01-01/2027-01-31',
      '2027-02-01/2027-02-28',
    ]);
    expect(_text(tester, 'monthLabel'), 'Tháng 02/2027');
  });

  testWidgets('phản hồi cũ về sau thì bỏ', (tester) async {
    final slow = Completer<ChannelReport>();
    final api = _Fake(
      (from) async => from == '2027-01-01'
          ? slow.future
          : ChannelReport.fromJson(_report(total: 111000)),
    );
    await _pump(tester, ChannelReportScreen(api: api, now: now));
    await tester.tap(find.byKey(const ValueKey('nextMonth')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('nextMonth')));
    await tester.pumpAndSettle();
    slow.complete(ChannelReport.fromJson(_report(total: 999000)));
    await tester.pumpAndSettle();
    expect(_text(tester, 'value-all'), '111.000 đ');
  });

  testWidgets('đang tải tháng khác thì bỏ số cũ, tải lại cùng tháng thì giữ', (
    tester,
  ) async {
    Completer<ChannelReport>? gate;
    final api = _Fake(
      (_) async => gate?.future ?? ChannelReport.fromJson(_report()),
    );
    await _pump(tester, ChannelReportScreen(api: api, now: now));
    gate = Completer<ChannelReport>();
    await tester.tap(find.byKey(const ValueKey('reload')));
    await tester.pump();
    expect(find.byKey(const ValueKey('value-all')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('nextMonth')));
    await tester.pump();
    expect(find.byKey(const ValueKey('value-all')), findsNothing);
    gate.complete(ChannelReport.fromJson(_report()));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('value-all')), findsOneWidget);
  });

  testWidgets('lỗi thì báo, bỏ số cũ, thử lại được', (tester) async {
    var fail = false;
    final api = _Fake((_) async {
      if (fail) throw const ApiException('Mất mạng', statusCode: null);
      return ChannelReport.fromJson(_report());
    });
    await _pump(tester, ChannelReportScreen(api: api, now: now));
    fail = true;
    await tester.tap(find.byKey(const ValueKey('reload')));
    await tester.pumpAndSettle();
    expect(_text(tester, 'channelReportError'), 'Mất mạng');
    expect(find.byKey(const ValueKey('value-all')), findsNothing);
    fail = false;
    await tester.tap(find.text('Thử lại'));
    await tester.pumpAndSettle();
    expect(_text(tester, 'value-all'), '970.000 đ');
  });

  testWidgets('mở được từ màn đối soát G2J', (tester) async {
    await _pump(
      tester,
      SettlementScreen(
        api: _Fake((_) async => ChannelReport.fromJson(_report())),
        now: now,
      ),
    );
    await tester.tap(find.byKey(const ValueKey('channelReport')));
    await tester.pumpAndSettle();
    expect(find.byType(ChannelReportScreen), findsOneWidget);
    expect(_text(tester, 'value-g2j'), '190.000 đ');
  });
}
