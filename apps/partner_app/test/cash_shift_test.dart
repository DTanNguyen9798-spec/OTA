import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:partner_app/data/api_client.dart';
import 'package:partner_app/data/cash_shift_api.dart';
import 'package:partner_app/data/session.dart';
import 'package:partner_app/demo/demo_backend.dart';
import 'package:partner_app/ui/cash_shift_screen.dart';
import 'package:partner_app/ui/pop_block.dart';
import 'package:partner_app/ui/theme.dart';

import 'fake_api.dart' show blocksPop;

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

  /// Trang khoản tiền mặt của phiếu.
  List<CashShiftPayment> Function(String? after)? paymentPages;

  /// Lỗi khi tải két; có [loadGate] / [writeGate] thì chờ tới khi mở.
  ApiException? failLoad;
  Completer<void>? loadGate;
  Completer<void>? writeGate;

  ApiException? _takeFail() {
    final f = failNext;
    failNext = null;
    return f;
  }

  @override
  Future<CurrentCashShift> current() async {
    calls.add('current');
    await loadGate?.future;
    if (failLoad case final f?) throw f;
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
    await writeGate?.future;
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
    String? note,
  }) async {
    closes.add({
      'requestId': requestId,
      'opening': openingCashVnd,
      'counted': countedCashVnd,
      'shiftId': seen.shiftId,
      'cashIn': seen.cashInVnd,
      'note': note,
    });
    if (_takeFail() case final f?) throw f;
    final expected = seen.expectedWith(openingCashVnd);
    state = _currentJson(shiftId: null, cashIn: 0, cashOut: 0);
    return ClosedCashShift.fromJson({
      ..._slipJson('shift-1', 1, countedCashVnd - expected),
      'openingCashVnd': openingCashVnd,
      'expectedCashVnd': expected,
      'countedCashVnd': countedCashVnd,
      'note': note,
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
      'note': 'Thối nhầm',
    });
  }

  @override
  Future<List<CashShiftPayment>> payments(
    String shiftId, {
    String? after,
    int limit = 50,
  }) async {
    calls.add('payments $shiftId $after');
    if (_takeFail() case final f?) throw f;
    return paymentPages?.call(after) ?? [];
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
          'note': null,
        });
        expect(_key('slipNote'), findsNothing);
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

    testWidgets('ghi chú: nhắc không ghi tên khách, gửi lại giữ nguyên, hiện '
        'trên phiếu', (tester) async {
      final api = _Fake(_currentJson())
        ..failNext = const ApiException('Mất mạng');
      await _pump(tester, CashShiftScreen(api: api));
      expect(find.text('Không ghi tên, số điện thoại khách.'), findsOneWidget);
      await tester.enterText(_key('openingCash'), '0');
      await tester.enterText(_key('countedCash'), '0');
      await tester.enterText(_key('closeNote'), '  Thối nhầm ');
      await tester.pump();
      await tester.tap(_key('closeShift'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Ghi chú: Thối nhầm'), findsOneWidget);
      await tester.tap(_key('confirm'));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(_key('closeNote')).enabled, isFalse);
      await tester.tap(_key('resend'));
      await tester.pumpAndSettle();
      expect(
        [for (final c in api.closes) c['note']],
        ['Thối nhầm', 'Thối nhầm'],
      );
      expect(_text(tester, 'slipNote'), 'Ghi chú: Thối nhầm');
      // Người vừa kết ca có thể là Lễ tân: không tải danh sách khoản tiền mặt.
      expect(find.text('Khoản tiền mặt'), findsNothing);
      await tester.tap(find.text('Đóng'));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(_key('closeNote')).controller!.text, '');
    });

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

  group('Kết ca: lệnh treo', () {
    const lost = ApiException('Mất mạng');

    /// Mở màn trên một màn khác, ghi một khoản chi 25.000 đ.
    Future<void> openAndSpend(WidgetTester tester, _Fake api) async {
      await _pump(tester, const Scaffold(body: Text('Trang chủ')));
      unawaited(
        tester
            .state<NavigatorState>(find.byType(Navigator))
            .push(
              MaterialPageRoute<void>(
                builder: (_) => CashShiftScreen(api: api),
              ),
            ),
      );
      await tester.pumpAndSettle();
      await tester.tap(_key('addExpense'));
      await tester.pumpAndSettle();
      await tester.enterText(_key('expenseAmount'), '25000');
      await tester.enterText(_key('expenseReason'), 'Mua nước');
      await tester.tap(_key('saveExpense'));
      // Đang gửi thì thanh chạy không dừng: không pumpAndSettle được.
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }

    bool canAdd(WidgetTester tester) =>
        tester.widget<ButtonStyleButton>(_key('addExpense')).onPressed != null;

    testWidgets('đang gửi hoặc còn lệnh treo thì chặn rời màn, hỏi lại', (
      tester,
    ) async {
      final api = _Fake(_currentJson())..writeGate = Completer();
      await openAndSpend(tester, api);
      final route = ModalRoute.of(
        tester.element(find.byType(CashShiftScreen)),
      )!;
      expect(blocksPop(tester, CashShiftScreen), isTrue);
      expect(popBlockReason(route), sendingBlockText);
      await tester.binding.handlePopRoute();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(CashShiftScreen), findsOneWidget);

      api
        ..failNext = lost
        ..writeGate!.complete();
      await tester.pumpAndSettle();
      expect(blocksPop(tester, CashShiftScreen), isTrue);
      expect(popBlockReason(route), contains('gửi lại hoặc bỏ lệnh'));

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Quay lại'));
      await tester.pumpAndSettle();
      expect(_key('resend'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(_key('confirm'));
      await tester.pumpAndSettle();
      expect(find.text('Trang chủ'), findsOneWidget);
    });

    testWidgets('gửi lại xong hoặc bỏ lệnh thì rời màn được', (tester) async {
      final api = _Fake(_currentJson())..failNext = lost;
      await openAndSpend(tester, api);
      await tester.pumpAndSettle();
      await tester.tap(_key('dropPending'));
      await tester.pumpAndSettle();
      expect(_key('resend'), findsNothing);
      expect(canAdd(tester), isTrue);
      expect(blocksPop(tester, CashShiftScreen), isFalse);
    });

    testWidgets('bỏ lệnh kết ca thì xoá số đếm và ghi chú', (tester) async {
      await _pump(
        tester,
        CashShiftScreen(api: _Fake(_currentJson())..failNext = lost),
      );
      await tester.enterText(_key('openingCash'), '0');
      await tester.enterText(_key('countedCash'), '0');
      await tester.enterText(_key('closeNote'), 'Thối nhầm');
      await tester.pump();
      await tester.tap(_key('closeShift'));
      await tester.pumpAndSettle();
      await tester.tap(_key('confirm'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(_key('dropPending'));
      await tester.tap(_key('dropPending'));
      await tester.pumpAndSettle();
      for (final field in ['openingCash', 'countedCash', 'closeNote']) {
        expect(tester.widget<TextField>(_key(field)).controller!.text, '');
      }
    });

    testWidgets('gửi lại kết ca bị từ chối thì xoá số đếm và ghi chú', (
      tester,
    ) async {
      final api = _Fake(_currentJson())..failNext = lost;
      await _pump(tester, CashShiftScreen(api: api));
      await tester.enterText(_key('openingCash'), '0');
      await tester.enterText(_key('countedCash'), '0');
      await tester.enterText(_key('closeNote'), 'Thối nhầm');
      await tester.pump();
      await tester.tap(_key('closeShift'));
      await tester.pumpAndSettle();
      await tester.tap(_key('confirm'));
      await tester.pumpAndSettle();
      api.failNext = const ApiException(
        'Két đã đổi',
        statusCode: 409,
        errorCode: cashShiftChanged,
      );
      await tester.tap(_key('resend'));
      await tester.pumpAndSettle();
      expect(_key('resend'), findsNothing);
      for (final field in ['openingCash', 'countedCash', 'closeNote']) {
        expect(tester.widget<TextField>(_key(field)).controller!.text, '');
      }
    });

    testWidgets('gửi lại khoản chi bị từ chối thì giữ số đếm và ghi chú', (
      tester,
    ) async {
      final api = _Fake(_currentJson())..failNext = lost;
      await _pump(tester, CashShiftScreen(api: api));
      await tester.enterText(_key('openingCash'), '1000');
      await tester.enterText(_key('countedCash'), '2000');
      await tester.enterText(_key('closeNote'), 'Thối nhầm');
      await tester.pump();
      await tester.ensureVisible(_key('addExpense'));
      await tester.tap(_key('addExpense'));
      await tester.pumpAndSettle();
      await tester.enterText(_key('expenseAmount'), '25000');
      await tester.enterText(_key('expenseReason'), 'Mua nước');
      await tester.tap(_key('saveExpense'));
      await tester.pumpAndSettle();
      api.failNext = const ApiException('Không được', statusCode: 400);
      await tester.ensureVisible(_key('resend'));
      await tester.tap(_key('resend'));
      await tester.pumpAndSettle();
      expect(_key('resend'), findsNothing);
      expect(
        [
          for (final field in ['openingCash', 'countedCash', 'closeNote'])
            tester.widget<TextField>(_key(field)).controller!.text,
        ],
        ['1000', '2000', 'Thối nhầm'],
      );
    });

    testWidgets('ghi chú giới hạn theo điểm mã như máy chủ', (tester) async {
      await _pump(tester, CashShiftScreen(api: _Fake(_currentJson())));
      String note() =>
          tester.widget<TextField>(_key('closeNote')).controller!.text;
      // Cờ là 1 ký tự hiển thị, 2 điểm mã.
      await tester.enterText(_key('closeNote'), '🇻🇳' * 101);
      await tester.pump();
      expect(note(), '🇻🇳' * 100);
      expect(find.text('200/200'), findsOneWidget);
      // Đã đầy: gõ thêm không đổi gì.
      await tester.enterText(_key('closeNote'), 'a${'🇻🇳' * 100}');
      expect(note(), '🇻🇳' * 100);
      // Emoji ngoài BMP là 1 điểm mã (2 đơn vị UTF-16).
      await tester.enterText(_key('closeNote'), '😀' * 200);
      expect(note(), '😀' * 200);
    });

    for (final status in [429, 500, 503]) {
      testWidgets('gửi lại nhận $status: giữ lệnh, cùng mã', (tester) async {
        final api = _Fake(_currentJson())..failNext = lost;
        await openAndSpend(tester, api);
        await tester.pumpAndSettle();
        api.failNext = ApiException('Máy chủ bận', statusCode: status);
        await tester.tap(_key('resend'));
        await tester.pumpAndSettle();
        expect(_text(tester, 'cashShiftError'), contains('Máy chủ bận'));
        expect(canAdd(tester), isFalse);
        await tester.tap(_key('resend'));
        await tester.pumpAndSettle();
        expect(api.added, hasLength(3));
        expect({for (final a in api.added) a['requestId']}, hasLength(1));
        expect(_key('resend'), findsNothing);
        expect(blocksPop(tester, CashShiftScreen), isFalse);
      });
    }

    for (final status in [500, 502, 503, 504]) {
      testWidgets('lần đầu nhận $status: giữ lệnh, gửi lại cùng mã', (
        tester,
      ) async {
        final api = _Fake(_currentJson())
          ..failNext = ApiException('Máy chủ đang lỗi', statusCode: status);
        await openAndSpend(tester, api);
        await tester.pumpAndSettle();
        expect(
          _text(tester, 'cashShiftError'),
          contains('Chưa rõ đã ghi khoản chi chưa'),
        );
        expect(canAdd(tester), isFalse);
        expect(blocksPop(tester, CashShiftScreen), isTrue);
        await tester.tap(_key('resend'));
        await tester.pumpAndSettle();
        expect(api.added, hasLength(2));
        expect({for (final a in api.added) a['requestId']}, hasLength(1));
        expect(_key('resend'), findsNothing);
        expect(canAdd(tester), isTrue);
      });
    }

    testWidgets('lần đầu nhận 503 có mã lỗi: chắc chắn chưa ghi, bỏ lệnh', (
      tester,
    ) async {
      final api = _Fake(_currentJson())
        ..failNext = const ApiException(
          'Tạm ngưng',
          statusCode: 503,
          errorCode: 'ma_loi',
        );
      await openAndSpend(tester, api);
      await tester.pumpAndSettle();
      expect(_text(tester, 'cashShiftError'), 'Tạm ngưng');
      expect(_key('resend'), findsNothing);
      expect(canAdd(tester), isTrue);
    });

    testWidgets('gửi lại bị từ chối: tải lại được mới bỏ lệnh', (tester) async {
      const refused = ApiException('Bị từ chối', statusCode: 409);
      final api = _Fake(_currentJson())..failNext = lost;
      await openAndSpend(tester, api);
      await tester.pumpAndSettle();
      api
        ..failNext = refused
        ..failLoad = lost;
      await tester.tap(_key('resend'));
      await tester.pumpAndSettle();
      expect(_text(tester, 'cashShiftError'), contains('CHƯA tải lại được'));
      expect(_key('resend'), findsOneWidget);
      // Chưa thấy két mới thì chưa cho bỏ lệnh.
      expect(tester.widget<TextButton>(_key('dropPending')).onPressed, isNull);
      api
        ..failNext = refused
        ..failLoad = null;
      await tester.tap(_key('resend'));
      await tester.pumpAndSettle();
      expect(_key('resend'), findsNothing);
      expect(
        _text(tester, 'cashShiftError'),
        contains('Lần gửi trước có thể đã ghi'),
      );
      expect(canAdd(tester), isTrue);
    });

    testWidgets('đang tải lại sau lỗi thì chưa cho gửi lại hay ghi tiếp', (
      tester,
    ) async {
      final api = _Fake(_currentJson())..writeGate = Completer();
      await openAndSpend(tester, api);
      api
        ..failNext = lost
        ..loadGate = Completer()
        ..writeGate!.complete();
      await tester.pump();
      await tester.pump();
      expect(api.calls.where((c) => c == 'current'), hasLength(2));
      expect(tester.widget<FilledButton>(_key('resend')).onPressed, isNull);
      expect(canAdd(tester), isFalse);
      expect(blocksPop(tester, CashShiftScreen), isTrue);
      api.loadGate!.complete();
      await tester.pumpAndSettle();
      expect(find.textContaining('Chưa rõ đã ghi khoản chi'), findsOneWidget);
      await tester.tap(_key('resend'));
      await tester.pumpAndSettle();
      expect(_key('cashShiftError'), findsNothing);
      expect(_text(tester, 'expenses'), '25.000 đ');
    });

    testWidgets('ghi xong mà tải lại hỏng: báo đã ghi, khoá ghi tới khi tải', (
      tester,
    ) async {
      final api = _Fake(_currentJson())..writeGate = Completer();
      await openAndSpend(tester, api);
      api
        ..failLoad = lost
        ..writeGate!.complete();
      await tester.pumpAndSettle();
      expect(_text(tester, 'cashShiftError'), startsWith('Đã ghi khoản chi'));
      expect(canAdd(tester), isFalse);
      api.failLoad = null;
      await tester.tap(_key('reload'));
      await tester.pumpAndSettle();
      expect(canAdd(tester), isTrue);
      expect(_text(tester, 'expenses'), '25.000 đ');
    });
  });

  test(
    'bản xem thử trả errorCode như máy chủ khi két đổi, ca đã kết',
    () async {
      final api = HttpCashShiftApi(
        ApiClient(
          Uri.parse('https://demo.invalid/'),
          client: MockClient(
            DemoBackend(
              jsonDecode(File('assets/demo/demo_data.json').readAsStringSync())
                  as Map<String, Object?>,
            ).handle,
          ),
        ),
      );
      Matcher failsWith(String code) => throwsA(
        isA<ApiException>()
            .having((e) => e.statusCode, 'statusCode', 409)
            .having((e) => e.errorCode, 'errorCode', code),
      );
      Future<ClosedCashShift> close(String id, CurrentCashShift seen) =>
          api.close(
            requestId: id,
            openingCashVnd: 0,
            countedCashVnd: 0,
            seen: seen,
          );
      final before = await api.current();
      final expense = await api.addExpense(
        requestId: 'r1',
        amountVnd: 1000,
        reason: 'Mua đá',
      );
      await expectLater(close('r2', before), failsWith(cashShiftChanged));
      await close('r3', await api.current());
      final slip = await api.detail((await api.list()).single.id);
      expect(slip.note, isNull);
      expect(await api.payments(slip.id), isEmpty);
      await expectLater(
        api.voidExpense(expense.id),
        failsWith(cashShiftClosed),
      );
    },
  );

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

  group('Khoản tiền mặt của phiếu', () {
    CashShiftPayment payment(int i, int amount, {String kind = 'booking'}) =>
        CashShiftPayment.fromJson({
          'id': 'p$i',
          'bookingCode': 'AB12CD',
          'kind': kind,
          'amountVnd': amount,
          'createdAt': '2026-12-25T03:00:00.000Z',
        });

    Future<_Fake> open(
      WidgetTester tester,
      List<CashShiftPayment> Function(String? after) pages, {
      ApiException? fail,
    }) async {
      final api = _Fake(_currentJson())
        ..pages = ((_) => [ClosedCashShift.fromJson(_slipJson('s0', 1, 0))])
        ..paymentPages = pages
        ..failNext = fail;
      await _pump(tester, CashShiftsScreen(api: api));
      await tester.tap(_key('slip-s0'));
      await tester.pumpAndSettle();
      return api;
    }

    testWidgets('thu, thu thêm, hoàn/sửa bớt kèm mã đơn; hiện ghi chú', (
      tester,
    ) async {
      await open(
        tester,
        (_) => [
          payment(1, 300000),
          payment(2, 20000, kind: 'extra'),
          payment(3, -50000),
        ],
      );
      expect(_text(tester, 'slipNote'), 'Ghi chú: Thối nhầm');
      expect(find.text('Tiền phòng'), findsOneWidget);
      expect(find.text('Thu thêm'), findsOneWidget);
      expect(find.text('Hoàn/sửa bớt (Tiền phòng)'), findsOneWidget);
      expect(find.text('-50.000 đ'), findsOneWidget);
      expect(find.text('10:00 25/12 · Đơn AB12CD'), findsNWidgets(3));
      expect(_key('moreCashPayments'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('quá một trang thì xem thêm từ khoản cuối', (tester) async {
      final api = await open(
        tester,
        (after) => after == null
            ? [
                for (var i = 0; i < cashShiftPaymentsPageSize; i++)
                  payment(i, 1000),
              ]
            : [payment(99, 7000)],
      );
      await tester.ensureVisible(_key('moreCashPayments'));
      await tester.tap(_key('moreCashPayments'));
      await tester.pumpAndSettle();
      expect(api.calls, contains('payments s0 p49'));
      expect(find.text('7.000 đ'), findsOneWidget);
      expect(_key('moreCashPayments'), findsNothing);
    });

    testWidgets('tải hỏng thì phiếu vẫn hiện, thử lại được', (tester) async {
      await open(
        tester,
        (_) => [payment(1, 300000)],
        fail: const ApiException('Mất mạng'),
      );
      expect(_text(tester, 'slipExpected'), '825.000 đ');
      expect(_text(tester, 'cashPaymentsError'), 'Mất mạng');
      await tester.ensureVisible(_key('moreCashPayments'));
      await tester.tap(_key('moreCashPayments'));
      await tester.pumpAndSettle();
      expect(_key('cashPaymentsError'), findsNothing);
      expect(_key('cashPayment-p1'), findsOneWidget);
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

    test('khoản tiền mặt: đường dẫn, mốc trang; máy chủ cũ báo rõ', () async {
      final seen = <http.Request>[];
      await HttpCashShiftApi(client(200, <Object?>[], seen))
          .payments('s1', after: 'p9');
      expect(seen.single.url.path, '/cash-shifts/s1/payments');
      expect(seen.single.url.queryParameters, {'limit': '50', 'after': 'p9'});
      await expectLater(
        HttpCashShiftApi(client(404, {'message': 'x'}, [])).payments('s1'),
        throwsA(
          isA<ApiException>().having(
            (e) => e.message,
            'message',
            contains('cập nhật máy chủ'),
          ),
        ),
      );
    });

    test('ghi chú chỉ gửi khi có', () async {
      final seen = <http.Request>[];
      final api = HttpCashShiftApi(client(201, _slipJson('s1', 1, 0), seen));
      final slip = await api.close(
        requestId: 'r1',
        openingCashVnd: 0,
        countedCashVnd: 0,
        seen: CurrentCashShift.fromJson(_currentJson()),
        note: 'Thối nhầm',
      );
      expect((jsonDecode(seen.single.body) as Map)['note'], 'Thối nhầm');
      // Máy chủ cũ không trả trường ghi chú.
      expect(slip.note, isNull);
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

  group('bố cục, chữ 1,5', () {
    const long =
        'Thối nhầm cho khách ca tối, đã báo quản lý, chờ đối chiếu lại với sổ. ';
    // Đủ 200 ký tự, có đoạn liền không dấu cách.
    final note = '${'x' * 60} ${long * 3}'.substring(0, 200);

    for (final (size, keyboard) in const [
      (Size(360, 780), 300.0),
      (Size(780, 360), 200.0),
      (Size(1280, 800), 0.0),
    ]) {
      testWidgets(
        '${size.width.toInt()}x${size.height.toInt()}: kết ca, khoản chi, phiếu',
        (tester) async {
          tester.platformDispatcher.textScaleFactorTestValue = 1.5;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          final api =
              _Fake(
                  _currentJson(
                    cashIn: 999999999,
                    expenses: [_expenseJson('e1', 999999999, note)],
                  ),
                )
                ..pages = (_) => [
                  ClosedCashShift.fromJson({
                    ..._slipJson('s1', 1, -999999999),
                    'note': note,
                  }),
                ];
          api.paymentPages = (_) => [
            for (var i = 0; i < 3; i++)
              CashShiftPayment.fromJson({
                'id': 'p$i',
                'bookingCode': 'ABCD2345',
                'kind': 'booking',
                'amountVnd': i.isEven ? 999999999 : -999999999,
                'createdAt': '2026-12-25T03:00:00.000Z',
              }),
          ];
          await _pump(tester, CashShiftScreen(api: api), size: size);
          expect(tester.takeException(), isNull);

          Future<void> tap(String key) async {
            await tester.ensureVisible(_key(key));
            await tester.pumpAndSettle();
            await tester.tap(_key(key));
            await tester.pumpAndSettle();
          }

          Future<void> keys(bool open) async {
            tester.view.viewInsets = FakeViewPadding(
              bottom: open ? keyboard : 0,
            );
            await tester.pumpAndSettle();
          }

          await tap('addExpense');
          await keys(true);
          await tester.enterText(_key('expenseReason'), note);
          await tap('saveExpense'); // Thiếu số tiền: hiện lỗi.
          await tester.ensureVisible(_key('expenseFormError'));
          expect(tester.takeException(), isNull);
          await tester.tap(find.text('Huỷ'));
          await tester.pumpAndSettle();
          await keys(false);

          await keys(true);
          for (final (key, value) in [
            ('openingCash', '999999999'),
            ('countedCash', '1'),
            ('closeNote', note),
          ]) {
            await tester.ensureVisible(_key(key));
            await tester.enterText(_key(key), value);
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
          }
          await keys(false);
          await tap('closeShift');
          expect(tester.takeException(), isNull);
          expect(_key('confirm').hitTestable(), findsOneWidget);
          await tap('confirm');
          expect(find.text('Đã kết ca'), findsOneWidget);
          await tester.ensureVisible(_key('slipNote'));
          expect(find.text('Đóng').hitTestable(), findsOneWidget);
          expect(tester.takeException(), isNull);

          await tester.tap(find.text('Đóng'));
          await tester.pumpAndSettle();
          await tester.pumpWidget(const SizedBox());
          await _pump(tester, CashShiftsScreen(api: api), size: size);
          expect(tester.takeException(), isNull);
          await tap('slip-s1');
          await tester.ensureVisible(_key('cashPayment-p2'));
          await tester.pumpAndSettle();
          expect(find.text('Đóng').hitTestable(), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    }
  });
}
