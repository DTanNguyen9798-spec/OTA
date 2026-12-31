import 'dart:ui' show SemanticsAction;

import 'package:customer_app/app.dart';
import 'package:customer_app/data/api/device_key.dart';
import 'package:customer_app/ui/info_banner.dart';
import 'package:customer_app/ui/intro_sheet.dart';
import 'package:customer_app/ui/motion.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support.dart';

class _MemoryStore implements SecretStore {
  final values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;
}

void main() {
  late FakeClock clock;

  setUpAll(loadRoboto);
  setUp(() => clock = FakeClock(testNow()));

  Future<void> pump(
    WidgetTester tester, {
    Size size = const Size(411, 914),
    double scale = 1,
    bool reduce = false,
    SecretStore? store,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        FakeAccessibilityFeatures(disableAnimations: reduce);
    addTearDown(() {
      tester.view.reset();
      tester.platformDispatcher.clearAllTestValues();
    });
    await tester.pumpWidget(
      CustomerApp(
        key: UniqueKey(),
        repository: makeRepo(clock),
        clock: clock.call,
        introStore: store,
      ),
    );
    await settle(tester);
  }

  /// Thẻ thông tin đang thấy.
  bool shows(String title) =>
      find.text(title).hitTestable().evaluate().isNotEmpty;

  const first = 'Không cần tài khoản';
  const second = 'Giữ chỗ trong 10 phút';

  testWidgets('băng thông tin tự trượt, dừng khi chạm, hiệu ứng có giới hạn', (
    tester,
  ) async {
    await pump(tester);
    expect(shows(first), isTrue);

    final g = await tester.startGesture(tester.getCenter(find.text(first)));
    await tester.pump(InfoBanner.interval * 2);
    expect(shows(first), isTrue);
    await g.up();
    await tester.pump(InfoBanner.interval);
    await tester.pumpAndSettle();
    expect(shows(second), isTrue);

    // Hết lượt thì không còn gì chạy.
    for (var i = 0; i < 8; i++) {
      await tester.pump(InfoBanner.interval);
      await tester.pumpAndSettle();
    }
    expect(tester.hasRunningAnimations, isFalse);
    expect(shows(first), isTrue);
  });

  testWidgets('giảm chuyển động: không tự trượt, không hiệu ứng', (
    tester,
  ) async {
    await pump(tester, reduce: true);
    expect(find.byType(PulseDot), findsWidgets);
    expect(tester.hasRunningAnimations, isFalse);
    await tester.pump(InfoBanner.interval * 3);
    expect(shows(first), isTrue);
    // Vuốt tay vẫn xem được thẻ kế.
    await tester.fling(find.text(first), const Offset(-200, 0), 800);
    await tester.pump();
    expect(shows(second), isTrue);
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('trình đọc màn hình cuộn ngang thì sang thẻ kế rồi về lại', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await pump(tester, reduce: true);
    // Hàng chip sắp xếp cũng cuộn ngang được khi chữ rộng: chỉ lấy băng.
    final banner = find.semantics.byPredicate(
      (n) =>
          n.getSemanticsData().hasAction(SemanticsAction.scrollLeft) &&
          n.label.contains(first),
    );
    expect(banner, findsOne);
    tester.semantics.scrollLeft(scrollable: banner);
    await tester.pump();
    expect(shows(second), isTrue);
    tester.semantics.scrollRight(
      scrollable: find.semantics.byAction(SemanticsAction.scrollRight),
    );
    await tester.pump();
    expect(shows(first), isTrue);
    handle.dispose();
  });

  testWidgets('băng bị gỡ khi còn giữ tay: nhấc tay không báo lỗi', (
    tester,
  ) async {
    await pump(tester);
    final g = await tester.startGesture(tester.getCenter(find.text(first)));
    await tester.pumpWidget(const SizedBox());
    await g.up();
    await tester.pump(InfoBanner.interval * 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('411x914: thấy thẻ khách sạn đầu, tối đa 2 chấm nhịp', (
    tester,
  ) async {
    await pump(tester);
    expect(find.text('Sắc Lam').hitTestable(), findsOneWidget);
    expect(
      find.byType(PulseDot, skipOffstage: false).evaluate().length,
      lessThanOrEqualTo(2),
    );
    expectNoOverflow(tester);
  });

  testWidgets('giới thiệu chỉ hiện một lần', (tester) async {
    final store = _MemoryStore();
    await pump(tester, store: store);
    expect(find.text('Bắt đầu'), findsOneWidget);
    expect(store.values, {introSeenKey: '1'});
    await tapText(tester, 'Để sau');
    expect(find.text('Bắt đầu'), findsNothing);

    await pump(tester, store: store);
    expect(find.text('Bắt đầu'), findsNothing);
  });

  testWidgets('rộng 320, chữ 2.0: giới thiệu và trang chủ không tràn', (
    tester,
  ) async {
    await pump(
      tester,
      size: const Size(320, 640),
      scale: 2,
      store: _MemoryStore(),
    );
    expectNoOverflow(tester);
    await tester.ensureVisible(find.text('Bắt đầu'));
    await tester.pump();
    await tester.tap(find.text('Bắt đầu'));
    await settle(tester);
    expect(find.text('Bắt đầu'), findsNothing);
    await scrollToText(tester, first);
    expectNoOverflow(tester);
    await scrollToText(tester, 'Sắc Lam');
    expectNoOverflow(tester);
  });
}
