import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:partner_app/data/api_client.dart';
import 'package:partner_app/data/front_desk_store.dart';
import 'package:partner_app/data/models.dart';
import 'package:partner_app/data/stay_guest_api.dart';
import 'package:partner_app/ui/audit_log_screen.dart';
import 'package:partner_app/ui/booking_detail.dart';

import 'fake_api.dart';

class FakeStayGuestApi implements StayGuestApi {
  final Map<String, Map<String, String?>> saved = {};
  final List<String> calls = [];
  ApiException? viewError;
  ApiException? listError;

  /// Giữ lệnh tạo chưa xong cho tới khi test hoàn tất completer.
  Completer<void>? createGate;

  /// Máy chủ đã lưu nhưng client vẫn nhận lỗi (vd mất mạng khi chờ phản hồi).
  ApiException? createErrorAfterSave;

  List<String> _missing(Map<String, String?> p) =>
      stayGuestFields.where((f) => p[f] == null).toList();

  @override
  Future<StayGuestList> list(String bookingRoomId) async {
    calls.add('list $bookingRoomId');
    if (listError case final error?) throw error;
    return StayGuestList(
      guests: [
        for (final MapEntry(:key, :value) in saved.entries)
          StayGuestSummary(id: key, missingFields: _missing(value)),
      ],
    );
  }

  @override
  Future<StayGuest> view(String id) async {
    calls.add('view $id');
    if (viewError case final error?) throw error;
    return StayGuest(id: id, profile: saved[id]!);
  }

  @override
  Future<StayGuest> create(
    String bookingRoomId,
    Map<String, String?> profile,
  ) async {
    calls.add('create $bookingRoomId');
    if (createGate case final gate?) await gate.future;
    final id = 'g${saved.length + 1}';
    saved[id] = profile;
    if (createErrorAfterSave case final error?) throw error;
    return StayGuest(id: id, profile: profile);
  }

  @override
  Future<StayGuest> update(String id, Map<String, String?> profile) async {
    calls.add('update $id');
    saved[id] = profile;
    return StayGuest(id: id, profile: profile);
  }
}

void main() {
  final now = DateTime(2026, 12, 12, 15);
  DateTime at(int minutes) => now.add(Duration(minutes: minutes));
  Finder key(String value) => find.byKey(ValueKey(value));

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<FakeStayGuestApi> open(
    WidgetTester tester,
    StayStatus status, {
    FakeStayGuestApi? guests,
    StayGuestApi? api,
  }) async {
    tester.view
      ..physicalSize = const Size(800, 1600)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fake = guests ?? FakeStayGuestApi();
    final store = FrontDeskStore(
      FakeApi(
        bookings: [
          booking('a', [
            stay('a1', at(-60), at(30), room: r101, status: status),
          ]),
        ],
      ),
      clock: () => now,
      stayGuests: api ?? fake,
    );
    addTearDown(store.dispose);
    await store.refresh();
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            key: const ValueKey('open'),
            onPressed: () => showBookingDetail(context, store, 'a'),
            child: const Text('mở'),
          ),
        ),
      ),
    );
    await tester.tap(key('open'));
    await tester.pumpAndSettle();
    return fake;
  }

  testWidgets('nhập khách mới, danh sách chỉ hiện trường còn thiếu', (
    tester,
  ) async {
    final api = await open(tester, StayStatus.checkedIn);
    await tap(tester, key('stay-guests-a1'));
    expect(find.text('Chưa nhập khách nào.'), findsOneWidget);

    await tap(tester, key('stay-guest-add'));
    await tester.enterText(key('stay-guest-fullName'), ' Nguyễn Văn A ');
    await tester.enterText(key('stay-guest-documentNumber'), '079090001234');
    await tap(tester, key('stay-guest-save'));

    expect(api.calls, ['list a1', 'create a1', 'list a1']);
    expect(api.saved['g1'], containsPair('fullName', 'Nguyễn Văn A'));
    expect(api.saved['g1'], containsPair('birthDate', null));
    // Danh sách không hiện dữ liệu khách.
    expect(find.text('Khách 1'), findsOneWidget);
    expect(find.textContaining('Nguyễn Văn A'), findsNothing);
    expect(find.textContaining('Còn thiếu: Ngày sinh'), findsOneWidget);
  });

  testWidgets('bấm Xem mới tải hồ sơ đầy đủ, sửa rồi lưu', (tester) async {
    final fake = FakeStayGuestApi()
      ..saved['g1'] = {
        for (final f in stayGuestFields) f: null,
        'fullName': 'Khách Cũ',
      };
    final api = await open(tester, StayStatus.checkedIn, guests: fake);
    await tap(tester, key('stay-guests-a1'));
    expect(api.calls, ['list a1']);

    await tap(tester, find.text('Xem'));
    expect(api.calls, ['list a1', 'view g1']);
    expect(find.text('Khách Cũ'), findsOneWidget);
    await tester.enterText(key('stay-guest-nationality'), 'VN');
    await tap(tester, key('stay-guest-save'));
    expect(api.calls.last, 'list a1');
    expect(api.calls, contains('update g1'));
    expect(api.saved['g1'], containsPair('nationality', 'VN'));
  });

  testWidgets('đang lưu thì không đóng được form, lưu xong danh sách tải lại', (
    tester,
  ) async {
    final gate = Completer<void>();
    final fake = FakeStayGuestApi()..createGate = gate;
    final api = await open(tester, StayStatus.checkedIn, guests: fake);
    await tap(tester, key('stay-guests-a1'));
    await tap(tester, key('stay-guest-add'));
    await tester.enterText(key('stay-guest-fullName'), 'Nguyễn Văn A');
    await tester.tap(key('stay-guest-save'));
    await tester.pump();

    // Bấm Huỷ và chạm ra ngoài khi đang lưu: form vẫn mở.
    await tester.tap(find.text('Huỷ'), warnIfMissed: false);
    await tester.pump();
    await tester.tapAt(const Offset(5, 5));
    await tester.pump();
    expect(find.text('Thêm khách'), findsWidgets);
    expect(key('stay-guest-save'), findsOneWidget);

    gate.complete();
    await tester.pumpAndSettle();
    expect(key('stay-guest-save'), findsNothing);
    expect(api.calls, ['list a1', 'create a1', 'list a1']);
    expect(find.text('Khách 1'), findsOneWidget);
  });

  testWidgets('lưu báo lỗi nhưng máy chủ đã ghi, bấm Huỷ vẫn tải lại', (
    tester,
  ) async {
    final fake = FakeStayGuestApi()
      ..createErrorAfterSave = const ApiException('Mất kết nối');
    final api = await open(tester, StayStatus.checkedIn, guests: fake);
    await tap(tester, key('stay-guests-a1'));
    await tap(tester, key('stay-guest-add'));
    await tester.enterText(key('stay-guest-fullName'), 'Nguyễn Văn A');
    await tap(tester, key('stay-guest-save'));
    expect(key('stay-guest-form-error'), findsOneWidget);

    await tap(tester, find.text('Huỷ'));
    expect(api.calls, ['list a1', 'create a1', 'list a1']);
    expect(find.text('Khách 1'), findsOneWidget);
  });

  testWidgets('Huỷ rồi tải lại lỗi: không còn danh sách cũ, khoá Thêm khách', (
    tester,
  ) async {
    final fake = FakeStayGuestApi()
      ..createErrorAfterSave = const ApiException('Mất kết nối');
    final api = await open(tester, StayStatus.checkedIn, guests: fake);
    await tap(tester, key('stay-guests-a1'));
    expect(find.text('Chưa nhập khách nào.'), findsOneWidget);
    await tap(tester, key('stay-guest-add'));
    await tester.enterText(key('stay-guest-fullName'), 'Nguyễn Văn A');
    await tap(tester, key('stay-guest-save'));

    fake.listError = const ApiException('Mất kết nối');
    await tap(tester, find.text('Huỷ'));
    expect(api.calls, ['list a1', 'create a1', 'list a1']);
    expect(key('stay-guests-error'), findsOneWidget);
    // Danh sách cũ (trống) đã sai: không hiện nữa và không cho nhập thêm.
    expect(find.text('Chưa nhập khách nào.'), findsNothing);
    final add = tester.widget<FilledButton>(
      find.ancestor(
        of: find.text('Thêm khách'),
        matching: find.byWidgetPredicate((w) => w is FilledButton),
      ),
    );
    expect(add.onPressed, isNull);
  });

  testWidgets('không có quyền xem thì báo lỗi máy chủ trả', (tester) async {
    final fake = FakeStayGuestApi()
      ..saved['g1'] = {for (final f in stayGuestFields) f: null}
      ..viewError = const ApiException('Không có quyền', statusCode: 403);
    await open(tester, StayStatus.checkedOut, guests: fake);
    await tap(tester, key('stay-guests-a1'));
    await tap(tester, find.text('Xem'));
    expect(key('stay-guests-error'), findsOneWidget);
    expect(find.text('Hồ sơ khách'), findsNothing);
  });

  group('máy chủ trả dữ liệu sai dạng', () {
    http.Response reply(Object? body) => http.Response.bytes(
      utf8.encode(jsonEncode(body)),
      200,
      headers: {'content-type': 'application/json'},
    );

    /// Máy chủ thật qua [HttpStayGuestApi]; [handle] trả phản hồi từng lệnh.
    (StayGuestApi, List<String>) server(
      http.Response Function(http.Request request) handle,
    ) {
      final sent = <String>[];
      final client = ApiClient(
        Uri.parse('https://api.example/'),
        client: MockClient((request) async {
          sent.add('${request.method} ${request.url.path}');
          return handle(request);
        }),
      );
      return (HttpStayGuestApi(client), sent);
    }

    const goodList = {
      'guests': [
        {
          'id': 'g1',
          'missingFields': ['phone'],
        },
      ],
    };

    test('mọi lệnh đều ném ApiException chưa rõ kết quả', () async {
      for (final body in <Object?>[
        null,
        [],
        {'guests': 'x'},
        {
          'guests': [
            {'id': 1, 'missingFields': []},
          ],
        },
        {
          'guests': [
            {
              'id': 'g1',
              'missingFields': [1],
            },
          ],
        },
        {'id': 'g1', 'profile': 'x'},
        {
          'id': 'g1',
          'profile': {'fullName': 5},
        },
      ]) {
        final (api, _) = server((_) => reply(body));
        for (final call in <Future<Object?> Function()>[
          () => api.list('a1'),
          () => api.view('g1'),
          () => api.create('a1', {'fullName': 'A'}),
          () => api.update('g1', {'fullName': 'A'}),
        ]) {
          await expectLater(
            call(),
            throwsA(
              isA<ApiException>()
                  .having((e) => e.isInvalidResponse, 'invalid', isTrue)
                  .having((e) => e.outcomeUnknown, 'unknown', isTrue),
            ),
            reason: jsonEncode(body),
          );
        }
      }
    });

    test('hồ sơ thiếu trường hoặc giá trị lạ thì sai dạng', () async {
      final full = {for (final f in stayGuestFields) f: null};
      Map<String, Object?> guest(Map<String, Object?> profile) => {
        'id': 'g1',
        'profile': profile,
      };
      for (final body in [
        guest({}),
        guest({...full}..remove('phone')),
        guest({...full, 'gender': 'other'}),
        guest({...full, 'documentType': 'visa'}),
      ]) {
        final (api, _) = server((_) => reply(body));
        for (final call in <Future<Object?> Function()>[
          () => api.view('g1'),
          () => api.create('a1', {'fullName': 'A'}),
          () => api.update('g1', {'fullName': 'A'}),
        ]) {
          await expectLater(
            call(),
            throwsA(
              isA<ApiException>().having(
                (e) => e.isInvalidResponse,
                'invalid',
                isTrue,
              ),
            ),
            reason: jsonEncode(body),
          );
        }
      }

      final (api, _) = server(
        (_) => reply(
          guest({...full, 'gender': 'female', 'documentType': 'passport'}),
        ),
      );
      final ok = await api.view('g1');
      expect(ok.profile.keys, stayGuestFields);
      expect(ok.profile['documentType'], 'passport');
    });

    testWidgets('xem hồ sơ thiếu trường thì không mở form trống', (
      tester,
    ) async {
      final (api, sent) = server(
        (r) => r.url.path.startsWith('/stay-guests/')
            ? reply({'id': 'g1', 'profile': <String, Object?>{}})
            : reply(goodList),
      );
      await open(tester, StayStatus.checkedIn, api: api);
      await tap(tester, key('stay-guests-a1'));
      await tap(tester, find.text('Xem'));
      expect(key('stay-guests-error'), findsOneWidget);
      expect(key('stay-guest-save'), findsNothing);
      expect(sent.where((s) => s.startsWith('PUT')), isEmpty);
    });

    testWidgets('danh sách sai dạng thì báo lỗi, không kẹt bận', (
      tester,
    ) async {
      final (api, _) = server((_) => reply({'guests': null}));
      await open(tester, StayStatus.checkedIn, api: api);
      await tap(tester, key('stay-guests-a1'));
      expect(key('stay-guests-error'), findsOneWidget);
      expect(
        find.text('Dữ liệu từ máy chủ không đúng. Thử lại sau.'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('xem hồ sơ sai dạng thì báo lỗi, không mở form', (
      tester,
    ) async {
      final (api, _) = server(
        (r) => r.url.path.startsWith('/stay-guests/')
            ? reply({'id': 'g1'})
            : reply(goodList),
      );
      await open(tester, StayStatus.checkedIn, api: api);
      await tap(tester, key('stay-guests-a1'));
      await tap(tester, find.text('Xem'));
      expect(key('stay-guests-error'), findsOneWidget);
      expect(find.text('Hồ sơ khách'), findsNothing);
      // Hết bận: bấm Xem lại được.
      final xem = tester.widget<TextButton>(
        find.widgetWithText(TextButton, 'Xem'),
      );
      expect(xem.onPressed, isNotNull);
    });

    testWidgets('tạo khách nhận phản hồi sai dạng: khoá Lưu, Huỷ thì tải lại', (
      tester,
    ) async {
      var created = false;
      final (api, sent) = server((r) {
        if (r.method == 'POST') {
          created = true;
          return reply({'ok': true});
        }
        return reply(created ? goodList : {'guests': []});
      });
      await open(tester, StayStatus.checkedIn, api: api);
      await tap(tester, key('stay-guests-a1'));
      await tap(tester, key('stay-guest-add'));
      await tester.enterText(key('stay-guest-fullName'), 'Nguyễn Văn A');
      await tap(tester, key('stay-guest-save'));

      expect(key('stay-guest-form-error'), findsOneWidget);
      expect(find.textContaining('Chưa rõ hồ sơ đã được lưu'), findsOneWidget);
      final save = tester.widget<FilledButton>(key('stay-guest-save'));
      expect(save.onPressed, isNull);
      await tester.tap(key('stay-guest-save'), warnIfMissed: false);
      await tester.pumpAndSettle();

      await tap(tester, find.text('Huỷ'));
      expect(sent, [
        'GET /booking-rooms/a1/guests',
        'POST /booking-rooms/a1/guests',
        'GET /booking-rooms/a1/guests',
      ]);
      expect(find.text('Khách 1'), findsOneWidget);
    });

    testWidgets('tạo khách gặp 504 của proxy: khoá Lưu, không tạo trùng', (
      tester,
    ) async {
      var created = false;
      final (api, sent) = server((r) {
        if (r.method == 'POST') {
          // Backend đã lưu, proxy hết giờ chờ.
          created = true;
          return http.Response('<html>Gateway Timeout</html>', 504);
        }
        return reply(created ? goodList : {'guests': []});
      });
      await open(tester, StayStatus.checkedIn, api: api);
      await tap(tester, key('stay-guests-a1'));
      await tap(tester, key('stay-guest-add'));
      await tester.enterText(key('stay-guest-fullName'), 'Nguyễn Văn A');
      await tap(tester, key('stay-guest-save'));

      expect(find.textContaining('Chưa rõ hồ sơ đã được lưu'), findsOneWidget);
      final save = tester.widget<FilledButton>(key('stay-guest-save'));
      expect(save.onPressed, isNull);
      await tester.tap(key('stay-guest-save'), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(sent.where((s) => s.startsWith('POST')), hasLength(1));
    });
  });

  testWidgets('lượt không đến thì không có nút hồ sơ', (tester) async {
    await open(tester, StayStatus.noShow);
    expect(key('stay-guests-a1'), findsNothing);
  });

  test('nhật ký có tên tiếng Việt cho thao tác hồ sơ', () {
    expect(auditActionLabels['stay_guest.viewed'], 'Xem hồ sơ lưu trú');
  });
}
