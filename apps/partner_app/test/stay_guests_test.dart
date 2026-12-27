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
import 'package:partner_app/ui/stay_declaration_screen.dart';
import 'package:partner_app/ui/stay_guests_dialog.dart';

import 'fake_api.dart';
import 'menu_helpers.dart';

class FakeStayGuestApi implements StayGuestApi {
  final Map<String, Map<String, String?>> saved = {};
  final List<String> calls = [];
  ApiException? viewError;
  ApiException? listError;

  /// Giữ lệnh tạo chưa xong cho tới khi test hoàn tất completer.
  Completer<void>? createGate;

  /// Như [createGate], cho lệnh xoá và đánh dấu đã khai.
  Completer<void>? writeGate;

  /// Máy chủ đã lưu nhưng client vẫn nhận lỗi (vd mất mạng khi chờ phản hồi).
  ApiException? createErrorAfterSave;

  /// Hồ sơ đã đánh dấu khai (bỏ qua chuyện sửa sau khai).
  final Set<String> declared = {};

  /// Đã khai rồi sửa hồ sơ.
  final Set<String> outdated = {};
  ApiException? declareError;

  /// Bản của từng hồ sơ (`updatedAt`). Lệch với bản máy gửi thì 409 như máy chủ.
  final Map<String, int> versions = {};

  String _version(String id) => 'v${versions[id] ?? 0}';

  void _checkSeen(String id, String? seen) {
    if (seen == _version(id)) return;
    throw const ApiException(
      'Hồ sơ vừa được người khác sửa. Mở lại hồ sơ để xem bản mới',
      statusCode: 409,
      errorCode: 'stay_guest_changed',
    );
  }

  /// Máy chủ đã xoá nhưng client vẫn nhận lỗi.
  ApiException? deleteErrorAfterSave;

  /// Mỗi lần gọi [pending] lấy phần tử đầu (còn một thì giữ lại).
  List<PendingDeclarations> pendingResults = [];

  List<String> _missing(Map<String, String?> p) =>
      stayGuestFields.where((f) => p[f] == null).toList();

  StayGuestSummary _summary(String id) => StayGuestSummary(
    id: id,
    missingFields: _missing(saved[id] ?? const {}),
    declarationStatus: outdated.contains(id)
        ? 'outdated'
        : declared.contains(id)
        ? 'declared'
        : 'not_declared',
    updatedAt: _version(id),
  );

  @override
  Future<StayGuestList> list(String bookingRoomId) async {
    calls.add('list $bookingRoomId');
    if (listError case final error?) throw error;
    return StayGuestList(guests: [for (final id in saved.keys) _summary(id)]);
  }

  @override
  Future<StayGuestSummary> declare(String id, {String? seen}) async {
    calls.add('declare $id');
    if (writeGate case final gate?) await gate.future;
    _checkSeen(id, seen);
    declared.add(id);
    if (declareError case final error?) throw error;
    return _summary(id);
  }

  @override
  Future<void> delete(String id) async {
    calls.add('delete $id');
    if (writeGate case final gate?) await gate.future;
    // Như máy chủ: hồ sơ đã khai thì từ chối.
    if (declared.contains(id)) {
      throw const ApiException(
        'Hồ sơ đã đánh dấu khai, không xoá được',
        statusCode: 409,
        errorCode: 'stay_guest_declared',
      );
    }
    saved.remove(id);
    if (deleteErrorAfterSave case final error?) throw error;
  }

  @override
  Future<PendingDeclarations> pending({bool past = false}) async {
    calls.add(past ? 'pending past' : 'pending');
    if (listError case final error?) throw error;
    if (pendingResults.isEmpty) {
      return const PendingDeclarations(stays: [], truncated: false);
    }
    return pendingResults.length == 1
        ? pendingResults.first
        : pendingResults.removeAt(0);
  }

  @override
  Future<StayGuest> view(String id) async {
    calls.add('view $id');
    if (viewError case final error?) throw error;
    return StayGuest(id: id, profile: saved[id]!, updatedAt: _version(id));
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
    return StayGuest(id: id, profile: profile, updatedAt: _version(id));
  }

  @override
  Future<StayGuest> update(
    String id,
    Map<String, String?> profile, {
    String? seen,
  }) async {
    calls.add('update $id');
    _checkSeen(id, seen);
    saved[id] = profile;
    versions[id] = (versions[id] ?? 0) + 1;
    return StayGuest(id: id, profile: profile, updatedAt: _version(id));
  }
}

void main() {
  final now = DateTime.utc(2026, 12, 12, 15);
  DateTime at(int minutes) => now.add(Duration(minutes: minutes));
  Finder key(String value) => find.byKey(ValueKey(value));

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await revealInMenu(tester, finder);
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<FakeStayGuestApi> open(
    WidgetTester tester,
    StayStatus status, {
    FakeStayGuestApi? guests,
    StayGuestApi? api,
    String? role,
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
      role: () => role,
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

  testWidgets('khách đã khai chỉ còn việc xem: chạm cả dòng là mở', (
    tester,
  ) async {
    final fake = FakeStayGuestApi()
      ..saved['g1'] = {for (final f in stayGuestFields) f: null}
      ..declared.add('g1');
    final api = await open(tester, StayStatus.checkedIn, guests: fake);
    await tap(tester, key('stay-guests-a1'));
    expect(find.text('Xem'), findsNothing);
    final semantics = tester.ensureSemantics();
    await tester.pumpAndSettle();
    expect(
      tester.getSemantics(find.text('Khách 1')),
      isSemantics(isButton: true, hasTapAction: true, hint: 'Xem hồ sơ'),
    );
    semantics.dispose();
    await tap(tester, key('stay-guest-g1'));
    expect(api.calls, ['list a1', 'view g1']);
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

    // Có mạng lại: tải lại ngay tại chỗ, không phải đóng mở hộp thoại.
    fake.listError = null;
    await tap(tester, key('stay-guests-retry'));
    expect(find.text('Khách 1'), findsOneWidget);
    expect(key('stay-guests-error'), findsNothing);
    expect(key('stay-guests-retry'), findsNothing);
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

  for (final (status, hidden) in [
    (StayStatus.checkedOut, true),
    (StayStatus.checkedIn, false),
  ]) {
    testWidgets('máy chủ trả 404, lượt ${status.name}: báo đúng lý do', (
      tester,
    ) async {
      final fake = FakeStayGuestApi()
        ..listError = const ApiException(
          'Không tìm thấy lượt ở',
          statusCode: 404,
        );
      await open(tester, status, guests: fake);
      await tap(tester, key('stay-guests-a1'));
      expect(
        find.textContaining('đang bật ẩn danh'),
        hidden ? findsOneWidget : findsNothing,
      );
      expect(
        find.text('Không tìm thấy lượt ở'),
        hidden ? findsNothing : findsOneWidget,
      );
    });
  }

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
          'declarationStatus': 'not_declared',
          'declaredAt': null,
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
          () => api.declare('g1'),
          () => api.pending(),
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

    test('trạng thái khai lạ hoặc thiếu thì sai dạng', () async {
      Map<String, Object?> summary(Object? status) => {
        'id': 'g1',
        'missingFields': <String>[],
        'declarationStatus': status,
        'declaredAt': null,
      };
      for (final body in [
        summary(null),
        summary('sent'),
        {
          'guests': [summary('x')],
        },
        {
          'stays': [
            {
              'bookingRoomId': 'a1',
              'bookingCode': 'ABC234',
              'roomCode': '101',
              'checkedInAt': '2026-12-12T08:00:00.000Z',
              'checkedOutAt': null,
              'guestCount': 1,
              // Người đã khai không được nằm trong danh sách còn thiếu.
              'guests': [
                {
                  'id': 'g1',
                  'position': 1,
                  'missingFields': <String>[],
                  'declarationStatus': 'declared',
                  'declaredAt': null,
                },
              ],
            },
          ],
          'truncated': false,
        },
      ]) {
        final (api, _) = server((_) => reply(body));
        for (final call in <Future<Object?> Function()>[
          () => api.list('a1'),
          () => api.declare('g1'),
          () => api.pending(),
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
    });

    test('đọc danh sách còn thiếu; gửi đúng đường dẫn', () async {
      final queries = <String>[];
      final bodies = <String>[];
      final (api, sent) = server((r) {
        queries.add(r.url.query);
        if (r.method == 'POST') {
          bodies.add(r.body);
          return reply({
            'id': 'g1',
            'bookingRoomId': 'a1',
            'missingFields': ['phone'],
            'declarationStatus': 'declared',
            'declaredAt': '2026-12-12T08:00:00.000Z',
          });
        }
        return reply({
          'stays': [
            {
              'bookingRoomId': 'a1',
              'bookingCode': 'ABC234',
              'roomCode': '101',
              'checkedInAt': '2026-12-12T08:00:00.000Z',
              'checkedOutAt': null,
              'guestCount': 0,
              'guests': <Object?>[],
            },
          ],
          'truncated': true,
        });
      });
      final result = await api.pending(past: true);
      expect(result.truncated, isTrue);
      expect(result.stays.single.roomCode, '101');
      expect(result.stays.single.guestCount, 0);
      final marked = await api.declare('g1', seen: 'v1');
      expect(bodies, ['{"expectedUpdatedAt":"v1"}']);
      expect(marked.declared, isTrue);
      expect(marked.declaredAt, isNotNull);
      expect(sent, [
        'GET /stay-declarations/pending',
        'POST /stay-guests/g1/declaration',
      ]);
      expect(queries, ['scope=past', '']);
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

  testWidgets('người khác vừa sửa: lưu bị từ chối, dữ liệu của họ còn', (
    tester,
  ) async {
    final fake = FakeStayGuestApi()
      ..saved['g1'] = {for (final f in stayGuestFields) f: null};
    await open(tester, StayStatus.checkedIn, guests: fake);
    await tap(tester, key('stay-guests-a1'));
    await tap(tester, find.text('Xem'));
    fake.saved['g1'] = {...fake.saved['g1']!, 'phone': '0901234567'};
    fake.versions['g1'] = 1;
    await tester.enterText(key('stay-guest-nationality'), 'VN');
    await tap(tester, key('stay-guest-save'));
    expect(find.textContaining('vừa được người khác sửa'), findsOneWidget);
    expect(fake.saved['g1'], containsPair('phone', '0901234567'));
    expect(fake.saved['g1'], containsPair('nationality', null));
  });

  testWidgets('xem rồi người khác sửa: phải mở lại mới đánh dấu đã khai được', (
    tester,
  ) async {
    final fake = FakeStayGuestApi()
      ..saved['g1'] = {for (final f in stayGuestFields) f: null};
    await open(tester, StayStatus.checkedIn, guests: fake);
    await tap(tester, key('stay-guests-a1'));
    await tap(tester, find.text('Xem'));
    // Đóng form tải lại danh sách: danh sách đã là bản mới, người bấm thì chưa xem.
    fake.versions['g1'] = 1;
    await tap(tester, find.text('Huỷ'));
    await tap(tester, key('stay-guest-declare-g1'));
    expect(fake.declared, isEmpty);
    expect(find.textContaining('vừa được người khác sửa'), findsOneWidget);

    await tap(tester, find.text('Xem'));
    await tap(tester, find.text('Huỷ'));
    await tap(tester, key('stay-guest-declare-g1'));
    expect(fake.declared, {'g1'});
  });

  testWidgets('đánh dấu đã khai: gọi máy chủ, tải lại, hết nút', (
    tester,
  ) async {
    final fake = FakeStayGuestApi()
      ..saved['g1'] = {for (final f in stayGuestFields) f: null};
    final api = await open(tester, StayStatus.checkedIn, guests: fake);
    await tap(tester, key('stay-guests-a1'));
    expect(find.textContaining('Chưa khai ·'), findsOneWidget);

    await tap(tester, key('stay-guest-declare-g1'));
    expect(api.calls, ['list a1', 'declare g1', 'list a1']);
    expect(key('stay-guest-declare-g1'), findsNothing);
    expect(find.textContaining('Đã khai ·'), findsOneWidget);
  });

  testWidgets('đánh dấu lỗi mạng: vẫn tải lại, báo lỗi', (tester) async {
    final fake = FakeStayGuestApi()
      ..saved['g1'] = {for (final f in stayGuestFields) f: null}
      ..declareError = const ApiException('Mất kết nối');
    final api = await open(tester, StayStatus.checkedIn, guests: fake);
    await tap(tester, key('stay-guests-a1'));
    await tap(tester, key('stay-guest-declare-g1'));
    expect(api.calls, ['list a1', 'declare g1', 'list a1']);
    expect(key('stay-guests-error'), findsOneWidget);
    // Máy chủ đã ghi: danh sách tải lại cho thấy đúng trạng thái.
    expect(find.textContaining('Đã khai ·'), findsOneWidget);
  });

  group('xoá hồ sơ nhập nhầm', () {
    FakeStayGuestApi twoGuests() => FakeStayGuestApi()
      ..saved['g1'] = {
        for (final f in stayGuestFields) f: null,
        'fullName': 'Khách Cũ',
      }
      ..saved['g2'] = {for (final f in stayGuestFields) f: null};

    testWidgets('chỉ chủ thấy nút', (tester) async {
      for (final role in ['manager', 'receptionist', 'accountant', null]) {
        await open(
          tester,
          StayStatus.checkedIn,
          guests: twoGuests(),
          role: role,
        );
        await tap(tester, key('stay-guests-a1'));
        expect(find.text('Khách 1'), findsOneWidget);
        expect(find.text('Xoá hồ sơ'), findsNothing, reason: '$role');
        await tester.pumpWidget(const SizedBox());
      }
    });

    for (final (name, button) in [
      ('xoá', 'stay-guest-delete-g1'),
      ('đánh dấu đã khai', 'stay-guest-declare-g1'),
    ]) {
      testWidgets('đang $name thì không đóng được, lỗi vẫn hiện', (
        tester,
      ) async {
        final api = await open(
          tester,
          StayStatus.checkedIn,
          guests: twoGuests()
            ..deleteErrorAfterSave = const ApiException('Mất mạng.')
            ..declareError = const ApiException('Mất mạng.'),
          role: 'owner',
        );
        await tap(tester, key('stay-guests-a1'));
        final gate = api.writeGate = Completer();
        await tap(tester, key(button));
        if (name == 'xoá') await tap(tester, key('confirm'));

        expect(blocksPop(tester, StayGuestsPanel), isTrue);
        final close = find.descendant(
          of: find.byType(StayGuestsPanel),
          matching: find.widgetWithIcon(IconButton, Icons.close),
        );
        expect(tester.widget<IconButton>(close).onPressed, isNull);
        await tester.tapAt(const Offset(5, 5));
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byType(StayGuestsPanel), findsOneWidget);

        gate.complete();
        await tester.pumpAndSettle();
        expect(find.text('Mất mạng.'), findsOneWidget);
        await tap(tester, close);
        expect(find.byType(StayGuestsPanel), findsNothing);
      });
    }

    testWidgets('hỏi lại; Quay lại thì không xoá, xác nhận thì xoá, tải lại', (
      tester,
    ) async {
      final api = await open(
        tester,
        StayStatus.checkedIn,
        guests: twoGuests(),
        role: 'owner',
      );
      await tap(tester, key('stay-guests-a1'));
      await tap(tester, key('stay-guest-delete-g1'));
      expect(find.text('Xoá hồ sơ Khách 1?'), findsOneWidget);
      expect(find.textContaining('Khách Cũ'), findsNothing);
      await tap(tester, find.text('Quay lại'));
      expect(api.calls, ['list a1']);

      await tap(tester, key('stay-guest-delete-g1'));
      await tap(tester, key('confirm'));
      expect(api.calls, ['list a1', 'delete g1', 'list a1']);
      expect(key('stay-guest-g1'), findsNothing);
      expect(key('stay-guest-g2'), findsOneWidget);
      expect(key('stay-guests-error'), findsNothing);
    });

    testWidgets('đã từng khai (declared, outdated) thì chủ cũng không có nút', (
      tester,
    ) async {
      await open(
        tester,
        StayStatus.checkedIn,
        guests: twoGuests()
          ..saved['g3'] = {for (final f in stayGuestFields) f: null}
          ..declared.add('g1')
          ..outdated.add('g2'),
        role: 'owner',
      );
      await tap(tester, key('stay-guests-a1'));
      expect(key('stay-guest-g1'), findsOneWidget);
      expect(key('stay-guest-g2'), findsOneWidget);
      expect(key('stay-guest-delete-g1'), findsNothing);
      expect(key('stay-guest-delete-g2'), findsNothing);
      expect(key('stay-guest-delete-g3'), findsOneWidget);
    });

    testWidgets('máy khác vừa khai: máy chủ trả 409, báo lý do, hồ sơ còn', (
      tester,
    ) async {
      final api = await open(
        tester,
        StayStatus.checkedIn,
        guests: twoGuests(),
        role: 'owner',
      );
      await tap(tester, key('stay-guests-a1'));
      api.declared.add('g1');
      await tap(tester, key('stay-guest-delete-g1'));
      await tap(tester, key('confirm'));
      expect(api.calls, ['list a1', 'delete g1', 'list a1']);
      expect(
        find.text('Hồ sơ đã đánh dấu khai, không xoá được'),
        findsOneWidget,
      );
      expect(key('stay-guest-g1'), findsOneWidget);
    });

    testWidgets('lỗi mạng nhưng máy chủ đã xoá: báo lỗi, danh sách đúng', (
      tester,
    ) async {
      await open(
        tester,
        StayStatus.checkedIn,
        guests: twoGuests()
          ..deleteErrorAfterSave = const ApiException('Mất kết nối'),
        role: 'owner',
      );
      await tap(tester, key('stay-guests-a1'));
      await tap(tester, key('stay-guest-delete-g1'));
      await tap(tester, key('confirm'));
      expect(find.text('Mất kết nối'), findsOneWidget);
      expect(key('stay-guest-g1'), findsNothing);
    });

    testWidgets('xoá chưa rõ kết quả: khoá Xoá tới khi bấm Xem kiểm tra', (
      tester,
    ) async {
      final api = await open(
        tester,
        StayStatus.checkedIn,
        guests: twoGuests()
          ..deleteErrorAfterSave = const ApiException('Mất kết nối'),
        role: 'owner',
      );
      await tap(tester, key('stay-guests-a1'));
      await tap(tester, key('stay-guest-delete-g1'));
      await tap(tester, key('confirm'));

      // Khách 2 đã dồn lên thành Khách 1: bấm xoá lại không được.
      expect(find.text('Khách 1'), findsOneWidget);
      expect(find.text('Khách 2'), findsNothing);
      expect(find.textContaining('Chưa rõ đã xoá chưa'), findsOneWidget);
      await tester.tap(key('stay-guest-delete-g2'), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(key('confirm'), findsNothing);
      expect(api.calls, ['list a1', 'delete g1', 'list a1']);

      // Xem rồi đóng: danh sách tải lại, xoá được.
      await tap(tester, find.text('Xem'));
      await tap(tester, key('stay-guest-cancel'));
      expect(api.calls.skip(3), ['view g2', 'list a1']);
      expect(find.textContaining('Chưa rõ đã xoá chưa'), findsNothing);
      await tap(tester, key('stay-guest-delete-g2'));
      expect(find.text('Xoá hồ sơ Khách 1?'), findsOneWidget);
    });

    testWidgets(
      'khoá xoá còn sau khi đóng mở lại; Xem chỉ mở khoá đúng khách',
      (tester) async {
        final api = await open(
          tester,
          StayStatus.checkedIn,
          guests: twoGuests()
            ..saved['g3'] = {for (final f in stayGuestFields) f: null}
            ..deleteErrorAfterSave = const ApiException('Mất kết nối'),
          role: 'owner',
        );
        bool canDelete(String id) =>
            tester
                .widget<ButtonStyleButton>(key('stay-guest-delete-$id'))
                .onPressed !=
            null;
        await tap(tester, key('stay-guests-a1'));
        await tap(tester, key('stay-guest-delete-g1'));
        await tap(tester, key('confirm'));
        expect([canDelete('g2'), canDelete('g3')], [false, false]);

        await tap(tester, find.byTooltip('Đóng').last);
        expect(key('stay-guest-g2'), findsNothing);
        await tap(tester, key('stay-guests-a1'));
        expect([canDelete('g2'), canDelete('g3')], [false, false]);
        expect(key('stay-guests-delete-unknown'), findsOneWidget);

        // Xem lỗi thì chưa kiểm tra được: vẫn khoá.
        api.viewError = const ApiException('Mất kết nối');
        await tap(tester, find.text('Xem').first);
        expect([canDelete('g2'), canDelete('g3')], [false, false]);

        api.viewError = null;
        await tap(tester, find.text('Xem').first);
        await tap(tester, key('stay-guest-cancel'));
        expect([canDelete('g2'), canDelete('g3')], [true, false]);
        expect(key('stay-guests-delete-unknown'), findsOneWidget);
      },
    );

    testWidgets('mở từ màn khai lưu trú: nút theo canDelete', (tester) async {
      for (final canDelete in [true, false]) {
        final fake = twoGuests()
          ..pendingResults = [
            PendingDeclarations(
              stays: [
                PendingStay(
                  bookingRoomId: 'a1',
                  bookingCode: 'ABC234',
                  roomCode: '101',
                  checkedInAt: at(-60),
                  checkedOutAt: null,
                  guestCount: 2,
                  guests: const [],
                ),
              ],
              truncated: false,
            ),
          ];
        await tester.pumpWidget(
          MaterialApp(
            home: StayDeclarationScreen(
              api: fake,
              canViewPast: true,
              canDelete: canDelete,
              clock: () => now,
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tap(tester, key('declaration-open-a1'));
        expect(
          key('stay-guest-delete-g1'),
          canDelete ? findsOneWidget : findsNothing,
        );
        await tester.pumpWidget(const SizedBox());
      }
    });

    test('gọi DELETE đúng đường dẫn, 204 không có nội dung', () async {
      final sent = <String>[];
      final api = HttpStayGuestApi(
        ApiClient(
          Uri.parse('https://api.example/'),
          client: MockClient((request) async {
            sent.add('${request.method} ${request.url.path}');
            return http.Response('', 204);
          }),
        ),
      );
      await api.delete('g1');
      expect(sent, ['DELETE /stay-guests/g1']);
    });
  });

  group('màn khai lưu trú', () {
    PendingStay stayOf(String id, String room, List<PendingGuest> guests) =>
        PendingStay(
          bookingRoomId: id,
          bookingCode: 'ABC234',
          roomCode: room,
          checkedInAt: at(-60),
          checkedOutAt: null,
          guestCount: guests.isEmpty ? 0 : 2,
          guests: guests,
        );
    const g2 = PendingGuest(
      id: 'g2',
      position: 2,
      missingFields: ['phone'],
      declarationStatus: 'outdated',
      updatedAt: 'v0',
    );

    Future<void> openScreen(
      WidgetTester tester,
      FakeStayGuestApi fake, {
      bool canViewPast = false,
    }) async {
      tester.view
        ..physicalSize = const Size(800, 1600)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: StayDeclarationScreen(
            api: fake,
            canViewPast: canViewPast,
            clock: () => now,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('phòng chưa nhập ai và người chưa khai; đánh dấu rồi tải lại', (
      tester,
    ) async {
      final fake = FakeStayGuestApi()
        ..pendingResults = [
          PendingDeclarations(
            stays: [
              stayOf('a1', '101', []),
              stayOf('a2', '102', [g2]),
            ],
            truncated: false,
          ),
          PendingDeclarations(
            stays: [stayOf('a1', '101', [])],
            truncated: false,
          ),
        ];
      await openScreen(tester, fake);
      expect(find.text('Chưa nhập khách nào.'), findsOneWidget);
      expect(find.text('Khách 2'), findsOneWidget);
      expect(find.textContaining('cần khai lại'), findsOneWidget);
      expect(find.textContaining('Còn thiếu: Điện thoại'), findsOneWidget);
      // Lễ tân không có lựa chọn khách đã trả phòng.
      expect(key('declarations-past'), findsNothing);

      await tap(tester, key('declaration-declare-g2'));
      expect(fake.calls, ['pending', 'declare g2', 'pending']);
      expect(find.text('Khách 2'), findsNothing);
      expect(key('declaration-stay-a1'), findsOneWidget);
    });

    testWidgets('chủ, quản lý xem được khách đã trả phòng', (tester) async {
      final fake = FakeStayGuestApi();
      await openScreen(tester, fake, canViewPast: true);
      expect(find.text('Không còn ai chưa khai.'), findsOneWidget);
      expect(key('declarations-hidden-note'), findsNothing);
      await tap(tester, key('declarations-past'));
      expect(fake.calls, ['pending', 'pending past']);
      expect(key('declarations-hidden-note'), findsOneWidget);
    });

    testWidgets('tải lỗi thì báo, không giữ danh sách cũ', (tester) async {
      final fake = FakeStayGuestApi()
        ..listError = const ApiException('Không có quyền', statusCode: 403);
      await openScreen(tester, fake);
      expect(key('declarations-error'), findsOneWidget);
      expect(find.text('Không còn ai chưa khai.'), findsNothing);
    });

    testWidgets('chạm ô phòng mở hộp thoại của phòng, đóng thì tải lại', (
      tester,
    ) async {
      final fake = FakeStayGuestApi()
        ..pendingResults = [
          PendingDeclarations(
            stays: [stayOf('a1', '101', [])],
            truncated: false,
          ),
        ];
      await openScreen(tester, fake);
      await tap(tester, key('declaration-open-a1'));
      expect(find.text('Hồ sơ lưu trú · Phòng 101'), findsOneWidget);
      await tap(tester, find.byTooltip('Đóng'));
      expect(fake.calls, ['pending', 'list a1', 'pending']);
    });
  });

  testWidgets('lượt không đến thì không có nút hồ sơ', (tester) async {
    await open(tester, StayStatus.noShow);
    await expectInMenu(tester, key('stay-guests-a1'), findsNothing);
  });

  test('nhật ký có tên tiếng Việt cho thao tác hồ sơ', () {
    expect(auditActionLabels['stay_guest.viewed'], 'Xem hồ sơ lưu trú');
  });
}
