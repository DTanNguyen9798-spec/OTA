import 'api_client.dart';

/// Vai trò nhân viên, thứ tự giống `STAFF_ROLES` của backend.
const staffRoles = ['owner', 'manager', 'receptionist', 'accountant'];

String roleLabel(String role) => switch (role) {
  'owner' => 'Chủ',
  'manager' => 'Quản lý',
  'receptionist' => 'Lễ tân',
  'accountant' => 'Kế toán',
  _ => role,
};

/// Một tài khoản nhân viên (backend `StaffAccount`).
class StaffAccount {
  const StaffAccount({
    required this.id,
    required this.code,
    required this.displayName,
    required this.role,
    required this.isActive,
    required this.mustChangePassword,
  });

  factory StaffAccount.fromJson(Map<String, Object?> json) => StaffAccount(
    id: json['id'] as String,
    code: json['code'] as String,
    displayName: json['displayName'] as String,
    role: json['role'] as String,
    isActive: json['isActive'] as bool,
    mustChangePassword: json['mustChangePassword'] as bool,
  );

  final String id;
  final String code;
  final String displayName;
  final String role;
  final bool isActive;

  /// Đang dùng mật khẩu tạm, chưa đổi.
  final bool mustChangePassword;
}

/// Một dòng nhật ký thao tác (backend `AuditRecord`), mới nhất trước.
class AuditRecord {
  const AuditRecord({
    required this.id,
    required this.at,
    required this.action,
    this.actorCode,
    this.targetType,
    this.targetId,
    this.details = const {},
  });

  factory AuditRecord.fromJson(Map<String, Object?> json) => AuditRecord(
    // Postgres bigint có thể tới dưới dạng chuỗi hoặc số.
    id: '${json['id']}',
    at: DateTime.parse(json['at'] as String).toLocal(),
    action: json['action'] as String,
    actorCode: json['actorCode'] as String?,
    targetType: json['targetType'] as String?,
    targetId: json['targetId'] as String?,
    details: (json['details'] as Map<String, Object?>?) ?? const {},
  );

  final String id;
  final DateTime at;
  final String action;

  /// null khi chạy lệnh trên máy chủ hoặc chưa đăng nhập.
  final String? actorCode;
  final String? targetType;
  final String? targetId;
  final Map<String, Object?> details;
}

/// Số dòng mỗi trang nhật ký (backend cho 1–200).
const auditPageSize = 50;

/// Quản lý nhân viên và nhật ký. Lỗi ném [ApiException].
/// Không ghi log: phản hồi tạo tài khoản và đặt lại mật khẩu có mật khẩu tạm.
abstract interface class StaffApi {
  Future<List<StaffAccount>> list();

  /// Trả mật khẩu tạm, chỉ có một lần; app chỉ hiện ra, không lưu.
  Future<({StaffAccount staff, String temporaryPassword})> create({
    required String code,
    required String displayName,
    required String role,
  });

  /// Gửi các trường khác null. Đổi vai trò hoặc khoá thì máy chủ đăng xuất mọi máy.
  Future<StaffAccount> update(
    String id, {
    String? displayName,
    String? role,
    bool? isActive,
  });

  /// Trả mật khẩu tạm mới; máy chủ đăng xuất mọi máy của người đó.
  Future<String> resetPassword(String id);

  /// Số phiên đã đăng xuất.
  Future<int> revokeSessions(String id);

  /// [before] là id dòng cuối của trang trước.
  Future<List<AuditRecord>> auditLog({
    String? before,
    int limit = auditPageSize,
  });
}

class HttpStaffApi implements StaffApi {
  HttpStaffApi(this.client);

  final ApiClient client;

  @override
  Future<List<StaffAccount>> list() async =>
      (await client.get('staff') as List<Object?>)
          .cast<Map<String, Object?>>()
          .map(StaffAccount.fromJson)
          .toList();

  @override
  Future<({StaffAccount staff, String temporaryPassword})> create({
    required String code,
    required String displayName,
    required String role,
  }) async {
    final body = await client.post('staff', {
      'code': code,
      'displayName': displayName,
      'role': role,
    }) as Map<String, Object?>;
    return (
      staff: StaffAccount.fromJson(body['staff'] as Map<String, Object?>),
      temporaryPassword: body['temporaryPassword'] as String,
    );
  }

  @override
  Future<StaffAccount> update(
    String id, {
    String? displayName,
    String? role,
    bool? isActive,
  }) async => StaffAccount.fromJson(
    await client.patch('staff/$id', {
      'displayName': ?displayName,
      'role': ?role,
      'isActive': ?isActive,
    }) as Map<String, Object?>,
  );

  @override
  Future<String> resetPassword(String id) async =>
      (await client.post('staff/$id/reset-password')
              as Map<String, Object?>)['temporaryPassword']
          as String;

  @override
  Future<int> revokeSessions(String id) async =>
      (await client.post('staff/$id/revoke-sessions')
              as Map<String, Object?>)['revoked']
          as int;

  @override
  Future<List<AuditRecord>> auditLog({
    String? before,
    int limit = auditPageSize,
  }) async =>
      (await client.get('audit-log', {'limit': '$limit', 'before': ?before})
              as List<Object?>)
          .cast<Map<String, Object?>>()
          .map(AuditRecord.fromJson)
          .toList();
}
