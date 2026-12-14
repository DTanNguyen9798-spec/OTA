import 'package:flutter/services.dart';

/// Điện thoại không cần mở khoá tiếng.
bool get alarmReady => true;
void unlockAlarm() {}

/// Chỉ đủ khi app đang mở. Chuông thật lúc tắt màn hình đi theo FCM.
void playAlarm() {
  SystemSound.play(SystemSoundType.alert);
  HapticFeedback.heavyImpact();
}
