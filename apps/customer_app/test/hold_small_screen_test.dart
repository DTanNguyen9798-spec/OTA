import 'package:customer_app/domain/stay_window.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support.dart';

/// Máy nhỏ hoặc chữ to, xoay ngang: ô biệt danh nằm xa dưới màn hình nhưng nút
/// xác nhận luôn hiện. Bấm nút lúc đó vẫn phải có phản hồi.
void main() {
  for (final (name, size, scale) in [
    ('màn ngang', const Size(640, 360), 1.3),
    ('màn hẹp chữ rất to', const Size(320, 568), 2.0),
  ]) {
    testWidgets('bấm xác nhận khi chưa cuộn tới ô biệt danh ($name)', (
      tester,
    ) async {
      final clock = FakeClock(testNow());
      final repo = makeRepo(clock);
      await pumpApp(tester, clock, repo);
      await tapText(tester, 'Sắc Lam');
      await tapText(tester, 'Giữ chỗ ${holdDuration.inMinutes} phút');
      expect(find.byKey(const Key('countdown')), findsOneWidget);

      tester.view.physicalSize = size;
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      await settle(tester);

      await tester.tap(find.text('Xác nhận đặt phòng'));
      await settle(tester);

      expect(tester.takeException(), isNull);
      // Chưa nhập biệt danh: khách phải thấy lời nhắc.
      expect(
        find.text('Nhập biệt danh để lễ tân gọi bạn').hitTestable(),
        findsOneWidget,
      );
    });
  }
}
