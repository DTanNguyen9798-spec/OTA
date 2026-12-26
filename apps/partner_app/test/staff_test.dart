import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:partner_app/data/api_client.dart';
import 'package:partner_app/data/front_desk_store.dart';
import 'package:partner_app/data/session.dart';
import 'package:partner_app/data/staff_api.dart';
import 'package:partner_app/ui/audit_log_screen.dart';
import 'package:partner_app/ui/home_shell.dart';
import 'package:partner_app/ui/staff_screen.dart';

import 'fake_api.dart';

StaffAccount account(
  String id,
  String code,
  String role, {
  bool active = true,
  List<String> permissions = const [],
}) => StaffAccount(
  id: id,
  code: code,
  displayName: 'Tên $code',
  role: role,
  isActive: active,
  mustChangePassword: false,
  permissions: permissions,
);

class FakeStaffApi implements StaffApi {
  List<StaffAccount> staff = [
    account('me', 'CHU', 'owner'),
    account('m1', 'QL1', 'manager'),
    account('r1', 'LT1', 'receptionist'),
  ];
  List<AuditRecord> audit = [];
  Object? failList;

  /// Danh sách đọc trước khi chờ [listGate], như phản hồi về muộn.
  bool staleList = false;
  Object? failCreate;
  Object? failReset;
  Completer<void>? listGate;
  final List<String> calls = [];

  @override
  Future<List<StaffAccount>> list() async {
    calls.add('list');
    final now = staff;
    if (listGate != null) {
      await listGate!.future;
      if (staleList) {
        staleList = false;
        return now;
      }
    }
    if (failList != null) throw failList!;
    return staff;
  }

  @override
  Future<({StaffAccount staff, String temporaryPassword})> create({
    required String code,
    required String displayName,
    required String role,
  }) async {
    calls.add('create $code $role');
    if (failCreate != null) throw failCreate!;
    final created = StaffAccount(
      id: 'n$code',
      code: code,
      displayName: displayName,
      role: role,
      isActive: true,
      mustChangePassword: true,
    );
    staff = [...staff, created];
    return (staff: created, temporaryPassword: 'tamthoi12345');
  }

  @override
  Future<StaffAccount> update(
    String id, {
    String? displayName,
    String? role,
    bool? isActive,
  }) async {
    calls.add('update $id $displayName $role $isActive');
    if (needsOwnerReset && role != null) {
      throw const ApiException(
        'Chủ cần đặt lại mật khẩu',
        statusCode: 409,
        errorCode: ownerPasswordResetRequired,
      );
    }
    final old = staff.firstWhere((s) => s.id == id);
    final next = StaffAccount(
      id: id,
      code: old.code,
      displayName: displayName ?? old.displayName,
      role: role ?? old.role,
      isActive: isActive ?? old.isActive,
      mustChangePassword: old.mustChangePassword,
      // Như máy chủ: đổi vai trò hoặc khoá thì thu mọi quyền duyệt.
      permissions: (role != null && role != old.role) || isActive == false
          ? const []
          : old.permissions,
    );
    staff = [for (final s in staff) s.id == id ? next : s];
    return next;
  }

  /// Mật khẩu tạm gần nhất không do Chủ đặt: đòi đặt lại trước khi cấp quyền.
  bool needsOwnerReset = false;

  @override
  Future<StaffAccount> setPermission(
    String id,
    String permission, {
    required bool granted,
  }) async {
    calls.add('permission $id $permission $granted');
    if (needsOwnerReset && granted) {
      throw const ApiException(
        'Chủ cần đặt lại mật khẩu',
        statusCode: 409,
        errorCode: ownerPasswordResetRequired,
      );
    }
    final old = staff.firstWhere((s) => s.id == id);
    final next = StaffAccount(
      id: id,
      code: old.code,
      displayName: old.displayName,
      role: old.role,
      isActive: old.isActive,
      mustChangePassword: old.mustChangePassword,
      permissions: [
        for (final p in staffPermissions)
          if (p == permission ? granted : old.permissions.contains(p)) p,
      ],
    );
    staff = [for (final s in staff) s.id == id ? next : s];
    return next;
  }

  @override
  Future<String> resetPassword(String id) async {
    calls.add('reset $id');
    if (failReset != null) throw failReset!;
    needsOwnerReset = false;
    return 'matkhaumoi99';
  }

  @override
  Future<int> revokeSessions(String id) async {
    calls.add('revoke $id');
    return 2;
  }

  @override
  Future<List<AuditRecord>> auditLog({
    String? before,
    int limit = auditPageSize,
  }) async {
    calls.add('audit $before');
    final start = before == null
        ? 0
        : audit.indexWhere((r) => r.id == before) + 1;
    return audit.skip(start).take(limit).toList();
  }
}

class _SlowReset extends FakeStaffApi {
  final gate = Completer<void>();

  @override
  Future<String> resetPassword(String id) async {
    await gate.future;
    return super.resetPassword(id);
  }
}

const owner = Staff(
  displayName: 'Chủ',
  mustChangePassword: false,
  role: 'owner',
  id: 'me',
);
const manager = Staff(
  displayName: 'QL',
  mustChangePassword: false,
  role: 'manager',
  id: 'm1',
);

Finder key(String k) => find.byKey(ValueKey(k));

void main() {
  test('quyền: chủ mọi vai trò, quản lý chỉ lễ tân, nhật ký chỉ chủ', () {
    Staff s(String? role) =>
        Staff(displayName: 'A', mustChangePassword: false, role: role);
    expect(s('owner').canManageStaff, isTrue);
    expect(s('manager').canManageStaff, isTrue);
    expect(s('receptionist').canManageStaff, isFalse);
    expect(s('accountant').canManageStaff, isFalse);
    expect(s(null).canManageStaff, isFalse);
    expect(staffRoles.where(s('owner').canManageRole), staffRoles);
    expect(staffRoles.where(s('manager').canManageRole), ['receptionist']);
    expect(staffRoles.where(s('receptionist').canManageRole), isEmpty);
    expect(s('owner').canViewAuditLog, isTrue);
    expect(s('manager').canViewAuditLog, isFalse);
    expect(s('owner').canGrantApprovals, isTrue);
    expect(s('owner').canDeleteStayGuests, isTrue);
    for (final role in ['manager', 'receptionist', 'accountant', null]) {
      expect(s(role).canDeleteStayGuests, isFalse);
      expect(s(role).canGrantApprovals, isFalse);
    }
    // "Khách đã ở xong" (StaffPolicy.completeMissedStays, câu 98): chủ, quản lý.
    expect(
      [
        for (final role in [...staffRoles, null])
          if (s(role).canCompleteMissedStays) role,
      ],
      ['owner', 'manager'],
    );
    expect(
      Staff.fromJson({
        'id': 'x',
        'displayName': 'A',
        'mustChangePassword': false,
        'role': 'owner',
      }).id,
      'x',
    );
  });

  test('HTTP: đúng đường dẫn, phương thức, body và trang nhật ký', () async {
    final seen = <String>[];
    final staffJson = {
      'id': 'a',
      'code': 'LT1',
      'displayName': 'Lan',
      'role': 'receptionist',
      'isActive': true,
      'mustChangePassword': true,
    };
    final client = ApiClient(
      Uri.parse('https://api.example/'),
      client: MockClient((request) async {
        seen.add(
          '${request.method} ${request.url.path}'
          '${request.url.query.isEmpty ? '' : '?${request.url.query}'}'
          '${request.body.isEmpty ? '' : ' ${request.body}'}',
        );
        final Object? body = switch (request.url.path) {
          '/staff' when request.method == 'GET' => [staffJson],
          '/staff' => {'staff': staffJson, 'temporaryPassword': 'abc'},
          '/staff/a' => staffJson,
          '/staff/a/reset-password' => {'temporaryPassword': 'xyz'},
          '/staff/a/revoke-sessions' => {'revoked': 3},
          '/staff/a/permissions/approve_payments' => {
            ...staffJson,
            'permissions': request.method == 'PUT'
                ? ['approve_payments']
                : <String>[],
          },
          '/audit-log' => [
            {
              'id': 12,
              'at': '2026-12-15T02:00:00.000Z',
              'action': 'staff.created',
              'actorId': 'b',
              'actorCode': 'CHU',
              'targetType': 'staff',
              'targetId': 'a',
              'details': {'role': 'receptionist'},
            },
          ],
          _ => null,
        };
        return http.Response(
          jsonEncode(body),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }),
    );
    final api = HttpStaffApi(client);
    expect((await api.list()).single.mustChangePassword, isTrue);
    final created = await api.create(
      code: 'LT1',
      displayName: 'Lan',
      role: 'receptionist',
    );
    expect(created.temporaryPassword, 'abc');
    await api.update('a', isActive: false);
    expect(await api.resetPassword('a'), 'xyz');
    expect(await api.revokeSessions('a'), 3);
    expect((await api.list()).single.permissions, isEmpty);
    expect(
      (await api.setPermission(
        'a',
        'approve_payments',
        granted: true,
      )).permissions,
      ['approve_payments'],
    );
    expect(
      (await api.setPermission(
        'a',
        'approve_payments',
        granted: false,
      )).permissions,
      isEmpty,
    );
    final log = await api.auditLog(before: '99');
    expect(log.single.id, '12');
    expect(log.single.actorCode, 'CHU');
    expect(log.single.details['role'], 'receptionist');
    await api.auditLog();
    expect(seen, [
      'GET /staff',
      'POST /staff {"code":"LT1","displayName":"Lan","role":"receptionist"}',
      'PATCH /staff/a {"isActive":false}',
      'POST /staff/a/reset-password',
      'POST /staff/a/revoke-sessions',
      'GET /staff',
      'PUT /staff/a/permissions/approve_payments {}',
      'DELETE /staff/a/permissions/approve_payments',
      'GET /audit-log?limit=50&before=99',
      'GET /audit-log?limit=50',
    ]);
  });

  Future<FakeStaffApi> open(
    WidgetTester tester, {
    Staff me = owner,
    FakeStaffApi? api,
  }) async {
    api ??= FakeStaffApi();
    await tester.pumpWidget(
      MaterialApp(
        home: StaffScreen(api: api, me: me),
      ),
    );
    await tester.pumpAndSettle();
    return api;
  }

  Future<void> menu(WidgetTester tester, String id, String item) async {
    await tester.tap(key('menu-$id'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(item).last);
    await tester.pumpAndSettle();
  }

  testWidgets('chủ thêm nhân viên, mật khẩu tạm hiện một lần', (tester) async {
    final api = await open(tester);
    expect(find.text('CHU · Tên CHU'), findsOneWidget);
    // Không tự sửa tài khoản mình.
    expect(key('menu-me'), findsNothing);
    expect(key('menu-m1'), findsOneWidget);
    await tester.tap(key('addStaff'));
    await tester.pumpAndSettle();
    await tester.enterText(key('staffCode'), 'lt2');
    await tester.enterText(key('staffName'), 'Hoa');
    await tester.pumpAndSettle();
    await tester.tap(key('staffSubmit'));
    await tester.pumpAndSettle();
    expect(api.calls, contains('create LT2 receptionist'));
    expect(find.text('tamthoi12345'), findsOneWidget);
    await tester.tap(key('passwordDone'));
    await tester.pumpAndSettle();
    expect(find.text('tamthoi12345'), findsNothing);
    expect(find.text('LT2 · Hoa'), findsOneWidget);
  });

  testWidgets('đang gửi thì chặn đóng màn; hộp mật khẩu tạm cũng chặn', (
    tester,
  ) async {
    final api = await open(tester, api: _SlowReset());
    await menu(tester, 'm1', 'Đặt lại mật khẩu');
    await tester.tap(key('confirm'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(blocksPop(tester, StaffScreen), isTrue);

    (api as _SlowReset).gate.complete();
    await tester.pumpAndSettle();
    final dialog = tester.element(key('passwordDone'));
    expect(ModalRoute.of(dialog)!.popDisposition, RoutePopDisposition.doNotPop);
    await tester.tap(key('passwordDone'));
    await tester.pumpAndSettle();
    expect(key('passwordDone'), findsNothing);
    expect(blocksPop(tester, StaffScreen), isFalse);
  });

  // Điện thoại dọc và xoay ngang, bàn phím đang mở.
  for (final (size, keyboard) in [
    (const Size(360, 640), 300.0),
    (const Size(740, 360), 200.0),
  ]) {
    for (final editing in [false, true]) {
      testWidgets('hộp ${editing ? 'Sửa' : 'Thêm'} nhân viên $size: '
          'bàn phím mở không tràn', (tester) async {
        tester.view
          ..physicalSize = size
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await open(tester);
        if (editing) {
          await menu(tester, 'm1', 'Sửa tên, vai trò');
        } else {
          await tester.tap(key('addStaff'));
          await tester.pumpAndSettle();
        }
        tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(key('staffSubmit').hitTestable(), findsOneWidget);
        await tester.ensureVisible(key('staffRole'));
        await tester.pumpAndSettle();
        expect(key('staffRole').hitTestable(), findsOneWidget);
      });
    }
  }

  testWidgets('mã sai dạng thì không bấm Thêm được', (tester) async {
    final api = await open(tester);
    await tester.tap(key('addStaff'));
    await tester.pumpAndSettle();
    await tester.enterText(key('staffCode'), '1A');
    await tester.enterText(key('staffName'), 'Hoa');
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(key('staffSubmit')).onPressed, isNull);
    expect(api.calls.where((c) => c.startsWith('create')), isEmpty);
  });

  testWidgets('quản lý chỉ thấy thao tác trên lễ tân, chỉ tạo lễ tân', (
    tester,
  ) async {
    await open(tester, me: manager);
    expect(key('menu-me'), findsNothing);
    expect(key('menu-m1'), findsNothing);
    expect(key('menu-r1'), findsOneWidget);
    await tester.tap(key('addStaff'));
    await tester.pumpAndSettle();
    await tester.tap(key('staffRole'));
    await tester.pumpAndSettle();
    final items = find.byType(DropdownMenuItem<String>);
    expect(
      find.descendant(of: items, matching: find.text('Lễ tân')),
      findsWidgets,
    );
    expect(
      find.descendant(of: items, matching: find.text('Quản lý')),
      findsNothing,
    );
    expect(
      find.descendant(of: items, matching: find.text('Chủ')),
      findsNothing,
    );
  });

  testWidgets('khoá, đặt lại mật khẩu, đăng xuất mọi máy', (tester) async {
    final api = await open(tester);
    await menu(tester, 'r1', 'Khoá tài khoản');
    await tester.tap(find.text('Khoá'));
    await tester.pumpAndSettle();
    expect(api.calls, contains('update r1 null null false'));
    expect(find.textContaining('đã khoá'), findsOneWidget);

    await menu(tester, 'r1', 'Đặt lại mật khẩu');
    await tester.tap(find.text('Đặt lại'));
    await tester.pumpAndSettle();
    expect(find.text('matkhaumoi99'), findsOneWidget);
    await tester.tap(key('passwordDone'));
    await tester.pumpAndSettle();

    await menu(tester, 'r1', 'Đăng xuất mọi máy');
    await tester.tap(find.text('Đăng xuất'));
    await tester.pumpAndSettle();
    expect(api.calls, contains('revoke r1'));
    expect(find.text('Đã đăng xuất 2 phiên của LT1'), findsOneWidget);
  });

  for (final (who, me, warns) in [
    ('chủ', owner, false),
    ('quản lý', manager, true),
  ]) {
    testWidgets('$who đặt lại mật khẩu: báo thu quyền = $warns', (
      tester,
    ) async {
      final api = FakeStaffApi()
        ..staff = [
          account(
            'r1',
            'LT1',
            'receptionist',
            permissions: ['approve_payments'],
          ),
        ];
      await open(tester, me: me, api: api);
      await menu(tester, 'r1', 'Đặt lại mật khẩu');
      expect(
        find.textContaining('sẽ bị thu'),
        warns ? findsOneWidget : findsNothing,
      );
    });
  }

  testWidgets('đổi vai trò phải xác nhận', (tester) async {
    final api = await open(tester);
    await menu(tester, 'r1', 'Sửa tên, vai trò');
    await tester.tap(key('staffRole'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kế toán').last);
    await tester.pumpAndSettle();
    await tester.tap(key('staffSubmit'));
    await tester.pumpAndSettle();
    expect(find.text('Đổi vai trò?'), findsOneWidget);
    await tester.tap(find.text('Đổi'));
    await tester.pumpAndSettle();
    expect(api.calls, contains('update r1 null accountant null'));
  });

  testWidgets('nâng vai trò mà mật khẩu không do Chủ đặt: đặt lại rồi nâng', (
    tester,
  ) async {
    final api = FakeStaffApi()..needsOwnerReset = true;
    await open(tester, api: api);
    api.calls.clear();
    await menu(tester, 'r1', 'Sửa tên, vai trò');
    await tester.tap(key('staffRole'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kế toán').last);
    await tester.pumpAndSettle();
    await tester.tap(key('staffSubmit'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Đổi'));
    await tester.pumpAndSettle();
    expect(find.textContaining('rồi mới đổi vai trò được'), findsOneWidget);
    await tester.tap(find.text('Đặt lại và đổi vai trò'));
    await tester.pumpAndSettle();
    expect(find.text('matkhaumoi99'), findsOneWidget);
    await tester.tap(key('passwordDone'));
    await tester.pumpAndSettle();
    expect(api.calls, [
      'update r1 null accountant null',
      'reset r1',
      'update r1 null accountant null',
    ]);
    expect(api.staff.firstWhere((s) => s.id == 'r1').role, 'accountant');
  });

  testWidgets('thêm gặp lỗi mạng: tải lại danh sách, báo chưa rõ kết quả', (
    tester,
  ) async {
    final api = FakeStaffApi()
      ..failCreate = const ApiException('Không kết nối được máy chủ.');
    await open(tester, api: api);
    api.calls.clear();
    await tester.tap(key('addStaff'));
    await tester.pumpAndSettle();
    await tester.enterText(key('staffCode'), 'LT2');
    await tester.enterText(key('staffName'), 'Hoa');
    await tester.pumpAndSettle();
    await tester.tap(key('staffSubmit'));
    await tester.pumpAndSettle();
    expect(api.calls, ['create LT2 receptionist', 'list']);
    expect(find.textContaining('Danh sách đã được tải lại'), findsOneWidget);
    expect(find.textContaining('"Đặt lại mật khẩu" cho LT2'), findsOneWidget);
  });

  testWidgets('mật khẩu tạm hiện trước khi tải lại danh sách', (tester) async {
    final api = await open(tester);
    api.calls.clear();
    // Tải lại treo: mật khẩu vẫn phải hiện ngay.
    api.listGate = Completer();
    await menu(tester, 'r1', 'Đặt lại mật khẩu');
    await tester.tap(find.text('Đặt lại'));
    await tester.pumpAndSettle();
    expect(find.text('matkhaumoi99'), findsOneWidget);
    expect(api.calls, ['reset r1']);
    await tester.tap(key('passwordDone'));
    await tester.pump();
    expect(api.calls, ['reset r1', 'list']);
    api.listGate!.complete();
    await tester.pumpAndSettle();

    api.calls.clear();
    api.listGate = Completer();
    await tester.tap(key('addStaff'));
    await tester.pumpAndSettle();
    await tester.enterText(key('staffCode'), 'LT2');
    await tester.enterText(key('staffName'), 'Hoa');
    await tester.pumpAndSettle();
    await tester.tap(key('staffSubmit'));
    await tester.pumpAndSettle();
    expect(find.text('tamthoi12345'), findsOneWidget);
    expect(api.calls, ['create LT2 receptionist']);
    api.listGate!.complete();
  });

  testWidgets('tải lại lỗi khi đã có danh sách: báo lỗi, giữ danh sách cũ', (
    tester,
  ) async {
    final api = await open(tester);
    api.failList = const ApiException('Không kết nối được máy chủ.');
    await menu(tester, 'r1', 'Đặt lại mật khẩu');
    await tester.tap(find.text('Đặt lại'));
    await tester.pumpAndSettle();
    await tester.tap(key('passwordDone'));
    await tester.pumpAndSettle();
    expect(key('reloadError'), findsOneWidget);
    expect(find.text('LT1 · Tên LT1'), findsOneWidget);
    api.failList = null;
    await tester.tap(find.text('Thử lại'));
    await tester.pumpAndSettle();
    expect(key('reloadError'), findsNothing);
  });

  testWidgets('chưa rõ kết quả và tải lại cũng lỗi: không nói đã tải lại', (
    tester,
  ) async {
    final api = await open(tester);
    api
      ..failCreate = const ApiException('Không kết nối được máy chủ.')
      ..failList = const ApiException('Không kết nối được máy chủ.');
    await tester.tap(key('addStaff'));
    await tester.pumpAndSettle();
    await tester.enterText(key('staffCode'), 'LT2');
    await tester.enterText(key('staffName'), 'Hoa');
    await tester.pumpAndSettle();
    await tester.tap(key('staffSubmit'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Danh sách đã được tải lại'), findsNothing);
    expect(find.textContaining('tải lại danh sách cũng không'), findsOneWidget);
    expect(find.textContaining('"Đặt lại mật khẩu" cho LT2'), findsOneWidget);
  });

  testWidgets('máy chủ từ chối thì báo lỗi, không tải lại', (tester) async {
    final api = FakeStaffApi()
      ..failReset = const ApiException(
        'Tài khoản không có quyền làm việc này.',
        statusCode: 403,
      );
    await open(tester, api: api);
    api.calls.clear();
    await menu(tester, 'r1', 'Đặt lại mật khẩu');
    await tester.tap(find.text('Đặt lại'));
    await tester.pumpAndSettle();
    expect(api.calls, ['reset r1']);
    expect(find.text('Tài khoản không có quyền làm việc này.'), findsOneWidget);
    expect(find.textContaining('Chưa rõ'), findsNothing);
  });

  testWidgets('thêm nhận dữ liệu sai dạng: chưa rõ kết quả, tải lại', (
    tester,
  ) async {
    final api = FakeStaffApi()..failCreate = TypeError();
    await open(tester, api: api);
    api.calls.clear();
    await tester.tap(key('addStaff'));
    await tester.pumpAndSettle();
    await tester.enterText(key('staffCode'), 'LT2');
    await tester.enterText(key('staffName'), 'Hoa');
    await tester.pumpAndSettle();
    await tester.tap(key('staffSubmit'));
    await tester.pumpAndSettle();
    expect(api.calls, ['create LT2 receptionist', 'list']);
    expect(
      find.textContaining('Dữ liệu từ máy chủ không đúng'),
      findsOneWidget,
    );
    expect(find.textContaining('Danh sách đã được tải lại'), findsOneWidget);
    expect(find.textContaining('"Đặt lại mật khẩu" cho LT2'), findsOneWidget);
  });

  testWidgets('đặt lại mật khẩu nhận dữ liệu sai dạng: báo đặt lại lần nữa', (
    tester,
  ) async {
    final api = FakeStaffApi()..failReset = const FormatException('x');
    await open(tester, api: api);
    api.calls.clear();
    await menu(tester, 'r1', 'Đặt lại mật khẩu');
    await tester.tap(find.text('Đặt lại'));
    await tester.pumpAndSettle();
    expect(api.calls, ['reset r1', 'list']);
    expect(find.textContaining('Danh sách đã được tải lại'), findsOneWidget);
    expect(find.textContaining('có thể đã được đặt lại'), findsOneWidget);
    expect(find.textContaining('cho LT1 lần nữa'), findsOneWidget);
  });

  testWidgets('tải danh sách lỗi thì thử lại được; dữ liệu hỏng không vỡ', (
    tester,
  ) async {
    final api = FakeStaffApi()..failList = TypeError();
    await open(tester, api: api);
    expect(
      find.textContaining('Dữ liệu từ máy chủ không đúng'),
      findsOneWidget,
    );
    api.failList = null;
    await tester.tap(find.text('Thử lại'));
    await tester.pumpAndSettle();
    expect(find.text('LT1 · Tên LT1'), findsOneWidget);
  });

  testWidgets('đổi quyền lúc đang tải lại: danh sách cũ về muộn không đè', (
    tester,
  ) async {
    final api = await open(tester);
    api
      ..staleList = true
      ..listGate = Completer();
    final reload = tester
        .widget<RefreshIndicator>(find.byType(RefreshIndicator))
        .onRefresh();
    await tester.pump();
    await tester.tap(key('perm-r1-approve_payments'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cấp quyền'));
    await tester.pumpAndSettle();
    final lists = api.calls.where((c) => c == 'list').length;
    api.listGate!.complete();
    await reload;
    await tester.pumpAndSettle();
    // Đọc lại, không bỏ luôn: có thể có nhân viên mới trong danh sách.
    expect(api.calls.where((c) => c == 'list'), hasLength(lists + 1));
    expect(
      tester.widget<SwitchListTile>(key('perm-r1-approve_payments')).value,
      isTrue,
    );
  });

  testWidgets('màn bị gỡ lúc đang tải thì không vỡ', (tester) async {
    final api = FakeStaffApi()..listGate = Completer();
    await tester.pumpWidget(
      MaterialApp(
        home: StaffScreen(api: api, me: owner),
      ),
    );
    await tester.pumpWidget(const SizedBox());
    api.listGate!.complete();
    await tester.pumpAndSettle();
  });

  testWidgets('nhật ký: tên thao tác dễ đọc, xem trang cũ hơn', (tester) async {
    final api = FakeStaffApi()
      ..audit = [
        for (var i = 60; i > 0; i--)
          AuditRecord(
            id: '$i',
            at: DateTime.utc(2026, 12, 15, 9, 5),
            action: i == 60 ? 'staff.password_reset' : 'thao_tac.moi',
            actorCode: i == 60 ? 'CHU' : null,
          ),
      ];
    await tester.pumpWidget(MaterialApp(home: AuditLogScreen(api: api)));
    await tester.pumpAndSettle();
    expect(find.text('Đặt lại mật khẩu'), findsOneWidget);
    expect(find.textContaining('15/12 09:05 · CHU'), findsOneWidget);
    expect(api.calls, ['audit null']);
    await tester.scrollUntilVisible(key('auditMore'), 200);
    await tester.tap(key('auditMore'));
    await tester.pumpAndSettle();
    expect(api.calls, ['audit null', 'audit 11']);
    await tester.scrollUntilVisible(find.text('Hết nhật ký.'), 200);
  });

  test('nhật ký: có tên cho sửa bảng giá và sửa giờ đơn đã chốt', () {
    expect(auditActionLabels['hotel.room_rate_updated'], 'Sửa bảng giá phòng');
    expect(auditActionLabels['hotel.room_rate_deleted'], 'Xoá giá hạng phòng');
    expect(auditActionLabels['hotel.rate_rule_created'], 'Thêm giá riêng');
    expect(auditActionLabels['hotel.rate_rule_updated'], 'Sửa giá riêng');
    expect(auditActionLabels['hotel.rate_rule_deleted'], 'Xoá giá riêng');
    expect(auditActionLabels['staff.permission_granted'], 'Cấp quyền duyệt');
    expect(auditActionLabels['staff.permission_revoked'], 'Thu quyền duyệt');
    expect(auditActionLabels['booking.amended'], 'Sửa giờ đơn đã chốt');
    expect(
      auditActionLabels['hotel.guest_anonymous_updated'],
      'Bật/tắt ẩn danh khách',
    );
  });

  test('nhật ký: có tên cho ghi giá thật và khoản đã thu', () {
    expect(auditActionLabels['booking.price_updated'], 'Ghi giá thật');
    expect(auditActionLabels['payment.recorded'], 'Ghi khoản đã thu');
    expect(auditActionLabels['payment.corrected'], 'Sửa khoản đã thu');
    expect(auditActionLabels['payment.reviewed'], 'Duyệt chuyển khoản');
    expect(
      auditActionLabels['payment.review_reopened'],
      'Chờ duyệt lại chuyển khoản',
    );
    expect(auditActionLabels['inbound_email.handled'], 'Đã xử lý thư đến');
    expect(
      auditActionLabels['inbound_email.raw_viewed'],
      'Đọc thư gốc của kênh',
    );
  });

  Future<void> openShell(WidgetTester tester, String role) async {
    final auth = AuthController(
      api: ApiClient(
        Uri.parse('https://api.example/'),
        client: MockClient(
          (_) async => http.Response(
            jsonEncode({
              'id': 'me',
              'displayName': 'A',
              'mustChangePassword': false,
              'role': role,
            }),
            200,
            headers: {'content-type': 'application/json'},
          ),
        ),
      ),
      storage: MemoryStorage(
        jsonEncode({'token': 't', 'expiresAt': '2999-01-01T00:00:00Z'}),
      ),
    );
    await auth.restore();
    final store = FrontDeskStore(
      FakeApi(),
      clock: () => DateTime.utc(2026, 12, 15),
    );
    await store.refresh();
    await tester.pumpWidget(
      MaterialApp(
        home: HomeShell(
          store: store,
          auth: auth,
          ring: () {},
          staffApi: FakeStaffApi(),
        ),
      ),
    );
  }

  testWidgets('home: nút nhân viên và nhật ký ẩn theo vai trò', (tester) async {
    await openShell(tester, 'receptionist');
    expect(key('staffManage'), findsNothing);
    expect(key('auditLog'), findsNothing);
    await openShell(tester, 'manager');
    await tester.pump();
    expect(key('staffManage'), findsOneWidget);
    expect(key('auditLog'), findsNothing);
    await openShell(tester, 'owner');
    await tester.pump();
    expect(key('auditLog'), findsOneWidget);
    // Thanh bên thấp (800×600): mục cuối nhóm phải cuộn mới thấy.
    await tester.ensureVisible(key('auditLog'));
    await tester.pumpAndSettle();
    await tester.tap(key('auditLog'));
    await tester.pumpAndSettle();
    expect(find.byType(AuditLogScreen), findsOneWidget);
  });

  testWidgets('chủ bật quyền duyệt phải xác nhận, tắt thì làm ngay', (
    tester,
  ) async {
    final api = await open(tester);
    // Không có công tắc cho Chủ (đã có mọi quyền), kể cả chính mình.
    expect(key('perm-me-approve_payments'), findsNothing);
    expect(key('perm-m1-approve_payments'), findsOneWidget);
    expect(key('perm-r1-approve_channel_bookings'), findsOneWidget);
    SwitchListTile tile(String k) => tester.widget<SwitchListTile>(key(k));
    expect(tile('perm-r1-approve_payments').value, isFalse);

    await tester.tap(key('perm-r1-approve_payments'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Cấp quyền "Duyệt chuyển khoản"'), findsOne);
    await tester.tap(find.text('Quay lại'));
    await tester.pumpAndSettle();
    expect(api.calls.where((c) => c.startsWith('permission')), isEmpty);
    expect(tile('perm-r1-approve_payments').value, isFalse);

    await tester.tap(key('perm-r1-approve_payments'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cấp quyền'));
    await tester.pumpAndSettle();
    expect(api.calls, contains('permission r1 approve_payments true'));
    expect(tile('perm-r1-approve_payments').value, isTrue);
    expect(tile('perm-r1-approve_channel_bookings').value, isFalse);

    await tester.tap(key('perm-r1-approve_payments'));
    await tester.pumpAndSettle();
    expect(api.calls, contains('permission r1 approve_payments false'));
    expect(tile('perm-r1-approve_payments').value, isFalse);
  });

  testWidgets('mật khẩu do người khác đặt: Chủ đặt lại rồi mới cấp quyền', (
    tester,
  ) async {
    final api = FakeStaffApi()..needsOwnerReset = true;
    await open(tester, api: api);
    Future<void> ask() async {
      await tester.tap(key('perm-r1-approve_payments'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cấp quyền'));
      await tester.pumpAndSettle();
    }

    await ask();
    await tester.tap(find.text('Quay lại'));
    await tester.pumpAndSettle();
    expect(api.calls, isNot(contains('reset r1')));

    api.calls.clear();
    await ask();
    await tester.tap(find.text('Đặt lại và cấp quyền'));
    await tester.pumpAndSettle();
    expect(find.text('matkhaumoi99'), findsOneWidget);
    await tester.tap(key('passwordDone'));
    await tester.pumpAndSettle();
    expect(api.calls, [
      'permission r1 approve_payments true',
      'reset r1',
      'permission r1 approve_payments true',
    ]);
    expect(
      tester.widget<SwitchListTile>(key('perm-r1-approve_payments')).value,
      isTrue,
    );
  });

  testWidgets('quản lý không thấy công tắc quyền duyệt', (tester) async {
    await open(tester, me: manager);
    expect(find.byType(SwitchListTile), findsNothing);
  });

  testWidgets(
    'khoá tài khoản báo sẽ thu quyền; tài khoản khoá không cấp được',
    (tester) async {
      final api = FakeStaffApi()
        ..staff = [
          account('me', 'CHU', 'owner'),
          account(
            'r1',
            'LT1',
            'receptionist',
            permissions: ['approve_payments'],
          ),
          account('r2', 'LT2', 'receptionist', active: false),
        ];
      await open(tester, api: api);
      SwitchListTile tile(String k) => tester.widget<SwitchListTile>(key(k));
      expect(tile('perm-r2-approve_payments').onChanged, isNull);
      expect(tile('perm-r1-approve_payments').onChanged, isNotNull);

      await menu(tester, 'r1', 'Khoá tài khoản');
      expect(find.textContaining('Duyệt chuyển khoản) sẽ bị thu'), findsOne);
      await tester.tap(find.text('Khoá'));
      await tester.pumpAndSettle();
      expect(tile('perm-r1-approve_payments').value, isFalse);
      expect(tile('perm-r1-approve_payments').onChanged, isNull);
    },
  );
}
