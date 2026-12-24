import 'dart:convert';
import 'dart:io';

import 'package:admin_web/data/admin_api.dart';
import 'package:admin_web/data/api_client.dart';
import 'package:admin_web/ui/audit_log_screen.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'fakes.dart';

PlatformAuditEntry entry(
  int id, {
  String action = 'area.created',
  String? actorCode = 'QTHT',
}) => PlatformAuditEntry(
  id: '$id',
  at: DateTime(2026, 12, 24, 8, 5),
  action: action,
  actorCode: actorCode,
  targetType: 'area',
  targetId: 'a$id',
);

Future<void> pump(WidgetTester tester, AdminApi api) async {
  // Đủ cao để dựng hết hai trang.
  tester.view.physicalSize = const Size(1200, 12000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(body: AuditLogScreen(api: api)),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  test('gọi đúng đường dẫn và đọc đúng trường', () async {
    final urls = <Uri>[];
    final api = HttpAdminApi(
      ApiClient(
        Uri.parse('http://x/api/'),
        client: MockClient((request) async {
          urls.add(request.url);
          return http.Response(
            jsonEncode([
              {
                'id': '7',
                'at': '2026-12-24T01:02:00.000Z',
                'action': 'platform_admin.granted',
                'actorCode': null,
                'targetType': null,
                'targetId': null,
              },
            ]),
            200,
          );
        }),
      ),
    );
    final row = (await api.auditLog()).single;
    await api.auditLog(before: '7');
    expect(urls.first.path, '/api/platform/audit-log');
    expect(urls.first.queryParameters, {'limit': '50'});
    expect(urls.last.queryParameters, {'limit': '50', 'before': '7'});
    expect(row.at, DateTime.utc(2026, 12, 24, 1, 2));
    expect(row.actorCode, isNull);
  });

  testWidgets('hiện hành động, giờ, người làm, đối tượng', (tester) async {
    final api = FakeAdminApi()
      ..auditList.addAll([
        entry(2),
        entry(1, action: 'moi.chua_co_ten', actorCode: null),
      ]);
    await pump(tester, api);
    Finder text(String value) => find.textContaining(value, findRichText: true);
    expect(find.text('Thêm khu vực'), findsOneWidget);
    expect(text('24/12/2026 08:05 · QTHT'), findsWidgets);
    expect(text('Khu vực: a2'), findsWidgets);
    expect(find.text('moi.chua_co_ten'), findsOneWidget);
    expect(text('Lệnh trên máy chủ'), findsWidgets);
    expect(find.byKey(const ValueKey('moreAudit')), findsNothing);
  });

  testWidgets('UUID rút gọn, chép được bản đầy đủ; mã đọc được giữ nguyên', (
    tester,
  ) async {
    const id = '1b4e28ba-2fa1-11d2-883f-0016d3cca427';
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final api = FakeAdminApi()
      ..auditList.addAll([
        PlatformAuditEntry(
          id: '2',
          at: DateTime(2026, 12, 24),
          action: 'area.created',
          actorCode: 'QTHT',
          targetType: 'area',
          targetId: id,
        ),
        entry(1),
      ]);
    await pump(tester, api);
    expect(
      find.textContaining('Khu vực: 1b4e28ba…', findRichText: true),
      findsWidgets,
    );
    expect(find.textContaining(id, findRichText: true), findsNothing);
    expect(find.byKey(const ValueKey('copyTarget-1')), findsNothing);
    expect(find.byTooltip('Chép mã đầy đủ: $id'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('copyTarget-2')));
    await tester.pumpAndSettle();
    expect(copied, id);
  });

  testWidgets('mọi hành động backend ghi đều có tên', (tester) async {
    final source = File('../backend/src/platform/platform-audit.service.ts')
        .readAsStringSync();
    final union = source
        .split('type PlatformAuditAction =')[1]
        .split(';')
        .first;
    final actions = [
      for (final m in RegExp("'([^']+)'").allMatches(union)) m[1]!,
    ];
    expect(actions, contains('hotel.created'));
    final api = FakeAdminApi()
      ..auditList.addAll([
        for (final (i, action) in actions.indexed) entry(i, action: action),
      ]);
    await pump(tester, api);
    for (final action in actions) {
      expect(find.text(action), findsNothing, reason: 'thiếu tên: $action');
    }
    expect(find.text('Tạo khách sạn'), findsOneWidget);
  });

  testWidgets('xem cũ hơn: nối trang sau; lỗi thì giữ dòng đã có', (
    tester,
  ) async {
    final more = find.byKey(const ValueKey('moreAudit'));
    final api = FakeAdminApi()
      ..auditList.addAll([for (var i = 60; i > 0; i--) entry(i)]);
    await pump(tester, api);
    expect(find.byType(Card), findsNWidgets(50));

    api.failNext = const ApiException('Hỏng mạng');
    await tester.tap(more);
    await tester.pumpAndSettle();
    expect(find.text('Hỏng mạng'), findsOneWidget);
    expect(find.byType(Card), findsNWidgets(50));

    await tester.tap(more);
    await tester.pumpAndSettle();
    expect(api.calls.last, 'list audit 11');
    expect(find.text('Hỏng mạng'), findsNothing);
    expect(find.byType(Card), findsNWidgets(60));
    expect(more, findsNothing);
  });

  testWidgets('lỗi lần đầu thì báo, tải lại được', (tester) async {
    final api = FakeAdminApi()..failNext = const ApiException('Hỏng mạng');
    await pump(tester, api);
    expect(find.text('Hỏng mạng'), findsOneWidget);
    expect(find.text('Chưa có thao tác nào.'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('reloadAudit')));
    await tester.pumpAndSettle();
    expect(find.text('Chưa có thao tác nào.'), findsOneWidget);
  });
}
