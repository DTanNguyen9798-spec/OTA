import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:partner_app/data/api_client.dart';
import 'package:partner_app/data/room_rates_api.dart';
import 'package:partner_app/ui/format.dart';
import 'package:partner_app/ui/room_rates_screen.dart';

import 'fake_api.dart' show blocksPop;

const _rate = RoomRate(
  hourFirstHours: 2,
  hourFirstVnd: 150000,
  hourExtraVnd: 50000,
  nightVnd: 350000,
  dayVnd: 500000,
);

/// `_rate` theo dạng query của lệnh xoá.
final _seenRate = [
  _rate.hourFirstHours,
  _rate.hourFirstVnd,
  _rate.hourExtraVnd,
  _rate.nightVnd,
  _rate.dayVnd,
].join(',');

RateRule _saved(String id, RateRuleInput r) => RateRule(
  id: id,
  updatedAt: '2026-12-24T00:00:00.000Z',
  roomTypeId: r.roomTypeId,
  name: r.name,
  dateFrom: r.dateFrom,
  dateTo: r.dateTo,
  weekdays: r.weekdays,
  timeFrom: r.timeFrom,
  timeTo: r.timeTo,
  rate: r.rate,
);

class FakeRoomRatesApi implements RoomRatesApi {
  List<RoomTypeRate> rates = [
    const RoomTypeRate(
      roomTypeId: 't1',
      code: 'STD',
      name: 'Tiêu chuẩn',
      rate: _rate,
    ),
    const RoomTypeRate(roomTypeId: 't2', code: 'VIP', name: 'VIP', rate: null),
  ];
  Object? failUpdate;
  Object? failList;
  Completer<void>? listGate;

  /// Lỗi mạng nhưng máy chủ vẫn lưu: mô phỏng "chưa rõ kết quả".
  bool saveThenFail = false;
  final List<String> calls = [];
  RoomRate? sent;
  RoomRate? sentExpected;

  List<RateRule> rules = [];
  RateRuleInput? sentRule;
  String? sentUpdatedAt;
  Object? failRuleWrite;
  Object? failRename;

  @override
  Future<String> renameRoomType(String roomTypeId, String name) async {
    calls.add('rename $roomTypeId $name');
    if (failRename != null) throw failRename!;
    rates = [
      for (final r in rates)
        r.roomTypeId == roomTypeId
            ? RoomTypeRate(
                roomTypeId: r.roomTypeId,
                code: r.code,
                name: name,
                rate: r.rate,
              )
            : r,
    ];
    return name;
  }

  @override
  Future<List<RateRule>> rateRules() async {
    calls.add('rules');
    if (failList != null) throw failList!;
    return rules;
  }

  @override
  Future<void> createRateRule(RateRuleInput rule) async {
    calls.add('post');
    sentRule = rule;
    if (failRuleWrite != null) throw failRuleWrite!;
    rules = [...rules, _saved('new', rule)];
  }

  @override
  Future<void> updateRateRule(
    String id,
    RateRuleInput rule, {
    required String expectedUpdatedAt,
  }) async {
    calls.add('put rule $id');
    sentRule = rule;
    sentUpdatedAt = expectedUpdatedAt;
    if (failRuleWrite != null) throw failRuleWrite!;
    rules = [for (final r in rules) r.id == id ? _saved(id, rule) : r];
  }

  @override
  Future<void> deleteRateRule(String id) async {
    calls.add('delete rule $id');
    if (failRuleWrite != null) throw failRuleWrite!;
    rules = [
      for (final r in rules)
        if (r.id != id) r,
    ];
  }

  @override
  Future<List<RoomTypeRate>> roomRates() async {
    calls.add('list');
    final gate = listGate;
    if (gate != null) await gate.future;
    if (failList != null) throw failList!;
    return rates;
  }

  @override
  Future<RoomTypeRate> updateRoomRate(
    String roomTypeId,
    RoomRate rate, {
    required RoomRate? expected,
  }) async {
    calls.add('put $roomTypeId');
    sent = rate;
    sentExpected = expected;
    RoomTypeRate save() {
      final t = rates.firstWhere((t) => t.roomTypeId == roomTypeId);
      final next = RoomTypeRate(
        roomTypeId: t.roomTypeId,
        code: t.code,
        name: t.name,
        rate: rate,
      );
      rates = [for (final r in rates) r.roomTypeId == roomTypeId ? next : r];
      return next;
    }

    if (saveThenFail) {
      save();
      throw const ApiException('Không kết nối được máy chủ.');
    }
    if (failUpdate != null) throw failUpdate!;
    return save();
  }

  @override
  Future<RoomTypeRate> deleteRoomRate(
    String roomTypeId, {
    required RoomRate expected,
  }) async {
    sentExpected = expected;
    calls.add('delete $roomTypeId');
    if (failUpdate != null) throw failUpdate!;
    final t = rates.firstWhere((t) => t.roomTypeId == roomTypeId);
    final next = RoomTypeRate(
      roomTypeId: t.roomTypeId,
      code: t.code,
      name: t.name,
      rate: null,
    );
    rates = [for (final r in rates) r.roomTypeId == roomTypeId ? next : r];
    if (saveThenFail) {
      throw const ApiException('Không kết nối được máy chủ.');
    }
    return next;
  }
}

class _SlowDelete extends FakeRoomRatesApi {
  final gate = Completer<void>();

  @override
  Future<RoomTypeRate> deleteRoomRate(
    String roomTypeId, {
    required RoomRate expected,
  }) async {
    await gate.future;
    return super.deleteRoomRate(roomTypeId, expected: expected);
  }
}

void main() {
  Finder key(String k) => find.byKey(ValueKey(k));

  Future<FakeRoomRatesApi> open(
    WidgetTester tester, {
    required bool canManage,
    FakeRoomRatesApi? fake,
  }) async {
    final api = fake ?? FakeRoomRatesApi();
    tester.view
      ..physicalSize = const Size(800, 1400)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: RoomRatesScreen(api: api, canManage: canManage),
      ),
    );
    await tester.pumpAndSettle();
    return api;
  }

  Future<void> fill(WidgetTester tester, Map<String, String> values) async {
    for (final e in values.entries) {
      await tester.enterText(key(e.key), e.value);
    }
  }

  test('formatVnd', () {
    expect(formatVnd(0), '0 đ');
    expect(formatVnd(150000), '150.000 đ');
    expect(formatVnd(1000000000), '1.000.000.000 đ');
  });

  test('HTTP: GET danh sách, PUT đủ năm trường', () async {
    final seen = <String>[];
    Object? body;
    final client = ApiClient(
      Uri.parse('https://api.example/'),
      client: MockClient((request) async {
        seen.add('${request.method} ${request.url.path}');
        final Object result;
        if (request.method == 'GET') {
          result = [
            {
              'roomTypeId': 't1',
              'code': 'STD',
              'name': 'A',
              'rate': _rate.toJson(),
            },
            {'roomTypeId': 't2', 'code': 'VIP', 'name': 'B', 'rate': null},
          ];
        } else {
          body = jsonDecode(request.body);
          result = {
            'roomTypeId': 't2',
            'code': 'VIP',
            'name': 'B',
            'rate': body,
          };
        }
        return http.Response(
          jsonEncode(result),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }),
    );
    final api = HttpRoomRatesApi(client);
    final list = await api.roomRates();
    expect(list.first.rate!.nightVnd, 350000);
    expect(list.last.rate, isNull);
    final saved = await api.updateRoomRate('t2', _rate, expected: null);
    expect(saved.rate!.dayVnd, 500000);
    expect(seen, ['GET /hotel/room-rates', 'PUT /hotel/room-rates/t2']);
    expect(body, {..._rate.toJson(), 'expected': null});
    await api.updateRoomRate('t2', _rate, expected: _rate);
    expect(body, {..._rate.toJson(), 'expected': _rate.toJson()});
  });

  test('HTTP: DELETE giá của hạng, trả rate null', () async {
    final seen = <String>[];
    final client = ApiClient(
      Uri.parse('https://api.example/'),
      client: MockClient((request) async {
        seen.add('${request.method} ${request.url.path}');
        expect(request.url.queryParameters['expected'], _seenRate);
        return http.Response(
          jsonEncode({
            'roomTypeId': 't1',
            'code': 'STD',
            'name': 'A',
            'rate': null,
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }),
    );
    final deleted = await HttpRoomRatesApi(client)
        .deleteRoomRate('t1', expected: _rate);
    expect(deleted.rate, isNull);
    expect(seen, ['DELETE /hotel/room-rates/t1']);
  });

  testWidgets('xoá giá phải xác nhận; hạng chưa có giá thì không có nút xoá', (
    tester,
  ) async {
    final api = await open(tester, canManage: true);
    expect(key('delete-t2'), findsNothing);

    await tester.tap(key('delete-t1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Huỷ'));
    await tester.pumpAndSettle();
    expect(api.calls, ['list']);
    expect(find.textContaining('150.000 đ'), findsOneWidget);

    await tester.tap(key('delete-t1'));
    await tester.pumpAndSettle();
    await tester.tap(key('rateDeleteConfirm'));
    await tester.pumpAndSettle();
    expect(api.calls, ['list', 'delete t1']);
    expect(find.text('Đã xoá giá Tiêu chuẩn'), findsOneWidget);
    expect(find.text('Chưa có giá'), findsNWidgets(2));
    expect(key('delete-t1'), findsNothing);
  });

  testWidgets('máy chủ từ chối xoá thì báo lỗi, giữ giá', (tester) async {
    final fake = FakeRoomRatesApi()
      ..failUpdate = const ApiException('Không có quyền.', statusCode: 403);
    await open(tester, canManage: true, fake: fake);
    await tester.tap(key('delete-t1'));
    await tester.pumpAndSettle();
    await tester.tap(key('rateDeleteConfirm'));
    await tester.pumpAndSettle();
    expect(find.text('Chưa xoá được'), findsOneWidget);
    expect(find.text('Không có quyền.'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Đã hiểu'));
    await tester.pumpAndSettle();
    expect(fake.calls, ['list', 'delete t1']);
    expect(find.textContaining('150.000 đ'), findsOneWidget);
  });

  testWidgets('xoá chưa rõ kết quả thì tải lại để thấy giá thật', (
    tester,
  ) async {
    final fake = FakeRoomRatesApi()..saveThenFail = true;
    await open(tester, canManage: true, fake: fake);
    await tester.tap(key('delete-t1'));
    await tester.pumpAndSettle();
    await tester.tap(key('rateDeleteConfirm'));
    await tester.pumpAndSettle();
    expect(find.text('Chưa biết đã xoá hay chưa'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Đã hiểu'));
    await tester.pumpAndSettle();
    expect(fake.calls, ['list', 'delete t1', 'list']);
    expect(find.text('Chưa có giá'), findsNWidgets(2));
  });

  testWidgets('lễ tân chỉ xem giá, không có nút sửa', (tester) async {
    await open(tester, canManage: false);
    expect(find.textContaining('150.000 đ'), findsOneWidget);
    expect(find.text('Chưa có giá'), findsOneWidget);
    expect(find.text('Chỉ chủ hoặc quản lý sửa được.'), findsOneWidget);
    expect(key('edit-t1'), findsNothing);
    expect(key('delete-t1'), findsNothing);
  });

  testWidgets('quản lý đặt giá cho hạng chưa có giá', (tester) async {
    final api = await open(tester, canManage: true);
    await tester.tap(key('edit-t2'));
    await tester.pumpAndSettle();
    await fill(tester, {
      'hourFirstHours': '3',
      'hourFirstVnd': '200000',
      'hourExtraVnd': '60000',
      'nightVnd': '400000',
      'dayVnd': '600000',
    });
    await tester.tap(key('rateSubmit'));
    await tester.pumpAndSettle();
    expect(api.calls, contains('put t2'));
    expect(api.sent!.hourFirstHours, 3);
    expect(find.text('Đã lưu giá VIP'), findsOneWidget);
    expect(find.text('Chưa có giá'), findsNothing);
    expect(find.textContaining('400.000 đ'), findsOneWidget);
  });

  testWidgets('giá trị ngoài giới hạn backend thì không gửi', (tester) async {
    final api = await open(tester, canManage: true);
    await tester.tap(key('edit-t1'));
    await tester.pumpAndSettle();
    await fill(tester, {'hourFirstHours': '25', 'dayVnd': '1000000001'});
    await tester.enterText(key('nightVnd'), '');
    await tester.tap(key('rateSubmit'));
    await tester.pumpAndSettle();
    expect(find.text('Từ 1 đến 24'), findsOneWidget);
    expect(find.textContaining('Từ 0 đ đến 1.000.000.000 đ'), findsNWidgets(2));
    expect(api.calls.where((c) => c.startsWith('put')), isEmpty);

    // Biên đúng thì gửi được.
    await fill(tester, {
      'hourFirstHours': '24',
      'dayVnd': '1000000000',
      'nightVnd': '0',
    });
    await tester.tap(key('rateSubmit'));
    await tester.pumpAndSettle();
    expect(api.calls, contains('put t1'));
    expect(api.sent!.dayVnd, 1000000000);
  });

  testWidgets('máy chủ từ chối thì báo lỗi, không tải lại', (tester) async {
    final fake = FakeRoomRatesApi()
      ..failUpdate = const ApiException('Không có quyền.', statusCode: 403);
    await open(tester, canManage: true, fake: fake);
    await tester.tap(key('edit-t1'));
    await tester.pumpAndSettle();
    await tester.tap(key('rateSubmit'));
    await tester.pumpAndSettle();
    expect(find.text('Không có quyền.'), findsOneWidget);
    expect(find.text('Chưa lưu được'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Đã hiểu'));
    await tester.pumpAndSettle();
    expect(fake.calls.where((c) => c == 'list').length, 1);
    expect(find.byType(LinearProgressIndicator), findsNothing);
  });

  testWidgets('giá đã bị người khác đổi thì báo và tải lại, không đè', (
    tester,
  ) async {
    final fake = FakeRoomRatesApi()
      ..failUpdate = const ApiException(
        'Giá hạng phòng vừa được sửa từ nơi khác.',
        statusCode: 409,
        errorCode: 'price_changed',
      );
    await open(tester, canManage: true, fake: fake);
    await tester.tap(key('edit-t1'));
    await tester.pumpAndSettle();
    await tester.tap(key('rateSubmit'));
    await tester.pumpAndSettle();
    expect(fake.sentExpected, same(_rate));
    expect(find.text('Chưa lưu được'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Đã hiểu'));
    await tester.pumpAndSettle();
    expect(fake.calls.where((c) => c == 'list').length, 2);
    expect(key('staleRates'), findsNothing);
  });

  testWidgets('lỗi mạng (chưa rõ kết quả) thì tải lại để thấy giá thật', (
    tester,
  ) async {
    final fake = FakeRoomRatesApi()..saveThenFail = true;
    await open(tester, canManage: true, fake: fake);
    await tester.tap(key('edit-t1'));
    await tester.pumpAndSettle();
    await tester.enterText(key('nightVnd'), '370000');
    await tester.tap(key('rateSubmit'));
    await tester.pumpAndSettle();
    expect(find.text('Chưa biết đã lưu hay chưa'), findsOneWidget);
    expect(find.text('Chưa thực hiện được'), findsNothing);
    expect(find.textContaining('Không kết nối được máy chủ.'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Đã hiểu'));
    await tester.pumpAndSettle();
    expect(fake.calls.where((c) => c == 'list').length, 2);
    expect(find.textContaining('370.000 đ'), findsOneWidget);
  });

  testWidgets('máy chủ trả dữ liệu hỏng sau khi lưu thì tải lại', (
    tester,
  ) async {
    final fake = FakeRoomRatesApi()
      ..failUpdate = const ApiException(
        'Máy chủ trả dữ liệu không đọc được.',
        statusCode: 200,
        errorCode: ApiException.invalidResponseCode,
      );
    await open(tester, canManage: true, fake: fake);
    await tester.tap(key('edit-t1'));
    await tester.pumpAndSettle();
    await tester.tap(key('rateSubmit'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Đã hiểu'));
    await tester.pumpAndSettle();
    expect(fake.calls.where((c) => c == 'list').length, 2);
  });

  IconButton editButton(WidgetTester tester, String id) =>
      tester.widget<IconButton>(key('edit-$id'));

  testWidgets(
    'tải lại lỗi khi đã có danh sách thì báo giá có thể cũ, khoá sửa',
    (tester) async {
      final fake = await open(tester, canManage: true);
      fake.failList = const ApiException('Không kết nối được máy chủ.');
      await tester.tap(key('reloadRates'));
      await tester.pumpAndSettle();
      expect(key('staleRates'), findsOneWidget);
      expect(find.text('Không kết nối được máy chủ.'), findsOneWidget);
      expect(editButton(tester, 't1').onPressed, isNull);

      fake.failList = null;
      await tester.tap(
        find.descendant(of: key('staleRates'), matching: find.text('Thử lại')),
      );
      await tester.pumpAndSettle();
      expect(key('staleRates'), findsNothing);
      expect(editButton(tester, 't1').onPressed, isNotNull);
    },
  );

  testWidgets(
    'lưu chưa rõ kết quả rồi tải lại cũng lỗi thì vẫn báo giá có thể cũ',
    (tester) async {
      final fake = FakeRoomRatesApi()
        ..failUpdate = const ApiException('Không kết nối được máy chủ.');
      await open(tester, canManage: true, fake: fake);
      fake.failList = const ApiException('Không kết nối được máy chủ.');
      await tester.tap(key('edit-t1'));
      await tester.pumpAndSettle();
      await tester.tap(key('rateSubmit'));
      await tester.pumpAndSettle();
      expect(find.text('Chưa biết đã lưu hay chưa'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Đã hiểu'));
      await tester.pumpAndSettle();
      expect(key('staleRates'), findsOneWidget);
      expect(editButton(tester, 't1').onPressed, isNull);
    },
  );

  testWidgets('đang tải lại thì khoá sửa và nút tải lại', (tester) async {
    final fake = await open(tester, canManage: true);
    final gate = fake.listGate = Completer<void>();
    await tester.tap(key('reloadRates'));
    await tester.pump();
    expect(editButton(tester, 't1').onPressed, isNull);
    expect(tester.widget<IconButton>(key('reloadRates')).onPressed, isNull);
    await tester.tap(key('edit-t1'));
    await tester.pump();
    expect(key('rateSubmit'), findsNothing);
    gate.complete();
    await tester.pumpAndSettle();
    expect(editButton(tester, 't1').onPressed, isNotNull);
  });

  testWidgets('tải danh sách sai kiểu thì báo lỗi, thử lại được', (
    tester,
  ) async {
    final api = _BrokenListApi();
    tester.view
      ..physicalSize = const Size(800, 1400)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(home: RoomRatesScreen(api: api, canManage: true)),
    );
    await tester.pumpAndSettle();
    expect(
      find.text('Dữ liệu từ máy chủ không đúng. Thử lại sau.'),
      findsOneWidget,
    );
    api.broken = false;
    await tester.tap(find.text('Thử lại'));
    await tester.pumpAndSettle();
    expect(find.text('Chưa có hạng phòng nào.'), findsOneWidget);
  });

  const overnight = RateRule(
    id: 'r1',
    updatedAt: '2026-12-01T10:00:00.000Z',
    roomTypeId: 't1',
    name: 'Tối cuối tuần',
    weekdays: [6, 7],
    timeFrom: '22:00',
    timeTo: '02:00',
    rate: _rate,
  );

  Future<FakeRoomRatesApi> openRules(
    WidgetTester tester, {
    bool canManage = true,
    String type = 't1',
    List<RateRule> rules = const [overnight],
  }) async {
    final api = await open(
      tester,
      canManage: canManage,
      fake: FakeRoomRatesApi()..rules = rules,
    );
    await tester.tap(key('rules-$type'));
    await tester.pumpAndSettle();
    return api;
  }

  Future<void> tapOn(WidgetTester tester, Finder f) async {
    await tester.ensureVisible(f);
    await tester.pumpAndSettle();
    await tester.tap(f);
    await tester.pumpAndSettle();
  }

  test('HTTP: đọc, thêm, sửa, xoá giá riêng', () async {
    final seen = <String>[];
    final bodies = <Object?>[];
    final json = {'id': 'r1', 'updatedAt': 'u1', ...overnight.toJson()};
    final client = ApiClient(
      Uri.parse('https://api.example/'),
      client: MockClient((request) async {
        seen.add('${request.method} ${request.url.path}');
        if (request.body.isNotEmpty) bodies.add(jsonDecode(request.body));
        if (request.method == 'DELETE') return http.Response('', 204);
        return http.Response(
          jsonEncode(request.method == 'GET' ? [json] : json),
          request.method == 'POST' ? 201 : 200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }),
    );
    final api = HttpRoomRatesApi(client);
    final rule = (await api.rateRules()).single;
    expect(rule.weekdays, [6, 7]);
    expect(rule.dateFrom, isNull);
    expect(rule.rate.nightVnd, 350000);
    await api.createRateRule(rule);
    await api.updateRateRule('r1', rule, expectedUpdatedAt: rule.updatedAt);
    await api.deleteRateRule('r1');
    expect(seen, [
      'GET /hotel/rate-rules',
      'POST /hotel/rate-rules',
      'PUT /hotel/rate-rules/r1',
      'DELETE /hotel/rate-rules/r1',
    ]);
    expect(bodies, [
      overnight.toJson(),
      {...overnight.toJson(), 'expectedUpdatedAt': 'u1'},
    ]);
    expect(overnight.toJson().containsKey('dateTo'), isTrue);
  });

  testWidgets('giá riêng: chỉ hiện của hạng đang xem, lễ tân chỉ xem', (
    tester,
  ) async {
    await openRules(tester, canManage: false);
    expect(find.text('Tối cuối tuần'), findsOneWidget);
    expect(
      find.textContaining('T7, CN · 22:00–02:00 (qua đêm)'),
      findsOneWidget,
    );
    expect(find.textContaining('Chỉ áp cho giá app Khách.'), findsOneWidget);
    expect(key('addRule'), findsNothing);
    expect(key('editRule-r1'), findsNothing);
    expect(key('deleteRule-r1'), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(key('rules-t2'));
    await tester.pumpAndSettle();
    expect(find.text('Chưa có giá riêng.'), findsOneWidget);
  });

  testWidgets('thêm giá riêng: điền sẵn giá thường, chặn thiếu điều kiện', (
    tester,
  ) async {
    final api = await openRules(tester, rules: const []);
    await tester.tap(key('addRule'));
    await tester.pumpAndSettle();
    expect(find.text('150000'), findsOneWidget);
    await tester.enterText(key('ruleName'), 'Tết');
    await tapOn(tester, key('ruleSubmit'));
    expect(find.text('Chọn ít nhất ngày, thứ hoặc khung giờ'), findsOneWidget);

    await tapOn(tester, key('ruleDateFrom'));
    await tapOn(tester, find.text('OK'));
    await tapOn(tester, key('ruleSubmit'));
    expect(find.text('Chọn đủ ngày từ và đến'), findsOneWidget);
    await tapOn(tester, key('ruleDateTo'));
    await tapOn(tester, find.text('OK'));

    await tapOn(tester, key('ruleTimeFrom'));
    await tapOn(tester, find.text('OK'));
    await tapOn(tester, key('ruleSubmit'));
    expect(find.text('Chọn đủ giờ từ và đến'), findsOneWidget);
    await tapOn(tester, key('ruleTimeTo'));
    await tapOn(tester, find.text('OK'));

    await tapOn(tester, key('ruleDay7'));
    await tapOn(tester, key('ruleDay1'));
    expect(api.calls.contains('post'), isFalse);
    await tapOn(tester, key('ruleSubmit'));
    final sent = api.sentRule!;
    expect(sent.name, 'Tết');
    expect(sent.roomTypeId, 't1');
    expect(sent.dateFrom, matches(r'^\d{4}-\d{2}-\d{2}$'));
    expect(sent.dateTo, sent.dateFrom);
    expect(sent.weekdays, [1, 7]);
    expect((sent.timeFrom, sent.timeTo), ('18:00', '22:00'));
    expect(sent.rate.dayVnd, 500000);
    expect(api.calls.last, 'rules');
    expect(find.text('Đã lưu giá riêng Tết'), findsOneWidget);
    expect(key('rule-new'), findsOneWidget);
  });

  testWidgets('sửa giá riêng qua đêm gửi kèm bản đang thấy', (tester) async {
    final api = await openRules(tester);
    await tester.tap(key('editRule-r1'));
    await tester.pumpAndSettle();
    await tester.enterText(key('nightVnd'), '400000');
    await tapOn(tester, key('ruleSubmit'));
    expect(api.sentUpdatedAt, overnight.updatedAt);
    expect((api.sentRule!.timeFrom, api.sentRule!.timeTo), ('22:00', '02:00'));
    expect(api.sentRule!.dateFrom, isNull);
    expect(find.textContaining('400.000 đ'), findsOneWidget);
  });

  testWidgets('giá riêng đã bị người khác sửa thì báo và tải lại', (
    tester,
  ) async {
    final api = await openRules(tester);
    api.failRuleWrite = const ApiException(
      'Giá riêng vừa được sửa từ nơi khác.',
      statusCode: 409,
      errorCode: rateRuleChanged,
    );
    await tester.tap(key('editRule-r1'));
    await tester.pumpAndSettle();
    await tapOn(tester, key('ruleSubmit'));
    expect(find.text('Giá riêng vừa được sửa từ nơi khác.'), findsOneWidget);
    await tapOn(tester, find.widgetWithText(FilledButton, 'Đã hiểu'));
    expect(api.calls, ['list', 'rules', 'put rule r1', 'rules']);
    expect(key('staleRules'), findsNothing);
  });

  testWidgets('xoá giá riêng phải xác nhận', (tester) async {
    final api = await openRules(tester);
    await tester.tap(key('deleteRule-r1'));
    await tester.pumpAndSettle();
    await tapOn(tester, find.text('Huỷ'));
    expect(api.calls, ['list', 'rules']);
    await tester.tap(key('deleteRule-r1'));
    await tester.pumpAndSettle();
    await tapOn(tester, key('ruleDeleteConfirm'));
    expect(api.calls, ['list', 'rules', 'delete rule r1', 'rules']);
    expect(find.text('Chưa có giá riêng.'), findsOneWidget);
  });

  testWidgets('đang lưu thì chặn đóng màn', (tester) async {
    final api = _SlowDelete();
    await open(tester, canManage: true, fake: api);
    await tester.tap(key('delete-t1'));
    await tester.pumpAndSettle();
    await tester.tap(key('rateDeleteConfirm'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(blocksPop(tester, RoomRatesScreen), isTrue);
    api.gate.complete();
    await tester.pumpAndSettle();
    expect(blocksPop(tester, RoomRatesScreen), isFalse);
  });

  testWidgets('đổi tên hạng: cắt khoảng trắng, chặn tên rỗng', (tester) async {
    final api = await open(tester, canManage: true);
    await tester.tap(key('rename-t1'));
    await tester.pumpAndSettle();
    await tester.enterText(key('typeName'), '   ');
    await tester.tap(key('renameSubmit'));
    await tester.pump();
    expect(find.text('Nhập tên hạng phòng'), findsOneWidget);
    await tester.enterText(key('typeName'), ' Đôi ');
    await tester.tap(key('renameSubmit'));
    await tester.pumpAndSettle();
    expect(api.calls, ['list', 'rename t1 Đôi']);
    expect(find.text('Đôi (STD)'), findsOneWidget);
    expect(find.text('Đã đổi tên hạng thành Đôi'), findsOneWidget);
  });

  testWidgets('đổi tên lỗi thì báo SnackBar, giữ tên cũ', (tester) async {
    final api = FakeRoomRatesApi()
      ..failRename = const ApiException('Không đủ quyền.', statusCode: 403);
    await open(tester, canManage: true, fake: api);
    await tester.tap(key('rename-t1'));
    await tester.pumpAndSettle();
    await tester.enterText(key('typeName'), 'Đôi');
    await tester.tap(key('renameSubmit'));
    await tester.pumpAndSettle();
    expect(find.text('Chưa đổi được tên. Không đủ quyền.'), findsOneWidget);
    expect(find.text('Tiêu chuẩn (STD)'), findsOneWidget);
  });

  testWidgets('lễ tân không có nút đổi tên', (tester) async {
    await open(tester, canManage: false);
    expect(key('rename-t1'), findsNothing);
  });

  test('HTTP: PATCH tên hạng', () async {
    Object? body;
    String? seen;
    final api = HttpRoomRatesApi(
      ApiClient(
        Uri.parse('https://api.example/'),
        client: MockClient((request) async {
          seen = '${request.method} ${request.url.path}';
          body = jsonDecode(request.body);
          return http.Response(
            jsonEncode({
              'id': 't1',
              'code': 'STD',
              'name': 'B',
              'sortOrder': 1,
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }),
      ),
    );
    expect(await api.renameRoomType('t1', 'B'), 'B');
    expect(seen, 'PATCH /hotel/room-types/t1');
    expect(body, {'name': 'B'});
  });
}

class _BrokenListApi implements RoomRatesApi {
  bool broken = true;

  @override
  Future<List<RateRule>> rateRules() async => const [];

  @override
  Future<String> renameRoomType(String roomTypeId, String name) =>
      throw UnimplementedError();

  @override
  Future<void> createRateRule(RateRuleInput rule) => throw UnimplementedError();

  @override
  Future<void> updateRateRule(
    String id,
    RateRuleInput rule, {
    required String expectedUpdatedAt,
  }) => throw UnimplementedError();

  @override
  Future<void> deleteRateRule(String id) => throw UnimplementedError();

  @override
  Future<List<RoomTypeRate>> roomRates() async {
    if (broken) {
      return [
        RoomTypeRate.fromJson({'roomTypeId': 1}),
      ];
    }
    return const [];
  }

  @override
  Future<RoomTypeRate> updateRoomRate(
    String roomTypeId,
    RoomRate rate, {
    required RoomRate? expected,
  }) => throw UnimplementedError();

  @override
  Future<RoomTypeRate> deleteRoomRate(
    String roomTypeId, {
    required RoomRate expected,
  }) => throw UnimplementedError();
}
