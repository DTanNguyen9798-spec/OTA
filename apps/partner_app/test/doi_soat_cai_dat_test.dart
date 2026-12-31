import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:partner_app/data/channel_closing_api.dart';
import 'package:partner_app/data/settlements_api.dart';
import 'package:partner_app/ui/hotel_settings_screen.dart';
import 'package:partner_app/ui/settlement_screen.dart';

import 'hotel_settings_test.dart' show FakeSettingsApi;

Finder _key(String k) => find.byKey(ValueKey(k));

String _text(WidgetTester tester, String key) =>
    tester.widget<Text>(_key(key)).data!;

G2jLine _line(
  String id, {
  bool counted = true,
  String? external,
  int? net = 415000,
  String? state,
}) => G2jLine(
  bookingId: id,
  bookingCode: 'MA-$id',
  externalCode: external,
  bookingStatus: 'confirmed',
  nonRefundable: false,
  state: state ?? (counted ? 'counted' : 'open'),
  settleOn: '2026-12-20',
  commissionBaseVnd: 500000,
  hotelCollectedVnd: 0,
  extraCollectedVnd: 20000,
  commissionVnd: counted ? 75000 : null,
  serviceFeeVnd: counted ? 10000 : null,
  channelNetVnd: counted ? net : null,
  debtVnd: counted ? 500000 : null,
  bankingUnconfirmed: 0,
  inTotals: counted,
);

G2jReport _report({List<G2jLine>? lines, int net = 415000, int bookings = 2}) =>
    G2jReport(
      period: const G2jPeriod(
        month: '2026-12',
        half: 2,
        from: '2026-12-16',
        to: '2026-12-31',
      ),
      termsCycle: 'semi_monthly',
      totals: G2jTotals(
        bookings: bookings,
        commissionBaseVnd: 1000000,
        debtVnd: 1000000,
        commissionVnd: 150000,
        serviceFeeVnd: 20000,
        channelNetVnd: net,
      ),
      pending: const G2jPending(
        needsReview: 0,
        open: 1,
        notCounted: 0,
        extraNotCommissionedVnd: 40000,
        bookingsWithUnconfirmedBanking: 0,
      ),
      lines:
          lines ??
          [
            _line('a', external: 'G2J 777'),
            _line('b', net: -5000),
            _line('c', counted: false),
          ],
      notes: const [],
    );

class _Settlements implements SettlementsApi {
  _Settlements(this.report);

  final G2jReport report;

  @override
  Future<G2jReport> g2j({required String month, required int half}) async =>
      report;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Closing implements ChannelClosingApi {
  @override
  Future<List<ChannelThreshold>> thresholds() async => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _pump(
  WidgetTester tester,
  Widget home, {
  Size size = const Size(800, 2400),
  double textScale = 1,
  bool reduceMotion = false,
}) async {
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(textScale),
          disableAnimations: reduceMotion,
        ),
        child: child!,
      ),
      home: home,
    ),
  );
  await tester.pumpAndSettle();
}

Widget _settlement([G2jReport? report]) => SettlementScreen(
  api: _Settlements(report ?? _report()),
  now: DateTime.utc(2026, 12, 17),
);

void main() {
  group('đối soát', () {
    testWidgets('không còn chữ tắt, ghi rõ ai trả ai, số không dấu', (
      tester,
    ) async {
      await _pump(tester, _settlement());
      for (final short in ['DEBT', 'HH', 'KS ']) {
        expect(find.textContaining(short), findsNothing);
      }
      expect(find.text('G2J trả khách sạn'), findsNWidgets(2)); // tổng, đơn a
      expect(_text(tester, 'totalNet'), '415.000 đ');
      expect(find.text('Khách sạn trả G2J'), findsOneWidget); // đơn b
      expect(_text(tester, 'net-b'), '5.000 đ');
      final net = tester.widget<Text>(_key('net-b'));
      expect(net.textAlign, TextAlign.end);
      expect(net.style?.fontFeatures, [const FontFeature.tabularFigures()]);
    });

    testWidgets('tổng âm là khách sạn trả G2J', (tester) async {
      await _pump(tester, _settlement(_report(net: -300000, lines: [])));
      expect(find.text('Khách sạn trả G2J'), findsOneWidget);
      expect(find.text('G2J trả khách sạn'), findsNothing);
      expect(_text(tester, 'totalNet'), '300.000 đ');
    });

    testWidgets('đơn huỷ đúng hạn không làm nhãn thành chưa tính được', (
      tester,
    ) async {
      await _pump(
        tester,
        SettlementScreen(
          api: _Settlements(
            _report(
              net: 0,
              bookings: 0,
              lines: [
                _line('d', counted: false, net: null, state: 'not_counted'),
              ],
            ),
          ),
          now: DateTime.utc(2026, 12, 28),
        ),
      );
      expect(find.text('Chưa tính được ai trả ai'), findsNothing);
      expect(find.text('Không bên nào phải trả'), findsWidgets);
    });

    testWidgets('mọi đơn chưa tính được: không nói là hết nợ', (tester) async {
      await _pump(
        tester,
        SettlementScreen(
          api: _Settlements(
            _report(net: 0, bookings: 0, lines: [_line('c', counted: false)]),
          ),
          now: DateTime.utc(2026, 12, 28),
        ),
      );
      expect(find.text('Không bên nào phải trả'), findsNothing);
      expect(find.text('Chưa tính được ai trả ai'), findsWidgets);
    });

    test('nhãn chiều trả tiền theo dấu', () {
      expect(settlementNetLabel(1), 'G2J trả khách sạn');
      expect(settlementNetLabel(-1), 'Khách sạn trả G2J');
      expect(settlementNetLabel(0), 'Không bên nào phải trả');
      expect(settlementNetLabel(null), contains('Chưa tính'));
    });

    testWidgets('lọc và tìm mã chỉ đổi danh sách, tổng giữ nguyên', (
      tester,
    ) async {
      await _pump(tester, _settlement());
      void expectTotals() {
        expect(_text(tester, 'totalNet'), '415.000 đ');
        expect(find.text('1.000.000 đ'), findsNWidgets(2));
        expect(_text(tester, 'totalsScope'), contains('không đổi khi lọc'));
      }

      Finder chip(String key, String label) =>
          find.descendant(of: _key(key), matching: find.text(label));
      expect(chip('filterCounted', 'Đã vào tổng (2)'), findsOneWidget);
      expect(chip('filterPending', 'Chưa tính (1)'), findsOneWidget);

      await tester.tap(_key('filterPending'));
      await tester.pumpAndSettle();
      expect(_key('line-a'), findsNothing);
      expect(_key('line-c'), findsOneWidget);
      expectTotals();

      await tester.tap(_key('filterCounted'));
      await tester.pumpAndSettle();
      expect(_key('line-a'), findsOneWidget);
      expect(_key('line-c'), findsNothing);
      expectTotals();

      await tester.tap(_key('filterCounted'));
      await tester.pumpAndSettle();
      expect(_key('line-c'), findsOneWidget);

      // Tìm theo mã của G2J, không phân biệt hoa thường và khoảng trắng.
      await tester.enterText(_key('searchCode'), 'g2j777 ');
      await tester.pumpAndSettle();
      expect(_key('line-a'), findsOneWidget);
      expect(_key('line-b'), findsNothing);
      expect(_key('line-c'), findsNothing);
      expect(_text(tester, 'countedHeader'), 'Đã vào tổng (2) · tìm thấy 1');
      expectTotals();

      await tester.tap(_key('clearSearch'));
      await tester.pumpAndSettle();
      expect(_key('line-b'), findsOneWidget);
    });

    testWidgets('sao chép cả kỳ dù đang lọc', (tester) async {
      String? copied;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await _pump(tester, _settlement());
      await tester.tap(_key('filterPending'));
      await tester.enterText(_key('searchCode'), 'khong-co');
      await tester.pumpAndSettle();
      await tester.tap(_key('copyTable'));
      await tester.pumpAndSettle();
      expect(copied, settlementTsv(_report()));
      expect(find.textContaining('cả 3 đơn của kỳ'), findsOneWidget);
    });

    testWidgets('máy không cho sao chép thì báo, không vỡ', (tester) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          throw PlatformException(code: 'copy_fail');
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await _pump(tester, _settlement());
      await tester.tap(_key('copyTable'));
      await tester.pumpAndSettle();
      expect(find.textContaining('không cho sao chép'), findsOneWidget);
    });

    testWidgets('kỳ không có đơn thì không sao chép được', (tester) async {
      await _pump(tester, _settlement(_report(lines: [])));
      expect(
        tester.widget<ButtonStyleButton>(_key('copyTable')).enabled,
        isFalse,
      );
    });

    test('bảng TSV: đủ hai nhóm, lý do, số thuần', () {
      final rows = [
        for (final r in settlementTsv(_report()).split('\n')) r.split('\t'),
      ];
      expect(rows, hasLength(4));
      expect(rows.map((r) => r.length).toSet(), {14});
      expect(rows[0].take(3), ['Nhóm', 'Lý do chưa tính', 'Mã đơn']);
      expect(rows[1], [
        'Đã vào tổng', '', 'MA-a', 'G2J 777', '2026-12-20', '', //
        '500000', '0', '500000', '75000', '10000', '415000', '20000', '0',
      ]);
      // Số âm vẫn là số, không bị thêm dấu nháy.
      expect(rows[2][11], '-5000');
      expect(rows[3][0], 'Chưa tính');
      expect(rows[3][1], contains('Chưa trả phòng'));
      // Cột của tổng để trống ở đơn chưa tính.
      expect([6, 8, 9, 10, 11].map((i) => rows[3][i]).toSet(), {''});
    });

    test('mã đơn số: giữ số 0 đầu và số dài, không để bảng tính đổi', () {
      final tsv = settlementTsv(
        _report(
          lines: [
            _line('e', external: '000123'),
            _line('f', external: '1234567890123456789'),
          ],
        ),
      );
      final rows = tsv.split('\n');
      expect(rows[1].split('\t')[3], '="000123"');
      expect(rows[2].split('\t')[3], '="1234567890123456789"');
      // Mã số thường không đổi.
      final plain = settlementTsv(
        _report(lines: [_line('g', external: '12345')]),
      );
      expect(plain.split('\n')[1].split('\t')[3], '12345');
    });

    test('bảng TSV: chặn công thức, bỏ tab và xuống dòng', () {
      for (final bad in ['=1+1', '+84', '-2', '@SUM(A1)', '\t=1', ' \n=1']) {
        final tsv = settlementTsv(
          _report(lines: [_line('a', external: '$bad\tx\r\ny')]),
        );
        final rows = tsv.split('\n');
        expect(rows, hasLength(2), reason: bad);
        final cells = rows[1].split('\t');
        expect(cells, hasLength(14), reason: bad);
        expect(cells[3], "'${bad.trim()} x y");
      }
    });

    testWidgets('màn 320, chữ 1,3 không tràn', (tester) async {
      await _pump(
        tester,
        _settlement(),
        size: const Size(320, 640),
        textScale: 1.3,
      );
      for (var i = 0; i < 6; i++) {
        expect(tester.takeException(), isNull);
        await tester.drag(find.byType(ListView), const Offset(0, -300));
        await tester.pumpAndSettle();
      }
      expect(tester.takeException(), isNull);
    });
  });

  group('cài đặt', () {
    Widget settings({bool owner = true, void Function()? ring}) =>
        HotelSettingsScreen(
          api: FakeSettingsApi(),
          canManage: owner,
          canAssignArea: owner,
          canSetNonRefundable: owner,
          channelApi: _Closing(),
          ring: ring ?? () {},
        );

    const phone = Size(320, 640);

    Set<String> targets(WidgetTester tester) => {
      for (final e
          in find
              .descendant(
                of: _key('settingsIndex'),
                matching: find.byWidgetPredicate(
                  (w) =>
                      w.key is ValueKey<String> &&
                      (w.key! as ValueKey<String>).value.startsWith('goto-'),
                ),
              )
              .evaluate())
        (e.widget.key! as ValueKey<String>).value.substring(5),
    };

    testWidgets('mục lục chỉ có phần vai trò được xem', (tester) async {
      await _pump(tester, settings(owner: false), size: phone);
      expect(targets(tester), {
        'ready', 'rules', 'cleaning', 'privacy', 'thresholds', //
      });
      await tester.pumpWidget(const SizedBox());
      await _pump(tester, settings(), size: phone);
      expect(targets(tester), {
        'ready', 'rules', 'cleaning', 'contacts', 'alerts', 'ackStats', //
        'privacy', 'area', 'nonRefundable', 'thresholds',
      });
    });

    testWidgets('chạm chip thì cuộn tới phần đó, chip vẫn ở trên cùng', (
      tester,
    ) async {
      await _pump(tester, settings(), size: phone);
      final title = find.text('Khu vực');
      final indexTop = tester.getTopLeft(_key('settingsIndex')).dy;
      expect(title.hitTestable(), findsNothing);
      await tester.ensureVisible(_key('goto-area'));
      await tester.pumpAndSettle();
      await tester.tap(_key('goto-area'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final midway = tester.getTopLeft(title).dy;
      await tester.pump(const Duration(milliseconds: 160));
      final done = tester.getTopLeft(title).dy;
      expect(done, lessThan(midway));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(title).dy, done);
      expect(title.hitTestable(), findsOneWidget);
      expect(done, closeTo(tester.getTopLeft(_key('settingsContent')).dy, 1));
      expect(tester.getTopLeft(_key('settingsIndex')).dy, indexTop);
    });

    testWidgets('giảm chuyển động thì nhảy ngay', (tester) async {
      await _pump(tester, settings(), size: phone, reduceMotion: true);
      await tester.ensureVisible(_key('goto-cleaning'));
      await tester.pumpAndSettle();
      await tester.tap(_key('goto-cleaning'));
      await tester.pump();
      final title = find.text('Dọn phòng giữa hai khách');
      expect(
        tester.getTopLeft(title).dy,
        closeTo(tester.getTopLeft(_key('settingsContent')).dy, 1),
      );
    });

    testWidgets('màn rộng: mục lục đứng bên trái', (tester) async {
      await _pump(tester, settings(), size: const Size(1200, 700));
      expect(
        tester.getTopRight(_key('settingsIndex')).dx,
        lessThanOrEqualTo(tester.getTopLeft(_key('settingsContent')).dx),
      );
      await tester.tap(_key('goto-privacy'));
      await tester.pumpAndSettle();
      expect(
        find.text('Ẩn danh thông tin khách').hitTestable(),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('nghe thử chuông: mỗi lần bấm một hồi, không lặp', (
      tester,
    ) async {
      var rings = 0;
      await _pump(tester, settings(owner: false, ring: () => rings++));
      expect(rings, 0);
      expect(_key('alarmHelp'), findsNothing);
      await tester.tap(_key('testAlarm'));
      await tester.pump();
      expect(rings, 1);
      expect(_key('alarmHelp'), findsOneWidget);
      await tester.pump(const Duration(seconds: 10));
      // Rời màn: không còn tiếng nào được gọi thêm.
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 10));
      expect(rings, 1);
    });

    testWidgets('màn 320, chữ 1,3 không tràn', (tester) async {
      await _pump(tester, settings(), size: phone, textScale: 1.3);
      await tester.tap(_key('testAlarm'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final index = tester.getRect(_key('settingsIndex'));
      final chip = tester.getRect(_key('goto-ready'));
      expect(chip.top, greaterThanOrEqualTo(index.top));
      expect(chip.bottom, lessThanOrEqualTo(index.bottom));
    });
  });
}
