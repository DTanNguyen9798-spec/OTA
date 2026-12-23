import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:partner_app/data/api_client.dart';
import 'package:partner_app/data/front_desk_store.dart';
import 'package:partner_app/data/models.dart';
import 'package:partner_app/ui/room_picker.dart';

import 'fake_api.dart';

void main() {
  final now = DateTime.utc(2026, 12, 12, 15);
  DateTime at(int minutes) => now.add(Duration(minutes: minutes));
  Finder key(String value) => find.byKey(ValueKey(value));

  Room? picked;
  var closed = false;

  /// Mở hộp chọn phòng cho lượt `a1` của đơn `a` trong [fake].
  Future<void> open(
    WidgetTester tester,
    FakeApi fake,
    PickPurpose purpose,
  ) async {
    tester.view
      ..physicalSize = const Size(800, 1200)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = FrontDeskStore(fake, clock: () => now);
    addTearDown(store.dispose);
    await store.refresh();
    final stay = store.booking('a')!.stays.first;
    picked = null;
    closed = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            key: const ValueKey('open'),
            onPressed: () async {
              picked = await showDialog<Room>(
                context: context,
                builder: (_) =>
                    RoomPicker(store: store, stay: stay, purpose: purpose),
              );
              closed = true;
            },
            child: const Text('mở'),
          ),
        ),
      ),
    );
    await tester.tap(key('open'));
    await tester.pumpAndSettle();
  }

  bool enabled(WidgetTester tester) =>
      tester.widget<FilledButton>(key('pick-room')).onPressed != null;

  Booking inHouse(Room room, {int from = -60, int to = 30}) => booking('x', [
    stay('x1', at(from), at(to), room: room, status: StayStatus.checkedIn),
  ]);

  testWidgets('cùng hạng đứng trước, khác hạng ghi kèm tên hạng', (
    tester,
  ) async {
    await open(
      tester,
      FakeApi(
        bookings: [
          booking('a', [stay('a1', at(0), at(120))]),
        ],
      ),
      PickPurpose.checkIn,
    );

    expect(find.text('Check-in vào phòng nào?'), findsOneWidget);
    expect(find.text('Hạng Standard'), findsOneWidget);
    expect(find.text('102'), findsOneWidget);
    expect(find.text('202'), findsOneWidget);
    expect(find.text('Khác hạng đã đặt'), findsOneWidget);
    expect(find.text('101 Deluxe'), findsOneWidget);
    // Chưa chọn thì chưa bấm được, và không tự chọn hộ.
    expect(find.text('Check-in'), findsOneWidget);
    expect(enabled(tester), isFalse);
  });

  testWidgets('chọn phòng thì nút ghi mã phòng và trả về đúng phòng', (
    tester,
  ) async {
    await open(
      tester,
      FakeApi(
        bookings: [
          booking('a', [stay('a1', at(0), at(120))]),
        ],
      ),
      PickPurpose.checkIn,
    );
    await tester.tap(key('pick-202'));
    await tester.pumpAndSettle();
    expect(find.text('Check-in 202'), findsOneWidget);
    expect(enabled(tester), isTrue);

    await tester.tap(key('pick-room'));
    await tester.pumpAndSettle();
    expect(picked, r202);
  });

  testWidgets('bỏ phòng đang có khách, phòng ngừng dùng', (tester) async {
    const off = Room(id: 'r303', code: '303', type: standard, active: false);
    await open(
      tester,
      FakeApi(
        rooms: [r101, r102, r202, off],
        bookings: [
          booking('a', [stay('a1', at(0), at(120))]),
          inHouse(r102),
        ],
      ),
      PickPurpose.checkIn,
    );

    expect(key('pick-102'), findsNothing);
    expect(key('pick-303'), findsNothing);
    expect(key('pick-202'), findsOneWidget);
  });

  testWidgets('hết phòng cùng hạng thì báo, vẫn còn phòng khác hạng', (
    tester,
  ) async {
    await open(
      tester,
      FakeApi(
        rooms: [r101],
        bookings: [
          booking('a', [stay('a1', at(0), at(120))]),
        ],
      ),
      PickPurpose.checkIn,
    );

    expect(find.text('Hết phòng trống trong khung giờ này'), findsOneWidget);
    expect(key('pick-101'), findsOneWidget);
    expect(find.text('101 Deluxe'), findsOneWidget);
  });

  testWidgets('đổi phòng: chọn sẵn phòng đã xếp, đổi được sang phòng khác', (
    tester,
  ) async {
    await open(
      tester,
      FakeApi(
        bookings: [
          booking('a', [stay('a1', at(60), at(180), room: r102)]),
        ],
      ),
      PickPurpose.assign,
    );

    expect(find.text('Xếp phòng 102'), findsOneWidget);
    expect(enabled(tester), isTrue);
    await tester.tap(key('pick-202'));
    await tester.pumpAndSettle();
    await tester.tap(key('pick-room'));
    await tester.pumpAndSettle();
    expect(picked, r202);
  });

  testWidgets('phòng đã xếp đang bận: báo và không tự chọn phòng khác', (
    tester,
  ) async {
    await open(
      tester,
      FakeApi(
        bookings: [
          booking('a', [stay('a1', at(0), at(120), room: r102)]),
          inHouse(r102),
        ],
      ),
      PickPurpose.checkIn,
    );

    expect(find.text('Phòng 102 đã xếp hiện chưa vào được.'), findsOneWidget);
    expect(enabled(tester), isFalse);
  });

  testWidgets('chuyển phòng: không liệt kê phòng đang ở, không báo phòng xếp', (
    tester,
  ) async {
    await open(
      tester,
      FakeApi(
        bookings: [
          booking('a', [
            stay(
              'a1',
              at(-30),
              at(90),
              room: r101,
              status: StayStatus.checkedIn,
            ),
          ]),
        ],
      ),
      PickPurpose.move,
    );

    expect(find.text('Chuyển sang phòng nào?'), findsOneWidget);
    expect(key('pick-101'), findsNothing);
    expect(find.textContaining('đã xếp hiện chưa vào được'), findsNothing);
    await tester.tap(key('pick-102'));
    await tester.pumpAndSettle();
    expect(find.text('Chuyển 102'), findsOneWidget);
  });

  testWidgets('gợi ý phòng khách cùng tên đang ở, không chọn hộ', (
    tester,
  ) async {
    final fake = FakeApi(
      bookings: [
        booking('a', [stay('a1', at(60), at(180))]),
      ],
    )..suggestions['a1'] = ['r202'];
    await open(tester, fake, PickPurpose.assign);

    expect(fake.suggestedFor, ['a1']);
    expect(
      find.text(
        'Gợi ý: 202 (khách cùng tên đang hoặc sắp ở). Kiểm tra lại trước khi chọn.',
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: key('pick-202'), matching: find.byIcon(Icons.star)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: key('pick-102'), matching: find.byIcon(Icons.star)),
      findsNothing,
    );
    expect(enabled(tester), isFalse);
  });

  testWidgets('phòng gợi ý đang bận thì không gợi ý', (tester) async {
    final fake = FakeApi(
      bookings: [
        booking('a', [stay('a1', at(0), at(120))]),
        inHouse(r202),
      ],
    )..suggestions['a1'] = ['r202'];
    await open(tester, fake, PickPurpose.checkIn);

    expect(key('room-suggestion'), findsNothing);
    expect(find.byIcon(Icons.star), findsNothing);
  });

  testWidgets('không tải được gợi ý thì vẫn chọn phòng bình thường', (
    tester,
  ) async {
    final fake = FakeApi(
      bookings: [
        booking('a', [stay('a1', at(60), at(180))]),
      ],
    )..suggestionFailure = const ApiException('hỏng');
    await open(tester, fake, PickPurpose.assign);

    expect(key('room-suggestion'), findsNothing);
    await tester.tap(key('pick-202'));
    await tester.pumpAndSettle();
    expect(find.text('Xếp phòng 202'), findsOneWidget);
  });

  testWidgets('đã xếp phòng hoặc chuyển phòng thì không hỏi gợi ý', (
    tester,
  ) async {
    final assigned = FakeApi(
      bookings: [
        booking('a', [stay('a1', at(60), at(180), room: r102)]),
      ],
    );
    await open(tester, assigned, PickPurpose.assign);
    expect(assigned.suggestedFor, isEmpty);

    final moving = FakeApi(
      bookings: [
        booking('a', [
          stay('a1', at(-30), at(90), room: r101, status: StayStatus.checkedIn),
        ]),
      ],
    );
    await open(tester, moving, PickPurpose.move);
    expect(moving.suggestedFor, isEmpty);
  });

  testWidgets('Quay lại đóng hộp và không trả phòng nào', (tester) async {
    await open(
      tester,
      FakeApi(
        bookings: [
          booking('a', [stay('a1', at(60), at(180), room: r102)]),
        ],
      ),
      PickPurpose.assign,
    );
    await tester.tap(find.text('Quay lại'));
    await tester.pumpAndSettle();

    expect(closed, isTrue);
    expect(picked, isNull);
  });
}
