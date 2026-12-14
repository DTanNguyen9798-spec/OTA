import 'package:flutter/foundation.dart';

/// Địa chỉ máy chủ, truyền lúc build/chạy:
/// `flutter run --dart-define=API_BASE_URL=http://10.0.2.2:3000`
/// (10.0.2.2 là máy dev nhìn từ máy ảo Android).
const String _apiBaseUrl = String.fromEnvironment('API_BASE_URL');

/// null khi chưa cấu hình (chạy dữ liệu mẫu). Ném [FormatException] nếu địa chỉ
/// sai, để lỗi lộ ngay lúc khởi động chứ không phải ở lần gọi đầu tiên.
///
/// Bản release ([release]) bắt buộc có địa chỉ và phải là https: mã máy đi trong
/// header, gửi qua http là lộ.
Uri? apiBaseUrl([String raw = _apiBaseUrl, bool release = kReleaseMode]) {
  if (raw.isEmpty) {
    if (release) {
      throw const FormatException('Bản release cần API_BASE_URL https');
    }
    return null;
  }
  final uri = Uri.parse(raw);
  if (!(uri.isScheme('http') || uri.isScheme('https')) || uri.host.isEmpty) {
    throw const FormatException('API_BASE_URL phải là địa chỉ http(s)');
  }
  if (release && !uri.isScheme('https')) {
    throw const FormatException('Bản release chỉ nhận API_BASE_URL https');
  }
  return uri;
}
