import 'package:flutter/services.dart';

/// Chỉ đủ khi app đang mở. Chuông thật lúc tắt màn hình đi theo FCM.
void playAlarm() {
  SystemSound.play(SystemSoundType.alert);
  HapticFeedback.heavyImpact();
}
