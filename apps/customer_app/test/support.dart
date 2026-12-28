import 'dart:io';

import 'package:customer_app/app.dart';
import 'package:customer_app/data/fake_booking_repository.dart';
import 'package:customer_app/data/sample_data.dart';
import 'package:customer_app/domain/models.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Đồng hồ giả: chỉ đổi khi test gọi [advance].
class FakeClock {
  FakeClock(this.now);

  DateTime now;

  DateTime call() => now;

  void advance(Duration d) => now = now.add(d);
}

/// 14/12/2026, 20:10: giờ vào theo giờ sớm nhất là 20:30.
DateTime testNow() => DateTime.utc(2026, 12, 14, 20, 10);

FakeBookingRepository makeRepo(FakeClock clock, {bool seed = false}) =>
    FakeBookingRepository(
      clock: clock.call,
      varyAvailability: false,
      seedDemoBookings: seed,
    );

/// Màn hình 360 px, cỡ chữ 1.3 lần, như yêu cầu kiểm tra tràn chữ.
Future<void> pumpApp(
  WidgetTester tester,
  FakeClock clock,
  FakeBookingRepository repo, {
  Brightness brightness = Brightness.light,
  double textScale = 1.3,
}) async {
  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  tester.platformDispatcher.platformBrightnessTestValue = brightness;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    tester.platformDispatcher.clearAllTestValues();
  });
  await tester.pumpWidget(CustomerApp(repository: repo, clock: clock.call));
  await settle(tester);
}

/// Thay cho pumpAndSettle (màn giữ chỗ có timer lặp nên không bao giờ "yên").
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> tapText(WidgetTester tester, String text) async {
  final f = find.text(text);
  if (f.evaluate().isEmpty) {
    // Mục nằm ngoài vùng đã dựng của danh sách: cuộn tới.
    await tester.scrollUntilVisible(
      f,
      200,
      scrollable: find.byType(Scrollable).hitTestable().first,
    );
  }
  // Đưa vào giữa màn: mép trên có thể bị dòng tóm tắt tìm phòng ghim che.
  await Scrollable.ensureVisible(tester.element(f.first), alignment: 0.5);
  await tester.pump();
  await tester.tap(f.first);
  await settle(tester);
}

/// Ô số giờ trong bảng chọn: thẻ tìm phía sau cũng có chip cùng chữ.
Future<void> tapHourInSheet(WidgetTester tester, String text) async {
  final f = find.descendant(
    of: find.byKey(const Key('hour-row')),
    matching: find.text(text),
  );
  await Scrollable.ensureVisible(tester.element(f), alignment: 0.5);
  await tester.pump();
  await tester.tap(f);
  await settle(tester);
}

/// Không có lỗi tràn chữ hay lỗi khung hình nào.
void expectNoOverflow(WidgetTester tester) {
  expect(tester.takeException(), isNull);
}

Future<void> goBack(WidgetTester tester) async {
  await tester.tap(find.byType(BackButton));
  await settle(tester);
}

Hotel hotel(String id) =>
    sampleHotels.firstWhere((s) => s.hotel.id == id).hotel;

final standard = tierSpecs[0].roomType;
final deluxe = tierSpecs[1].roomType;
final luxury = tierSpecs[2].roomType;

/// Danh sách khách sạn dựng lười: cuộn tới mục rồi mới tìm thấy được.
Future<void> scrollToText(WidgetTester tester, String text) async {
  await tester.scrollUntilVisible(
    find.text(text),
    200,
    scrollable: find.byType(Scrollable).hitTestable().first,
  );
  // Đưa vào giữa màn: mép trên có thể bị dòng tóm tắt tìm phòng ghim che.
  await Scrollable.ensureVisible(
    tester.element(find.text(text)),
    alignment: 0.5,
  );
  await tester.pump();
}

/// Phông thật của Flutter SDK: phông test mặc định rộng hơn nhiều, đo số dòng sai.
Future<void> loadRoboto() async {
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
