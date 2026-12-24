import 'package:customer_app/app.dart';
import 'package:customer_app/ui/motion.dart';
import 'package:customer_app/ui/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support.dart';

void main() {
  group('nền thiết kế', () {
    test('màu chính và nền đúng bảng màu', () {
      final light = buildTheme(Brightness.light);
      expect(light.colorScheme.primary, const Color(0xFF8F3A5B));
      expect(light.colorScheme.secondaryContainer, const Color(0xFFDCEBE2));
      expect(light.scaffoldBackgroundColor, const Color(0xFFFBF6F2));
      final dark = buildTheme(Brightness.dark);
      expect(dark.colorScheme.primary, const Color(0xFFF2AFC4));
      expect(dark.colorScheme.surface, const Color(0xFF241B20));
      expect(dark.scaffoldBackgroundColor, const Color(0xFF181215));
    });

    test('thẻ bo 12, tấm trượt bo 20, chữ thân 16, phụ 13', () {
      final t = buildTheme(Brightness.light);
      expect(
        (t.cardTheme.shape! as RoundedRectangleBorder).borderRadius,
        BorderRadius.circular(12),
      );
      expect(
        (t.bottomSheetTheme.shape! as RoundedRectangleBorder).borderRadius,
        const BorderRadius.vertical(top: Radius.circular(20)),
      );
      expect(t.textTheme.bodyMedium!.fontSize, 16);
      expect(t.textTheme.bodySmall!.fontSize, 13);
    });

    for (final brightness in Brightness.values) {
      testWidgets('thanh tab và ô chọn đổi màu khi chọn (${brightness.name})', (
        tester,
      ) async {
        final theme = buildTheme(brightness);
        final c = theme.colorScheme;
        final icon = theme.navigationBarTheme.iconTheme!;
        expect(
          icon.resolve({WidgetState.selected})!.color,
          c.onPrimaryContainer,
        );
        expect(icon.resolve({})!.color, c.onSurfaceVariant);
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: Scaffold(
              body: Column(
                children: [
                  ChoiceChip(
                    label: const Text('chọn'),
                    selected: true,
                    onSelected: (_) {},
                  ),
                  ChoiceChip(
                    label: const Text('thường'),
                    selected: false,
                    onSelected: (_) {},
                  ),
                ],
              ),
            ),
          ),
        );
        TextStyle style(String text) => tester
            .widget<RichText>(
              find.descendant(
                of: find.text(text),
                matching: find.byType(RichText),
              ),
            )
            .text
            .style!;
        expect(style('chọn').color, c.onPrimaryContainer);
        expect(style('chọn').fontWeight, FontWeight.w700);
        expect(style('thường').color, c.onSurface);
        final side = theme.chipTheme.side! as WidgetStateBorderSide;
        final on = side.resolve({WidgetState.selected})!;
        expect((on.color, on.width), (c.primary, 1.5));
        final off = side.resolve({})!;
        expect((off.color, off.width), (c.outlineVariant, 1.0));
      });
    }
  });

  for (final brightness in Brightness.values) {
    testWidgets(
      'rộng 320, chữ 1,3: đi hết luồng không tràn (${brightness.name})',
      (tester) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = 1.3;
        tester.platformDispatcher.platformBrightnessTestValue = brightness;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
          tester.platformDispatcher.clearAllTestValues();
        });
        final clock = FakeClock(testNow());
        await tester.pumpWidget(
          CustomerApp(repository: makeRepo(clock), clock: clock.call),
        );
        await settle(tester);
        expectNoOverflow(tester);

        // Bảng chọn khung giờ.
        await tester.ensureVisible(find.byIcon(Icons.expand_more).last);
        await tester.pump();
        await tester.tap(find.byIcon(Icons.expand_more).last);
        await settle(tester);
        expectNoOverflow(tester);
        // Tấm trượt có thể cao hết màn: đóng bằng Navigator.
        Navigator.of(tester.element(find.text('Chọn khung giờ'))).pop();
        await settle(tester);

        await tapText(tester, 'Sắc Lam');
        expectNoOverflow(tester);
        await tapText(tester, 'Giữ chỗ 10 phút');
        expectNoOverflow(tester);
        await tester.scrollUntilVisible(
          find.byKey(const Key('nickname')),
          200,
          scrollable: find.byType(Scrollable).hitTestable().first,
        );
        await tester.enterText(find.byKey(const Key('nickname')), 'Mây Trắng');
        await tester.pump();
        await tapText(tester, 'Xác nhận đặt phòng');
        expect(find.text('Đã xác nhận đặt phòng'), findsOneWidget);
        expectNoOverflow(tester);

        await goBack(tester);
        await tapText(tester, 'Đơn của tôi');
        expectNoOverflow(tester);
      },
    );
  }

  group('tắt hiệu ứng', () {
    Widget host({required bool reduce, required Widget child}) => MaterialApp(
      theme: buildTheme(Brightness.light),
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: reduce),
          child: Scaffold(body: child),
        ),
      ),
    );

    const content = Column(
      children: [
        FadeSlideIn(index: 3, child: Text('thẻ')),
        Pressable(child: SizedBox(width: 100, height: 48, child: Text('nút'))),
        SuccessBadge(),
      ],
    );

    double opacityOf(WidgetTester tester, Finder of) => tester
        .widget<FadeTransition>(
          find.ancestor(of: of, matching: find.byType(FadeTransition)).first,
        )
        .opacity
        .value;

    testWidgets('bật: hiện ngay, chạm không thu nhỏ', (tester) async {
      await tester.pumpWidget(host(reduce: true, child: content));
      expect(opacityOf(tester, find.text('thẻ')), 1);
      expect(opacityOf(tester, find.byIcon(Icons.check_rounded)), 1);
      final g = await tester.startGesture(tester.getCenter(find.text('nút')));
      await tester.pump();
      expect(tester.widget<AnimatedScale>(find.byType(AnimatedScale)).scale, 1);
      expect(tester.hasRunningAnimations, isFalse);
      await g.up();
    });

    testWidgets('tắt: có hiệu ứng ngắn rồi dừng hẳn', (tester) async {
      await tester.pumpWidget(host(reduce: false, child: content));
      expect(opacityOf(tester, find.text('thẻ')), 0);
      await tester.pump(const Duration(milliseconds: 310));
      await tester.pump();
      expect(opacityOf(tester, find.text('thẻ')), 1);
      expect(tester.hasRunningAnimations, isFalse);
    });
  });
}
