// Màn nhỏ, xoay ngang, chữ 2x: không tràn, không mất chữ, nút không bị che.
import 'dart:io';

import 'package:customer_app/domain/stay_window.dart';
import 'package:customer_app/ui/stay_picker_sheet.dart';
import 'package:customer_app/ui/widgets.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support.dart';

const _small = Size(320, 568);
const _landscape = Size(844, 390);
const _notch = FakeViewPadding(left: 47, right: 47, bottom: 21);

/// Phông thật của Flutter SDK: phông test mặc định rộng hơn nhiều, đo số dòng sai.
Future<void> _loadRoboto() async {
  final dir =
      '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts';
  final loader = FontLoader('Roboto');
  for (final weight in const ['Regular', 'Medium', 'Bold', 'Black']) {
    loader.addFont(
      File('$dir/Roboto-$weight.ttf').readAsBytes().then(ByteData.sublistView),
    );
  }
  await loader.load();
}

void main() {
  setUpAll(_loadRoboto);
  late FakeClock clock;
  setUp(() => clock = FakeClock(testNow()));

  Future<void> open(
    WidgetTester tester,
    Size size,
    double scale, {
    FakeViewPadding padding = FakeViewPadding.zero,
    bool seed = false,
  }) async {
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewPadding);
    await pumpApp(tester, clock, makeRepo(clock, seed: seed), textScale: scale);
    tester.view.physicalSize = size;
    tester.view.padding = padding;
    tester.view.viewPadding = padding;
    await settle(tester);
  }

  Future<void> hold(WidgetTester tester) async {
    await tapText(tester, 'Sắc Lam');
    await tester.tap(find.text('Giữ chỗ ${holdDuration.inMinutes} phút'));
    await settle(tester);
  }

  Future<void> confirm(WidgetTester tester) async {
    await tester.ensureVisible(find.byKey(const Key('nickname')));
    await tester.enterText(find.byKey(const Key('nickname')), 'Mây Trắng');
    await tester.tap(find.text('Xác nhận đặt phòng'));
    await settle(tester);
  }

  testWidgets('320, chữ 2x: ô loại ở xếp dọc', (tester) async {
    await open(tester, _small, 2);
    final tiles = find.byType(ChoiceTile);
    expect(
      tester.getTopLeft(tiles.at(1)).dy,
      greaterThanOrEqualTo(tester.getBottomLeft(tiles.at(0)).dy),
    );
    expectNoOverflow(tester);
  });

  testWidgets('390, chữ 2x: ô loại ở vẫn một hàng', (tester) async {
    await open(tester, const Size(390, 844), 2);
    final tiles = find.byType(ChoiceTile);
    expect(
      tester.getTopLeft(tiles.at(1)).dy,
      tester.getTopLeft(tiles.at(0)).dy,
    );
    expectNoOverflow(tester);
  });

  testWidgets('nền ô chọn cuộn và bị cắt cùng ô', (tester) async {
    await open(tester, _small, 2);
    await tapText(tester, 'Khung giờ');
    final sheet = find.byType(StayPickerSheet);
    final tile = find
        .descendant(of: sheet, matching: find.byType(ChoiceTile))
        .first;
    final ink = find.descendant(of: tile, matching: find.byType(Ink));
    // Material chứa nền phải nằm trong ô, không phải Material của cả bảng.
    final material = find.ancestor(of: ink, matching: find.byType(Material));
    expect(find.descendant(of: tile, matching: material.first), findsOneWidget);
    expectNoOverflow(tester);
  });

  testWidgets('dòng tóm tắt ghim giữ đủ giờ trả', (tester) async {
    await open(tester, _small, 2);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -1500));
    await settle(tester);
    final text = find.descendant(
      of: find.byKey(const Key('search-summary')),
      matching: find.byType(RichText),
    );
    final paragraph = tester.renderObject<RenderParagraph>(text.last);
    expect(paragraph.didExceedMaxLines, isFalse);
  });

  testWidgets('nút Áp dụng nằm trên thanh home', (tester) async {
    await open(
      tester,
      const Size(390, 844),
      1,
      padding: const FakeViewPadding(top: 47, bottom: 34),
    );
    await tapText(tester, 'Khung giờ');
    final button = find.widgetWithText(FilledButton, 'Áp dụng');
    expect(tester.getRect(button).bottom, lessThanOrEqualTo(844 - 34));
  });

  for (final (name, size, scale, padding) in [
    ('320x568, chữ 2x', _small, 2.0, FakeViewPadding.zero),
    ('xoay ngang', _landscape, 1.0, _notch),
    ('xoay ngang, chữ 2x', _landscape, 2.0, _notch),
  ]) {
    testWidgets('Đơn của tôi ($name): phần đầu cuộn đi để xem được đơn', (
      tester,
    ) async {
      await open(tester, size, scale, padding: padding, seed: true);
      await tester.tap(find.text('Đơn của tôi'));
      await settle(tester);
      expectNoOverflow(tester);
      // Dữ liệu mẫu chỉ có đơn đã xong.
      await tapText(tester, 'Đã xong');

      final title = find.text('Đơn của tôi').first;
      final card = find.textContaining('Mã đơn ').hitTestable();
      for (var i = 0; i < 6 && card.evaluate().isEmpty; i++) {
        await tester.drag(find.byType(NestedScrollView), const Offset(0, -150));
        await settle(tester);
      }
      expect(card, findsWidgets);

      // Vuốt ngược lại thì phần đầu và các tab hiện lại.
      for (var i = 0; i < 8; i++) {
        await tester.drag(find.byType(NestedScrollView), const Offset(0, 200));
        await settle(tester);
      }
      expect(title.hitTestable(), findsOneWidget);
      expectNoOverflow(tester);
    });
  }

  testWidgets('xoay ngang, chữ 2x: dòng giá ở thanh đáy không bị cắt', (
    tester,
  ) async {
    await open(tester, _landscape, 2, padding: _notch);
    await tapText(tester, 'Sắc Lam');
    final bar = find.byKey(const Key('book-bar'));
    final area = find.descendant(
      of: bar,
      matching: find.byType(SingleChildScrollView),
    );
    final price = find.descendant(
      of: bar,
      matching: find.textContaining('Tổng', findRichText: true),
    );
    expect(
      tester.getRect(price.first).bottom,
      lessThanOrEqualTo(tester.getRect(area).bottom),
    );
    expectNoOverflow(tester);
  });

  testWidgets('xoay ngang: nội dung không nằm dưới tai thỏ', (tester) async {
    await open(tester, _landscape, 1, padding: _notch);
    void inside(Finder f) {
      final r = tester.getRect(f.first);
      expect(r.left, greaterThanOrEqualTo(47));
      expect(r.right, lessThanOrEqualTo(844 - 47));
    }

    await tapText(tester, 'Sắc Lam');
    inside(find.text('Hạng phòng', skipOffstage: false));
    await tester.tap(find.text('Giữ chỗ ${holdDuration.inMinutes} phút'));
    await settle(tester);
    inside(find.byKey(const Key('countdown')));
    inside(find.byType(Card));
    await confirm(tester);
    inside(find.byType(Card));
    expectNoOverflow(tester);
  });

  testWidgets('320x568, chữ 2x: hộp huỷ đơn đọc được đến câu cuối', (
    tester,
  ) async {
    await open(tester, _small, 2);
    await hold(tester);
    await confirm(tester);
    await tapText(tester, 'Huỷ đơn');
    final message = find.textContaining('Không hoàn tác được');
    await tester.ensureVisible(message);
    await settle(tester);
    expect(
      find.ancestor(of: message, matching: find.byType(SingleChildScrollView)),
      findsWidgets,
    );
    expect(find.text('Giữ đơn').hitTestable(), findsOneWidget);
    expectNoOverflow(tester);
  });
}
