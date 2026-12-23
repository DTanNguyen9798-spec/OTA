import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:partner_app/alarm/alarm_device.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(alarmChannel, null));

  test('đơn mới: gọi phần gốc phát chuông, không dùng âm hệ thống', () async {
    final calls = <String>[];
    messenger.setMockMethodCallHandler(alarmChannel, (call) async {
      calls.add(call.method);
      return null;
    });
    playAlarm();
    await pumpEventQueue();
    expect(calls, ['play']);
  });

  test('máy không phát được âm thì không ném lỗi', () async {
    messenger.setMockMethodCallHandler(
      alarmChannel,
      (_) async => throw PlatformException(code: 'error'),
    );
    playAlarm();
    await pumpEventQueue();
  });
}
