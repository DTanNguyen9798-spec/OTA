import 'dart:async';
import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:partner_app/data/api_client.dart';
import 'package:partner_app/data/hotel_settings_api.dart';
import 'package:partner_app/data/session.dart';
import 'package:partner_app/ui/hotel_settings_screen.dart';

import 'fake_api.dart' show blocksPop;

class FakeSettingsApi implements HotelSettingsApi {
  BookingRules rules = const BookingRules(
    maxHours: 8,
    bookableDays: 3,
    dayLastStartHour: 27,
  );
  List<AlertContact> contacts = [
    const AlertContact(id: 'c1', label: 'Quầy', last3: '567'),
  ];
  int cleaning = 15;
  Object? failCleaning;
  GuestPrivacy privacy = const GuestPrivacy(
    anonymous: true,
    guestAppAnonymous: true,
  );
  Object? failPrivacy;
  Object? failPrivacyUpdate;
  int maxContacts = 2;
  bool encryptionAvailable = true;
  Object? failContacts;
  Object? failUpdate;
  ApiException? failAdd;
  Object? failRules;
  Object? failCleaningUpdate;

  /// Máy chủ đã lưu ẩn danh nhưng phản hồi hỏng.
  Object? failPrivacyUpdateAfterSave;
  int rulesLoads = 0;
  Completer<BookingRules>? rulesGate;
  Completer<void>? addGate;
  Completer<GuestPrivacy>? privacyGate;
  Completer<void>? removeGate;
  final List<String> calls = [];

  AlertSettings alerts = const AlertSettings(
    enabled: false,
    dailyLimit: null,
    defaultDailyLimit: 20,
    effectiveDailyLimit: 20,
    usedToday: 0,
    limitReached: false,
    providerConfigured: true,
  );
  Object? failAlerts;

  AlertSettings _alertsWith({
    bool? enabled,
    int? limit,
    bool setLimit = false,
  }) {
    final dailyLimit = setLimit ? limit : alerts.dailyLimit;
    final on = enabled ?? alerts.enabled;
    final effective = dailyLimit ?? alerts.defaultDailyLimit;
    return alerts = AlertSettings(
      enabled: on,
      dailyLimit: dailyLimit,
      defaultDailyLimit: alerts.defaultDailyLimit,
      effectiveDailyLimit: effective,
      usedToday: alerts.usedToday,
      limitReached: on && alerts.usedToday >= effective,
      providerConfigured: alerts.providerConfigured,
    );
  }

  @override
  Future<AlertSettings> alertSettings() async {
    if (failAlerts != null) throw failAlerts!;
    return alerts;
  }

  @override
  Future<AlertSettings> updateAlertEnabled({required bool enabled}) async {
    calls.add('alertsEnabled:$enabled');
    return _alertsWith(enabled: enabled);
  }

  @override
  Future<AlertSettings> updateAlertDailyLimit(int? dailyLimit) async {
    calls.add('dailyLimit:$dailyLimit');
    if (failDailyLimit != null) throw failDailyLimit!;
    return _alertsWith(limit: dailyLimit, setLimit: true);
  }

  Object? failDailyLimit;

  static const _zero = AckStatsDay(
    day: '',
    orders: 0,
    acknowledgedInTime: 0,
    acknowledgedLate: 0,
    notAcknowledged: 0,
    messages: 0,
  );
  AckStats stats = const AckStats(daily: [], totals: _zero);
  Object? failAckStats;
  int? ackStatsDays;

  @override
  Future<AckStats> ackStats({int days = 7}) async {
    calls.add('ackStats');
    ackStatsDays = days;
    if (failAckStats != null) throw failAckStats!;
    return stats;
  }

  @override
  Future<List<LateAckStaff>> lateAcks(String month) async {
    calls.add('lateAcks');
    return const [];
  }

  @override
  Future<BookingRules> bookingRules() async {
    rulesLoads++;
    if (failRules != null) throw failRules!;
    if (rulesGate != null) return rulesGate!.future;
    return rules;
  }

  @override
  Future<BookingRules> updateBookingRules({
    int? maxHours,
    int? bookableDays,
    int? dayLastStartHour,
  }) async {
    calls.add('update');
    if (failUpdate != null) throw failUpdate!;
    return rules = BookingRules(
      maxHours: maxHours ?? rules.maxHours,
      bookableDays: bookableDays ?? rules.bookableDays,
      dayLastStartHour: dayLastStartHour ?? rules.dayLastStartHour,
    );
  }

  @override
  Future<int> cleaningMinutes() async {
    calls.add('cleaning');
    if (failCleaning != null) throw failCleaning!;
    return cleaning;
  }

  @override
  Future<int> updateCleaningMinutes(int minutes) async {
    calls.add('updateCleaning');
    cleaning = minutes;
    if (failCleaningUpdate != null) throw failCleaningUpdate!;
    return minutes;
  }

  @override
  Future<GuestPrivacy> guestPrivacy() async {
    calls.add('privacy');
    if (failPrivacy != null) throw failPrivacy!;
    if (privacyGate != null) return privacyGate!.future;
    return privacy;
  }

  @override
  Future<GuestPrivacy> updateGuestPrivacy({required bool anonymous}) async {
    calls.add('updatePrivacy:$anonymous');
    if (failPrivacyUpdate != null) throw failPrivacyUpdate!;
    privacy = GuestPrivacy(
      anonymous: anonymous,
      guestAppAnonymous: privacy.guestAppAnonymous,
    );
    if (failPrivacyUpdateAfterSave != null) throw failPrivacyUpdateAfterSave!;
    return privacy;
  }

  @override
  Future<AlertContactList> alertContacts() async {
    calls.add('contacts');
    if (failContacts != null) throw failContacts!;
    return AlertContactList(
      contacts: contacts,
      maxContacts: maxContacts,
      encryptionAvailable: encryptionAvailable,
    );
  }

  @override
  Future<void> addAlertContact({
    required String label,
    required String phone,
  }) async {
    calls.add('add');
    if (addGate != null) await addGate!.future;
    if (failAdd != null) {
      // Giả lập: máy chủ đã lưu nhưng phản hồi không về.
      contacts = [
        ...contacts,
        const AlertContact(id: 'c9', label: 'Mới', last3: '321'),
      ];
      throw failAdd!;
    }
    contacts = [
      ...contacts,
      AlertContact(
        id: 'c${contacts.length + 1}',
        label: label,
        last3: phone.substring(phone.length - 3),
      ),
    ];
  }

  @override
  Future<void> removeAlertContact(String id) async {
    calls.add('remove');
    if (removeGate != null) await removeGate!.future;
    contacts = contacts.where((c) => c.id != id).toList();
  }

  List<Area> areaList = const [
    Area(id: 'a1', name: 'Quận 1'),
    Area(id: 'a2', name: 'Quận 3'),
  ];
  HotelArea area = const HotelArea(areaId: null, areaName: null);
  Object? failAreas;
  Object? failAreaUpdate;

  @override
  Future<List<Area>> areas() async {
    calls.add('areas');
    if (failAreas != null) throw failAreas!;
    return areaList;
  }

  @override
  Future<HotelArea> hotelArea() async {
    calls.add('hotelArea');
    return area;
  }

  @override
  Future<HotelArea> assignHotelArea(String areaId) async {
    calls.add('assignArea:$areaId');
    if (failAreaUpdate != null) throw failAreaUpdate!;
    return area = HotelArea(
      areaId: areaId,
      areaName: areaList.firstWhere((a) => a.id == areaId).name,
    );
  }

  List<NonRefundableChannel> nonRefundable = const [
    NonRefundableChannel(
      code: 'g2j',
      name: 'G2J',
      isActive: true,
      enabled: true,
    ),
    NonRefundableChannel(
      code: 'cu',
      name: 'Kênh cũ',
      isActive: false,
      enabled: false,
    ),
  ];
  Object? failNonRefundableUpdate;

  @override
  Future<List<NonRefundableChannel>> nonRefundableChannels() async {
    calls.add('nonRefundable');
    return nonRefundable;
  }

  @override
  Future<NonRefundableChannel> updateNonRefundableChannel(
    String code, {
    required bool enabled,
  }) async {
    calls.add('nonRefundable:$code:$enabled');
    if (failNonRefundableUpdate != null) throw failNonRefundableUpdate!;
    final old = nonRefundable.firstWhere((c) => c.code == code);
    final next = NonRefundableChannel(
      code: code,
      name: old.name,
      isActive: old.isActive,
      enabled: enabled,
    );
    nonRefundable = [for (final c in nonRefundable) c.code == code ? next : c];
    return next;
  }

  @override
  Future<HotelArea> unassignHotelArea() async {
    calls.add('unassignArea');
    area = const HotelArea(areaId: null, areaName: null);
    if (failAreaUpdate != null) throw failAreaUpdate!;
    return area;
  }
}

class _SlowCleaning extends FakeSettingsApi {
  final gate = Completer<void>();

  @override
  Future<int> updateCleaningMinutes(int minutes) async {
    await gate.future;
    return super.updateCleaningMinutes(minutes);
  }
}

void main() {
  Finder key(String k) => find.byKey(ValueKey(k));

  /// Bấm trong zone riêng để bắt lỗi kiểu lạ ném ra từ hàm xử lý bấm
  /// (không thì lỗi chưa bắt làm hỏng test).
  Future<List<Object>> tapCatching(WidgetTester tester, Finder finder) async {
    final errors = <Object>[];
    await runZonedGuarded(
      () => tester.tap(finder),
      (error, _) => errors.add(error),
    );
    await tester.pumpAndSettle();
    return errors;
  }

  Future<FakeSettingsApi> open(
    WidgetTester tester, {
    required bool canManage,
    FakeSettingsApi? fake,
    bool canAssignArea = false,
    bool canSetNonRefundable = false,
  }) async {
    final api = fake ?? FakeSettingsApi();
    tester.view
      ..physicalSize = const Size(800, 1400)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: HotelSettingsScreen(
          api: api,
          canManage: canManage,
          canAssignArea: canAssignArea,
          canSetNonRefundable: canSetNonRefundable,
        ),
      ),
    );
    await tester.pumpAndSettle();
    return api;
  }

  test('chỉ chủ và quản lý được sửa', () {
    Staff staff(String? role) =>
        Staff(displayName: 'A', mustChangePassword: false, role: role);
    expect(staff('owner').canManageHotel, isTrue);
    expect(staff('manager').canManageHotel, isTrue);
    expect(staff('receptionist').canManageHotel, isFalse);
    expect(staff('accountant').canManageHotel, isFalse);
    expect(staff(null).canManageHotel, isFalse);
    expect(
      Staff.fromJson({
        'displayName': 'A',
        'mustChangePassword': false,
        'role': 'manager',
      }).canManageHotel,
      isTrue,
    );
  });

  test('HTTP: đúng đường dẫn và phương thức', () async {
    final seen = <String>[];
    final client = ApiClient(
      Uri.parse('https://api.example/'),
      client: MockClient((request) async {
        seen.add('${request.method} ${request.url.path}');
        if (request.url.path == '/hotel/ack-stats') {
          expect(request.url.queryParameters, {'days': '30'});
        }
        if (request.method == 'PUT') {
          expect(jsonDecode(request.body), {'areaId': 'a1'});
        }
        final body = switch (request.url.path) {
          '/areas' => [
            {'id': 'a1', 'name': 'Quận 1', 'sortOrder': 0},
          ],
          '/hotel/area' when request.method == 'DELETE' => {
            'areaId': null,
            'areaName': null,
          },
          '/hotel/area' => {'areaId': 'a1', 'areaName': 'Quận 1'},
          '/hotel/cleaning' => {'cleaningMinutes': 20},
          '/hotel/guest-privacy' => {
            'anonymous': false,
            'guestAppAnonymous': true,
          },
          '/hotel/booking-rules' => {
            'maxHours': 6,
            'bookableDays': 2,
            'dayLastStartHour': 26,
          },
          '/alert-contacts' when request.method == 'GET' => {
            'contacts': [
              {'id': 'x', 'label': 'Quầy', 'last3': '123', 'createdAt': 'z'},
            ],
            'maxContacts': 2,
            'encryptionAvailable': true,
          },
          '/hotel/alert-settings' => {
            'enabled': true,
            'enabledAt': '2026-12-16T02:00:00.000Z',
            'dailyLimit': null,
            'defaultDailyLimit': 20,
            'effectiveDailyLimit': 20,
            'usedToday': 20,
            'limitReached': true,
            'providerConfigured': false,
          },
          '/hotel/ack-stats' => {
            'timezone': 'Asia/Ho_Chi_Minh',
            'daily': [
              {
                'day': '2026-12-17',
                'orders': 4,
                'acknowledgedInTime': 3,
                'acknowledgedLate': 1,
                'notAcknowledged': 0,
                'messages': 2,
              },
            ],
            'totals': {
              'orders': 4,
              'acknowledgedInTime': 3,
              'acknowledgedLate': 1,
              'notAcknowledged': 0,
              'messages': 2,
            },
          },
          _ => null,
        };
        return http.Response(
          body == null ? '' : jsonEncode(body),
          body == null ? 204 : 200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }),
    );
    final api = HttpHotelSettingsApi(client);
    expect((await api.bookingRules()).maxHours, 6);
    await api.updateBookingRules(
      maxHours: 6,
      bookableDays: 2,
      dayLastStartHour: 26,
    );
    expect(await api.cleaningMinutes(), 20);
    expect(await api.updateCleaningMinutes(20), 20);
    final privacy = await api.guestPrivacy();
    expect(privacy.anonymous, isFalse);
    expect(privacy.guestAppAnonymous, isTrue);
    await api.updateGuestPrivacy(anonymous: false);
    final list = await api.alertContacts();
    expect(list.contacts.single.last3, '123');
    await api.addAlertContact(label: 'Quản lý', phone: '0901234567');
    await api.removeAlertContact('x');
    final alerts = await api.alertSettings();
    expect(alerts.limitReached, isTrue);
    expect(alerts.dailyLimit, isNull);
    expect(alerts.providerConfigured, isFalse);
    await api.updateAlertEnabled(enabled: false);
    await api.updateAlertDailyLimit(null);
    expect((await api.areas()).single.name, 'Quận 1');
    expect((await api.hotelArea()).areaId, 'a1');
    expect((await api.assignHotelArea('a1')).areaName, 'Quận 1');
    expect((await api.unassignHotelArea()).areaId, isNull);
    final stats = await api.ackStats(days: 30);
    expect(stats.daily.single.day, '2026-12-17');
    expect(stats.totals.inTimePercent, 75);
    expect(stats.totals.messages, 2);
    expect(seen, [
      'GET /hotel/booking-rules',
      'PATCH /hotel/booking-rules',
      'GET /hotel/cleaning',
      'PATCH /hotel/cleaning',
      'GET /hotel/guest-privacy',
      'PATCH /hotel/guest-privacy',
      'GET /alert-contacts',
      'POST /alert-contacts',
      'DELETE /alert-contacts/x',
      'GET /hotel/alert-settings',
      'PATCH /hotel/alert-settings',
      'PATCH /hotel/alert-settings',
      'GET /areas',
      'GET /hotel/area',
      'PUT /hotel/area',
      'DELETE /hotel/area',
      'GET /hotel/ack-stats',
    ]);
  });

  testWidgets('lễ tân chỉ xem quy tắc, không thấy số nhận tin', (tester) async {
    final api = await open(tester, canManage: false);
    expect(find.text('8'), findsOneWidget);
    expect(find.text('Chỉ chủ hoặc quản lý sửa được.'), findsNWidgets(3));
    expect(key('saveRules'), findsNothing);
    expect(key('saveCleaning'), findsNothing);
    expect(find.text('15'), findsOneWidget);
    final field = tester.widget<TextField>(key('cleaningMinutes'));
    expect(field.enabled, isFalse);
    expect(find.text('Số nhận tin khi đơn chưa ai nhận'), findsNothing);
    expect(api.calls, isNot(contains('contacts')));
    expect(api.calls, isNot(contains('ackStats')));
    expect(find.text('Nhận đơn 7 ngày qua'), findsNothing);
  });

  testWidgets('quản lý sửa quy tắc', (tester) async {
    final api = await open(tester, canManage: true);
    expect(find.textContaining('03:00 sáng hôm sau'), findsOneWidget);
    await tester.enterText(key('maxHours'), '6');
    await tester.tap(key('saveRules'));
    await tester.pumpAndSettle();
    expect(api.rules.maxHours, 6);
    expect(find.text('Đã lưu quy tắc'), findsOneWidget);
  });

  testWidgets('quản lý sửa phút dọn phòng', (tester) async {
    final api = await open(tester, canManage: true);
    expect(find.textContaining('đơn đã có giữ số phút cũ'), findsOneWidget);
    await tester.enterText(key('cleaningMinutes'), '30');
    await tester.tap(key('saveCleaning'));
    await tester.pumpAndSettle();
    expect(api.cleaning, 30);
    expect(find.text('Đã lưu phút dọn phòng'), findsOneWidget);
  });

  testWidgets('phút dọn ngoài khoảng hoặc để trống thì không gửi', (
    tester,
  ) async {
    final api = await open(tester, canManage: true);
    for (final text in ['1441', '']) {
      await tester.enterText(key('cleaningMinutes'), text);
      await tester.tap(key('saveCleaning'));
      await tester.pumpAndSettle();
      expect(find.text('Phút dọn phòng từ 0 đến 1440'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Đã hiểu'));
      await tester.pumpAndSettle();
    }
    expect(api.calls, isNot(contains('updateCleaning')));
  });

  testWidgets('tải phút dọn lỗi thì báo lỗi, thử lại được, quy tắc vẫn hiện', (
    tester,
  ) async {
    final fake = FakeSettingsApi()
      ..failCleaning = const ApiException('Máy chủ đang bận.');
    await open(tester, canManage: false, fake: fake);
    expect(find.text('Máy chủ đang bận.'), findsOneWidget);
    expect(find.text('8'), findsOneWidget);
    fake.failCleaning = null;
    await tester.tap(find.widgetWithText(TextButton, 'Thử lại'));
    await tester.pumpAndSettle();
    expect(find.text('Máy chủ đang bận.'), findsNothing);
    expect(find.text('15'), findsOneWidget);
  });

  testWidgets('đang lưu thì chặn đóng màn', (tester) async {
    final api = _SlowCleaning();
    await open(tester, canManage: true, fake: api);
    expect(blocksPop(tester, HotelSettingsScreen), isFalse);
    await tester.enterText(key('cleaningMinutes'), '30');
    await tester.tap(key('saveCleaning'));
    await tester.pump();
    expect(blocksPop(tester, HotelSettingsScreen), isTrue);
    api.gate.complete();
    await tester.pumpAndSettle();
    expect(blocksPop(tester, HotelSettingsScreen), isFalse);
  });

  testWidgets('quy tắc ngoài khoảng thì không gửi', (tester) async {
    final api = await open(tester, canManage: true);
    await tester.enterText(key('maxHours'), '30');
    await tester.tap(key('saveRules'));
    await tester.pumpAndSettle();
    expect(find.text('Số giờ tối đa từ 1 đến 24'), findsOneWidget);
    expect(api.calls, isNot(contains('update')));
  });

  group('kênh không hoàn tiền', () {
    test('API: đúng đường dẫn và nội dung; chỉ Chủ có quyền', () async {
      final sent = <http.Request>[];
      const g2j = {
        'code': 'g2j',
        'name': 'G2J',
        'isActive': true,
        'enabled': false,
      };
      final api = HttpHotelSettingsApi(
        ApiClient(
          Uri.parse('https://api.example/'),
          client: MockClient((request) async {
            sent.add(request);
            return http.Response(
              jsonEncode(request.method == 'GET' ? [g2j] : g2j),
              200,
            );
          }),
        ),
      );
      expect((await api.nonRefundableChannels()).single.enabled, isFalse);
      await api.updateNonRefundableChannel('g2j', enabled: false);
      expect(sent.map((r) => '${r.method} ${r.url.path}'), [
        'GET /hotel/non-refundable-channels',
        'PUT /hotel/non-refundable-channels/g2j',
      ]);
      expect(jsonDecode(sent[1].body), {'enabled': false});
      for (final (role, can) in [
        ('owner', true),
        ('manager', false),
        ('receptionist', false),
        ('accountant', false),
      ]) {
        final staff = Staff(
          displayName: 'A',
          mustChangePassword: false,
          role: role,
        );
        expect(staff.canManageNonRefundableChannels, can, reason: role);
      }
    });

    testWidgets('không phải Chủ: không hiện, không gọi máy chủ', (
      tester,
    ) async {
      final api = await open(tester, canManage: true);
      expect(api.calls, isNot(contains('nonRefundable')));
    });

    Future<void> reveal(WidgetTester tester) async {
      await tester.scrollUntilVisible(
        key('nonRefundable-cu'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
    }

    bool on(WidgetTester tester, String code) =>
        tester.widget<SwitchListTile>(key('nonRefundable-$code')).value;

    testWidgets('Chủ thấy từng kênh, bật tắt được', (tester) async {
      final api = await open(
        tester,
        canManage: true,
        canSetNonRefundable: true,
      );
      await reveal(tester);
      expect((on(tester, 'g2j'), on(tester, 'cu')), (true, false));
      expect(find.text('Kênh đã ngừng nhận đơn mới'), findsOneWidget);
      await tester.tap(key('nonRefundable-g2j'));
      await tester.pumpAndSettle();
      expect(api.calls.last, 'nonRefundable:g2j:false');
      expect((on(tester, 'g2j'), on(tester, 'cu')), (false, false));
    });

    testWidgets('lưu lỗi thì giữ giá trị cũ và báo', (tester) async {
      await open(
        tester,
        canManage: true,
        canSetNonRefundable: true,
        fake: FakeSettingsApi()
          ..failNonRefundableUpdate = const ApiException(
            'Không có quyền',
            statusCode: 403,
          ),
      );
      await reveal(tester);
      await tester.tap(key('nonRefundable-g2j'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Không có quyền'), findsOneWidget);
      expect(on(tester, 'g2j'), isTrue);
    });
  });

  group('khu vực', () {
    Future<FakeSettingsApi> openArea(
      WidgetTester tester, [
      FakeSettingsApi? fake,
    ]) async {
      final api = await open(
        tester,
        canManage: true,
        canAssignArea: true,
        fake: fake,
      );
      await tester.scrollUntilVisible(
        find.text('Khu vực'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.drag(key('settingsContent'), const Offset(0, -600));
      await tester.pumpAndSettle();
      return api;
    }

    bool enabled(WidgetTester tester, String k) =>
        tester.widget<ButtonStyleButton>(key(k)).enabled;

    test('chỉ chủ được gán, gỡ', () {
      for (final role in ['owner', 'manager', 'receptionist', 'accountant']) {
        final staff = Staff(
          displayName: 'A',
          mustChangePassword: false,
          role: role,
        );
        expect(staff.canAssignHotelArea, role == 'owner');
      }
    });

    testWidgets('không có quyền thì không hiện, không gọi API', (tester) async {
      final api = await open(tester, canManage: true);
      await tester.drag(key('settingsContent'), const Offset(0, -2000));
      await tester.pumpAndSettle();
      expect(find.text('Khu vực'), findsNothing);
      expect(api.calls, isNot(contains('areas')));
      expect(api.calls, isNot(contains('hotelArea')));
    });

    testWidgets('gán khu vực', (tester) async {
      final api = await openArea(tester);
      expect(find.textContaining('Chưa gán khu vực'), findsOneWidget);
      expect(key('removeArea'), findsNothing);
      expect(enabled(tester, 'saveArea'), isFalse);
      await tester.tap(key('areaChoice'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Quận 3').last);
      await tester.pumpAndSettle();
      await tester.tap(key('saveArea'));
      await tester.pumpAndSettle();
      expect(api.calls, contains('assignArea:a2'));
      expect(find.text('Đang gán: Quận 3.'), findsOneWidget);
      expect(find.text('Đã lưu khu vực'), findsOneWidget);
      expect(enabled(tester, 'saveArea'), isFalse);
    });

    testWidgets('gỡ phải xác nhận', (tester) async {
      final fake = FakeSettingsApi()
        ..area = const HotelArea(areaId: 'a1', areaName: 'Quận 1');
      final api = await openArea(tester, fake);
      await tester.tap(key('removeArea'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Quay lại'));
      await tester.pumpAndSettle();
      expect(api.calls, isNot(contains('unassignArea')));

      await tester.tap(key('removeArea'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Gỡ'));
      await tester.pumpAndSettle();
      expect(api.calls, contains('unassignArea'));
      expect(find.textContaining('Chưa gán khu vực'), findsOneWidget);
    });

    testWidgets('khu vực đang gán không có trong danh sách vẫn hiện', (
      tester,
    ) async {
      final fake = FakeSettingsApi()
        ..area = const HotelArea(areaId: 'a9', areaName: 'Mới tạo');
      await openArea(tester, fake);
      expect(find.text('Đang gán: Mới tạo.'), findsOneWidget);
    });

    testWidgets('chưa có khu vực nào thì báo', (tester) async {
      await openArea(tester, FakeSettingsApi()..areaList = const []);
      expect(find.textContaining('Chưa có khu vực nào'), findsOneWidget);
      expect(enabled(tester, 'saveArea'), isFalse);
    });

    testWidgets('tải lỗi thì báo, thử lại được', (tester) async {
      final fake = FakeSettingsApi()
        ..failAreas = const ApiException('Không tải được', statusCode: 500);
      await openArea(tester, fake);
      expect(find.text('Không tải được'), findsOneWidget);
      fake.failAreas = null;
      await tester.tap(find.widgetWithText(TextButton, 'Thử lại'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Chưa gán khu vực'), findsOneWidget);
    });

    testWidgets('gỡ mà mất phản hồi thì tải lại rồi báo', (tester) async {
      final fake = FakeSettingsApi()
        ..area = const HotelArea(areaId: 'a1', areaName: 'Quận 1')
        ..failAreaUpdate = const ApiException('Mất mạng');
      await openArea(tester, fake);
      await tester.tap(key('removeArea'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Gỡ'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Đã tải lại'), findsOneWidget);
      expect(find.textContaining('Chưa gán khu vực'), findsOneWidget);
    });
  });

  group('báo lại bằng tin nhắn', () {
    Future<void> reveal(WidgetTester tester) async {
      await tester.scrollUntilVisible(
        key('saveDailyLimit'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
    }

    testWidgets('lễ tân không thấy phần này', (tester) async {
      await open(tester, canManage: false);
      expect(find.text('Báo lại bằng tin nhắn'), findsNothing);
    });

    testWidgets('bật phải xác nhận, huỷ thì không gửi', (tester) async {
      final api = await open(tester, canManage: true);
      await reveal(tester);
      await tester.tap(key('alertsEnabled'));
      await tester.pumpAndSettle();
      expect(find.text('Bật báo lại bằng tin nhắn?'), findsOneWidget);
      await tester.tap(find.text('Quay lại'));
      await tester.pumpAndSettle();
      expect(api.calls, isNot(contains('alertsEnabled:true')));

      await tester.tap(key('alertsEnabled'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Bật'));
      await tester.pumpAndSettle();
      expect(api.calls, contains('alertsEnabled:true'));
      expect(find.textContaining('Hôm nay đã dùng 0/20 tin'), findsOneWidget);

      // Tắt thì không hỏi lại.
      await tester.tap(key('alertsEnabled'));
      await tester.pumpAndSettle();
      expect(api.calls, contains('alertsEnabled:false'));
    });

    testWidgets('lưu hạn mức, để trống là theo máy chủ', (tester) async {
      final api = await open(tester, canManage: true);
      await reveal(tester);
      expect(find.textContaining('theo máy chủ (20 tin)'), findsOneWidget);
      await tester.enterText(key('alertDailyLimit'), '5');
      await tester.tap(key('saveDailyLimit'));
      await tester.pumpAndSettle();
      expect(api.alerts.dailyLimit, 5);
      expect(find.text('Đã lưu hạn mức tin'), findsOneWidget);

      await tester.enterText(key('alertDailyLimit'), '');
      await tester.tap(key('saveDailyLimit'));
      await tester.pumpAndSettle();
      expect(api.calls, contains('dailyLimit:null'));
    });

    testWidgets('gạt công tắc không làm mất hạn mức đang gõ dở', (
      tester,
    ) async {
      final api = await open(tester, canManage: true);
      await reveal(tester);
      String limit() =>
          tester.widget<TextField>(key('alertDailyLimit')).controller!.text;
      await tester.enterText(key('alertDailyLimit'), '50');
      await tester.tap(key('alertsEnabled'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Bật'));
      await tester.pumpAndSettle();
      expect(api.alerts.enabled, isTrue);
      expect(limit(), '50');

      await tester.tap(key('saveDailyLimit'));
      await tester.pumpAndSettle();
      expect(api.alerts.dailyLimit, 50);

      // Ô chưa ai gõ thì theo số mới của máy chủ.
      api._alertsWith(limit: 7, setLimit: true);
      await tester.tap(key('alertsEnabled'));
      await tester.pumpAndSettle();
      expect(limit(), '7');
    });

    testWidgets('lưu hạn mức chưa rõ kết quả thì hiện số của máy chủ', (
      tester,
    ) async {
      final api = await open(tester, canManage: true);
      await reveal(tester);
      api
        .._alertsWith(limit: 20, setLimit: true)
        ..failDailyLimit = const FormatException('hong');
      await tester.enterText(key('alertDailyLimit'), '50');
      await tester.tap(key('saveDailyLimit'));
      await tester.pumpAndSettle();
      expect(api.calls, contains('dailyLimit:50'));
      expect(
        tester.widget<TextField>(key('alertDailyLimit')).controller!.text,
        '20',
      );
    });

    testWidgets('hạn mức quá trần thì không gửi', (tester) async {
      final api = await open(tester, canManage: true);
      await reveal(tester);
      await tester.enterText(key('alertDailyLimit'), '1001');
      await tester.tap(key('saveDailyLimit'));
      await tester.pumpAndSettle();
      expect(find.text('Hạn mức tin mỗi ngày từ 0 đến 1000'), findsOneWidget);
      expect(api.calls.where((c) => c.startsWith('dailyLimit')), isEmpty);
    });

    testWidgets('hết hạn mức và chưa có nhà cung cấp thì báo', (tester) async {
      final fake = FakeSettingsApi()
        ..alerts = const AlertSettings(
          enabled: true,
          dailyLimit: 2,
          defaultDailyLimit: 20,
          effectiveDailyLimit: 2,
          usedToday: 2,
          limitReached: true,
          providerConfigured: false,
        );
      await open(tester, canManage: true, fake: fake);
      await reveal(tester);
      expect(key('alertsLimitReached'), findsOneWidget);
      expect(key('alertsNoProvider'), findsOneWidget);
      expect(find.text('2'), findsOneWidget);
    });

    testWidgets('tải lỗi thì báo, thử lại được', (tester) async {
      final fake = FakeSettingsApi()
        ..failAlerts = const ApiException('Không tải được', statusCode: 500);
      await open(tester, canManage: true, fake: fake);
      await tester.scrollUntilVisible(
        find.text('Không tải được'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      fake.failAlerts = null;
      await tester.tap(find.widgetWithText(TextButton, 'Thử lại').last);
      await tester.pumpAndSettle();
      await reveal(tester);
      expect(key('alertsEnabled'), findsOneWidget);
    });
  });

  group('số đo nhận đơn', () {
    Future<void> reveal(WidgetTester tester) async {
      await tester.scrollUntilVisible(
        find.text('Nhận đơn 7 ngày qua'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
    }

    AckStatsDay day(String d, int orders, int inTime, int messages) =>
        AckStatsDay(
          day: d,
          orders: orders,
          acknowledgedInTime: inTime,
          acknowledgedLate: orders - inTime - (orders > inTime ? 1 : 0),
          notAcknowledged: orders > inTime ? 1 : 0,
          messages: messages,
        );

    testWidgets('đổi khoảng ngày thì tải lại theo số ngày đã chọn', (
      tester,
    ) async {
      final fake = FakeSettingsApi();
      await open(tester, canManage: true, fake: fake);
      await reveal(tester);
      await tester.tap(find.byKey(const ValueKey('ackStatsDays')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('30 ngày').last);
      await tester.pumpAndSettle();
      expect(fake.ackStatsDays, 30);
      expect(find.text('Nhận đơn 30 ngày qua'), findsOneWidget);
      expect(find.text('Nhận đơn 7 ngày qua'), findsNothing);

      // Khoảng mới tải lỗi thì không để lại số của khoảng cũ.
      fake.failAckStats = const ApiException('Mất mạng', statusCode: 503);
      await tester.tap(find.byKey(const ValueKey('ackStatsDays')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('14 ngày').last);
      await tester.pumpAndSettle();
      expect(find.text('Mất mạng'), findsOneWidget);
      expect(find.byKey(const ValueKey('ackStatsTotal')), findsNothing);
    });

    testWidgets('hiện tỷ lệ, số tin tổng và từng ngày, mới nhất trước', (
      tester,
    ) async {
      final fake = FakeSettingsApi()
        ..stats = AckStats(
          daily: [day('2026-12-16', 0, 0, 0), day('2026-12-17', 3, 2, 4)],
          totals: const AckStatsDay(
            day: '',
            orders: 3,
            acknowledgedInTime: 2,
            acknowledgedLate: 0,
            notAcknowledged: 1,
            messages: 4,
          ),
        );
      await open(tester, canManage: true, fake: fake);
      await reveal(tester);
      expect(fake.ackStatsDays, 7);
      expect(find.text('Nhận trong 60 giây: 2/3 đơn (67%)'), findsOneWidget);
      expect(find.text('2/3 đơn (67%)'), findsOneWidget);
      // Số phải nằm đúng hàng của tên tham số.
      for (final (id, value) in [('late', '0 đơn'), ('notAck', '1 đơn')]) {
        final row = find.ancestor(
          of: find.byKey(ValueKey('ackHelp-$id')),
          matching: find.byType(Row),
        );
        expect(
          find.descendant(of: row.first, matching: find.text(value)),
          findsOneWidget,
        );
      }
      expect(find.text('Chưa có đơn cần nhận'), findsOneWidget);
      expect(find.text('17/12'), findsOneWidget);
      // Một ở tổng, một ở dòng ngày 17/12.
      expect(find.text('4 tin'), findsNWidgets(2));
      final today = tester.getTopLeft(
        find.byKey(const ValueKey('ackStats-2026-12-17')),
      );
      final before = tester.getTopLeft(
        find.byKey(const ValueKey('ackStats-2026-12-16')),
      );
      expect(today.dy, lessThan(before.dy));

      final help = tester.widget<Tooltip>(
        find.byKey(const ValueKey('ackStatsHelp'), skipOffstage: false),
      );
      expect(help.message, contains('Đơn huỷ hoặc hết hạn không tính'));
    });

    testWidgets('mở được màn đơn nhận trễ theo lễ tân', (tester) async {
      final fake = FakeSettingsApi();
      await open(tester, canManage: true, fake: fake);
      await reveal(tester);
      await tester.ensureVisible(find.byKey(const ValueKey('openLateAcks')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('openLateAcks')));
      await tester.pumpAndSettle();
      expect(fake.calls, contains('lateAcks'));
      expect(
        find.text('Chưa ai nhận đơn nào trong tháng này.'),
        findsOneWidget,
      );
    });

    testWidgets('chạm hoặc rê chuột vào tên từng tham số thì hiện giải thích', (
      tester,
    ) async {
      await open(tester, canManage: true);
      await reveal(tester);
      const params = {
        'inTime': ('Nhận trong 60 giây', 'trên tổng số đơn cần nhận'),
        'late': ('Nhận muộn', 'nhưng sau 60 giây'),
        'notAck': ('Chưa ai nhận', 'quá 60 giây mà chưa ai bấm'),
        'messages': ('Tin nhắn dự phòng', 'tính vào hạn mức'),
      };
      for (final MapEntry(:key, value: (label, help)) in params.entries) {
        final title = find.descendant(
          of: find.byKey(ValueKey('ackHelp-$key')),
          matching: find.text(label),
        );
        await tester.ensureVisible(title);
        await tester.pumpAndSettle();
        await tester.tap(title);
        await tester.pumpAndSettle();
        expect(find.textContaining(help), findsOneWidget);
        Tooltip.dismissAllToolTips();
        await tester.pumpAndSettle();

        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        await mouse.moveTo(tester.getCenter(title));
        await tester.pumpAndSettle();
        expect(find.textContaining(help), findsOneWidget);
        await mouse.removePointer();
        Tooltip.dismissAllToolTips();
        await tester.pumpAndSettle();
      }
    });

    testWidgets('tải lỗi thì báo, thử lại được; tải lại bằng nút', (
      tester,
    ) async {
      final fake = FakeSettingsApi()
        ..failAckStats = const ApiException(
          'Không tải được số đo',
          statusCode: 500,
        );
      await open(tester, canManage: true, fake: fake);
      await tester.scrollUntilVisible(
        find.text('Không tải được số đo'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      fake.failAckStats = null;
      await tester.tap(find.widgetWithText(TextButton, 'Thử lại').last);
      await tester.pumpAndSettle();
      await reveal(tester);
      expect(find.text('Chưa có đơn cần nhận'), findsOneWidget);

      fake.failAckStats = const ApiException('Mất mạng', statusCode: 503);
      await tester.tap(find.byKey(const ValueKey('ackStatsReload')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('ackStatsStale')), findsOneWidget);
      expect(fake.calls.where((c) => c == 'ackStats'), hasLength(3));
    });
  });

  testWidgets('thêm rồi xoá số nhận tin, chỉ hiện 3 số cuối', (tester) async {
    final api = await open(tester, canManage: true);
    expect(find.text('…567'), findsOneWidget);
    await tester.tap(key('addContact'));
    await tester.pumpAndSettle();
    await tester.enterText(key('contactLabel'), 'Quản lý');
    // Sai dạng: báo ngay trong hộp, không gửi, không mất tên đã nhập.
    await tester.enterText(key('contactPhone'), '028 3822 1234');
    await tester.pump();
    await tester.tap(key('contactSubmit'));
    await tester.pumpAndSettle();
    expect(find.text('Số di động Việt Nam không hợp lệ'), findsOneWidget);
    expect(api.calls, isNot(contains('add')));
    expect(find.text('Quản lý'), findsOneWidget);
    await tester.enterText(key('contactPhone'), '0909888321');
    await tester.pump();
    await tester.tap(key('contactSubmit'));
    await tester.pumpAndSettle();
    expect(api.calls, contains('add'));
    expect(find.text('…321'), findsOneWidget);
    expect(find.textContaining('0909888321'), findsNothing);
    // Đủ 2 số thì khoá nút thêm.
    expect(find.text('Đã đủ số'), findsOneWidget);

    await tester.tap(find.byTooltip('Xoá').first);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Xoá'));
    await tester.pumpAndSettle();
    expect(api.calls, contains('remove'));
    expect(find.text('…567'), findsNothing);
  });

  testWidgets('máy chủ chưa có khoá mã hoá thì không thêm được', (
    tester,
  ) async {
    final fake = FakeSettingsApi()..encryptionAvailable = false;
    await open(tester, canManage: true, fake: fake);
    final button = tester.widget<ButtonStyleButton>(key('addContact'));
    expect(button.onPressed, isNull);
    expect(find.textContaining('chưa sẵn sàng lưu số'), findsOneWidget);
  });

  testWidgets('máy chủ từ chối danh sách số thì báo lỗi', (tester) async {
    final fake = FakeSettingsApi()
      ..failContacts = const ApiException(
        'Tài khoản không có quyền làm việc này.',
        statusCode: 403,
      );
    await open(tester, canManage: true, fake: fake);
    expect(find.text('Tài khoản không có quyền làm việc này.'), findsOneWidget);
  });

  testWidgets('lưu bị máy chủ từ chối thì báo lỗi, giữ màn', (tester) async {
    final fake = FakeSettingsApi()
      ..failUpdate = const ApiException(
        'Giá trị không hợp lệ.',
        statusCode: 400,
      );
    await open(tester, canManage: true, fake: fake);
    await tester.enterText(key('maxHours'), '6');
    await tester.tap(key('saveRules'));
    await tester.pumpAndSettle();
    expect(find.text('Giá trị không hợp lệ.'), findsOneWidget);
    expect(find.text('Đã lưu quy tắc'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('đăng xuất khi màn đang mở: không vỡ khi phản hồi về muộn', (
    tester,
  ) async {
    final fake = FakeSettingsApi()..rulesGate = Completer<BookingRules>();
    await tester.pumpWidget(
      MaterialApp(home: HotelSettingsScreen(api: fake, canManage: false)),
    );
    await tester.pump();
    // Đăng xuất: màn bị gỡ khỏi cây trong lúc yêu cầu còn chờ.
    await tester.pumpWidget(const MaterialApp(home: Text('Đăng nhập')));
    fake.rulesGate!.complete(fake.rules);
    await tester.pumpAndSettle();
    expect(find.text('Đăng nhập'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('dữ liệu sai kiểu thì báo lỗi dễ hiểu, không vỡ', (tester) async {
    final fake = FakeSettingsApi()..failRules = TypeError();
    await open(tester, canManage: true, fake: fake);
    expect(
      find.textContaining('Dữ liệu từ máy chủ không đúng'),
      findsOneWidget,
    );
    expect(find.text('Thử lại'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('FormatException khi tải quy tắc thì báo lỗi, thử lại được', (
    tester,
  ) async {
    final fake = FakeSettingsApi()..failRules = const FormatException();
    await open(tester, canManage: false, fake: fake);
    expect(
      find.textContaining('Dữ liệu từ máy chủ không đúng'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);

    fake.failRules = null;
    await tester.tap(find.widgetWithText(FilledButton, 'Thử lại'));
    await tester.pumpAndSettle();
    expect(find.text('8'), findsOneWidget);
    expect(find.textContaining('Dữ liệu từ máy chủ không đúng'), findsNothing);
  });

  testWidgets('FormatException khi tải số nhận tin thì báo lỗi', (
    tester,
  ) async {
    final fake = FakeSettingsApi()..failContacts = const FormatException();
    await open(tester, canManage: true, fake: fake);
    expect(
      find.textContaining('Dữ liệu từ máy chủ không đúng'),
      findsOneWidget,
    );
    // Quy tắc vẫn hiện bình thường.
    expect(find.text('8'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('FormatException khi lưu thì báo lỗi, tắt thanh tiến trình', (
    tester,
  ) async {
    final fake = FakeSettingsApi()..failUpdate = const FormatException();
    await open(tester, canManage: true, fake: fake);
    await tester.enterText(key('maxHours'), '6');
    await tester.tap(key('saveRules'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Dữ liệu từ máy chủ không đúng'),
      findsOneWidget,
    );
    expect(find.text('Đã lưu quy tắc'), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('lưu quy tắc nhận dữ liệu sai dạng: chưa rõ, tải lại quy tắc', (
    tester,
  ) async {
    final fake = FakeSettingsApi()..failUpdate = TypeError();
    await open(tester, canManage: true, fake: fake);
    expect(fake.rulesLoads, 1);
    await tester.enterText(key('maxHours'), '6');
    await tester.tap(key('saveRules'));
    await tester.pumpAndSettle();
    // Tải lại xong trước khi báo, lời báo nói đã tải lại.
    expect(fake.rulesLoads, 2);
    expect(find.textContaining('Đã tải lại'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Đã hiểu'));
    await tester.pumpAndSettle();
    expect(key('rulesStale'), findsNothing);
  });

  testWidgets('lưu phút dọn nhận dữ liệu sai dạng: chưa rõ, tải lại', (
    tester,
  ) async {
    final fake = FakeSettingsApi()..failCleaningUpdate = TypeError();
    await open(tester, canManage: true, fake: fake);
    await tester.enterText(key('cleaningMinutes'), '20');
    await tester.tap(key('saveCleaning'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Chưa rõ máy chủ đã lưu chưa'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Đã hiểu'));
    await tester.pumpAndSettle();
    expect(fake.calls.where((c) => c == 'cleaning').length, 2);
    expect(find.text('Đã lưu phút dọn phòng'), findsNothing);
  });

  testWidgets('đang tải lại sau lỗi chưa rõ: vẫn bận, không bấm lưu được', (
    tester,
  ) async {
    final fake = await open(tester, canManage: true);
    fake
      ..failUpdate = const ApiException('Không kết nối được máy chủ.')
      ..rulesGate = Completer<BookingRules>();
    await tester.enterText(key('maxHours'), '6');
    await tester.tap(key('saveRules'));
    await tester.pump();
    await tester.pump();
    expect(fake.rulesLoads, 2);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(tester.widget<FilledButton>(key('saveRules')).onPressed, isNull);
    await tester.tap(key('saveRules'), warnIfMissed: false);
    await tester.pump();
    expect(fake.calls.where((c) => c == 'update').length, 1);

    fake.rulesGate!.complete(fake.rules);
    await tester.pumpAndSettle();
    expect(find.textContaining('Đã tải lại'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
  });

  testWidgets('lỗi kiểu lạ khi lưu: báo lỗi nhưng không kẹt bận', (
    tester,
  ) async {
    final fake = await open(tester, canManage: true);
    fake.failUpdate = StateError('lạ');
    await tester.enterText(key('maxHours'), '6');
    final errors = await tapCatching(tester, key('saveRules'));
    expect(errors.single, isStateError);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(tester.widget<FilledButton>(key('saveRules')).onPressed, isNotNull);
    expect(tester.widget<TextField>(key('maxHours')).enabled, isTrue);
  });

  testWidgets('lỗi kiểu lạ khi tải lại: không kẹt khoá, thử lại được', (
    tester,
  ) async {
    final fake = await open(tester, canManage: true);
    fake
      ..failUpdate = const ApiException('Không kết nối được máy chủ.')
      ..failRules = const ApiException('Không kết nối được máy chủ.');
    await tester.enterText(key('maxHours'), '6');
    await tester.tap(key('saveRules'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Đã hiểu'));
    await tester.pumpAndSettle();
    expect(key('rulesStale'), findsOneWidget);

    fake.failRules = StateError('lạ');
    final errors = await tapCatching(
      tester,
      find.descendant(of: key('rulesStale'), matching: find.text('Thử lại')),
    );
    expect(errors.single, isStateError);
    // Lỗi lạ không xoá báo cũ, nút Thử lại mở lại được.
    expect(key('rulesStale'), findsOneWidget);
    final retry = find.descendant(
      of: key('rulesStale'),
      matching: find.byType(TextButton),
    );
    expect(tester.widget<TextButton>(retry).onPressed, isNotNull);

    fake
      ..failRules = null
      ..failUpdate = null;
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(key('rulesStale'), findsNothing);
    expect(tester.widget<FilledButton>(key('saveRules')).onPressed, isNotNull);
  });

  testWidgets('bấm Thử lại khi GET quy tắc chưa về: nút lưu và Thử lại khoá', (
    tester,
  ) async {
    final fake = await open(tester, canManage: true);
    fake
      ..failUpdate = const ApiException('Không kết nối được máy chủ.')
      ..failRules = const ApiException('Không kết nối được máy chủ.');
    await tester.enterText(key('maxHours'), '6');
    await tester.tap(key('saveRules'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Đã hiểu'));
    await tester.pumpAndSettle();
    final loadsBefore = fake.rulesLoads;

    fake
      ..failRules = null
      ..failUpdate = null
      ..rulesGate = Completer<BookingRules>();
    final retry = find.descendant(
      of: key('rulesStale'),
      matching: find.byType(TextButton),
    );
    await tester.tap(retry);
    await tester.pump();
    // Lỗi cũ còn hiện tới khi tải xong; nút lưu và Thử lại đều khoá.
    expect(key('rulesStale'), findsOneWidget);
    expect(tester.widget<TextButton>(retry).onPressed, isNull);
    expect(tester.widget<FilledButton>(key('saveRules')).onPressed, isNull);
    await tester.tap(retry, warnIfMissed: false);
    await tester.tap(key('saveRules'), warnIfMissed: false);
    await tester.pump();
    expect(fake.rulesLoads, loadsBefore + 1);
    expect(fake.calls.where((c) => c == 'update').length, 1);

    fake.rulesGate!.complete(fake.rules);
    await tester.pumpAndSettle();
    expect(key('rulesStale'), findsNothing);
    expect(tester.widget<FilledButton>(key('saveRules')).onPressed, isNotNull);
  });

  testWidgets('lưu quy tắc chưa rõ và tải lại cũng lỗi: báo có thể cũ', (
    tester,
  ) async {
    final fake = await open(tester, canManage: true);
    fake
      ..failUpdate = const ApiException('Không kết nối được máy chủ.')
      ..failRules = const ApiException('Không kết nối được máy chủ.');
    await tester.enterText(key('maxHours'), '6');
    await tester.tap(key('saveRules'));
    await tester.pumpAndSettle();
    expect(find.textContaining('tải lại cũng không được'), findsOneWidget);
    expect(find.textContaining('Đã tải lại'), findsNothing);
    await tester.tap(find.widgetWithText(FilledButton, 'Đã hiểu'));
    await tester.pumpAndSettle();
    expect(key('rulesStale'), findsOneWidget);
    expect(find.textContaining('có thể cũ'), findsOneWidget);
    expect(tester.widget<FilledButton>(key('saveRules')).onPressed, isNull);

    fake
      ..failRules = null
      ..failUpdate = null;
    await tester.tap(
      find.descendant(of: key('rulesStale'), matching: find.text('Thử lại')),
    );
    await tester.pumpAndSettle();
    expect(key('rulesStale'), findsNothing);
    expect(tester.widget<FilledButton>(key('saveRules')).onPressed, isNotNull);
  });

  testWidgets('thêm số chưa rõ và tải lại cũng lỗi: giữ danh sách, báo cũ', (
    tester,
  ) async {
    final fake = await open(tester, canManage: true);
    fake
      ..failAdd = const ApiException('Không kết nối được máy chủ.')
      ..failContacts = const ApiException('Không kết nối được máy chủ.');
    await tester.tap(key('addContact'));
    await tester.pumpAndSettle();
    await tester.enterText(key('contactLabel'), 'Mới');
    await tester.enterText(key('contactPhone'), '0909888321');
    await tester.pump();
    await tester.tap(key('contactSubmit'));
    await tester.pumpAndSettle();
    expect(find.textContaining('tải lại cũng không được'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Đã hiểu'));
    await tester.pumpAndSettle();
    expect(find.text('…567'), findsOneWidget);
    expect(key('contactsStale'), findsOneWidget);
    expect(tester.widget<OutlinedButton>(key('addContact')).onPressed, isNull);
  });

  testWidgets('màn bị gỡ lúc đang thêm số thì không tải lại danh sách', (
    tester,
  ) async {
    final fake = FakeSettingsApi()..addGate = Completer<void>();
    await open(tester, canManage: true, fake: fake);
    await tester.tap(key('addContact'));
    await tester.pumpAndSettle();
    await tester.enterText(key('contactLabel'), 'Mới');
    await tester.enterText(key('contactPhone'), '0909888321');
    await tester.pump();
    await tester.tap(key('contactSubmit'));
    // Không pumpAndSettle: thanh tiến trình còn chạy khi chờ máy chủ.
    await tester.pump();
    await tester.pumpWidget(const MaterialApp(home: Text('Đăng nhập')));
    fake.addGate!.complete();
    await tester.pumpAndSettle();
    expect(fake.calls.where((c) => c == 'contacts').length, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('màn bị gỡ lúc đang tải quy tắc thì không tải số nhận tin', (
    tester,
  ) async {
    final fake = FakeSettingsApi()..rulesGate = Completer<BookingRules>();
    await tester.pumpWidget(
      MaterialApp(home: HotelSettingsScreen(api: fake, canManage: true)),
    );
    await tester.pump();
    await tester.pumpWidget(const MaterialApp(home: Text('Đăng nhập')));
    fake.rulesGate!.complete(fake.rules);
    await tester.pumpAndSettle();
    expect(fake.calls, isNot(contains('contacts')));
    expect(tester.takeException(), isNull);
  });

  testWidgets('màn bị gỡ lúc đang xoá số thì không tải lại danh sách', (
    tester,
  ) async {
    final fake = FakeSettingsApi()..removeGate = Completer<void>();
    await open(tester, canManage: true, fake: fake);
    await tester.tap(find.byTooltip('Xoá').first);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Xoá'));
    await tester.pump();
    await tester.pumpWidget(const MaterialApp(home: Text('Đăng nhập')));
    fake.removeGate!.complete();
    await tester.pumpAndSettle();
    expect(fake.calls.where((c) => c == 'contacts').length, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('thêm số gặp lỗi mạng thì tải lại danh sách', (tester) async {
    final fake = FakeSettingsApi()
      ..failAdd = const ApiException('Không kết nối được máy chủ.');
    await open(tester, canManage: true, fake: fake);
    await tester.tap(key('addContact'));
    await tester.pumpAndSettle();
    await tester.enterText(key('contactLabel'), 'Mới');
    await tester.enterText(key('contactPhone'), '0909888321');
    await tester.pump();
    await tester.tap(key('contactSubmit'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Không kết nối được máy chủ.'), findsOneWidget);
    expect(find.textContaining('Đã tải lại'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Đã hiểu'));
    await tester.pumpAndSettle();
    expect(fake.calls.where((c) => c == 'contacts').length, 2);
    expect(find.text('…321'), findsOneWidget);
  });

  testWidgets('thêm số mà máy chủ trả dữ liệu hỏng thì tải lại danh sách', (
    tester,
  ) async {
    final fake = FakeSettingsApi()
      ..failAdd = const ApiException(
        'Máy chủ trả dữ liệu không đọc được.',
        statusCode: 200,
        errorCode: ApiException.invalidResponseCode,
      );
    await open(tester, canManage: true, fake: fake);
    await tester.tap(key('addContact'));
    await tester.pumpAndSettle();
    await tester.enterText(key('contactLabel'), 'Mới');
    await tester.enterText(key('contactPhone'), '0909888321');
    await tester.pump();
    await tester.tap(key('contactSubmit'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Đã hiểu'));
    await tester.pumpAndSettle();
    expect(fake.calls.where((c) => c == 'contacts').length, 2);
  });

  group('ẩn danh thông tin khách', () {
    // Ô nhập cũng có Scrollable riêng: cuộn đúng danh sách của màn.
    Future<void> show(WidgetTester tester, Finder finder) async {
      await tester.scrollUntilVisible(
        finder,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      // Cuộn tới xong phải dựng lại thì vị trí chạm mới đúng.
      await tester.pump();
    }

    Future<void> toggle(WidgetTester tester) async {
      await show(tester, key('guestAnonymous'));
      await tester.tap(key('guestAnonymous'));
      await tester.pumpAndSettle();
    }

    SwitchListTile tile(WidgetTester tester) =>
        tester.widget<SwitchListTile>(key('guestAnonymous'));

    testWidgets('lễ tân chỉ xem, không bấm được', (tester) async {
      final api = await open(tester, canManage: false);
      await show(tester, key('guestAnonymous'));
      expect(tile(tester).value, isTrue);
      expect(tile(tester).onChanged, isNull);
      expect(key('guestAppAnonymous'), findsOneWidget);
      expect(api.calls.where((c) => c.startsWith('updatePrivacy')), isEmpty);
    });

    testWidgets('tắt ẩn danh phải xác nhận; huỷ thì không gửi', (tester) async {
      final api = await open(tester, canManage: true);
      await toggle(tester);
      expect(find.text('Tắt ẩn danh?'), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, 'Quay lại'));
      await tester.pumpAndSettle();
      expect(api.calls.where((c) => c.startsWith('updatePrivacy')), isEmpty);
      expect(tile(tester).value, isTrue);

      await toggle(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Tắt ẩn danh'));
      await tester.pumpAndSettle();
      expect(api.calls, contains('updatePrivacy:false'));
      expect(tile(tester).value, isFalse);
      expect(find.text('Đang tắt: quầy thấy họ tên khách.'), findsOneWidget);
    });

    testWidgets('bật lại ẩn danh không cần xác nhận', (tester) async {
      final fake = FakeSettingsApi()
        ..privacy = const GuestPrivacy(
          anonymous: false,
          guestAppAnonymous: false,
        );
      final api = await open(tester, canManage: true, fake: fake);
      await show(tester, key('guestAnonymous'));
      expect(key('guestAppAnonymous'), findsNothing);
      await toggle(tester);
      expect(find.text('Tắt ẩn danh?'), findsNothing);
      expect(api.calls, contains('updatePrivacy:true'));
      expect(tile(tester).value, isTrue);
    });

    testWidgets('máy chủ từ chối thì báo lỗi, giữ nguyên nút', (tester) async {
      final fake = FakeSettingsApi()
        ..privacy = const GuestPrivacy(
          anonymous: false,
          guestAppAnonymous: true,
        )
        ..failPrivacyUpdate = const ApiException(
          'Không có quyền.',
          statusCode: 403,
        );
      await open(tester, canManage: true, fake: fake);
      await toggle(tester);
      expect(find.text('Không có quyền.'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Đã hiểu'));
      await tester.pumpAndSettle();
      expect(tile(tester).value, isFalse);
    });

    testWidgets('dữ liệu trả về sai dạng: chưa rõ kết quả, tải lại', (
      tester,
    ) async {
      final fake = FakeSettingsApi()
        ..privacy = const GuestPrivacy(
          anonymous: false,
          guestAppAnonymous: true,
        )
        ..failPrivacyUpdate = const FormatException('x');
      await open(tester, canManage: true, fake: fake);
      await toggle(tester);
      expect(
        find.textContaining('Chưa rõ máy chủ đã lưu chưa'),
        findsOneWidget,
      );
      expect(fake.calls.where((c) => c == 'privacy').length, 2);
      await tester.tap(find.widgetWithText(FilledButton, 'Đã hiểu'));
      await tester.pumpAndSettle();
    });

    testWidgets('đang tải lại ẩn danh: công tắc khoá, bấm không gửi lại', (
      tester,
    ) async {
      final fake = FakeSettingsApi()
        ..privacy = const GuestPrivacy(
          anonymous: false,
          guestAppAnonymous: true,
        );
      await open(tester, canManage: true, fake: fake);
      fake
        ..failPrivacyUpdate = const ApiException('Không kết nối được máy chủ.')
        ..privacyGate = Completer<GuestPrivacy>();
      // Thanh tiến trình chạy mãi lúc chờ: không dùng pumpAndSettle.
      await show(tester, key('guestAnonymous'));
      await tester.tap(key('guestAnonymous'));
      await tester.pump();
      await tester.pump();
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expect(fake.calls.where((c) => c == 'privacy').length, 2);
      expect(tile(tester).onChanged, isNull);
      await tester.tap(key('guestAnonymous'), warnIfMissed: false);
      await tester.pump();
      expect(fake.calls.where((c) => c.startsWith('updatePrivacy')).length, 1);

      fake.privacyGate!.complete(fake.privacy);
      await tester.pumpAndSettle();
      expect(find.textContaining('Đã tải lại'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Đã hiểu'));
      await tester.pumpAndSettle();
      expect(tile(tester).onChanged, isNotNull);
    });

    testWidgets('máy chủ đã lưu mà trả sai dạng: công tắc theo máy chủ', (
      tester,
    ) async {
      final fake = FakeSettingsApi()
        ..privacy = const GuestPrivacy(
          anonymous: false,
          guestAppAnonymous: true,
        )
        ..failPrivacyUpdateAfterSave = TypeError();
      await open(tester, canManage: true, fake: fake);
      await toggle(tester);
      expect(find.textContaining('Đã tải lại'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Đã hiểu'));
      await tester.pumpAndSettle();
      await show(tester, key('guestAnonymous'));
      expect(tile(tester).value, isTrue);
      expect(tile(tester).onChanged, isNotNull);
      expect(key('privacyStale'), findsNothing);
    });

    testWidgets('chưa rõ và tải lại cũng lỗi: báo có thể cũ, khoá công tắc', (
      tester,
    ) async {
      final fake = FakeSettingsApi()
        ..privacy = const GuestPrivacy(
          anonymous: false,
          guestAppAnonymous: true,
        );
      await open(tester, canManage: true, fake: fake);
      fake
        ..failPrivacyUpdate = const ApiException('Không kết nối được máy chủ.')
        ..failPrivacy = const ApiException('Không kết nối được máy chủ.');
      await toggle(tester);
      expect(find.textContaining('tải lại cũng không được'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Đã hiểu'));
      await tester.pumpAndSettle();
      await show(tester, key('privacyStale'));
      expect(find.textContaining('có thể cũ'), findsOneWidget);
      expect(tile(tester).onChanged, isNull);

      fake.failPrivacy = null;
      await tester.tap(
        find.descendant(
          of: key('privacyStale'),
          matching: find.text('Thử lại'),
        ),
      );
      await tester.pumpAndSettle();
      expect(key('privacyStale'), findsNothing);
      expect(tile(tester).onChanged, isNotNull);
    });

    testWidgets(
      'bấm Thử lại khi GET chưa về: công tắc khoá, không GET song song',
      (tester) async {
        final fake = FakeSettingsApi()
          ..privacy = const GuestPrivacy(
            anonymous: false,
            guestAppAnonymous: true,
          );
        await open(tester, canManage: true, fake: fake);
        fake
          ..failPrivacyUpdate = const ApiException(
            'Không kết nối được máy chủ.',
          )
          ..failPrivacy = const ApiException('Không kết nối được máy chủ.');
        await toggle(tester);
        await tester.tap(find.widgetWithText(FilledButton, 'Đã hiểu'));
        await tester.pumpAndSettle();
        await show(tester, key('privacyStale'));
        final getsBefore = fake.calls.where((c) => c == 'privacy').length;

        fake
          ..failPrivacy = null
          ..failPrivacyUpdate = null
          ..privacyGate = Completer<GuestPrivacy>();
        final retry = find.descendant(
          of: key('privacyStale'),
          matching: find.byType(TextButton),
        );
        await tester.tap(retry);
        await tester.pump();
        // GET chưa về: công tắc và nút Thử lại khoá, bấm không gửi gì thêm.
        expect(tile(tester).onChanged, isNull);
        expect(tester.widget<TextButton>(retry).onPressed, isNull);
        await tester.tap(retry, warnIfMissed: false);
        await tester.tap(key('guestAnonymous'), warnIfMissed: false);
        await tester.pump();
        expect(fake.calls.where((c) => c == 'privacy').length, getsBefore + 1);
        expect(
          fake.calls.where((c) => c.startsWith('updatePrivacy')).length,
          1,
        );
        expect(find.text('Tắt ẩn danh?'), findsNothing);

        fake.privacyGate!.complete(
          const GuestPrivacy(anonymous: true, guestAppAnonymous: true),
        );
        await tester.pumpAndSettle();
        expect(key('privacyStale'), findsNothing);
        expect(tile(tester).value, isTrue);
        expect(tile(tester).onChanged, isNotNull);
      },
    );

    testWidgets('tải lỗi thì báo lỗi, thử lại được', (tester) async {
      final fake = FakeSettingsApi()
        ..failPrivacy = const ApiException('Máy chủ đang bận.');
      await open(tester, canManage: false, fake: fake);
      await show(tester, find.text('Máy chủ đang bận.'));
      fake.failPrivacy = null;
      await tester.tap(find.widgetWithText(TextButton, 'Thử lại'));
      await tester.pumpAndSettle();
      await show(tester, key('guestAnonymous'));
      expect(tile(tester).value, isTrue);
    });
  });

  testWidgets('lưu quy tắc: chỉ gửi trường đã đổi, không đổi thì không gửi', (
    tester,
  ) async {
    final bodies = <Object?>[];
    final api = HttpHotelSettingsApi(
      ApiClient(
        Uri.parse('https://api.example/'),
        client: MockClient((request) async {
          if (request.url.path != '/hotel/booking-rules') {
            return http.Response('', 500);
          }
          if (request.method == 'PATCH') bodies.add(jsonDecode(request.body));
          return http.Response(
            jsonEncode({
              'maxHours': 8,
              'bookableDays': 3,
              'dayLastStartHour': 27,
            }),
            200,
          );
        }),
      ),
    );
    await tester.pumpWidget(
      MaterialApp(home: HotelSettingsScreen(api: api, canManage: true)),
    );
    await tester.pumpAndSettle();
    // Khối nghe thử chuông đứng đầu màn nên nút lưu nằm dưới mép 600.
    await tester.ensureVisible(key('saveRules'));
    await tester.tap(key('saveRules'));
    await tester.pumpAndSettle();
    expect(bodies, isEmpty);
    expect(find.text('Chưa đổi gì nên không gửi.'), findsOneWidget);
    expect(find.text('Đã lưu quy tắc'), findsNothing);

    await tester.enterText(key('bookableDays'), '5');
    await tester.tap(key('saveRules'));
    await tester.pumpAndSettle();
    expect(bodies, [
      {'bookableDays': 5},
    ]);
  });

  testWidgets('phút dọn, hạn mức tin không đổi thì không gửi', (tester) async {
    final api = await open(tester, canManage: true);
    await tester.tap(key('saveCleaning'));
    await tester.pumpAndSettle();
    expect(find.text('Chưa đổi gì nên không gửi.'), findsOneWidget);
    expect(find.text('Đã lưu phút dọn phòng'), findsNothing);
    await tester.scrollUntilVisible(
      key('saveDailyLimit'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(key('saveDailyLimit'));
    await tester.pumpAndSettle();
    expect(api.calls, isNot(contains('updateCleaning')));
    expect(api.calls.where((c) => c.startsWith('dailyLimit')), isEmpty);
  });
}
