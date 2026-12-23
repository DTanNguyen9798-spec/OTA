import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'api_client.dart';

/// Nơi giữ phiên đăng nhập giữa các lần mở trang.
abstract interface class SessionStorage {
  Future<String?> read();
  Future<void> write(String value);
  Future<void> delete();
}

/// Bản web: mã hoá trong localStorage của trình duyệt.
class SecureSessionStorage implements SessionStorage {
  static const _key = 'platform_admin_session';
  static const _storage = FlutterSecureStorage();

  @override
  Future<String?> read() => _storage.read(key: _key);

  @override
  Future<void> write(String value) => _storage.write(key: _key, value: value);

  @override
  Future<void> delete() => _storage.delete(key: _key);
}

/// Người quản trị hệ thống đang đăng nhập (`GET /platform/me`).
class PlatformAdmin {
  const PlatformAdmin({
    required this.code,
    required this.displayName,
    required this.expiresAt,
  });

  factory PlatformAdmin.fromJson(Map<String, Object?> json) => PlatformAdmin(
    code: json['code'] as String,
    displayName: json['displayName'] as String,
    expiresAt: DateTime.parse(json['expiresAt'] as String),
  );

  final String code;
  final String displayName;
  final DateTime expiresAt;
}

enum AuthStatus {
  /// Đang đọc phiên đã lưu.
  starting,

  /// Có phiên đã lưu nhưng chưa hỏi được máy chủ.
  unreachable,
  signedOut,
  signedIn,
}

const sessionExpiredNotice = 'Phiên đăng nhập đã hết hạn, hãy đăng nhập lại.';

/// Token quản trị hệ thống có tiền tố này (backend `PlatformSessionService`).
const platformTokenPrefix = 'pa_';

/// Đăng nhập bằng token in ra từ lệnh `npm run platform:admin grant` trên máy
/// chủ: backend không có mật khẩu cho quản trị hệ thống.
class AuthController extends ChangeNotifier {
  AuthController({
    required this.api,
    required this.storage,
    this.clock = DateTime.now,
  }) {
    api.onUnauthorized = () => _clearing = _signOut(sessionExpiredNotice);
  }

  final ApiClient api;
  final SessionStorage storage;
  final DateTime Function() clock;

  AuthStatus _status = AuthStatus.starting;
  PlatformAdmin? _admin;
  String? _notice;

  /// Việc xoá phiên đã lưu do 401 khởi động.
  Future<void>? _clearing;

  AuthStatus get status => _status;
  PlatformAdmin? get admin => _admin;

  /// Lý do bị đưa về màn đăng nhập hoặc chưa vào được.
  String? get notice => _notice;

  Future<void> restore() async {
    _set(AuthStatus.starting);
    try {
      final saved = await storage.read();
      if (saved == null) {
        // Tab khác đã xoá phiên: không giữ token cũ trong bộ nhớ.
        api.token = null;
        _admin = null;
        return _set(AuthStatus.signedOut);
      }
      final json = jsonDecode(saved) as Map<String, Object?>;
      final expiresAt = DateTime.parse(json['expiresAt'] as String);
      if (!expiresAt.isAfter(clock())) {
        return await _signOut(sessionExpiredNotice);
      }
      api.token = json['token'] as String;
    } catch (_) {
      return await _signOut(null);
    }
    try {
      final token = api.token;
      final admin = await _me();
      // Đăng xuất (hoặc đổi phiên) trong lúc chờ: phản hồi này đã cũ.
      if (api.token == token) _enter(admin);
    } on ApiException catch (error) {
      // 401 thì `onUnauthorized` đã đưa về màn đăng nhập.
      if (_status == AuthStatus.signedOut) return await _clearing;
      _set(AuthStatus.unreachable, notice: error.message);
    }
  }

  /// Ném [ApiException] khi token sai hoặc không tới được máy chủ.
  Future<void> login(String token) async {
    final value = token.trim();
    if (!value.startsWith(platformTokenPrefix)) {
      throw const ApiException(
        'Token quản trị hệ thống bắt đầu bằng "$platformTokenPrefix".',
      );
    }
    // Đặt token trước để hỏi máy chủ; 401 lúc này là token sai, không phải
    // phiên cũ hết hạn, nên tạm bỏ `onUnauthorized`.
    final onUnauthorized = api.onUnauthorized;
    api.onUnauthorized = null;
    api.token = value;
    final PlatformAdmin admin;
    try {
      admin = await _me();
    } on ApiException catch (error) {
      api.token = null;
      if (error.statusCode == 401) {
        throw const ApiException(
          'Token sai, hết hạn hoặc đã bị thu hồi.',
          statusCode: 401,
        );
      }
      rethrow;
    } catch (_) {
      // Lỗi nào cũng không được giữ token vừa nhập.
      api.token = null;
      rethrow;
    } finally {
      api.onUnauthorized = onUnauthorized;
    }
    try {
      await storage.write(
        jsonEncode({
          'token': value,
          'expiresAt': admin.expiresAt.toUtc().toIso8601String(),
        }),
      );
    } catch (_) {
      // Không lưu được thì vẫn làm việc, chỉ phải đăng nhập lại lần sau.
    }
    _enter(admin);
  }

  /// Thu hồi phiên trên máy chủ rồi xoá token khỏi trình duyệt.
  Future<void> logout() async {
    final token = api.token;
    if (token != null) {
      try {
        await api.post('platform/logout');
      } on ApiException {
        // Mất mạng vẫn phải thoát được; phiên trên máy chủ tự hết hạn.
      }
      // Phản hồi muộn: đã đăng nhập phiên khác trong lúc chờ thì để yên.
      if (api.token != null && api.token != token) return;
    }
    await _signOut(null, token);
  }

  /// Máy chủ trả 2xx mà JSON sai dạng thì ném [ApiException] như lỗi mạng:
  /// màn báo lỗi được, phiên đã lưu không bị xoá.
  Future<PlatformAdmin> _me() async {
    final body = await api.get('platform/me');
    try {
      return PlatformAdmin.fromJson(body as Map<String, Object?>);
    } on TypeError {
      throw _badData;
    } on FormatException {
      throw _badData;
    }
  }

  static const _badData = ApiException(
    'Dữ liệu từ máy chủ không đúng. Thử lại sau.',
    statusCode: 200,
    errorCode: ApiException.invalidResponseCode,
  );

  void _enter(PlatformAdmin admin) {
    _admin = admin;
    _set(AuthStatus.signedIn);
  }

  Future<void> _signOut(String? notice, [String? ended]) async {
    final token = ended ?? api.token;
    api.token = null;
    _admin = null;
    _set(AuthStatus.signedOut, notice: notice);
    try {
      // Tab khác có thể vừa lưu phiên mới: chỉ xoá phiên vừa kết thúc.
      if (token != null && await _savedByOtherSession(token)) return;
      await storage.delete();
    } catch (_) {}
  }

  Future<bool> _savedByOtherSession(String token) async {
    try {
      final saved = await storage.read();
      if (saved == null) return false;
      final other = (jsonDecode(saved) as Map<String, Object?>)['token'];
      return other is String && other != token;
    } catch (_) {
      // Phiên lưu hỏng hoặc không đọc được: cứ xoá.
      return false;
    }
  }

  void _set(AuthStatus status, {String? notice}) {
    _status = status;
    _notice = notice;
    notifyListeners();
  }
}
