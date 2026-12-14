/// Địa chỉ máy chủ, truyền lúc build/chạy:
/// `flutter run --dart-define=API_BASE_URL=http://10.0.2.2:3000`
/// (10.0.2.2 là máy dev nhìn từ máy ảo Android).
const String _apiBaseUrl = String.fromEnvironment('API_BASE_URL');

/// null khi chưa cấu hình. Ném [FormatException] nếu địa chỉ sai, để lỗi lộ
/// ngay lúc khởi động chứ không phải ở lần gọi đầu tiên.
Uri? apiBaseUrl([String raw = _apiBaseUrl]) {
  if (raw.isEmpty) return null;
  final uri = Uri.parse(raw);
  if (!(uri.isScheme('http') || uri.isScheme('https')) || uri.host.isEmpty) {
    throw const FormatException('API_BASE_URL phải là địa chỉ http(s)');
  }
  return uri;
}
