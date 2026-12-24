import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:partner_app/data/api_client.dart';
import 'package:partner_app/data/front_desk_store.dart';
import 'package:partner_app/data/models.dart';
import 'package:partner_app/data/session.dart';
import 'package:partner_app/data/stay_guest_api.dart';
import 'package:partner_app/ui/home_shell.dart';
import 'package:partner_app/ui/motion.dart';
import 'package:partner_app/ui/theme.dart';

import 'fake_api.dart';

/// Mọi mục có thể có trong menu.
const _all = [
  'channelBooking',
  'guestLookup',
  'stayDeclarations',
  'paymentReviews',
  'dailyReport',
  'settlements',
  'roomSales',
  'roomRates',
  'inboundEmails',
  'staffManage',
  'roomSetup',
  'hotelSettings',
  'auditLog',
  'logout',
];

const _receptionist = {
  'channelBooking',
  'stayDeclarations',
  'roomSales',
  'roomRates',
  'hotelSettings',
  'logout',
};

/// (tên, vai trò, quyền cấp riêng, mục được thấy): đúng như thanh nút cũ.
const _cases = <(String, String, List<String>, Set<String>)>[
  (
    'chủ',
    'owner',
    [],
    {
      ..._receptionist,
      'guestLookup',
      'paymentReviews',
      'dailyReport',
      'settlements',
      'inboundEmails',
      'staffManage',
      'roomSetup',
      'auditLog',
    },
  ),
  (
    'quản lý',
    'manager',
    [],
    {
      ..._receptionist,
      'guestLookup',
      'dailyReport',
      'settlements',
      'staffManage',
      'roomSetup',
    },
  ),
  ('lễ tân', 'receptionist', [], _receptionist),
  (
    'lễ tân được cấp quyền duyệt',
    'receptionist',
    ['approve_payments', 'approve_channel_bookings'],
    {..._receptionist, 'paymentReviews', 'inboundEmails'},
  ),
  (
    'kế toán',
    'accountant',
    [],
    {'dailyReport', 'settlements', 'roomRates', 'hotelSettings', 'logout'},
  ),
];

Future<void> _open(
  WidgetTester tester,
  String role,
  List<String> permissions, {
  required Size size,
  double textScale = 1,
  FakeApi? api,
}) async {
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final auth = AuthController(
    api: ApiClient(
      Uri.parse('https://api.example/'),
      client: MockClient(
        (request) async => request.url.path == '/auth/me'
            ? http.Response(
                jsonEncode({
                  'id': 'me',
                  'displayName': 'Nguyen Thi Le Tan Ca Dem',
                  'mustChangePassword': false,
                  'role': role,
                  'permissions': permissions,
                }),
                200,
                headers: {'content-type': 'application/json'},
              )
            : http.Response('', 404),
      ),
    ),
    storage: MemoryStorage(
      jsonEncode({'token': 't', 'expiresAt': '2999-01-01T00:00:00Z'}),
    ),
  );
  await auth.restore();
  final store = FrontDeskStore(
    api ?? FakeApi(),
    clock: () => DateTime.utc(2026, 12, 24, 15),
    stayGuests: HttpStayGuestApi(auth.api),
  );
  addTearDown(store.dispose);
  await store.refresh();
  await tester.pumpWidget(
    MaterialApp(
      theme: buildTheme(Brightness.light),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: HomeShell(store: store, auth: auth, ring: () {}),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _openDrawer(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('moreActions')));
  await tester.pumpAndSettle();
}

void _expectItems(Set<String> visible, {String Function(String)? keyOf}) {
  for (final id in _all) {
    expect(
      find.byKey(ValueKey(keyOf?.call(id) ?? id)),
      visible.contains(id) ? findsOneWidget : findsNothing,
      reason: id,
    );
  }
}

void main() {
  for (final (name, role, permissions, visible) in _cases) {
    testWidgets('$name, màn rộng: đúng các mục được phép', (tester) async {
      await _open(tester, role, permissions, size: const Size(1180, 820));

      _expectItems(visible);
    });

    testWidgets('$name, rộng 320 phóng chữ 1,3: đúng mục, không tràn', (
      tester,
    ) async {
      await _open(
        tester,
        role,
        permissions,
        size: const Size(320, 640),
        textScale: 1.3,
      );
      expect(tester.takeException(), isNull);

      if (role == 'accountant') {
        // Kế toán không có ngăn kéo: các mục nằm ngay trên màn.
        await tester.drag(
          find.byKey(const ValueKey('accountantHome')),
          const Offset(0, -600),
        );
        await tester.pumpAndSettle();
      } else {
        await _openDrawer(tester);
        _expectItems(
          visible,
          // Hai nút này còn trên thanh trên; mục trong ngăn kéo có khoá riêng.
          keyOf: (id) =>
              id == 'channelBooking' || id == 'roomSales' ? 'menu-$id' : id,
        );
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('màn rộng thấp nhất, phóng chữ 1,3: thanh bên không tràn', (
    tester,
  ) async {
    await _open(
      tester,
      'owner',
      const [],
      size: const Size(720, 360),
      textScale: 1.3,
    );

    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('logout')).hitTestable(), findsOneWidget);
  });

  testWidgets('menu ghi tên nhóm; nhóm trống thì không hiện', (tester) async {
    await _open(tester, 'accountant', const [], size: const Size(1180, 820));

    expect(find.text('Vận hành'), findsNothing);
    for (final group in ['Tiền', 'Bán phòng', 'Quản lý']) {
      expect(find.text(group), findsOneWidget, reason: group);
    }
  });

  testWidgets('có đơn mới lúc ngăn kéo đang mở thì ngăn kéo đóng', (
    tester,
  ) async {
    final api = FakeApi();
    await _open(
      tester,
      'receptionist',
      const [],
      size: const Size(360, 740),
      api: api,
    );
    await _openDrawer(tester);
    api.bookingList.add(
      booking(
        'moi',
        [
          stay(
            's',
            DateTime.utc(2026, 12, 24, 16),
            DateTime.utc(2026, 12, 24, 18),
          ),
        ],
        status: BookingStatus.confirmed,
        waitingSince: DateTime.utc(2026, 12, 24, 15),
      ),
    );
    await tester.pump(const Duration(seconds: 31));
    await tester.pumpAndSettle();

    expect(find.byType(Drawer), findsNothing);
  });

  testWidgets('chọn mục trong ngăn kéo thì ngăn kéo đóng', (tester) async {
    await _open(tester, 'receptionist', const [], size: const Size(360, 740));
    await _openDrawer(tester);
    await tester.tap(find.byKey(const ValueKey('logout')));
    await tester.pumpAndSettle();

    expect(find.byType(Drawer), findsNothing);
    expect(find.text('Đăng xuất?'), findsOneWidget);
  });

  for (final reduce in [false, true]) {
    testWidgets('đổi màn, giảm chuyển động $reduce', (tester) async {
      Widget app(int value) => MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: reduce),
          child: FadeOnChange(value: value, child: const Text('nội dung')),
        ),
      );
      double opacity() => tester
          .widget<FadeTransition>(
            find.descendant(
              of: find.byType(FadeOnChange),
              matching: find.byType(FadeTransition),
            ),
          )
          .opacity
          .value;

      await tester.pumpWidget(app(0));
      await tester.pumpWidget(app(1));
      expect(opacity(), reduce ? 1 : lessThan(1));
      await tester.pumpAndSettle();
      expect(opacity(), 1);
    });
  }
}
