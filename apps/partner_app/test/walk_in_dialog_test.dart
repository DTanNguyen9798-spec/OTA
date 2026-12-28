import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:partner_app/data/api_client.dart';
import 'package:partner_app/data/front_desk_store.dart';
import 'package:partner_app/data/models.dart';
import 'package:partner_app/ui/walk_in_dialog.dart';

import 'fake_api.dart';

void main() {
  late FakeApi api;
  Finder key(String value) => find.byKey(ValueKey(value));

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> open(
    WidgetTester tester, {
    DateTime? clock,
    List<Booking>? bookings,
    Room room = r102,
  }) async {
    tester.view
      ..physicalSize = const Size(800, 1400)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final now = clock ?? DateTime.utc(2026, 12, 12, 15);
    api = FakeApi(bookings: bookings);
    final store = FrontDeskStore(api, clock: () => now);
    addTearDown(store.dispose);
    await store.refresh();
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            key: const ValueKey('open'),
            onPressed: () => showWalkInDialog(context, store, room),
            child: const Text('mở'),
          ),
        ),
      ),
    );
    await tester.tap(key('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('mặc định theo giờ 2 tiếng, giờ ra tính từ bây giờ', (
    tester,
  ) async {
    await open(tester);
    expect(find.text('Khách vãng lai · 102 Standard'), findsOneWidget);
    expect(find.text('Trả phòng lúc 17:00'), findsOneWidget);
    expect(find.textContaining('Phòng có khách lúc'), findsNothing);
  });

  testWidgets('hết phòng: nói rõ đơn giữ chỗ và đơn chưa xếp phòng trùng giờ', (
    tester,
  ) async {
    DateTime at(int hour) => DateTime.utc(2026, 12, 12, hour);
    await open(
      tester,
      bookings: [
        booking('a', [stay('a1', at(15), at(17))], status: BookingStatus.held),
        booking('b', [stay('b1', at(16), at(18))]),
        // Không trùng giờ, đã xếp phòng: không kể.
        booking('c', [stay('c1', at(20), at(22))]),
        booking('d', [stay('d1', at(16), at(18), room: r101)]),
      ],
    );
    api.actionFailure = const ApiException(
      'Hạng phòng đã hết trong khung giờ này',
      statusCode: 409,
      errorCode: 'sold_out',
    );
    await tap(tester, key('walk-in'));
    expect(find.textContaining('1 lượt đang giữ chỗ hạng này'), findsOneWidget);
    expect(find.textContaining('1 lượt đã đặt hạng này'), findsOneWidget);
  });

  testWidgets(
    'hết phòng: đơn vào đúng giờ khách ra cũng được kể, vì còn phút dọn',
    (tester) async {
      DateTime at(int hour, [int minute = 0]) =>
          DateTime.utc(2026, 12, 12, hour, minute);
      await open(
        tester,
        bookings: [
          // Dọn 15 phút: khách mới ra 17:00 thì phòng bận tới hết khối 17:00.
          booking('a', [stay('a1', at(17), at(19), occupiedUntil: at(19, 15))]),
          // Khối sau: không kể.
          booking('b', [
            stay('b1', at(17, 30), at(19), occupiedUntil: at(19, 15)),
          ]),
          // Không có phút dọn: đơn nối giờ không chiếm phòng, không kể.
          booking('c', [stay('c1', at(17), at(19), occupiedUntil: at(19))]),
        ],
      );
      api.actionFailure = const ApiException(
        'Hạng phòng đã hết trong khung giờ này',
        statusCode: 409,
        errorCode: 'sold_out',
      );
      await tap(tester, key('walk-in'));
      expect(find.textContaining('1 lượt đã đặt hạng này'), findsOneWidget);
    },
  );

  testWidgets('đổi số giờ thì giờ ra đổi theo', (tester) async {
    await open(tester);
    await tap(tester, find.text('4 giờ'));
    expect(find.text('Trả phòng lúc 19:00'), findsOneWidget);
    await tap(tester, find.text('1 giờ'));
    expect(find.text('Trả phòng lúc 16:00'), findsOneWidget);
  });

  testWidgets('qua đêm: ẩn chọn số giờ, trả phòng 12:00 hôm sau', (
    tester,
  ) async {
    await open(tester);
    await tap(tester, find.text('Qua đêm'));

    expect(find.text('4 giờ'), findsNothing);
    expect(find.text('Trả phòng lúc 12:00 13/12'), findsOneWidget);

    await tap(tester, key('walk-in'));
    expect(api.calls, ['walkIn r102 night null']);
  });

  testWidgets('qua đêm lúc rạng sáng: trả phòng 12:00 cùng ngày', (
    tester,
  ) async {
    await open(tester, clock: DateTime.utc(2026, 12, 12, 2));
    await tap(tester, find.text('Qua đêm'));
    expect(find.text('Trả phòng lúc 12:00'), findsOneWidget);
  });

  testWidgets('biệt danh toàn khoảng trắng thì không gửi', (tester) async {
    await open(tester);
    await tester.enterText(key('nickname'), '   ');
    await tap(tester, key('walk-in'));
    expect(api.calls, ['walkIn r102 hour null']);
  });

  testWidgets('biệt danh được cắt khoảng trắng hai đầu', (tester) async {
    await open(tester);
    await tester.enterText(key('nickname'), '  Na  ');
    await tap(tester, key('walk-in'));
    expect(api.calls, ['walkIn r102 hour Na']);
  });

  testWidgets('Quay lại đóng hộp, không gọi máy chủ', (tester) async {
    await open(tester);
    await tap(tester, find.text('Quay lại'));
    expect(key('walk-in'), findsNothing);
    expect(api.calls, isEmpty);
  });

  testWidgets('phòng sắp có khách: link xem đơn, mở chi tiết đơn đó', (
    tester,
  ) async {
    final now = DateTime.utc(2026, 12, 12, 15);
    await open(
      tester,
      bookings: [
        booking('a', [
          stay(
            'a1',
            now.add(const Duration(hours: 3)),
            now.add(const Duration(hours: 5)),
            room: r102,
          ),
        ], nickname: 'Mây'),
      ],
    );

    expect(find.text('Phòng có khách lúc 18:00 · xem đơn'), findsOneWidget);
    await tap(tester, find.textContaining('xem đơn'));

    expect(key('walk-in'), findsNothing);
    expect(find.text('Mây'), findsOneWidget);
    expect(find.text('MA-a · Zalo'), findsOneWidget);
  });
}
