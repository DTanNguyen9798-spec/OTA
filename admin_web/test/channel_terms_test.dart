import 'package:admin_web/data/admin_api.dart';
import 'package:admin_web/data/api_client.dart';
import 'package:admin_web/ui/channel_terms_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fakes.dart';

const g2j = Channel(
  code: 'g2j',
  name: 'G2J',
  hasExternalCode: true,
  isActive: true,
  system: false,
);

ChannelTerms row(
  String effectiveFrom, {
  int? commissionBps,
  int? serviceFeeVnd,
  String? settlementCycle,
  int? freeCancelMinutes,
}) => ChannelTerms(
  channelCode: 'g2j',
  channelName: 'G2J',
  effectiveFrom: effectiveFrom,
  commissionBps: commissionBps,
  serviceFeeVnd: serviceFeeVnd,
  settlementCycle: settlementCycle,
  freeCancelMinutes: freeCancelMinutes,
  current: false,
);

/// Hôm nay của khách sạn mẫu là 2026-12-17 (mặc định của FakeAdminApi).
FakeAdminApi seeded() => FakeAdminApi()
  ..channelList.add(g2j)
  ..termsHotels['MAU'] = 'Khách sạn Mẫu'
  ..termRows['MAU'] = [
    row('2026-11-01', commissionBps: 1800),
    row(
      '2026-12-01',
      commissionBps: 1500,
      serviceFeeVnd: 10000,
      settlementCycle: 'monthly',
      freeCancelMinutes: 30,
    ),
    row('2026-12-20'),
  ];

Future<FakeAdminApi> pump(WidgetTester tester, FakeAdminApi api) async {
  tester.view.physicalSize = const Size(1200, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(home: ChannelTermsScreen(api: api)));
  await tester.pumpAndSettle();
  return api;
}

Future<void> openHotel(WidgetTester tester, String code) async {
  await tester.enterText(find.byKey(const ValueKey('hotelCode')), code);
  await tester.tap(find.byKey(const ValueKey('loadTerms')));
  await tester.pumpAndSettle();
}

Future<void> openAdd(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('addTerms')));
  await tester.pumpAndSettle();
}

Future<void> pick(WidgetTester tester, String field, String option) async {
  await tester.tap(find.byKey(ValueKey(field)));
  await tester.pumpAndSettle();
  await tester.tap(find.text(option).last);
  await tester.pumpAndSettle();
}

Future<void> type(WidgetTester tester, String field, String text) =>
    tester.enterText(find.byKey(ValueKey(field)), text);

Future<void> save(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('saveTerms')));
  await tester.pumpAndSettle();
}

Future<void> confirm(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('confirmAddTerms')));
  await tester.pumpAndSettle();
}

int creates(FakeAdminApi api) =>
    api.calls.where((c) => c.startsWith('create terms')).length;

/// Mất mạng từ lúc thêm: phản hồi ghi và lần tải lại đều lỗi.
class _OfflineAfterCreate extends FakeAdminApi {
  @override
  Future<ChannelTerms> createChannelTerms(
    String hotelCode, {
    required String channelCode,
    required String effectiveFrom,
    required int? commissionBps,
    required int? serviceFeeVnd,
    required String? settlementCycle,
    required int? freeCancelMinutes,
  }) async {
    const offline = ApiException('Không kết nối được máy chủ.');
    failNext = offline;
    try {
      return await super.createChannelTerms(
        hotelCode,
        channelCode: channelCode,
        effectiveFrom: effectiveFrom,
        commissionBps: commissionBps,
        serviceFeeVnd: serviceFeeVnd,
        settlementCycle: settlementCycle,
        freeCancelMinutes: freeCancelMinutes,
      );
    } finally {
      failNext = offline;
    }
  }
}

void main() {
  group('đọc ô nhập', () {
    test('hoa hồng: phần trăm → phần vạn, không qua số thực', () {
      expect(parseCommissionBps('16,2').value, 1620);
      expect(parseCommissionBps('16.25').value, 1625);
      expect(parseCommissionBps(' 0 ').value, 0);
      expect(parseCommissionBps('100').value, 10000);
      for (final bad in ['100,01', '16,255', '-1', 'abc', '1.000']) {
        expect(parseCommissionBps(bad).error, isNotNull, reason: bad);
      }
      final empty = parseCommissionBps('  ');
      expect((empty.value, empty.error), (null, null));
    });

    test('phí: số nguyên VND, dấu chấm ngăn nghìn', () {
      expect(parseServiceFeeVnd('15000').value, 15000);
      expect(parseServiceFeeVnd('15.000').value, 15000);
      expect(parseServiceFeeVnd('1.000.000.000').value, 1000000000);
      for (final bad in ['15.5', '15,000', '1000000001', '-5', '99999999999']) {
        expect(parseServiceFeeVnd(bad).error, isNotNull, reason: bad);
      }
      expect(parseServiceFeeVnd('').value, isNull);
      expect(parseServiceFeeVnd('').error, isNull);
    });

    test('phút huỷ: số nguyên không âm', () {
      expect(parseFreeCancelMinutes('0').value, 0);
      expect(parseFreeCancelMinutes('120').value, 120);
      for (final bad in ['1,5', '-1', '2147483648']) {
        expect(parseFreeCancelMinutes(bad).error, isNotNull, reason: bad);
      }
    });

    test('ngày: có thật, ngày mai qua cuối tháng, cuối năm', () {
      expect(parseIsoDate('2026-02-30'), isNull);
      expect(parseIsoDate('2026-2-3'), isNull);
      expect(nextIsoDate('2026-12-31'), '2027-01-01');
      expect(nextIsoDate('2028-02-28'), '2028-02-29');
    });

    test('hiển thị', () {
      expect(formatCommission(1620), '16,2%');
      expect(formatCommission(1605), '16,05%');
      expect(formatCommission(1500), '15%');
      expect(formatCommission(null), 'chưa biết');
      expect(formatVnd(1234567), '1.234.567 đ');
      expect(formatVnd(0), '0 đ');
      expect(formatFreeCancel(0), 'tới đúng giờ vào');
    });
  });

  testWidgets('mã khách sạn sai: chặn, không gọi máy chủ', (tester) async {
    final api = await pump(tester, seeded());
    await openHotel(tester, 'm');
    expect(find.textContaining('Mã khách sạn gồm'), findsOneWidget);
    expect(api.calls, isEmpty);
    final add = tester.widget<FloatingActionButton>(
      find.byKey(const ValueKey('addTerms')),
    );
    expect(add.onPressed, isNull);
  });

  testWidgets('xem: viết hoa mã, đánh dấu dòng đang áp dụng', (tester) async {
    final api = await pump(tester, seeded());
    await openHotel(tester, ' mau ');
    expect(api.calls, ['list terms MAU', 'list channels']);
    expect(find.text('Khách sạn Mẫu (MAU) · hôm nay 17/12/2026'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('current-g2j-2026-12-01')),
      findsOneWidget,
    );
    expect(find.text('Đang áp dụng'), findsOneWidget);
    expect(
      find.text(
        'Hoa hồng 15% · Phí dịch vụ 10.000 đ · Đối soát hàng tháng · '
        'Huỷ miễn phí trước giờ vào 30 phút',
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('terms-g2j-2026-12-20')),
        matching: find.text('Sắp áp dụng'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('terms-g2j-2026-11-01')),
        matching: find.text('Đã thay'),
      ),
      findsOneWidget,
    );
    // Trường null hiện "chưa biết", không hiện 0.
    expect(
      find.text(
        'Hoa hồng chưa biết · Phí dịch vụ chưa biết · Đối soát chưa biết · '
        'Huỷ miễn phí chưa biết',
      ),
      findsOneWidget,
    );
  });

  testWidgets('không có khách sạn: hiện lỗi máy chủ', (tester) async {
    await pump(tester, seeded());
    await openHotel(tester, 'KHAC');
    expect(find.text('Không tìm thấy khách sạn'), findsOneWidget);
    expect(find.byKey(const ValueKey('terms-g2j-2026-12-01')), findsNothing);
  });

  testWidgets(
    'thêm: mặc định ngày mai, ô trống gửi null; phải xác nhận; tải lại',
    (tester) async {
      final api = await pump(tester, seeded());
      await openHotel(tester, 'MAU');
      await openAdd(tester);
      final date = tester.widget<TextField>(
        find.byKey(const ValueKey('termsEffectiveFrom')),
      );
      expect(date.controller!.text, '2026-12-18');
      await pick(tester, 'termsChannel', 'G2J');
      await save(tester);
      expect(find.text('Thêm điều khoản này?'), findsOneWidget);
      expect(find.textContaining('Hoa hồng: chưa biết'), findsOneWidget);

      // "Xem lại": không gửi, hộp thoại nhập vẫn mở.
      await tester.tap(find.text('Xem lại'));
      await tester.pumpAndSettle();
      expect(creates(api), 0);
      expect(find.byKey(const ValueKey('saveTerms')), findsOneWidget);

      await save(tester);
      await confirm(tester);
      expect(api.calls.sublist(2), [
        'create terms MAU g2j 2026-12-18 null null null null',
        'list terms MAU',
        'list channels',
      ]);
      expect(find.byKey(const ValueKey('saveTerms')), findsNothing);
      expect(find.byKey(const ValueKey('terms-g2j-2026-12-18')), findsOneWidget);
    },
  );

  testWidgets('thêm có số: 16,2% → 1620, 15.000 đ, hàng tháng, 0 phút', (
    tester,
  ) async {
    final api = await pump(tester, seeded());
    await openHotel(tester, 'MAU');
    await openAdd(tester);
    await pick(tester, 'termsChannel', 'G2J');
    await type(tester, 'termsEffectiveFrom', '2027-01-01');
    await type(tester, 'termsCommission', '16,2');
    await type(tester, 'termsServiceFee', '15.000');
    await pick(tester, 'termsSettlement', 'Hàng tháng');
    await type(tester, 'termsFreeCancel', '0');
    await save(tester);
    expect(find.textContaining('Hoa hồng: 16,2%'), findsOneWidget);
    expect(find.textContaining('Phí dịch vụ: 15.000 đ'), findsOneWidget);
    expect(
      find.textContaining('Huỷ miễn phí: tới đúng giờ vào'),
      findsOneWidget,
    );
    await confirm(tester);
    expect(
      api.calls,
      contains('create terms MAU g2j 2027-01-01 1620 15000 monthly 0'),
    );
  });

  testWidgets('nhập sai: báo lỗi, không hỏi xác nhận, không gửi', (
    tester,
  ) async {
    final api = await pump(tester, seeded());
    await openHotel(tester, 'MAU');
    await openAdd(tester);
    await save(tester);
    expect(find.text('Chọn kênh.'), findsOneWidget);

    await pick(tester, 'termsChannel', 'G2J');
    for (final date in ['2026-12-17', '2026-12-01', '2026-02-30', 'mai']) {
      await type(tester, 'termsEffectiveFrom', date);
      await save(tester);
      expect(
        find.textContaining('Ngày hiệu lực dạng YYYY-MM-DD'),
        findsOneWidget,
        reason: date,
      );
    }
    await type(tester, 'termsEffectiveFrom', '2026-12-18');
    await type(tester, 'termsCommission', '120');
    await save(tester);
    expect(find.textContaining('Hoa hồng là phần trăm'), findsOneWidget);
    expect(find.text('Thêm điều khoản này?'), findsNothing);
    expect(creates(api), 0);
  });

  testWidgets('máy chủ từ chối (trùng ngày): báo trong hộp thoại, giữ hộp thoại', (
    tester,
  ) async {
    final api = seeded();
    api.termRows['MAU']!.add(row('2026-12-18'));
    await pump(tester, api);
    await openHotel(tester, 'MAU');
    await openAdd(tester);
    await pick(tester, 'termsChannel', 'G2J');
    await save(tester);
    await confirm(tester);
    expect(
      find.text('Kênh này đã có điều khoản từ ngày đó, hãy chọn ngày khác'),
      findsOneWidget,
    );
    final saveButton = tester.widget<FilledButton>(
      find.byKey(const ValueKey('saveTerms')),
    );
    expect(saveButton.onPressed, isNotNull);
  });

  for (final written in [false, true]) {
    testWidgets('mất mạng lúc thêm (máy chủ ${written ? 'đã' : 'chưa'} ghi): '
        'đóng hộp thoại, tải lại, không gửi lại', (tester) async {
      final api = await pump(tester, seeded());
      await openHotel(tester, 'MAU');
      await openAdd(tester);
      await pick(tester, 'termsChannel', 'G2J');
      await save(tester);
      api
        ..failNext = const ApiException('Không kết nối được máy chủ.')
        ..failAfterWrite = written;
      await confirm(tester);
      expect(find.byKey(const ValueKey('saveTerms')), findsNothing);
      expect(creates(api), 1);
      expect(api.calls.last, 'list channels');
      expect(find.textContaining('Không rõ dòng vừa thêm'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('terms-g2j-2026-12-18')),
        written ? findsOneWidget : findsNothing,
      );
    });
  }

  testWidgets('thêm ném lỗi khác ApiException: đóng hộp thoại, tải lại', (
    tester,
  ) async {
    final api = await pump(tester, seeded());
    await openHotel(tester, 'MAU');
    await openAdd(tester);
    await pick(tester, 'termsChannel', 'G2J');
    await save(tester);
    api.failNext = TypeError();
    await confirm(tester);
    expect(tester.takeException(), isA<TypeError>());
    expect(find.byKey(const ValueKey('saveTerms')), findsNothing);
    expect(creates(api), 1);
    expect(find.textContaining('Không rõ dòng vừa thêm'), findsOneWidget);
  });

  testWidgets('tải ném lỗi khác ApiException: báo lỗi, tải lại được', (
    tester,
  ) async {
    final api = seeded()..failNext = TypeError();
    await pump(tester, api);
    await openHotel(tester, 'MAU');
    expect(tester.takeException(), isA<TypeError>());
    expect(find.textContaining('Có lỗi không mong đợi.'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);

    await tester.tap(find.byKey(const ValueKey('loadTerms')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('termsScreenError')), findsNothing);
    expect(find.text('Đang áp dụng'), findsOneWidget);
  });

  testWidgets('mất mạng lúc thêm, tải lại cũng lỗi: không nói "đã tải lại"', (
    tester,
  ) async {
    final api = _OfflineAfterCreate()
      ..channelList.add(g2j)
      ..termsHotels['MAU'] = 'Khách sạn Mẫu';
    await pump(tester, api);
    await openHotel(tester, 'MAU');
    await openAdd(tester);
    await pick(tester, 'termsChannel', 'G2J');
    await save(tester);
    await confirm(tester);

    expect(find.textContaining('Không rõ dòng vừa thêm'), findsOneWidget);
    expect(find.textContaining('Đã tải lại danh sách'), findsNothing);
    expect(find.textContaining('Bấm Tải lại'), findsOneWidget);
  });
}
