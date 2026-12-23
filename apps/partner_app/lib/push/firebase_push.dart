import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';

import 'push_service.dart';

/// Firebase thật. Cấu hình đọc từ `android/app/google-services.json` (và
/// `ios/Runner/GoogleService-Info.plist`); thiếu file thì [init] trả `false`.
/// Cách lấy file: docs/huong-dan-firebase.md.
class FirebasePushPlatform implements PushPlatform {
  FirebaseMessaging get _messaging => FirebaseMessaging.instance;

  @override
  Future<bool> init() async {
    // Không có google-services.json thì plugin không có cấu hình mặc định và
    // ném lỗi ở đây; PushService bắt và tắt thông báo đẩy.
    if (Firebase.apps.isEmpty) await Firebase.initializeApp();
    return true;
  }

  @override
  Future<bool> requestPermission() async =>
      _allowed(await _messaging.requestPermission());

  @override
  Future<bool> hasPermission() async =>
      _allowed(await _messaging.getNotificationSettings());

  bool _allowed(NotificationSettings settings) =>
      settings.authorizationStatus == AuthorizationStatus.authorized ||
      settings.authorizationStatus == AuthorizationStatus.provisional;

  @override
  // Cách mới (đăng ký theo FID) phải bật riêng và đổi cả kiểu gửi ở máy chủ;
  // token vẫn là cách mặc định của firebase_messaging 17.
  // ignore: deprecated_member_use
  Future<String?> getToken() => _messaging.getToken();

  @override
  // ignore: deprecated_member_use
  Stream<String> get onTokenRefresh => _messaging.onTokenRefresh;

  @override
  Future<bool> openedFromNotification() async =>
      await _messaging.getInitialMessage() != null;

  @override
  Stream<void> get onNotificationOpened => FirebaseMessaging.onMessageOpenedApp;

  @override
  Stream<void> get onForegroundMessage => FirebaseMessaging.onMessage;
}
