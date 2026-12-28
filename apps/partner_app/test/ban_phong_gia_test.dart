import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:partner_app/data/api_client.dart';
import 'package:partner_app/data/front_desk_store.dart';
import 'package:partner_app/data/room_rates_api.dart';
import 'package:partner_app/data/room_sales_api.dart';
import 'package:partner_app/data/room_sales_store.dart';
import 'package:partner_app/ui/discard_guard.dart';
import 'package:partner_app/ui/pop_block.dart';
import 'package:partner_app/ui/room_rates_screen.dart';
import 'package:partner_app/ui/room_sales_screen.dart';

import 'fake_api.dart';
import 'room_rates_test.dart' show FakeRoomRatesApi;
import 'room_sales_test.dart' show FakeSales;

/// DỮ LIỆU GIẢ. Khoá có giờ khoá như máy chủ thật.
class _TimedSales extends FakeSales {
  final lockedAt = <String, DateTime>{};
  int _tick = 0;

  /// Như máy chủ: hoàn tác chỉ khi giờ khoá vẫn là lần đã nhận.
  @override
  Future<void> undoRoomLock(String roomId, DateTime at) async {
    if (lockedAt[roomId] != at) {
      throw const ApiException(
        'Khoá đã đổi hoặc không phải khoá của bạn nên không hoàn tác được.',
        statusCode: 409,
      );
    }
    await super.undoRoomLock(roomId, at);
  }

  @override
  Future<List<RoomLock>> roomLocks() async => [
    for (final e in locked.entries)
      RoomLock(
        roomId: e.key,
        roomCode: e.value,
        lockedAt: lockedAt[e.key],
        lockedByName: lockedBy,
      ),
  ];

  String lockedBy = 'Hà';

  void stamp(String roomId) =>
      lockedAt[roomId] = DateTime.utc(2026, 12, 12, 15, _tick++);

  @override
  Future<RoomLockResult> lockRoom(String roomId) async {
    final had = locked.containsKey(roomId);
    final result = await super.lockRoom(roomId);
    if (!had) stamp(roomId);
    return RoomLockResult(created: result.created, lockedAt: lockedAt[roomId]);
  }
}

void main() {
  final now = DateTime.utc(2026, 12, 12, 15);
  Finder key(String k) => find.byKey(ValueKey(k));

  void view(WidgetTester tester, Size size, [double textScale = 1]) {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  }

  Future<void> tap(WidgetTester tester, Finder f) async {
    await tester.ensureVisible(f);
    await tester.pumpAndSettle();
    await tester.tap(f);
    await tester.pumpAndSettle();
  }

  Future<void> openSales(
    WidgetTester tester,
    FakeSales sales, {
    FakeApi? api,
    Size size = const Size(600, 1000),
    double textScale = 1,
  }) async {
    view(tester, size, textScale);
    final desk = FrontDeskStore(api ?? FakeApi(), clock: () => now);
    await desk.refresh();
    await tester.pumpWidget(
      MaterialApp(
        home: RoomSalesScreen(sales: RoomSalesStore(sales), desk: desk),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> openRates(
    WidgetTester tester,
    FakeRoomRatesApi api, {
    Size size = const Size(800, 1400),
    double textScale = 1,
  }) async {
    view(tester, size, textScale);
    await tester.pumpWidget(
      MaterialApp(home: RoomRatesScreen(api: api, canManage: true)),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('khoá rồi hoàn tác mở lại đúng phòng, một lần', (tester) async {
    final sales = _TimedSales();
    await openSales(tester, sales);
    await tap(tester, key('lock-r101'));
    await tester.tap(find.text('Hoàn tác'));
    await tester.tap(find.text('Hoàn tác'), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(sales.calls, ['lock r101', 'undo r101']);
    expect(find.text('101 · đang khoá'), findsNothing);
    expect(find.text('Đã hoàn tác: mở khoá phòng 101'), findsOneWidget);
  });

  testWidgets(
    'phòng đang khoá của người khác: bấm là mở khoá, không có hoàn tác',
    (tester) async {
      final sales = _TimedSales();
      sales.locked['r101'] = 'Nam';
      sales.stamp('r101');
      await openSales(tester, sales);
      await tap(tester, key('lock-r101'));
      expect(sales.calls, ['unlock r101']);
      expect(find.text('Hoàn tác'), findsNothing);
    },
  );

  testWidgets('mở khoá không có hoàn tác', (tester) async {
    final sales = _TimedSales()..locked['r101'] = '101';
    sales.stamp('r101');
    await openSales(tester, sales);
    await tap(tester, key('lock-r101'));
    expect(sales.calls, ['unlock r101']);
    expect(find.text('Hoàn tác'), findsNothing);
  });

  testWidgets('người khác đã khoá lại trong lúc đó thì không đè', (
    tester,
  ) async {
    final sales = _TimedSales();
    await openSales(tester, sales);
    await tap(tester, key('lock-r101'));
    // Máy chủ đổi giờ khoá: lệnh hoàn tác bị từ chối, không đè khoá mới.
    sales.stamp('r101');
    await tap(tester, find.text('Hoàn tác'));
    expect(sales.calls, ['lock r101']);
    expect(find.text('Chưa thực hiện được'), findsOneWidget);
    expect(find.textContaining('Khoá đã đổi'), findsOneWidget);
    expect(sales.locked, contains('r101'));
  });

  testWidgets('phòng đã bị người khác khoá trước thì không có hoàn tác', (
    tester,
  ) async {
    final sales = _TimedSales();
    await openSales(tester, sales);
    sales.locked['r101'] = '101';
    sales.stamp('r101');
    await tap(tester, key('lock-r101'));
    expect(find.text('Hoàn tác'), findsNothing);
  });

  testWidgets('thanh hoàn tác tự tắt', (tester) async {
    await openSales(tester, _TimedSales());
    await tap(tester, key('lock-r101'));
    await tester.pump(const Duration(seconds: 7));
    await tester.pumpAndSettle();
    expect(find.text('Hoàn tác'), findsNothing);
  });

  testWidgets('hiện số còn trống theo mốc; đọc lỗi thì không hiện', (
    tester,
  ) async {
    final api = FakeApi();
    await openSales(tester, FakeSales(), api: api);
    expect(find.text('Còn trống suốt mốc đang chọn: 2 phòng'), findsOneWidget);
    expect(api.availabilityAsked.last, (now, DateTime.utc(2026, 12, 13)));

    api.availabilityFailure = const ApiException('Mất mạng');
    await tap(tester, key('reloadSales'));
    expect(key('capFree-rt-std'), findsNothing);
  });

  testWidgets('giá chưa đặt ghi "Chưa đặt" ở cả bốn ô', (tester) async {
    await openRates(tester, FakeRoomRatesApi());
    expect(
      find.descendant(of: key('rate-t2'), matching: find.text('Chưa đặt')),
      findsNWidgets(4),
    );
    expect(find.text('2 giờ đầu'), findsOneWidget);
  });

  testWidgets('form giá: chưa sửa đóng ngay, đã sửa thì hỏi', (tester) async {
    await openRates(tester, FakeRoomRatesApi());
    await tap(tester, key('edit-t1'));
    await tap(tester, find.text('Huỷ'));
    expect(find.text('Bỏ thay đổi?'), findsNothing);
    expect(key('rateSubmit'), findsNothing);

    await tap(tester, key('edit-t1'));
    await tester.enterText(key('nightVnd'), '1');
    await tester.pump();
    final route = ModalRoute.of(tester.element(key('rateSubmit')))!;
    expect(route.popDisposition, RoutePopDisposition.doNotPop);
    expect(popBlockReason(route), unsavedBlockText);

    await tap(tester, find.text('Huỷ'));
    await tap(tester, find.text('Ở lại'));
    expect(key('rateSubmit'), findsOneWidget);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    await tap(tester, key('discardConfirm'));
    expect(key('rateSubmit'), findsNothing);
  });

  testWidgets('form giá riêng: tóm tắt theo đúng điều đang nhập', (
    tester,
  ) async {
    final api = FakeRoomRatesApi();
    await openRates(tester, api);
    await tap(tester, key('rules-t1'));
    await tap(tester, key('addRule'));
    String summary() => tester.widget<Text>(key('ruleSummary')).data!;
    expect(summary(), 'Còn phải: nhập tên; chọn ngày, thứ hoặc khung giờ.');

    await tester.enterText(key('ruleName'), 'Cuối tuần');
    await tap(tester, key('ruleDay7'));
    await tap(tester, key('ruleDay6'));
    expect(
      summary(),
      'Hạng Tiêu chuẩn, vào T7, CN: 2 giờ đầu 150.000 đ, '
      'mỗi giờ thêm 50.000 đ, qua đêm 350.000 đ, theo ngày 500.000 đ.',
    );
    await tester.enterText(key('nightVnd'), '');
    await tester.pump();
    expect(summary(), 'Còn phải: nhập giá qua đêm.');

    await tap(tester, find.text('Huỷ'));
    await tap(tester, key('discardConfirm'));
    expect(key('ruleSubmit'), findsNothing);
    expect(api.calls.contains('post'), isFalse);
  });

  testWidgets('form giá riêng chưa sửa thì đóng ngay', (tester) async {
    await openRates(tester, FakeRoomRatesApi());
    await tap(tester, key('rules-t1'));
    await tap(tester, key('addRule'));
    await tap(tester, find.text('Huỷ'));
    expect(find.text('Bỏ thay đổi?'), findsNothing);
    expect(key('ruleSubmit'), findsNothing);
  });

  testWidgets('màn 320, chữ 1,3: bán trên app không tràn', (tester) async {
    final sales = _TimedSales()..locked['r102'] = '102';
    await openSales(tester, sales, size: const Size(320, 640), textScale: 1.3);
    await tap(tester, key('lock-r101'));
    expect(find.text('Hoàn tác'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('màn 320, chữ 1,3: bảng giá và form không tràn', (tester) async {
    final api = FakeRoomRatesApi();
    api.rates = [
      const RoomTypeRate(
        roomTypeId: 't1',
        code: 'STD',
        name: 'Phòng tiêu chuẩn có bồn tắm',
        rate: RoomRate(
          hourFirstHours: 24,
          hourFirstVnd: 1000000000,
          hourExtraVnd: 1000000000,
          nightVnd: 1000000000,
          dayVnd: 1000000000,
        ),
      ),
      api.rates.last,
    ];
    await openRates(tester, api, size: const Size(320, 640), textScale: 1.3);
    expect(tester.takeException(), isNull);
    await tap(tester, key('rules-t1'));
    await tap(tester, key('addRule'));
    await tap(tester, key('ruleDay1'));
    await tester.ensureVisible(key('ruleName'));
    await tester.enterText(key('ruleName'), 'Tết');
    await tester.pumpAndSettle();
    await tester.ensureVisible(key('ruleSummary'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(key('ruleSummary')).data,
      startsWith('Hạng Phòng tiêu chuẩn có bồn tắm, vào T2:'),
    );
    expect(tester.takeException(), isNull);
    await tap(tester, find.text('Huỷ'));
    expect(find.text('Bỏ thay đổi?'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
