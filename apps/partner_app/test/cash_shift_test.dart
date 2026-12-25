import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:partner_app/data/api_client.dart';
import 'package:partner_app/data/cash_shift_api.dart';
import 'package:partner_app/data/session.dart';
import 'package:partner_app/ui/cash_shift_screen.dart';
import 'package:partner_app/ui/theme.dart';

const _lt = {'code': 'LT', 'displayName': 'Lan'};

Map<String, Object?> _expenseJson(
  String id,
  int amount,
  String reason, {
  bool voided = false,
}) => {
  'id': id,
  'amountVnd': amount,
  'reason': reason,
  'createdAt': '2026-12-25T03:00:00.000Z',
  'createdBy': _lt,
  'voidedAt': voided ? '2026-12-25T03:10:00.000Z' : null,
  'voidedBy': voided ? _lt : null,
};

Map<String, Object?> _currentJson({
  String? shiftId = 'shift-1',
  int cashIn = 700000,
  int cashOut = 30000,
  List<Map<String, Object?>> expenses = const [],
}) => {
  'shift': shiftId == null
      ? null
      : {'id': shiftId, 'openedAt': '2026-12-25T01:00:00.000Z'},
  'previousClosedAt': '2026-12-24T13:00:00.000Z',
  'cashInVnd': cashIn,
  'cashOutVnd': cashOut,
  'expensesVnd': expenses
      .where((e) => e['voidedAt'] == null)
      .fold<int>(0, (s, e) => s + (e['amountVnd'] as int)),
  'expenses': expenses,
};

Map<String, Object?> _slipJson(String id, int seq, int difference) => {
  'id': id,
  'seq': seq,
  'openedAt': '2026-12-25T01:00:00.000Z',
  'closedAt': '2026-12-25T13:00:00.000Z',
  'closedBy': _lt,
  'openingCashVnd': 200000,
  'cashInVnd': 700000,
  'cashOutVnd': 30000,
  'expensesVnd': 45000,
  'expectedCashVnd': 825000,
  'countedCashVnd': 825000 + difference,
  'differenceVnd': difference,
  'expenseCount': 1,
};

class _Fake implements CashShiftApi {
  _Fake(this.state);

  Map<String, Object?> state;
  final calls = <String>[];
  final closes = <Map<String, Object?>>[];
  final added = <Map<String, Object?>>[];

  /// Lỗi cho lần gọi ghi kế tiếp.
  ApiException? failNext;
  List<ClosedCashShift> Function(int? before)? pages;

  ApiException? _takeFail() {
    final f = failNext;
    failNext = null;
    return f;
  }

  @override
  Future<CurrentCashShift> current() async {
    calls.add('current');
    return CurrentCashShift.fromJson(state);
  }

  @override
  Future<CashExpense> addExpense({
    required String requestId,
    required int amountVnd,
    required String reason,
  }) async {
    added.add({
      'requestId': requestId,
      'amountVnd': amountVnd,
      'reason': reason,
    });
    if (_takeFail() case final f?) throw f;
    final e = _expenseJson('e${added.length}', amountVnd, reason);
    state = _currentJson(expenses: [...(state['expenses'] as List).cast(), e]);
    return CashExpense.fromJson(e);
  }

  @override
  Future<CashExpense> voidExpense(String expenseId) async {
    calls.add('void $expenseId');
    final list = [
      for (final e in (state['expenses'] as List).cast<Map<String, Object?>>())
        e['id'] == expenseId
            ? _expenseJson(
                e['id'] as String,
                e['amountVnd'] as int,
                e['reason'] as String,
                voided: true,
              )
            : e,
    ];
    state = _currentJson(expenses: list);
    return CashExpense.fromJson(list.firstWhere((e) => e['id'] == expenseId));
  }

  @override
  Future<ClosedCashShift> close({
    required String requestId,
    required int openingCashVnd,
    required int countedCashVnd,
    required CurrentCashShift seen,
  }) async {
    closes.add({
      'requestId': requestId,
      'opening': openingCashVnd,
      'counted': countedCashVnd,
      'shiftId': seen.shiftId,
      'cashIn': seen.cashInVnd,
    });
    if (_takeFail() case final f?) throw f;
    final expected = seen.expectedWith(openingCashVnd);
    state = _currentJson(shiftId: null, cashIn: 0, cashOut: 0);
    return ClosedCashShift.fromJson({
      ..._slipJson('shift-1', 1, countedCashVnd - expected),
      'openingCashVnd': openingCashVnd,
      'expectedCashVnd': expected,
      'countedCashVnd': countedCashVnd,
    });
  }

  @override
  Future<List<ClosedCashShift>> list({int? before, int limit = 30}) async {
    calls.add('list $before');
    return pages!(before);
  }

  @override
  Future<ClosedCashShift> detail(String shiftId) async {
    calls.add('detail $shiftId');
    return ClosedCashShift.fromJson({
      ..._slipJson(shiftId, 1, -5000),
      'expenses': [_expenseJson('e1', 45000, 'Mua đá')],
    });
  }
}

Future<void> _pump(
  WidgetTester tester,
  Widget home, {
  Size size = const Size(400, 1400),
}) async {
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(theme: buildTheme(Brightness.light), home: home),
  );
  await tester.pumpAndSettle();
}

Finder _key(String key) => find.byKey(ValueKey(key));
String _text(WidgetTester tester, String key) =>
    tester.widget<Text>(_key(key)).data!;

void main() {
  group('Kết ca', () {
    testWidgets(
      'hiện tiền đã ghi, tính thử thiếu, kết ca gửi đúng số đã thấy',
      (tester) async {
        final api = _Fake(
          _currentJson(expenses: [_expenseJson('e1', 45000, 'Mua đá')]),
        );
        await _pump(tester, CashShiftScreen(api: api));
        expect(_text(tester, 'cashIn'), '700.000 đ');
        expect(_text(tester, 'cashOut'), '30.000 đ');
        expect(_text(tester, 'expenses'), '45.000 đ');
        expect(find.text('Mua đá'), findsOneWidget);
        // Chưa nhập đủ thì chưa kết được.
        expect(
          tester.widget<FilledButton>(_key('closeShift')).onPressed,
          isNull,
        );
        await tester.enterText(_key('openingCash'), '200.000');
        await tester.enterText(_key('countedCash'), '820000');
        await tester.pump();
        expect(_text(tester, 'expectedCash'), '825.000 đ');
        expect(_text(tester, 'cashDifference'), 'Thiếu 5.000 đ');
        await tester.tap(_key('closeShift'));
        await tester.pumpAndSettle();
        await tester.tap(_key('confirm'));
        await tester.pumpAndSettle();
        expect(api.closes.single, {
          'requestId': isA<String>(),
          'opening': 200000,
          'counted': 820000,
          'shiftId': 'shift-1',
          'cashIn': 700000,
        });
        expect(find.text('Đã kết ca'), findsOneWidget);
        expect(_text(tester, 'slipDifference'), 'Thiếu 5.000 đ');
        await tester.tap(find.text('Đóng'));
        await tester.pumpAndSettle();
        // Két mới bắt đầu từ 0, ô nhập đã xoá.
        expect(_text(tester, 'cashIn'), '0 đ');
        expect(
          tester.widget<TextField>(_key('countedCash')).controller!.text,
          '',
        );
      },
    );

    testWidgets('số gõ sai thì báo, không cho kết', (tester) async {
      await _pump(tester, CashShiftScreen(api: _Fake(_currentJson())));
      await tester.enterText(_key('openingCash'), '1,5');
      await tester.enterText(_key('countedCash'), '100');
      await tester.pump();
      expect(find.text('Số nguyên từ 0 đến 1000000000'), findsOneWidget);
      expect(tester.widget<FilledButton>(_key('closeShift')).onPressed, isNull);
    });

    testWidgets('ghi khoản chi: bắt lý do, cắt khoảng trắng; huỷ giữ dòng', (
      tester,
    ) async {
      final api = _Fake(_currentJson());
      await _pump(tester, CashShiftScreen(api: api));
      await tester.tap(_key('addExpense'));
      await tester.pumpAndSettle();
      await tester.enterText(_key('expenseAmount'), '25000');
      await tester.tap(_key('saveExpense'));
      await tester.pump();
      expect(_text(tester, 'expenseFormError'), 'Phải ghi lý do');
      await tester.enterText(_key('expenseReason'), '  Mua nước ');
      await tester.tap(_key('saveExpense'));
      await tester.pumpAndSettle();
      expect(api.added.single, {
        'requestId': isA<String>(),
        'amountVnd': 25000,
        'reason': 'Mua nước',
      });
      expect(_text(tester, 'expenses'), '25.000 đ');
      await tester.tap(_key('void-e1'));
      await tester.pumpAndSettle();
      await tester.tap(_key('confirm'));
      await tester.pumpAndSettle();
      expect(api.calls, contains('void e1'));
      expect(_text(tester, 'expenses'), '0 đ');
      expect(find.text('Mua nước'), findsOneWidget);
      expect(_key('void-e1'), findsNothing);
    });

    testWidgets('mất mạng lúc kết ca: gửi lại cùng mã, không tạo hai phiếu', (
      tester,
    ) async {
      final api = _Fake(_currentJson(cashOut: 0))
        ..failNext = const ApiException('Mất mạng');
      await _pump(tester, CashShiftScreen(api: api));
      await tester.enterText(_key('openingCash'), '0');
      await tester.enterText(_key('countedCash'), '700000');
      await tester.pump();
      await tester.tap(_key('closeShift'));
      await tester.pumpAndSettle();
      await tester.tap(_key('confirm'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Chưa rõ đã kết ca chưa'), findsOneWidget);
      expect(tester.widget<FilledButton>(_key('closeShift')).onPressed, isNull);
      await tester.tap(_key('resend'));
      await tester.pumpAndSettle();
      expect(api.closes, hasLength(2));
      expect(api.closes[1]['requestId'], api.closes[0]['requestId']);
      expect(find.text('Đã kết ca'), findsOneWidget);
    });

    testWidgets('két vừa đổi (409): tải lại, báo, không giữ lệnh', (
      tester,
    ) async {
      final api = _Fake(_currentJson())
        ..failNext = const ApiException(
          'Tiền trong két vừa đổi',
          statusCode: 409,
          errorCode: cashShiftChanged,
        );
      await _pump(tester, CashShiftScreen(api: api));
      await tester.enterText(_key('openingCash'), '0');
      await tester.enterText(_key('countedCash'), '0');
      await tester.pump();
      await tester.tap(_key('closeShift'));
      await tester.pumpAndSettle();
      await tester.tap(_key('confirm'));
      await tester.pumpAndSettle();
      expect(_text(tester, 'cashShiftError'), 'Tiền trong két vừa đổi');
      expect(api.calls.where((c) => c == 'current'), hasLength(2));
      expect(_key('resend'), findsNothing);
    });

    testWidgets('màn rộng hai cột, điện thoại một cột (ô kết ca ở trên)', (
      tester,
    ) async {
      await _pump(tester, CashShiftScreen(api: _Fake(_currentJson())));
      final narrowCounted = tester.getTopLeft(_key('countedCash'));
      final narrowCash = tester.getTopLeft(_key('cashIn'));
      expect(narrowCounted.dy, lessThan(narrowCash.dy));
      await _pump(
        tester,
        CashShiftScreen(api: _Fake(_currentJson())),
        size: const Size(1200, 900),
      );
      final wideCounted = tester.getTopLeft(_key('countedCash'));
      final wideCash = tester.getTopLeft(_key('cashIn'));
      expect(wideCounted.dx, greaterThan(wideCash.dx));
      expect(tester.takeException(), isNull);
    });

    testWidgets('nút Phiếu đã kết chỉ khi được xem lại', (tester) async {
      await _pump(tester, CashShiftScreen(api: _Fake(_currentJson())));
      expect(_key('cashShiftHistory'), findsNothing);
      await _pump(
        tester,
        CashShiftScreen(api: _Fake(_currentJson()), onOpenHistory: () {}),
      );
      expect(_key('cashShiftHistory'), findsOneWidget);
    });
  });

  group('Phiếu kết ca', () {
    testWidgets('mới nhất trước, thừa/thiếu, xem thêm, mở chi tiết', (
      tester,
    ) async {
      final api = _Fake(_currentJson())
        ..pages = (before) => before == null
            ? [
                for (var i = 0; i < cashShiftPageSize; i++)
                  ClosedCashShift.fromJson(
                    _slipJson('s$i', 100 - i, i == 0 ? -5000 : 0),
                  ),
              ]
            : [ClosedCashShift.fromJson(_slipJson('old', 1, 2000))];
      await _pump(tester, CashShiftsScreen(api: api));
      expect(find.text('Thiếu 5.000 đ'), findsOneWidget);
      await tester.tap(_key('slip-s0'));
      await tester.pumpAndSettle();
      expect(api.calls, contains('detail s0'));
      expect(find.text('Mua đá'), findsOneWidget);
      await tester.tap(find.text('Đóng'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(_key('moreSlips'), 200);
      await tester.tap(_key('moreSlips'));
      await tester.pumpAndSettle();
      expect(api.calls, contains('list 71'));
      expect(find.text('Thừa 2.000 đ'), findsOneWidget);
      expect(_key('moreSlips'), findsNothing);
    });
  });

  test('quyền theo vai trò khớp StaffPolicy', () {
    Staff s(String role) =>
        Staff(displayName: 'x', mustChangePassword: false, role: role);
    expect(
      [
        for (final r in ['owner', 'manager', 'receptionist', 'accountant'])
          if (s(r).canCloseCashShifts) r,
      ],
      ['owner', 'manager', 'receptionist'],
    );
    expect(
      [
        for (final r in ['owner', 'manager', 'receptionist', 'accountant'])
          if (s(r).canViewCashShifts) r,
      ],
      ['owner', 'manager'],
    );
  });

  group('HttpCashShiftApi', () {
    ApiClient client(int status, Object? body, List<http.Request> seen) =>
        ApiClient(
          Uri.parse('https://api.example/'),
          client: MockClient((request) async {
            seen.add(request);
            return http.Response.bytes(utf8.encode(jsonEncode(body)), status);
          }),
        );

    test('máy chủ cũ (404) thì nói cần cập nhật máy chủ', () async {
      final api = HttpCashShiftApi(client(404, {'message': 'x'}, []));
      await expectLater(
        api.current(),
        throwsA(
          isA<ApiException>().having(
            (e) => e.message,
            'message',
            contains('cập nhật máy chủ'),
          ),
        ),
      );
    });

    test('kết ca gửi số đang thấy; phản hồi sai dạng thì báo lỗi', () async {
      final seen = <http.Request>[];
      final api = HttpCashShiftApi(client(201, {'id': 1}, seen));
      final current = CurrentCashShift.fromJson(_currentJson(shiftId: null));
      await expectLater(
        api.close(
          requestId: 'r1',
          openingCashVnd: 10,
          countedCashVnd: 20,
          seen: current,
        ),
        throwsA(isA<ApiException>()),
      );
      expect(seen.single.url.path, '/cash-shifts/current/close');
      expect(jsonDecode(seen.single.body), {
        'requestId': 'r1',
        'openingCashVnd': 10,
        'countedCashVnd': 20,
        'expected': {
          'shiftId': null,
          'cashInVnd': 700000,
          'cashOutVnd': 30000,
          'expensesVnd': 0,
        },
      });
    });
  });
}
