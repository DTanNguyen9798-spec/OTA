import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:partner_app/data/api_client.dart';
import 'package:partner_app/data/front_desk_store.dart';
import 'package:partner_app/data/models.dart';
import 'package:partner_app/data/session.dart';
import 'package:partner_app/ui/channel_booking_dialog.dart';
import 'package:partner_app/ui/home_shell.dart';

import 'fake_api.dart';

const walkInChannel = SaleChannel(
  code: 'walk_in',
  name: 'Tại quầy',
  hasExternalCode: false,
);
const g2jOff = SaleChannel(
  code: 'g2j',
  name: 'G2J',
  hasExternalCode: true,
  nonRefundableAllowed: false,
);
const directChannel = SaleChannel(
  code: 'direct',
  name: 'App',
  hasExternalCode: false,
);

void main() {
  final now = DateTime.utc(2026, 12, 12, 15);
  var current = now;
  late FakeApi api;
  late FrontDeskStore store;
  Finder key(String value) => find.byKey(ValueKey(value));
  const network = ApiException('Mất kết nối');
  const conflict = ApiException(
    'Mã đơn của kênh đã có ở một booking khác',
    statusCode: 409,
  );

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> open(
    WidgetTester tester, {
    List<SaleChannel>? channels,
    DateTime? clock,
    List<RoomTypeAvailability>? availability,
    String? role,
  }) async {
    current = clock ?? now;
    tester.view
      ..physicalSize = const Size(800, 1600)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    api = FakeApi(
      channels:
          channels ?? [g2jChannel, zaloChannel, walkInChannel, directChannel],
    );
    if (availability != null) api.availabilityList = availability;
    store = FrontDeskStore(
      api,
      clock: () => current,
      role: role == null ? null : () => role,
    );
    addTearDown(store.dispose);
    await store.refresh();
    await tester.pumpWidget(
      MaterialApp(
        // Như main.dart.
        locale: const Locale('vi'),
        supportedLocales: const [Locale('vi')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              key: const ValueKey('open'),
              onPressed: () => showChannelBookingDialog(context, store),
              child: const Text('mở'),
            ),
          ),
        ),
      ),
    );
    await tap(tester, key('open'));
  }

  Future<void> fill(WidgetTester tester, {String channel = 'zalo'}) async {
    await tap(tester, key('channel-$channel'));
    await tap(tester, key('more-STANDARD'));
  }

  List<String> writes() =>
      api.calls.where((c) => !c.startsWith('acknowledge')).toList();

  const window =
      '2026-12-12T15:30:00.000Z 2026-12-12T17:30:00.000Z'; // 15:30 + 2 giờ

  group('store', () {
    test(
      'kênh nhập tay: bỏ walk_in và direct; chưa tải được thì null',
      () async {
        api = FakeApi(
          channels: [g2jChannel, walkInChannel, zaloChannel, directChannel],
        );
        store = FrontDeskStore(api, clock: () => now);
        expect(store.entryChannels, isNull);
        await store.refresh();
        expect(store.entryChannels!.map((c) => c.code), ['g2j', 'zalo']);
        store.dispose();
      },
    );

    test('giờ ra: theo giờ cộng số giờ, qua đêm và theo ngày trả 12:00', () {
      store = FrontDeskStore(FakeApi(), clock: () => now);
      final evening = DateTime.utc(2026, 12, 20, 21);
      expect(
        store.stayEnd(StayType.hour, evening, hours: 3),
        DateTime.utc(2026, 12, 21),
      );
      expect(
        store.stayEnd(StayType.night, evening),
        DateTime.utc(2026, 12, 21, 12),
      );
      expect(
        store.stayEnd(StayType.night, DateTime.utc(2026, 12, 21, 1)),
        DateTime.utc(2026, 12, 21, 12),
      );
      expect(
        store.stayEnd(StayType.day, DateTime.utc(2026, 12, 20, 14), nights: 3),
        DateTime.utc(2026, 12, 23, 12),
      );
      // Khách vãng lai giữ nguyên cách tính cũ.
      expect(store.walkInEnd(StayType.night), DateTime.utc(2026, 12, 13, 12));
      store.dispose();
    });
  });

  testWidgets(
    'kênh nhắn tin: không có ô mã, giữ chỗ rồi xác nhận, đóng và báo mã',
    (tester) async {
      await open(tester);
      expect(key('channel-walk_in'), findsNothing);
      expect(key('channel-direct'), findsNothing);
      expect(find.text('Trả phòng lúc 17:30'), findsOneWidget);

      await fill(tester);
      expect(key('externalCode'), findsNothing);
      await tester.enterText(key('nickname'), '  Bé Na ');
      await tap(tester, key('save'));

      expect(writes(), [
        'hold zalo rt-std hour $window Bé Na',
        'confirm h1 null',
      ]);
      expect(find.byType(ChannelBookingDialog), findsNothing);
      expect(find.text('Đã lưu đơn MA-h1'), findsOneWidget);
    },
  );

  testWidgets('kênh cấp mã: nhập mã, gửi kèm lúc xác nhận', (tester) async {
    await open(tester);
    await fill(tester, channel: 'g2j');
    await tester.enterText(key('externalCode'), ' ab-12 ');
    await tap(tester, key('save'));
    expect(writes(), ['hold g2j rt-std hour $window null', 'confirm h1 ab-12']);
  });

  testWidgets('hạng hết phòng không chọn được; đổi khung giờ thì hỏi lại', (
    tester,
  ) async {
    await open(tester);
    await tap(tester, key('channel-zalo'));
    await tap(tester, key('more-DELUXE'));
    expect(
      tester.widget<FilledButton>(key('save')).onPressed,
      isNull,
      reason: 'chưa chọn được hạng',
    );
    expect(find.text('Deluxe · hết'), findsOneWidget);

    await tap(tester, find.text('Qua đêm'));
    expect(api.availabilityAsked.last, (
      DateTime.utc(2026, 12, 12, 15, 30),
      DateTime.utc(2026, 12, 13, 12),
    ));
    await tap(tester, find.text('Theo ngày'));
    await tap(tester, key('moreNights'));
    expect(find.text('Trả phòng lúc 12:00 14/12'), findsOneWidget);
  });

  RoomTypeAvailability roomType(String code, int available) =>
      RoomTypeAvailability(
        roomTypeId: 'rt-${code.toLowerCase()}',
        code: code,
        name: code[0] + code.substring(1).toLowerCase(),
        available: available,
      );

  testWidgets('nhiều phòng: 2 Standard + 1 Luxury là một đơn', (tester) async {
    await open(
      tester,
      availability: [
        roomType('STANDARD', 2),
        roomType('DELUXE', 0),
        roomType('LUXURY', 3),
      ],
    );
    await tap(tester, key('channel-zalo'));
    await tap(tester, key('more-STANDARD'));
    await tap(tester, key('more-STANDARD'));
    await tap(tester, key('more-LUXURY'));
    expect(
      tester.widget<IconButton>(key('more-STANDARD')).onPressed,
      isNull,
      reason: 'Standard chỉ còn 2',
    );
    expect(find.text('Tổng 3 phòng'), findsOneWidget);

    await tap(tester, key('save'));
    expect(writes(), [
      'hold zalo rt-standard+rt-standard+rt-luxury hour $window null',
      'confirm h1 null',
    ]);
    expect(store.booking('h1')!.stays, hasLength(3));
    expect(find.text('Đã lưu đơn MA-h1 (3 phòng)'), findsOneWidget);
  });

  testWidgets(
    'đổi khung giờ làm hạng thiếu phòng: không tự bớt, báo và chặn lưu',
    (tester) async {
      await open(tester);
      await tap(tester, key('channel-zalo'));
      await tap(tester, key('more-STANDARD'));
      await tap(tester, key('more-STANDARD'));
      api.availabilityList = [
        const RoomTypeAvailability(
          roomTypeId: 'rt-std',
          code: 'STANDARD',
          name: 'Standard',
          available: 1,
        ),
      ];
      await tap(tester, find.text('Qua đêm'));
      expect(find.textContaining('chỉ còn 1 phòng'), findsOneWidget);
      expect(tester.widget<FilledButton>(key('save')).onPressed, isNull);

      await tap(tester, key('less-STANDARD'));
      expect(key('roomsError'), findsNothing);
      await tap(tester, key('save'));
      expect(writes().first, startsWith('hold zalo rt-std night '));
      expect(find.text('Đã lưu đơn MA-h1'), findsOneWidget);
    },
  );

  testWidgets('một đơn tối đa 20 phòng như máy chủ', (tester) async {
    await open(tester, availability: [roomType('STANDARD', 30)]);
    for (var i = 0; i < 20; i++) {
      await tap(tester, key('more-STANDARD'));
    }
    expect(find.text('Tổng 20 phòng'), findsOneWidget);
    expect(tester.widget<IconButton>(key('more-STANDARD')).onPressed, isNull);
  });

  testWidgets('bấm hai lần liền chỉ giữ chỗ một lần', (tester) async {
    await open(tester);
    await fill(tester);
    final slow = Completer<void>();
    api.holdGate = slow.future;
    await tester.tap(key('save'));
    await tester.pump();
    expect(tester.widget<FilledButton>(key('save')).onPressed, isNull);
    await tester.tap(key('save'), warnIfMissed: false);
    await tester.pump();
    expect(writes(), ['hold zalo rt-std hour $window null']);
    slow.complete();
    await tester.pumpAndSettle();
    expect(writes(), ['hold zalo rt-std hour $window null', 'confirm h1 null']);
  });

  testWidgets(
    'mã trùng: giữ nguyên đơn đang giữ, sửa mã rồi xác nhận lại đúng đơn đó',
    (tester) async {
      await open(tester);
      await fill(tester, channel: 'g2j');
      await tester.enterText(key('externalCode'), 'AB-12');
      api.confirmFailure = conflict;
      await tap(tester, key('save'));
      expect(find.text('Chưa thực hiện được'), findsOneWidget);
      await tap(tester, find.text('Đã hiểu'));

      expect(key('held'), findsOneWidget);
      expect(
        tester.widget<TextField>(key('nickname')).enabled,
        isFalse,
        reason: 'đã giữ chỗ thì không sửa được nội dung đơn',
      );
      api.confirmFailure = null;
      await tester.enterText(key('externalCode'), 'AB-13');
      await tap(tester, key('save'));
      expect(writes(), [
        'hold g2j rt-std hour $window null',
        'confirm h1 AB-12',
        'confirm h1 AB-13',
      ]);
      expect(find.byType(ChannelBookingDialog), findsNothing);
    },
  );

  testWidgets(
    'mất mạng lúc giữ chỗ mà máy chủ đã ghi: không tự nhận đơn, báo xem danh sách',
    (tester) async {
      await open(tester);
      await fill(tester);
      api
        ..holdFailure = network
        ..failAfterWrite = true;
      await tap(tester, key('save'));
      // Quầy khác có thể vừa nhập đơn giống hệt: app không đoán, không xác nhận gì.
      expect(writes(), ['hold zalo rt-std hour $window null']);
      expect(find.textContaining('đơn đang giữ giống hệt'), findsOneWidget);
      await tap(tester, find.text('Đã hiểu'));
      expect(key('held'), findsNothing);
      expect(find.byType(ChannelBookingDialog), findsOneWidget);
    },
  );

  testWidgets(
    'mất mạng lúc giữ chỗ mà máy chủ chưa ghi: báo lỗi, bấm lại thì giữ chỗ',
    (tester) async {
      await open(tester);
      await fill(tester);
      api.holdFailure = network;
      await tap(tester, key('save'));
      expect(find.textContaining('Chưa rõ thao tác'), findsOneWidget);
      await tap(tester, find.text('Đã hiểu'));
      expect(key('held'), findsNothing);

      api.holdFailure = null;
      await tap(tester, key('save'));
      expect(writes(), [
        'hold zalo rt-std hour $window null',
        'hold zalo rt-std hour $window null',
        'confirm h1 null',
      ]);
    },
  );

  testWidgets('mất mạng lúc xác nhận mà máy chủ đã ghi: coi như xong', (
    tester,
  ) async {
    await open(tester);
    await fill(tester);
    api
      ..confirmFailure = network
      ..failAfterWrite = true;
    await tap(tester, key('save'));
    expect(find.text('Chưa thực hiện được'), findsNothing);
    expect(find.byType(ChannelBookingDialog), findsNothing);
    expect(store.booking('h1')!.status, BookingStatus.confirmed);
  });

  testWidgets(
    'xác nhận chưa rõ, máy chủ thực ra đã xác nhận: "Bỏ đơn" không huỷ, báo lại',
    (tester) async {
      await open(tester);
      await fill(tester);
      api.confirmFailure = network;
      await tap(tester, key('save'));
      await tap(tester, find.text('Đã hiểu'));
      // Lần xác nhận bị mất mạng tới máy chủ muộn.
      api.setStatus('h1', BookingStatus.confirmed);
      await tap(tester, key('close'));
      expect(writes(), [
        'hold zalo rt-std hour $window null',
        'confirm h1 null',
        'release h1',
      ]);
      expect(store.booking('h1')!.status, BookingStatus.confirmed);
      expect(find.byType(ChannelBookingDialog), findsNothing);
      expect(find.textContaining('đã được xác nhận trước đó'), findsOneWidget);
    },
  );

  testWidgets('hết phiên trong lúc bỏ đơn: không gỡ nhầm màn bên dưới', (
    tester,
  ) async {
    await open(tester);
    await fill(tester, channel: 'g2j');
    api.confirmFailure = conflict;
    await tap(tester, key('save'));
    await tap(tester, find.text('Đã hiểu'));
    final gate = api.releaseGate = Completer<void>();
    await tester.ensureVisible(key('close'));
    await tester.tap(key('close'));
    await tester.pump();
    // Như main.dart khi phiên hết: gỡ hộp thoại, hiệu ứng đóng còn đang chạy.
    tester
        .state<NavigatorState>(find.byType(Navigator))
        .popUntil((route) => route.isFirst);
    gate.complete();
    await tester.pump();
    expect(find.byType(ChannelBookingDialog), findsOneWidget);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(ChannelBookingDialog), findsNothing);
    expect(key('open'), findsOneWidget);
  });

  testWidgets('xác nhận bị từ chối rõ ràng thì "Bỏ đơn" nhả giữ chỗ', (
    tester,
  ) async {
    await open(tester);
    await fill(tester, channel: 'g2j');
    api.confirmFailure = conflict;
    await tap(tester, key('save'));
    await tap(tester, find.text('Đã hiểu'));
    await tap(tester, key('close'));
    expect(writes().last, 'release h1');
    expect(store.booking('h1')!.status, BookingStatus.cancelled);
    expect(find.byType(ChannelBookingDialog), findsNothing);
    expect(find.text('Chưa thực hiện được'), findsNothing);
  });

  testWidgets(
    'bỏ giữ chỗ lỗi (kể cả lỗi lạ): đóng màn, báo giữ chỗ tự hết hạn',
    (tester) async {
      await open(tester);
      await fill(tester, channel: 'g2j');
      api.confirmFailure = conflict;
      await tap(tester, key('save'));
      await tap(tester, find.text('Đã hiểu'));
      api.releaseFailure = network;
      await tap(tester, key('close'));
      expect(find.byType(ChannelBookingDialog), findsNothing);
      expect(find.textContaining('Chưa bỏ được giữ chỗ'), findsOneWidget);
      expect(store.booking('h1')!.status, BookingStatus.held);
    },
  );

  testWidgets(
    'mất mạng cả lúc xác nhận lẫn lúc bỏ đơn: không hứa giữ chỗ tự hết hạn',
    (tester) async {
      await open(tester);
      await fill(tester);
      api.confirmFailure = network;
      await tap(tester, key('save'));
      await tap(tester, find.text('Đã hiểu'));
      api.releaseFailure = network;
      await tap(tester, key('close'));
      expect(find.byType(ChannelBookingDialog), findsNothing);
      expect(find.textContaining('Chưa rõ đơn'), findsOneWidget);
      expect(find.textContaining('không nhập lại'), findsOneWidget);
      expect(find.textContaining('Chưa bỏ được giữ chỗ'), findsNothing);
    },
  );

  testWidgets(
    'giữ chỗ cũ hết hạn rồi giữ lại: không còn nhắc lần xác nhận mất mạng trước',
    (tester) async {
      await open(tester);
      await fill(tester);
      api.confirmFailure = network;
      await tap(tester, key('save'));
      await tap(tester, find.text('Đã hiểu'));
      api
        ..setStatus('h1', BookingStatus.expired)
        ..confirmFailure = conflict;
      await tap(tester, key('save'));
      await tap(tester, find.text('Đã hiểu'));
      // Giữ chỗ mới, bị từ chối rõ ràng.
      await tap(tester, key('save'));
      await tap(tester, find.text('Đã hiểu'));
      api.releaseFailure = network;
      await tap(tester, key('close'));
      expect(find.textContaining('Chưa bỏ được giữ chỗ'), findsOneWidget);
      expect(find.textContaining('Chưa rõ đơn'), findsNothing);
    },
  );

  testWidgets(
    'bỏ đơn mất phản hồi nhưng danh sách cho thấy đã xác nhận: báo đúng',
    (tester) async {
      await open(tester);
      await fill(tester);
      api.confirmFailure = network;
      await tap(tester, key('save'));
      await tap(tester, find.text('Đã hiểu'));
      api
        ..setStatus('h1', BookingStatus.confirmed)
        ..releaseFailure = network;
      await tap(tester, key('close'));
      expect(find.textContaining('đã được xác nhận trước đó'), findsOneWidget);
    },
  );

  /// Chọn ngày (và giờ) vào như lễ tân gõ tay.
  Future<void> pickStart(WidgetTester tester, DateTime start) async {
    await tap(tester, key('pickDate'));
    await tap(tester, find.byTooltip('Chuyển sang chế độ nhập'));
    await tester.enterText(
      find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.hintText == 'ngày/tháng/năm',
      ),
      '${start.day}/${start.month}/${start.year}',
    );
    await tap(tester, find.text('OK'));
    await tap(tester, key('pickTime'));
    // Hộp giờ kiểu mặt đồng hồ: trả thẳng giờ như khi bấm OK.
    Navigator.of(tester.element(find.byType(TimePickerDialog)))
        .pop(TimeOfDay.fromDateTime(start));
    await tester.pumpAndSettle();
  }

  testWidgets('giờ vào vừa qua 1 phút, giờ ra còn: cảnh báo, vẫn lưu được', (
    tester,
  ) async {
    await open(tester);
    await fill(tester);
    // Đúng phút giờ vào 15:30 thì chưa tính là qua.
    current = DateTime.utc(2026, 12, 12, 15, 30, 59);
    await tester.pump(const Duration(seconds: 30));
    expect(key('lateEntry'), findsNothing);
    // Màn mở lâu: cảnh báo tự hiện, không cần chạm.
    current = DateTime.utc(2026, 12, 12, 15, 31);
    await tester.pump(const Duration(seconds: 30));
    expect(
      find.textContaining('Giờ vào đã qua (15:30), vẫn lưu được'),
      findsOneWidget,
    );
    await tap(tester, key('save'));
    expect(writes(), ['hold zalo rt-std hour $window null', 'confirm h1 null']);
    expect(find.byType(ChannelBookingDialog), findsNothing);
  });

  testWidgets('giờ ra vừa qua: kiểm lúc bấm gửi, không giữ chỗ', (
    tester,
  ) async {
    await open(tester);
    await fill(tester);
    current = DateTime.utc(2026, 12, 12, 17, 29);
    await tester.pump(const Duration(seconds: 30));
    expect(key('windowError'), findsNothing);
    expect(tester.widget<FilledButton>(key('save')).onPressed, isNotNull);

    // Đúng giờ ra 17:30 là hết giờ, như máy chủ lúc nhận phòng.
    current = DateTime.utc(2026, 12, 12, 17, 30);
    await tap(tester, key('save'));
    expect(find.textContaining('Giờ ra 17:30 đã qua'), findsWidgets);
    expect(writes(), isEmpty);
    await tap(tester, find.text('Đã hiểu'));
    expect(key('lateEntry'), findsNothing);
    expect(tester.widget<FilledButton>(key('save')).onPressed, isNull);
  });

  testWidgets('qua đêm vào tối hôm qua, ra trưa nay: chọn được và lưu được', (
    tester,
  ) async {
    await open(tester, clock: DateTime.utc(2026, 12, 13, 8));
    await fill(tester);
    await tap(tester, find.text('Qua đêm'));
    await pickStart(tester, DateTime.utc(2026, 12, 12, 22));
    expect(
      find.textContaining('Giờ vào đã qua (22:00 12/12), vẫn lưu được'),
      findsOneWidget,
    );
    expect(key('shortStay'), findsNothing);
    await tap(tester, key('save'));
    expect(writes(), [
      'hold zalo rt-std night '
          '2026-12-12T22:00:00.000Z 2026-12-13T12:00:00.000Z null',
      'confirm h1 null',
    ]);
  });

  testWidgets('theo giờ vào tối hôm qua, đã ra: chặn và nói rõ giờ ra', (
    tester,
  ) async {
    await open(tester, clock: DateTime.utc(2026, 12, 13, 8));
    await fill(tester);
    await pickStart(tester, DateTime.utc(2026, 12, 12, 22));
    expect(find.textContaining('Giờ ra 00:00 đã qua'), findsOneWidget);
    expect(tester.widget<FilledButton>(key('save')).onPressed, isNull);
  });

  testWidgets('theo ngày: lùi ngày vào được bằng số đêm', (tester) async {
    await open(tester);
    await tap(tester, find.text('Theo ngày'));
    await tap(tester, key('moreNights'));
    await tap(tester, key('pickDate'));
    expect(
      tester.widget<DatePickerDialog>(find.byType(DatePickerDialog)).firstDate,
      DateUtils.dateOnly(now.subtract(const Duration(days: 2))),
    );
  });

  testWidgets(
    'bớt số đêm sau khi lùi ngày: báo giờ ra đã qua, vẫn mở được lịch',
    (tester) async {
      await open(tester, clock: DateTime.utc(2026, 12, 12, 8));
      await fill(tester);
      await tap(tester, find.text('Theo ngày'));
      await tap(tester, key('moreNights'));
      await pickStart(tester, DateTime.utc(2026, 12, 10, 14));
      expect(key('lateEntry'), findsOneWidget);
      expect(tester.widget<FilledButton>(key('save')).onPressed, isNotNull);

      await tap(tester, key('fewerNights'));
      expect(find.textContaining('Giờ ra 12:00 11/12 đã qua'), findsOneWidget);
      expect(tester.widget<FilledButton>(key('save')).onPressed, isNull);
      // Ngày vào 10/12 nay sớm hơn ngày chọn được: lịch mở ở ngày sớm nhất, không vỡ.
      await tap(tester, key('pickDate'));
      final picker = tester.widget<DatePickerDialog>(
        find.byType(DatePickerDialog),
      );
      expect(picker.firstDate, DateTime(2026, 12, 11));
      expect(picker.initialDate, DateTime(2026, 12, 11));
    },
  );

  testWidgets('sau nửa đêm, qua đêm vào 23:00: gợi ý tối qua, không tự đổi', (
    tester,
  ) async {
    await open(tester, clock: DateTime.utc(2026, 12, 13, 0, 10));
    await fill(tester);
    await tap(tester, find.text('Qua đêm'));
    // Giờ vào mặc định 00:30 đã đúng đêm nay, không gợi ý.
    expect(key('lastNight'), findsNothing);

    await pickStart(tester, DateTime.utc(2026, 12, 13, 23));
    expect(key('lastNight'), findsOneWidget);
    expect(find.text('13/12/2026'), findsOneWidget);
    // Theo giờ thì không gợi ý.
    await tap(tester, find.text('Theo giờ'));
    expect(key('lastNight'), findsNothing);
    await tap(tester, find.text('Qua đêm'));

    await tap(tester, key('pickLastNight'));
    expect(key('lastNight'), findsNothing);
    expect(find.text('12/12/2026'), findsOneWidget);
    expect(api.availabilityAsked.last, (
      DateTime.utc(2026, 12, 12, 23),
      DateTime.utc(2026, 12, 13, 12),
    ));
    await tap(tester, key('save'));
    expect(
      writes().first,
      'hold zalo rt-std night '
      '2026-12-12T23:00:00.000Z 2026-12-13T12:00:00.000Z null',
    );
  });

  testWidgets('từ 6 giờ sáng: qua đêm vào tối nay thì không gợi ý tối qua', (
    tester,
  ) async {
    await open(tester, clock: DateTime.utc(2026, 12, 13, 5, 59));
    await tap(tester, find.text('Qua đêm'));
    await pickStart(tester, DateTime.utc(2026, 12, 13, 23));
    expect(key('lastNight'), findsOneWidget);
    current = DateTime.utc(2026, 12, 13, 6);
    await tester.pump(const Duration(seconds: 30));
    expect(key('lastNight'), findsNothing);
  });

  testWidgets('đang giữ chỗ mà giờ ra đã qua: chặn xác nhận, vẫn bỏ được đơn', (
    tester,
  ) async {
    await open(tester);
    await fill(tester, channel: 'g2j');
    api.confirmFailure = conflict;
    await tap(tester, key('save'));
    await tap(tester, find.text('Đã hiểu'));
    api.confirmFailure = null;
    final before = writes().length;

    // Bấm đúng lúc vừa hết giờ, màn chưa kịp vẽ lại.
    current = DateTime.utc(2026, 12, 12, 17, 30);
    await tap(tester, key('save'));
    expect(find.textContaining('Bấm "Bỏ đơn" để nhả phòng'), findsWidgets);
    expect(writes(), hasLength(before));
    await tap(tester, find.text('Đã hiểu'));
    expect(key('windowError'), findsOneWidget);
    expect(tester.widget<FilledButton>(key('save')).onPressed, isNull);

    await tap(tester, key('close'));
    expect(writes().last, 'release h1');
    expect(find.byType(ChannelBookingDialog), findsNothing);
  });

  testWidgets(
    'qua đêm vào sớm: cảnh báo giờ ra quá gần; theo ngày mặc định 14:00',
    (tester) async {
      await open(tester, clock: DateTime.utc(2026, 12, 12, 11));
      await tap(tester, find.text('Qua đêm'));
      expect(find.text('Trả phòng lúc 12:00'), findsOneWidget);
      expect(key('shortStay'), findsOneWidget);
      expect(find.textContaining('30 phút'), findsOneWidget);

      await tap(tester, find.text('Theo ngày'));
      expect(find.text('14:00'), findsOneWidget);
      expect(find.text('Trả phòng lúc 12:00 13/12'), findsOneWidget);
      expect(key('shortStay'), findsNothing);
    },
  );

  testWidgets('chọn ngày: không vượt khoảng danh sách đơn đã tải', (
    tester,
  ) async {
    await open(tester);
    await tap(tester, key('pickDate'));
    final picker = tester.widget<DatePickerDialog>(
      find.byType(DatePickerDialog),
    );
    // Lùi được một ngày cho khách vào từ tối hôm trước.
    expect(
      picker.firstDate,
      DateUtils.dateOnly(now.subtract(const Duration(days: 1))),
    );
    expect(
      picker.lastDate,
      DateUtils.dateOnly(
        now.add(FrontDeskStore.listAhead - const Duration(days: 31)),
      ),
    );
  });

  testWidgets('giữ chỗ đã hết hạn: lần bấm sau giữ chỗ lại', (tester) async {
    await open(tester);
    await fill(tester);
    api.confirmFailure = const ApiException(
      'Đã hết thời gian giữ chỗ',
      statusCode: 409,
    );
    // Máy chủ đã nhả giữ chỗ trước khi xác nhận tới.
    api.beforeConfirm = (id) => api.setStatus(id, BookingStatus.expired);
    await tap(tester, key('save'));
    expect(find.textContaining('Bấm "Lưu đơn" để giữ chỗ lại'), findsOneWidget);
    await tap(tester, find.text('Đã hiểu'));
    expect(key('held'), findsNothing);

    api
      ..confirmFailure = null
      ..beforeConfirm = null;
    await tap(tester, key('save'));
    expect(writes(), [
      'hold zalo rt-std hour $window null',
      'confirm h1 null',
      'hold zalo rt-std hour $window null',
      'confirm h2 null',
    ]);
  });

  group('không hoàn tiền lúc nhập', () {
    test('chủ, quản lý, lễ tân; không có kênh direct, walk_in', () {
      for (final (role, channel, can) in [
        ('owner', 'g2j', true),
        ('manager', 'zalo', true),
        ('receptionist', 'g2j', true),
        ('accountant', 'g2j', false),
        (null, 'g2j', false),
        ('owner', 'direct', false),
        ('owner', 'walk_in', false),
      ]) {
        final s = FrontDeskStore(FakeApi(), clock: () => now, role: () => role);
        expect(
          s.canMarkNonRefundableChannel(channel),
          can,
          reason: '$role $channel',
        );
        s.dispose();
      }
    });

    testWidgets('Chủ tắt giữa chừng: đơn đã lưu, báo rõ là chưa đánh dấu', (
      tester,
    ) async {
      await open(tester, role: 'receptionist');
      await fill(tester, channel: 'g2j');
      await tap(tester, key('nonRefundable'));
      api
        ..channelList.replaceRange(0, api.channelList.length, [g2jOff])
        ..nonRefundableFailure = const ApiException(
          'Chủ khách sạn không bật không hoàn tiền cho kênh này',
          statusCode: 409,
        );
      await tap(tester, key('save'));
      expect(writes().last, 'non-refundable h1 true');
      expect(
        find.textContaining(
          'chưa đánh dấu được không hoàn tiền: Chủ khách sạn',
        ),
        findsOneWidget,
      );
    });

    testWidgets('kênh Chủ không bật: không có ô, không gửi đánh dấu', (
      tester,
    ) async {
      await open(tester, role: 'owner', channels: [g2jOff, zaloChannel]);
      await fill(tester, channel: 'zalo');
      await tap(tester, key('nonRefundable'));
      // Đã tích ở Zalo rồi đổi sang kênh không bật.
      await tap(tester, key('channel-g2j'));
      expect(key('nonRefundable'), findsNothing);
      await tap(tester, key('save'));
      expect(writes(), [
        'hold g2j rt-std hour $window null',
        'confirm h1 null',
      ]);
    });

    testWidgets(
      'chủ: chưa chọn kênh thì chưa hiện ô; không tích thì không gửi',
      (tester) async {
        await open(tester, role: 'owner');
        expect(key('nonRefundable'), findsNothing);
        await fill(tester, channel: 'g2j');
        expect(key('nonRefundable'), findsOneWidget);
        await tap(tester, key('save'));
        expect(writes(), [
          'hold g2j rt-std hour $window null',
          'confirm h1 null',
        ]);
        expect(find.text('Đã lưu đơn MA-h1'), findsOneWidget);
      },
    );

    testWidgets(
      'quản lý tích ô: xác nhận xong mới đánh dấu, báo trong tin lưu',
      (tester) async {
        await open(tester, role: 'manager');
        await fill(tester, channel: 'g2j');
        await tap(tester, key('nonRefundable'));
        await tap(tester, key('save'));
        expect(writes(), [
          'hold g2j rt-std hour $window null',
          'confirm h1 null',
          'non-refundable h1 true',
        ]);
        expect(find.byType(ChannelBookingDialog), findsNothing);
        expect(find.text('Đã lưu đơn MA-h1, không hoàn tiền'), findsOneWidget);
        expect(store.booking('h1')!.nonRefundable, isTrue);
      },
    );

    testWidgets(
      'xác nhận bị từ chối: chưa đánh dấu; bấm lại thì xác nhận rồi đánh dấu',
      (tester) async {
        await open(tester, role: 'owner');
        await fill(tester, channel: 'g2j');
        await tap(tester, key('nonRefundable'));
        api.confirmFailure = conflict;
        await tap(tester, key('save'));
        await tap(tester, find.text('Đã hiểu'));
        expect(writes(), [
          'hold g2j rt-std hour $window null',
          'confirm h1 null',
        ]);

        api.confirmFailure = null;
        await tap(tester, key('save'));
        expect(writes(), [
          'hold g2j rt-std hour $window null',
          'confirm h1 null',
          'confirm h1 null',
          'non-refundable h1 true',
        ]);
        expect(find.byType(ChannelBookingDialog), findsNothing);
      },
    );

    testWidgets(
      'đánh dấu bị từ chối: đơn đã lưu, đóng màn, báo rõ, không tạo đơn lại',
      (tester) async {
        await open(tester, role: 'owner');
        await fill(tester, channel: 'g2j');
        await tap(tester, key('nonRefundable'));
        api.nonRefundableFailure = const ApiException(
          'Không có quyền',
          statusCode: 403,
        );
        await tap(tester, key('save'));
        expect(find.byType(ChannelBookingDialog), findsNothing);
        expect(
          find.textContaining(
            'Đã lưu đơn MA-h1, nhưng chưa đánh dấu được không hoàn tiền',
          ),
          findsOneWidget,
        );
        expect(find.textContaining('Không nhập lại đơn này'), findsOneWidget);
        expect(find.text('Đã lưu đơn MA-h1'), findsOneWidget);
        await tap(tester, find.text('Đã hiểu'));
        expect(writes(), [
          'hold g2j rt-std hour $window null',
          'confirm h1 null',
          'non-refundable h1 true',
        ]);
        expect(store.booking('h1')!.status, BookingStatus.confirmed);
        expect(store.booking('h1')!.nonRefundable, isFalse);
      },
    );

    testWidgets(
      'nhiều phòng, đánh dấu chưa rõ kết quả mà máy chủ chưa ghi: báo chưa rõ',
      (tester) async {
        await open(
          tester,
          role: 'owner',
          availability: [roomType('STANDARD', 2), roomType('LUXURY', 1)],
        );
        await tap(tester, key('channel-zalo'));
        await tap(tester, key('more-STANDARD'));
        await tap(tester, key('more-LUXURY'));
        await tap(tester, key('nonRefundable'));
        api.nonRefundableFailure = network;
        await tap(tester, key('save'));
        expect(find.byType(ChannelBookingDialog), findsNothing);
        expect(
          find.textContaining(
            'Đã lưu đơn MA-h1 (2 phòng), nhưng chưa rõ đã đánh dấu',
          ),
          findsOneWidget,
        );
        expect(writes(), [
          'hold zalo rt-standard+rt-luxury hour $window null',
          'confirm h1 null',
          'non-refundable h1 true',
        ]);
        expect(store.booking('h1')!.stays, hasLength(2));
      },
    );

    testWidgets('đánh dấu mất mạng nhưng máy chủ đã ghi: coi như xong', (
      tester,
    ) async {
      await open(tester, role: 'owner');
      await fill(tester, channel: 'g2j');
      await tap(tester, key('nonRefundable'));
      api
        ..nonRefundableFailure = network
        ..failAfterWrite = true;
      await tap(tester, key('save'));
      expect(find.text('Chưa thực hiện được'), findsNothing);
      expect(find.text('Đã lưu đơn MA-h1, không hoàn tiền'), findsOneWidget);
      expect(store.booking('h1')!.nonRefundable, isTrue);
    });
  });

  testWidgets('chưa tải được danh sách kênh: không lưu được, có nút tải lại', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(800, 1600)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    api = FakeApi()..channelFailure = network;
    store = FrontDeskStore(api, clock: () => now);
    addTearDown(store.dispose);
    await store.refresh();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: ChannelBookingDialog(store: store)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Chưa tải được danh sách kênh.'), findsOneWidget);
    await tap(tester, key('more-STANDARD'));
    expect(tester.widget<FilledButton>(key('save')).onPressed, isNull);

    api.channelFailure = null;
    await tap(tester, find.text('Tải lại'));
    expect(key('channel-zalo'), findsOneWidget);
  });

  testWidgets('không tải được phòng trống: báo lỗi, thử lại được', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(800, 1600)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    api = FakeApi()..availabilityFailure = network;
    store = FrontDeskStore(api, clock: () => now);
    addTearDown(store.dispose);
    await store.refresh();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: ChannelBookingDialog(store: store)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Mất kết nối'), findsOneWidget);
    api.availabilityFailure = null;
    await tap(tester, find.text('Thử lại'));
    expect(key('type-STANDARD'), findsOneWidget);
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
    final desk = FrontDeskStore(FakeApi(), clock: () => now);
    addTearDown(desk.dispose);
    await desk.refresh();
    await tester.pumpWidget(
      MaterialApp(
        home: HomeShell(store: desk, auth: auth, ring: () {}),
      ),
    );
    await tester.pump();
  }

  testWidgets('nút "Nhập đơn kênh": kế toán không thấy, lễ tân mở được', (
    tester,
  ) async {
    await openShell(tester, 'accountant');
    expect(key('channelBooking'), findsNothing);
    await openShell(tester, 'receptionist');
    expect(key('channelBooking'), findsOneWidget);
    await tester.tap(key('channelBooking'));
    await tester.pumpAndSettle();
    expect(find.byType(ChannelBookingDialog), findsOneWidget);
  });

  testWidgets('gõ tay ngày: gợi ý và cách đọc đều là ngày trước tháng', (
    tester,
  ) async {
    await open(tester);
    await tap(tester, key('pickDate'));
    await tap(tester, find.byTooltip('Chuyển sang chế độ nhập'));
    final field = find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.hintText == 'ngày/tháng/năm',
    );
    expect(field, findsOneWidget);
    final next = current.add(const Duration(days: 1));
    await tester.enterText(field, '${next.day}/${next.month}/${next.year}');
    await tap(tester, find.text('OK'));
    String two(int n) => n.toString().padLeft(2, '0');
    expect(
      find.text('${two(next.day)}/${two(next.month)}/${next.year}'),
      findsOneWidget,
    );
  });
}
