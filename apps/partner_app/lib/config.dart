/// Địa chỉ API truyền lúc build: `--dart-define=API_BASE_URL=...`.
const apiBaseUrlSetting = String.fromEnvironment('API_BASE_URL');

/// Để trống thì suy ra từ địa chỉ API. Cần khai khi `flutter run` bản web:
/// proxy của Flutter không chuyển tiếp WebSocket.
const frontDeskUrlSetting = String.fromEnvironment('FRONT_DESK_URL');

const _localHosts = {'localhost', '127.0.0.1', '10.0.2.2'};

/// `null` nếu chưa cấu hình hoặc cấu hình không dùng được.
///
/// Bản web nhận được đường dẫn tương đối (`/api/`), tính theo địa chỉ trang.
/// Bản phát hành bắt buộc HTTPS vì mỗi request đều mang token đăng nhập.
Uri? resolveApiBaseUrl(
  String setting, {
  required bool web,
  required bool release,
  required Uri page,
}) {
  if (setting.trim().isEmpty) return null;
  var url = Uri.tryParse(setting.trim());
  if (url == null) return null;
  if (!url.hasScheme) {
    if (!web) return null;
    url = page.resolveUri(url);
  }
  if (url.scheme != 'https' && url.scheme != 'http') return null;
  if (url.host.isEmpty) return null;
  if (release && url.scheme == 'http' && !_localHosts.contains(url.host)) {
    return null;
  }
  // Thiếu "/" cuối thì `resolve` sẽ nuốt mất đoạn đường dẫn cuối.
  return url.path.endsWith('/') ? url : url.replace(path: '${url.path}/');
}

/// Địa chỉ WebSocket báo đơn. `null` nếu cấu hình không dùng được.
Uri? resolveFrontDeskUrl(
  String setting, {
  required Uri api,
  required bool release,
}) {
  if (setting.trim().isEmpty) {
    return api
        .resolve('front-desk')
        .replace(scheme: api.scheme == 'https' ? 'wss' : 'ws');
  }
  final url = Uri.tryParse(setting.trim());
  if (url == null || url.host.isEmpty) return null;
  if (url.scheme != 'wss' && url.scheme != 'ws') return null;
  if (release && url.scheme == 'ws' && !_localHosts.contains(url.host)) {
    return null;
  }
  return url;
}
