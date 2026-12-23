import 'dart:async';

import 'package:flutter/services.dart';

/// Phát âm thông báo của máy: `MainActivity.kt` (Android), `AppDelegate.swift` (iOS).
/// Không dùng `SystemSoundType.alert`: Flutter bỏ qua loại đó trên điện thoại.
const alarmChannel = MethodChannel('vn.ota.partner_app/alarm');

/// Điện thoại không cần mở khoá tiếng.
bool get alarmReady => true;
void unlockAlarm() {}

/// Chỉ đủ khi app đang mở. Chuông thật lúc tắt màn hình đi theo FCM.
void playAlarm() {
  unawaited(_sound());
  unawaited(HapticFeedback.heavyImpact());
}

/// Lỗi thì thôi, máy vẫn rung: chuông gọi lại mỗi 3 giây, không được làm hỏng màn hình.
Future<void> _sound() async {
  try {
    await alarmChannel.invokeMethod<void>('play');
  } on PlatformException {
    // Máy không phát được âm.
  } on MissingPluginException {
    // Bản chạy không có phần gốc (test, máy tính).
  }
}
