import 'package:flutter_test/flutter_test.dart';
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
  bool encryptionAvailable = true;
  ApiException? viewError;

  List<String> _missing(Map<String, String?> p) =>
      stayGuestFields.where((f) => p[f] == null).toList();

  @override
  Future<StayGuestList> list(String bookingRoomId) async {
    calls.add('list $bookingRoomId');
    return StayGuestList(
      guests: [
        for (final MapEntry(:key, :value) in saved.entries)
          StayGuestSummary(id: key, missingFields: _missing(value)),
      ],
      encryptionAvailable: encryptionAvailable,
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
    final id = 'g${saved.length + 1}';
    saved[id] = profile;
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
      stayGuests: fake,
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

  testWidgets('chưa có khoá mã hoá thì khoá nút', (tester) async {
    final fake = FakeStayGuestApi()..encryptionAvailable = false;
    await open(tester, StayStatus.checkedIn, guests: fake);
    await tap(tester, key('stay-guests-a1'));
    expect(
      tester.widget<ButtonStyleButton>(key('stay-guest-add')).onPressed,
      isNull,
    );
  });

  testWidgets('lượt không đến thì không có nút hồ sơ', (tester) async {
    await open(tester, StayStatus.noShow);
    expect(key('stay-guests-a1'), findsNothing);
  });

  test('nhật ký có tên tiếng Việt cho thao tác hồ sơ', () {
    expect(auditActionLabels['stay_guest.viewed'], 'Xem hồ sơ lưu trú');
  });
}
