import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'api_client.dart';
import 'hotel_time.dart';

/// Nơi giữ phiên đăng nhập giữa các lần mở app.
abstract interface class SessionStorage {
  Future<String?> read();
  Future<void> write(String value);
  Future<void> delete();
}

/// Keystore (Android), Keychain (iOS). Bản web mã hoá trong localStorage.
class SecureSessionStorage implements SessionStorage {
  static const _key = 'staff_session';
  static const _storage = FlutterSecureStorage();

  @override
  Future<String?> read() => _storage.read(key: _key);

  @override
  Future<void> write(String value) => _storage.write(key: _key, value: value);

  @override
  Future<void> delete() => _storage.delete(key: _key);
}

class Staff {
  const Staff({
    required this.displayName,
    required this.mustChangePassword,
    this.role,
    this.id,
    this.permissions = const [],
  });

  factory Staff.fromJson(Map<String, Object?> json) => Staff(
    displayName: json['displayName'] as String,
    mustChangePassword: json['mustChangePassword'] as bool,
    role: json['role'] as String?,
    id: json['id'] as String?,
    // Phản hồi đăng nhập chưa có trường này; `auth/me` có.
    permissions: [...?(json['permissions'] as List<Object?>?)?.cast<String>()],
  );

  final String displayName;
  final bool mustChangePassword;

  /// `owner`, `manager`, `receptionist`, `accountant`. Chỉ để ẩn hiện nút;
  /// quyền thật do máy chủ kiểm (StaffPolicy).
  final String? role;

  /// Sửa quy tắc nhận khách và số nhận tin: chủ và quản lý.
  bool get canManageHotel => role == 'owner' || role == 'manager';

  /// Thêm hạng phòng và phòng: chủ và quản lý (`StaffPolicy.manageRooms`).
  bool get canManageRooms => role == 'owner' || role == 'manager';

  /// Khoá tạm phòng, số phòng mở bán cho app Khách: mọi vai trò trừ kế toán
  /// (`StaffPolicy.manageRoomSales`).
  bool get canManageRoomSales =>
      role == 'owner' || role == 'manager' || role == 'receptionist';

  /// Tra khách cũ: chủ và quản lý (`StaffPolicy.lookupPastGuests`).
  bool get canLookupPastGuests => role == 'owner' || role == 'manager';

  /// Xem ai còn thiếu khai lưu trú, đánh dấu đã khai: chủ, quản lý, lễ tân
  /// (`StaffPolicy.declareStayGuests`).
  bool get canDeclareStays =>
      role == 'owner' || role == 'manager' || role == 'receptionist';

  /// Giấy tờ khách đã trả phòng: chủ và quản lý
  /// (`StaffPolicy.viewPastGuestDocuments`).
  bool get canViewPastGuests => role == 'owner' || role == 'manager';

  /// Xoá hồ sơ lưu trú nhập nhầm: chỉ chủ (`StaffPolicy.deleteStayGuests`).
  bool get canDeleteStayGuests => role == 'owner';

  /// Gán, gỡ khu vực của khách sạn: chỉ chủ (`StaffPolicy.assignHotelArea`).
  bool get canAssignHotelArea => role == 'owner';

  /// Chọn kênh được đánh dấu không hoàn tiền: chỉ chủ
  /// (`StaffPolicy.manageNonRefundableChannels`).
  bool get canManageNonRefundableChannels => role == 'owner';

  /// Id nhân viên, để màn nhân viên không cho tự sửa tài khoản mình.
  final String? id;

  /// Vào màn quản lý nhân viên: chủ và quản lý (`StaffPolicy.manageStaff`).
  bool get canManageStaff => role == 'owner' || role == 'manager';

  /// Cấp, thu quyền duyệt cho từng nhân viên: chỉ chủ
  /// (`StaffPolicy.grantApprovals`).
  bool get canGrantApprovals => role == 'owner';

  /// Chủ quản lý mọi vai trò, quản lý chỉ quản lý lễ tân (`manageRole`).
  bool canManageRole(String role) =>
      this.role == 'owner' ||
      (this.role == 'manager' && role == 'receptionist');

  /// Nhận đơn và chuông báo đơn mới (`operateBookings`): mọi vai trò trừ kế toán.
  bool get receivesBookings =>
      role == 'owner' || role == 'manager' || role == 'receptionist';

  /// "Khách đã ở xong" cho lượt quá giờ ra mà quầy quên nhận phòng: chủ và quản lý
  /// (`StaffPolicy.completeMissedStays`, câu 98).
  bool get canCompleteMissedStays => role == 'owner' || role == 'manager';

  /// Kế toán không được xem phòng và đơn: màn chính chỉ có các mục của kế toán.
  bool get isAccountant => role == 'accountant';

  /// Xem nhật ký thao tác: chỉ chủ (`viewAuditLog`).
  bool get canViewAuditLog => role == 'owner';

  /// Xem báo cáo đối soát kênh: chủ, quản lý, kế toán (`viewSettlements`).
  bool get canViewSettlements =>
      role == 'owner' || role == 'manager' || role == 'accountant';

  /// Kết ca, ghi khoản chi từ két: chủ, quản lý, lễ tân
  /// (`StaffPolicy.closeCashShifts`, câu 102).
  bool get canCloseCashShifts =>
      role == 'owner' || role == 'manager' || role == 'receptionist';

  /// Xem lại phiếu kết ca: chủ, quản lý (`StaffPolicy.viewCashShifts`).
  bool get canViewCashShifts => role == 'owner' || role == 'manager';

  /// Khoá kỳ đối soát: chủ, kế toán (`lockSettlements`).
  bool get canLockSettlements => role == 'owner' || role == 'accountant';

  /// Mở khoá kỳ đối soát: chỉ chủ (`unlockSettlements`).
  bool get canUnlockSettlements => role == 'owner';

  /// Quyền duyệt Chủ cấp riêng (`approve_payments`, `approve_channel_bookings`).
  final List<String> permissions;

  /// Duyệt chuyển khoản: Chủ luôn có, người khác khi được cấp
  /// (`StaffPolicy.approvePayments`).
  bool get canApprovePayments =>
      role == 'owner' || permissions.contains('approve_payments');

  /// Xem và xử lý thư của kênh cần xem tay: Chủ luôn có, người khác khi được cấp
  /// (`StaffPolicy.approveChannelBookings`).
  bool get canApproveChannelBookings =>
      role == 'owner' || permissions.contains('approve_channel_bookings');

  /// Đọc thư gốc của kênh: chỉ chủ, không cấp riêng được
  /// (`StaffPolicy.viewRawEmails`).
  bool get canViewRawEmails => role == 'owner';
}

enum AuthStatus {
  /// Đang đọc phiên đã lưu.
  starting,

  /// Có phiên đã lưu nhưng chưa hỏi được máy chủ.
  unreachable,
  signedOut,
  passwordChange,
  signedIn,
}

const sessionExpiredNotice = 'Phiên đăng nhập đã hết hạn, hãy đăng nhập lại.';

/// Đổi mật khẩu không rõ kết quả (mất mạng, hết giờ, proxy 502/503/504).
const passwordMaybeChangedNotice =
    'Không rõ mật khẩu đã đổi chưa, có thể đã đổi rồi. Hãy đăng xuất và thử '
    'đăng nhập bằng mật khẩu mới; không được thì dùng mật khẩu cũ.';

/// Máy chủ trả 2xx nhưng JSON sai dạng (thiếu trường, sai kiểu).
const _badData = ApiException(
  'Dữ liệu từ máy chủ không đúng. Thử lại sau.',
  statusCode: 200,
  errorCode: ApiException.invalidResponseCode,
);

/// Đọc phản hồi; sai dạng thì ném [ApiException] để màn báo lỗi như lỗi mạng.
T _parse<T>(T Function() read) {
  try {
    return read();
  } on TypeError {
    throw _badData;
  } on FormatException {
    throw _badData;
  }
}

class AuthController extends ChangeNotifier {
  AuthController({
    required this.api,
    required this.storage,
    this.clock = DateTime.now,
  }) {
    api.onUnauthorized = expireSession;
    api.onPasswordChangeRequired = () => _set(AuthStatus.passwordChange);
  }

  final ApiClient api;
  final SessionStorage storage;

  /// Giờ máy. Xoá phiên lưu đã quá hạn thì xét thẳng giờ này: độ lệch đo từ
  /// trước có thể đã cũ, vd. đồng hồ máy vừa được chỉnh.
  final DateTime Function() clock;

  /// Chạy trước khi gọi đăng xuất, lúc token còn dùng được (gỡ máy khỏi danh
  /// sách nhận thông báo). Lỗi hay chậm cũng không chặn đăng xuất.
  Future<void> Function()? beforeLogout;

  AuthStatus _status = AuthStatus.starting;
  Staff? _staff;
  String? _notice;

  /// Một lần đổi mật khẩu trước không rõ kết quả: có thể đã đổi.
  bool _passwordMaybeChanged = false;

  DateTime? _expiresAt;
  bool _expiredOnDuty = false;
  bool _leaving = false;

  /// Đã tới màn "Chưa vào được" với phiên này: quầy đang chờ vào, nên phiên mất
  /// lúc thử lại (tự động hay bấm nút) cũng phải reo.
  bool _waitingToEnter = false;

  /// Phiên còn bao lâu theo giờ máy chủ (âm là đã quá hạn), để máy quầy sai giờ
  /// không nhắc sai. `null` khi không có phiên.
  Duration? get sessionLeft => _expiresAt?.difference(toServerTime(clock()));

  /// Phiên tự mất khi quầy đang dùng, chưa ai đăng nhập lại: màn đăng nhập phải
  /// reo. Không tính lúc người dùng bấm đăng xuất hay mở app với phiên đã cũ.
  bool get expiredOnDuty => _expiredOnDuty;

  AuthStatus get status => _status;
  Staff? get staff => _staff;

  /// Lý do bị đưa về màn đăng nhập hoặc chưa vào được.
  String? get notice => _notice;

  Future<void>? _restoring;

  /// Tăng mỗi lần đăng xuất: lần khôi phục hay đổi mật khẩu cũ không được đụng
  /// vào phiên sau.
  int _session = 0;

  /// [quiet] là lần tự thử lại ở màn "Chưa vào được": không chuyển sang vòng
  /// chờ. Đang có một lần thì dùng lại, không gọi chồng.
  Future<void> restore({bool quiet = false}) =>
      _restoring ??= _restore(quiet).whenComplete(() => _restoring = null);

  Future<void> _restore(bool quiet) async {
    if (!quiet) _set(AuthStatus.starting);
    final session = _session;
    try {
      final saved = await storage.read();
      // Đã đăng xuất trong lúc chờ đọc.
      if (session != _session) return;
      if (saved == null) return _set(AuthStatus.signedOut);
      final json = jsonDecode(saved) as Map<String, Object?>;
      final expiresAt = DateTime.parse(json['expiresAt'] as String);
      if (!expiresAt.isAfter(clock())) {
        return await expireSession();
      }
      api.token = json['token'] as String;
      _expiresAt = expiresAt;
    } catch (_) {
      // Kho khoá hỏng (đổi máy, khôi phục sao lưu) thì đăng nhập lại.
      if (session != _session) return;
      return await _signOut(null);
    }
    final token = api.token;
    try {
      final me = await api.get('auth/me');
      // Đã đăng xuất hay đổi phiên trong lúc chờ thì không vào lại.
      if (api.token != token || session != _session) return;
      _enter(_parse(() => Staff.fromJson(me as Map<String, Object?>)));
    } on ApiException catch (error) {
      if (api.token != token || session != _session) return;
      // 401 thì `onUnauthorized` đã đưa về màn đăng nhập. Sai dạng thì như
      // lỗi mạng: giữ phiên, cho thử lại hoặc tự đăng xuất.
      if (_status == AuthStatus.signedOut) return;
      _waitingToEnter = true;
      _set(AuthStatus.unreachable, notice: error.message);
    }
  }

  Future<void> login({
    required String hotelCode,
    required String staffCode,
    required String password,
  }) async {
    api.token = null;
    final body = await api.post('auth/login', {
      'hotelCode': hotelCode.trim(),
      'staffCode': staffCode.trim(),
      'password': password,
    });
    // Đọc hết trước khi đặt hay lưu token: sai dạng thì không nửa đăng nhập.
    final (token, expiresAt, staff) = _parse(() {
      final result = body as Map<String, Object?>;
      return (
        result['token'] as String,
        DateTime.parse(result['expiresAt'] as String),
        Staff.fromJson(result['staff'] as Map<String, Object?>),
      );
    });
    api.token = token;
    _expiresAt = expiresAt;
    try {
      await storage.write(
        jsonEncode({
          'token': token,
          'expiresAt': expiresAt.toUtc().toIso8601String(),
        }),
      );
    } catch (_) {
      // Không lưu được thì vẫn làm việc, chỉ phải đăng nhập lại lần sau.
    }
    _enter(staff);
  }

  Future<void> changePassword({
    required String current,
    required String next,
  }) async {
    final session = _session;
    try {
      await api.post('auth/change-password', {
        'currentPassword': current,
        'newPassword': next,
      });
    } on ApiException catch (error) {
      // Đã đăng xuất rồi vào phiên khác trong lúc chờ: không đụng phiên mới.
      if (session != _session && _status != AuthStatus.signedOut) {
        // Đang đăng xuất dở (mới tăng một lần, ở đầu logout): giữ lại để màn
        // đăng nhập còn nhắc. Đã xong hẳn hay đã vào phiên mới thì thôi.
        if (error.outcomeUnknown && _session == session + 1) {
          _passwordMaybeChanged = true;
        }
        rethrow;
      }
      if (!error.outcomeUnknown) {
        // Lần trước có thể đã đổi (proxy 504 trước khi backend ghi xong) nên
        // mật khẩu cũ bị báo sai: hỏi lại, đã đổi thì vào luôn.
        if (_passwordMaybeChanged &&
            error.statusCode == 400 &&
            await _passwordChanged(session)) {
          return;
        }
        rethrow;
      }
      _passwordMaybeChanged = true;
      // Máy chủ có thể đã đổi xong. Hỏi lại: đã đổi thì vào luôn. Không chắc
      // thì không coi là chưa đổi: bấm lại với mật khẩu cũ sẽ bị báo sai và
      // trừ lượt thử.
      if (await _passwordChanged(session)) return;
      if (_status == AuthStatus.signedOut) {
        _set(AuthStatus.signedOut, notice: passwordMaybeChangedNotice);
      }
      throw ApiException(
        passwordMaybeChangedNotice,
        statusCode: error.statusCode,
        errorCode: error.errorCode,
        gatewayAfterWrite: error.gatewayAfterWrite,
      );
    }
    // Đã đăng xuất trong lúc chờ (staff, token đã xoá) thì không vào lại.
    if (session != _session) return;
    _set(AuthStatus.signedIn);
  }

  /// `true` khi máy chủ xác nhận phiên này không còn phải đổi mật khẩu.
  Future<bool> _passwordChanged(int session) async {
    final Staff staff;
    try {
      final me = await api.get('auth/me');
      staff = _parse(() => Staff.fromJson(me as Map<String, Object?>));
    } on ApiException {
      return false;
    }
    // Đã đăng xuất trong lúc chờ thì không vào lại.
    if (staff.mustChangePassword || session != _session) return false;
    _enter(staff);
    return true;
  }

  Future<void> logout() async {
    _leaving = true;
    try {
      await _logout();
    } finally {
      _leaving = false;
    }
  }

  Future<void> _logout() async {
    // Đổi phiên ngay: phản hồi về trong lúc đang gọi đăng xuất không được vào lại.
    _session++;
    final hook = beforeLogout;
    if (hook != null && api.token != null) {
      try {
        await hook().timeout(const Duration(seconds: 5));
      } catch (_) {}
    }
    if (api.token != null) {
      try {
        await api.post('auth/logout');
      } on ApiException {
        // Mất mạng vẫn phải thoát được; phiên trên máy chủ tự hết hạn.
      }
    }
    await _signOut(_passwordMaybeChanged ? passwordMaybeChangedNotice : null);
  }

  /// Đọc lại tài khoản (`auth/me`) để biết quyền duyệt vừa được cấp hay thu.
  /// Phản hồi đăng nhập không có quyền cấp riêng, nên gọi sau khi vào app và
  /// khi mở lại app. Lỗi thì giữ nguyên; 401 thì `onUnauthorized` lo.
  Future<void> refreshStaff() async {
    final token = api.token;
    if (_status != AuthStatus.signedIn || token == null) return;
    final Staff staff;
    try {
      final me = await api.get('auth/me');
      staff = _parse(() => Staff.fromJson(me as Map<String, Object?>));
    } on ApiException {
      return;
    }
    // Đã đăng xuất, đổi phiên, hay phải đổi mật khẩu trong lúc chờ: bỏ qua.
    if (_status != AuthStatus.signedIn ||
        api.token != token ||
        staff.mustChangePassword ||
        (_staff?.id != null && staff.id != _staff?.id)) {
      return;
    }
    _staff = staff;
    notifyListeners();
  }

  /// Phiên không còn: máy chủ trả 401, đóng kênh báo đơn, hoặc phiên lưu trên
  /// máy đã quá hạn.
  ///
  /// Mở app lúc mất mạng thì chưa biết vai trò (phiên lưu không có), nên kế toán
  /// gặp đúng ca đó cũng bị reo: chấp nhận, chạm là tắt, không lưu thêm vai trò.
  Future<void> expireSession() {
    if (!_leaving &&
        !(_staff?.isAccountant ?? false) &&
        (_status == AuthStatus.signedIn || _waitingToEnter)) {
      _expiredOnDuty = true;
    }
    return _signOut(sessionExpiredNotice);
  }

  void _enter(Staff staff) {
    _passwordMaybeChanged = false;
    _expiredOnDuty = false;
    _waitingToEnter = false;
    _staff = staff;
    _set(
      staff.mustChangePassword
          ? AuthStatus.passwordChange
          : AuthStatus.signedIn,
    );
  }

  Future<void> _signOut(String? notice) async {
    _session++;
    _passwordMaybeChanged = false;
    api.token = null;
    _expiresAt = null;
    _waitingToEnter = false;
    _staff = null;
    _set(AuthStatus.signedOut, notice: notice);
    try {
      await storage.delete();
    } catch (_) {}
  }

  void _set(AuthStatus status, {String? notice}) {
    _status = status;
    _notice = notice;
    notifyListeners();
  }
}
