import 'dart:io';

import 'package:admin_web/data/admin_api.dart';
import 'package:admin_web/ui/areas_screen.dart';
import 'package:admin_web/ui/channel_room_map_screen.dart';
import 'package:admin_web/ui/channel_senders_screen.dart';
import 'package:admin_web/ui/channel_terms_screen.dart';
import 'package:admin_web/ui/channels_screen.dart';
import 'package:admin_web/ui/hotels_screen.dart';
import 'package:admin_web/ui/theme.dart';
import 'package:admin_web/ui/unblock_screen.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fakes.dart';

const _channel = Channel(
  code: 'g2j',
  name: 'G2J',
  hasExternalCode: true,
  isActive: true,
  system: false,
);

FakeAdminApi _api() => FakeAdminApi()
  ..channelList.add(_channel)
  ..hotelList.add(
    const HotelLocation(code: 'KSA', name: 'Sao Mai', areaName: 'Quận 10'),
  )
  ..roomMaps['KSA'] = HotelChannelRoomMap(
    hotelCode: 'KSA',
    hotelName: 'Sao Mai',
    roomTypes: const [(code: 'STD', name: 'Thường')],
    maps: [],
  );

/// Điện thoại dọc. Ô nhập trong hộp thoại phải cách nhau (nhãn nổi không đè
/// chữ của ô trên) và không chữ nào bị cắt "...".
Future<void> _checkDialog(
  WidgetTester tester,
  Widget screen,
  List<String> taps, {
  String? hotelCodeField,
}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildTheme(),
      home: Scaffold(body: screen),
    ),
  );
  await tester.pumpAndSettle();
  if (hotelCodeField != null) {
    await tester.enterText(find.byKey(ValueKey(hotelCodeField)), 'KSA');
  }
  for (final key in taps) {
    await tester.tap(find.byKey(ValueKey(key)));
    await tester.pumpAndSettle();
  }
  final dialog = find.byType(AlertDialog);
  expect(dialog, findsOneWidget);
  expect(tester.takeException(), isNull);

  final cut = [
    for (final p in tester.renderObjectList<RenderParagraph>(
      find.descendant(of: dialog, matching: find.byType(RichText)),
    ))
      if (p.didExceedMaxLines) p.text.toPlainText(),
  ];
  expect(cut, isEmpty, reason: 'chữ bị cắt');

  final fields = [
    for (final e
        in find
            .descendant(of: dialog, matching: find.byType(InputDecorator))
            .evaluate())
      tester.getRect(find.byWidget(e.widget)),
  ]..sort((a, b) => a.top.compareTo(b.top));
  for (var i = 1; i < fields.length; i++) {
    expect(
      fields[i].top - fields[i - 1].bottom,
      greaterThanOrEqualTo(12),
      reason: 'ô $i dính ô trên',
    );
  }
}

void main() {
  setUpAll(() async {
    // Font thật: đo bằng font thử của Flutter thì chữ rộng hơn nhiều.
    final roboto = FontLoader('Roboto')
      ..addFont(rootBundle.load('assets/fonts/Roboto-Regular.ttf'))
      ..addFont(rootBundle.load('assets/fonts/Roboto-Medium.ttf'))
      ..addFont(rootBundle.load('assets/fonts/Roboto-Bold.ttf'));
    await roboto.load();
  });

  testWidgets('khu vực', (tester) async {
    await _checkDialog(tester, AreasScreen(api: _api()), ['addArea']);
  });

  testWidgets('kênh', (tester) async {
    await _checkDialog(tester, ChannelsScreen(api: _api()), ['addChannel']);
  });

  testWidgets('người gửi kênh', (tester) async {
    await _checkDialog(tester, ChannelSendersScreen(api: _api()), [
      'addSender',
    ]);
  });

  testWidgets('vị trí khách sạn', (tester) async {
    await _checkDialog(tester, HotelsScreen(api: _api()), ['editHotel-KSA']);
  });

  testWidgets('điều khoản kênh', (tester) async {
    final api = _api()..termsHotels['KSA'] = 'Sao Mai';
    await _checkDialog(tester, ChannelTermsScreen(api: api), [
      'loadTerms',
      'addTerms',
    ], hotelCodeField: 'hotelCode');
  });

  testWidgets('hạng phòng kênh', (tester) async {
    await _checkDialog(tester, ChannelRoomMapScreen(api: _api()), [
      'loadMap',
      'addMap',
    ], hotelCodeField: 'mapHotelCode');
  });

  testWidgets('mở chặn: hai ô nhập không dính nhau', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: Scaffold(body: UnblockScreen(api: _api())),
      ),
    );
    Rect field(String key) => tester.getRect(find.byKey(ValueKey(key)));
    expect(
      field('unblockBookingCode').top - field('unblockHotelCode').bottom,
      greaterThanOrEqualTo(12),
    );
  });

  test('chữ giao diện không dùng ký tự ngoài Roboto', () {
    // Mũi tên, ký hiệu... không có trong font đóng gói nên bản web tải font
    // dự phòng từ fonts.gstatic.com. Trừ − ≤ ≥ vì Roboto có.
    final symbol = RegExp(r'(?![\u2212\u2264\u2265])[\u2190-\u2BFF]');
    // Khớp cả chuỗi để "//" trong chuỗi không bị coi là chú thích.
    final stringOrComment = RegExp(
      r"""('(?:\\.|[^'\\\n])*'|"(?:\\.|[^"\\\n])*")|//[^\n]*|/\*[\s\S]*?\*/""",
    );
    final found = [
      for (final file in Directory(
        'lib',
      ).listSync(recursive: true).whereType<File>())
        if (file.path.endsWith('.dart'))
          for (final line
              in file
                  .readAsStringSync()
                  .replaceAllMapped(stringOrComment, (m) => m[1] ?? '')
                  .split('\n'))
            if (symbol.hasMatch(line)) '${file.path}: ${line.trim()}',
    ];
    expect(found, isEmpty);
  });
}
