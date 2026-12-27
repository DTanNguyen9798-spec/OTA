// Thanh cử chỉ, bàn phím, hàng cuộn ngang và màn 320 chữ 2x.
import 'package:customer_app/domain/stay_window.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support.dart';

const _phone = Size(411, 914);
const _small = Size(320, 568);
const _bars = FakeViewPadding(top: 24, bottom: 24);

/// Cuộn tới đúng mép thì toạ độ có thể lệch phần làm tròn (544.0000000000002).
const _rounding = 0.01;

void main() {
  setUpAll(loadRoboto);
  late FakeClock clock;
  setUp(() => clock = FakeClock(testNow()));

  Future<void> open(WidgetTester tester, Size size, double scale) async {
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewPadding);
    addTearDown(tester.view.resetViewInsets);
    await pumpApp(tester, clock, makeRepo(clock), textScale: scale);
    tester.view.physicalSize = size;
    tester.view.padding = _bars;
    tester.view.viewPadding = _bars;
    await settle(tester);
  }

  /// Máy thật: bàn phím mở thì `padding` đáy về 0, `viewPadding` giữ nguyên.
  Future<void> keyboard(WidgetTester tester, double height) async {
    tester.view.padding = FakeViewPadding(top: 24, bottom: height > 0 ? 0 : 24);
    tester.view.viewInsets = FakeViewPadding(bottom: height);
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

  /// Cuộn hết màn rồi kiểm dòng cuối cùng nằm trên thanh cử chỉ.
  Future<void> expectEndAboveGestureBar(WidgetTester tester, Size size) async {
    final list = find.byType(ListView).hitTestable().last;
    for (var i = 0; i < 8; i++) {
      await tester.drag(list, const Offset(0, -600));
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pump(const Duration(seconds: 1));
    final last = find.textContaining('Huỷ đơn được trước');
    expect(last, findsOneWidget);
    expect(
      tester.getRect(last).bottom,
      lessThanOrEqualTo(size.height - 24 + _rounding),
    );
  }

  for (final (size, scale) in [(_phone, 1.0), (_small, 2.0)]) {
    testWidgets(
      'màn đặt xong ${size.width}, chữ $scale: cuộn hết thì dòng cuối '
      'nằm trên thanh cử chỉ',
      (tester) async {
        await open(tester, size, scale);
        await hold(tester);
        await confirm(tester);
        final price = find.textContaining('lúc đặt', findRichText: true);
        await tester.scrollUntilVisible(
          price,
          100,
          scrollable: find.byType(Scrollable).hitTestable().last,
        );
        await Scrollable.ensureVisible(
          tester.element(price.last),
          alignment: 1,
        );
        await tester.pump();
        expect(
          tester.getRect(price.last).bottom,
          lessThanOrEqualTo(size.height - 24 + _rounding),
        );
        await expectEndAboveGestureBar(tester, size);
        expectNoOverflow(tester);
      },
    );
  }

  testWidgets('trang khách sạn 411x914: thấy tên hạng thứ hai và hạn huỷ', (
    tester,
  ) async {
    await open(tester, _phone, 1);
    await tapText(tester, 'Sắc Lam');
    await tester.drag(find.byType(ListView).last, const Offset(0, 2000));
    await settle(tester);
    final bar = find.byKey(const Key('book-bar'));
    expect(
      tester.getRect(find.text('Deluxe')).bottom,
      lessThanOrEqualTo(tester.getRect(bar).top),
    );
    final deadline = find.descendant(
      of: bar,
      matching: find.textContaining('Huỷ trước 22:30 14/12'),
    );
    expect(deadline.hitTestable(), findsOneWidget);
    expectNoOverflow(tester);
  });

  for (final (size, scale, kb) in [
    (_phone, 1.0, 320.0),
    (_small, 1.0, 260.0),
  ]) {
    testWidgets('giữ chỗ ${size.width}: bàn phím mở vẫn bấm được Xác nhận', (
      tester,
    ) async {
      await open(tester, size, scale);
      await hold(tester);
      await tester.ensureVisible(find.byKey(const Key('nickname')));
      await tester.showKeyboard(find.byKey(const Key('nickname')));
      await keyboard(tester, kb);

      final button = find.widgetWithText(FilledButton, 'Xác nhận đặt phòng');
      expect(
        tester.getRect(button).bottom,
        lessThanOrEqualTo(size.height - kb + _rounding),
      );
      expect(find.byKey(const Key('nickname')).hitTestable(), findsOneWidget);

      await keyboard(tester, 0);
      expect(
        tester.getRect(button).bottom,
        lessThanOrEqualTo(size.height - 24 + _rounding),
      );
      expectNoOverflow(tester);
    });
  }

  // Ô ló ra ở mép phải (hoặc trái) phải đủ rộng để thấy là còn cuộn được.
  void expectNoSliver(WidgetTester tester) {
    final row = find.byKey(const Key('hour-row'));
    final view = tester.getRect(row);
    final chips = find.descendant(of: row, matching: find.byType(ChoiceChip));
    var partial = 0;
    for (var i = 0; i < chips.evaluate().length; i++) {
      final chip = tester.getRect(chips.at(i));
      final shown = view.intersect(chip).width;
      if (shown <= 0.5 || shown >= chip.width - 0.5) continue;
      partial++;
      expect(shown / chip.width, inInclusiveRange(0.4, 0.6), reason: 'ô $i');
    }
    expect(partial, greaterThan(0));
  }

  for (final (width, scale) in [
    (320.0, 1.0),
    (360.0, 1.0),
    (375.0, 1.0),
    (411.0, 1.0),
    (320.0, 2.0),
  ]) {
    testWidgets('bảng chọn giờ $width, chữ $scale: hàng số giờ không cắt sát '
        'mép ô', (tester) async {
      await open(tester, Size(width, 800), scale);
      await tapText(tester, 'Khung giờ');
      expectNoSliver(tester);

      // Mở lại với số giờ nằm xa: cuộn sẵn tới đó, vẫn không cắt sát.
      await tapText(tester, '5 giờ');
      await tester.tap(find.widgetWithText(FilledButton, 'Áp dụng'));
      await settle(tester);
      await tapText(tester, 'Khung giờ');
      final row = tester.getRect(find.byKey(const Key('hour-row')));
      final chip = tester.getRect(find.widgetWithText(ChoiceChip, '5 giờ'));
      expect(chip.left, greaterThanOrEqualTo(row.left - 0.5));
      expect(chip.right, lessThanOrEqualTo(row.right + 0.5));
      expectNoSliver(tester);
      expectNoOverflow(tester);
    });
  }

  testWidgets('320, chữ 2x: bảng chọn giờ dùng được tới giờ vào và Áp dụng', (
    tester,
  ) async {
    await open(tester, _small, 2);
    await tapText(tester, 'Khung giờ');
    await tapText(tester, '23:00');
    final apply = find.widgetWithText(FilledButton, 'Áp dụng');
    expect(apply.hitTestable(), findsOneWidget);
    expect(tester.getRect(apply).bottom, lessThanOrEqualTo(568 - 24));
    expect(find.textContaining('Nhận 23:00').hitTestable(), findsOneWidget);
    expectNoOverflow(tester);
  });

  testWidgets('320, chữ 2x: thẻ tìm đủ ba mục, bấm được, không tràn', (
    tester,
  ) async {
    await open(tester, _small, 2);
    final card = find.byKey(const Key('search-card'));
    expect(tester.getRect(card).left, greaterThanOrEqualTo(0));
    expect(tester.getRect(card).right, lessThanOrEqualTo(320));
    for (final text in ['Khu vực', 'Theo giờ', 'Theo ngày', 'Khung giờ']) {
      final f = find.descendant(of: card, matching: find.text(text));
      await Scrollable.ensureVisible(tester.element(f), alignment: 0.5);
      await tester.pump();
      expect(f.hitTestable(), findsOneWidget);
    }
    expectNoOverflow(tester);
  });

  testWidgets('320, chữ 2x: dòng tóm tắt ghim chỉ chiếm phần nhỏ đầu danh '
      'sách, đủ giờ trả', (tester) async {
    await open(tester, _small, 2);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -1500));
    await settle(tester);
    final summary = find.byKey(const Key('search-summary'));
    final list = tester.getRect(find.byType(CustomScrollView));
    expect(tester.getSize(summary).height, lessThanOrEqualTo(list.height / 4));
    final text = find.descendant(of: summary, matching: find.byType(RichText));
    expect(
      tester.renderObject<RenderParagraph>(text.last).didExceedMaxLines,
      isFalse,
    );
    expectNoOverflow(tester);
  });
}
