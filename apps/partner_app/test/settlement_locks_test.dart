import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:partner_app/data/api_client.dart';
import 'package:partner_app/data/settlements_api.dart';
import 'package:partner_app/ui/settlement_locks_screen.dart';

import 'fake_api.dart' show blocksPop;

SettlementPeriod _period(
  String from,
  String to, {
  bool ended = true,
  int open = 0,
  int needsReview = 0,
  int missingTerms = 0,
  bool locked = false,
}) => SettlementPeriod(
  channelCode: 'g2j',
  channelName: 'G2J',
  from: from,
  to: to,
  ended: ended,
  counted: 3,
  open: open,
  needsReview: needsReview,
  missingTerms: missingTerms,
  lockedAt: locked ? DateTime.utc(2026, 12, 17) : null,
  lockedBy: locked ? 'KT' : null,
);

class _Fake implements SettlementsApi {
  _Fake(this.list);

  List<SettlementPeriod> list;
  final calls = <String>[];
  ApiException? fail;

  @override
  Future<List<SettlementPeriod>> periods({required String month}) async {
    calls.add('list $month');
    return list;
  }

  @override
  Future<void> lockPeriod(SettlementPeriod period) async {
    calls.add('lock ${period.channelCode} ${period.from}');
    if (fail case final e?) throw e;
    list = [_period(period.from, period.to, locked: true)];
  }

  @override
  Future<void> unlockPeriod(
    SettlementPeriod period, {
    required String reason,
  }) async {
    calls.add('unlock ${period.from} $reason');
    list = [_period(period.from, period.to)];
  }

  @override
  Future<G2jReport> g2j({required String month, required int half}) =>
      throw UnimplementedError();

  @override
  Future<ChannelReport> channels({required String from, required String to}) =>
      throw UnimplementedError();
}

class _SlowLock extends _Fake {
  _SlowLock(super.list);

  final gate = Completer<void>();

  @override
  Future<void> lockPeriod(SettlementPeriod period) async {
    await gate.future;
    return super.lockPeriod(period);
  }
}

Finder _key(String k) => find.byKey(ValueKey(k));

Future<void> _open(
  WidgetTester tester,
  _Fake api, {
  bool canLock = true,
  bool canUnlock = true,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: SettlementLocksScreen(
        api: api,
        canLock: canLock,
        canUnlock: canUnlock,
        year: 2026,
        month: 12,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder f) async {
  await tester.tap(f);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('khoá: hỏi lại, xong thì hiện người khoá', (tester) async {
    final api = _Fake([_period('2026-12-01', '2026-12-15', needsReview: 2)]);
    await _open(tester, api);
    await _tap(tester, _key('lock-g2j-2026-12-01'));
    expect(find.textContaining('2 đơn cần xem, chưa nằm'), findsOneWidget);
    await _tap(tester, _key('confirm'));
    expect(api.calls, ['list 2026-12', 'lock g2j 2026-12-01', 'list 2026-12']);
    expect(find.textContaining('Đã khoá 17/12/2026 bởi KT'), findsOneWidget);
  });

  testWidgets('mở khoá phải có lý do', (tester) async {
    final api = _Fake([_period('2026-12-01', '2026-12-15', locked: true)]);
    await _open(tester, api);
    await _tap(tester, _key('unlock-g2j-2026-12-01'));
    expect(
      tester.widget<FilledButton>(_key('unlock-confirm')).onPressed,
      isNull,
    );
    await tester.enterText(_key('unlock-reason'), ' Kênh báo sai ');
    await tester.pump();
    await _tap(tester, _key('unlock-confirm'));
    expect(api.calls, contains('unlock 2026-12-01 Kênh báo sai'));
    expect(_key('lock-g2j-2026-12-01'), findsOneWidget);
  });

  testWidgets('kỳ chưa hết, còn đơn mở, không có quyền: không có nút', (
    tester,
  ) async {
    await _open(
      tester,
      _Fake([
        _period('2026-12-01', '2026-12-15', open: 1),
        _period('2026-12-16', '2026-12-31', ended: false),
      ]),
    );
    expect(find.text('Khoá'), findsNothing);
    expect(find.textContaining('Còn 1 đơn chưa kết thúc'), findsOneWidget);
    expect(find.textContaining('Kỳ chưa hết'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await _open(
      tester,
      _Fake([
        _period('2026-12-01', '2026-12-15', locked: true),
        _period('2026-12-16', '2026-12-31'),
      ]),
      canLock: false,
      canUnlock: false,
    );
    expect(find.text('Khoá'), findsNothing);
    expect(find.text('Mở khoá'), findsNothing);
  });

  testWidgets('máy chủ từ chối: báo lỗi, tải lại; đổi tháng', (tester) async {
    final api = _Fake([_period('2026-12-01', '2026-12-15')])
      ..fail = const ApiException('Kỳ còn 1 đơn', statusCode: 409);
    await _open(tester, api);
    await _tap(tester, _key('lock-g2j-2026-12-01'));
    await _tap(tester, _key('confirm'));
    expect(_key('locksError'), findsOneWidget);
    await _tap(tester, _key('nextMonth'));
    expect(api.calls.last, 'list 2027-01');
    expect(_key('locksError'), findsNothing);
  });

  testWidgets('đơn thiếu điều khoản kênh: hiện riêng và nhắc trước khi khoá', (
    tester,
  ) async {
    final api = _Fake([_period('2026-12-01', '2026-12-15', missingTerms: 4)]);
    await _open(tester, api);
    expect(find.textContaining('4 đơn thiếu điều khoản kênh'), findsOneWidget);
    await _tap(tester, _key('lock-g2j-2026-12-01'));
    expect(
      find.textContaining('Còn 4 đơn chưa tính được công nợ'),
      findsOneWidget,
    );
  });

  test('HTTP: đọc kỳ, gửi khoá và mở khoá', () async {
    final sent = <String>[];
    final api = HttpSettlementsApi(
      ApiClient(
        Uri.parse('https://api.example/'),
        client: MockClient((request) async {
          sent.add('${request.method} ${request.url.path} ${request.body}');
          final row = {
            'channelCode': 'g2j',
            'channelName': 'G2J',
            'from': '2026-12-01',
            'to': '2026-12-15',
            'ended': true,
            'counted': 1,
            'open': 0,
            'needsReview': 0,
            'lockedAt': '2026-12-17T03:00:00.000Z',
            'lockedBy': 'KT',
          };
          return http.Response(
            jsonEncode(request.method == 'GET' ? [row] : row),
            200,
          );
        }),
      ),
    );
    final [p] = await api.periods(month: '2026-12');
    expect(p.locked, isTrue);
    await api.lockPeriod(p);
    await api.unlockPeriod(p, reason: 'x');
    expect(sent.sublist(1), [
      'POST /settlements/locks {"channelCode":"g2j","from":"2026-12-01"}',
      'POST /settlements/locks/unlock '
          '{"channelCode":"g2j","from":"2026-12-01","reason":"x"}',
    ]);
  });

  testWidgets('đang gửi lệnh khoá thì chặn đóng màn', (tester) async {
    final api = _SlowLock([_period('2026-12-01', '2026-12-15')]);
    await _open(tester, api);
    await _tap(tester, _key('lock-g2j-2026-12-01'));
    await tester.tap(_key('confirm'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(blocksPop(tester, SettlementLocksScreen), isTrue);
    api.gate.complete();
    await tester.pumpAndSettle();
    expect(blocksPop(tester, SettlementLocksScreen), isFalse);
  });
}
