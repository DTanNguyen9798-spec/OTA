import 'package:material_ui/material_ui.dart';

import '../data/api_client.dart';
import '../data/staff_api.dart';

/// Nhật ký thao tác của khách sạn, mới nhất trước. Chỉ chủ mở được
/// (máy chủ cũng chặn). Chỉ đọc: nhật ký chỉ thêm, không sửa xoá.
class AuditLogScreen extends StatefulWidget {
  const AuditLogScreen({super.key, required this.api});

  final StaffApi api;

  @override
  State<AuditLogScreen> createState() => _AuditLogScreenState();
}

/// Tên thao tác dễ đọc. Thao tác chưa có ở đây thì hiện nguyên mã.
const auditActionLabels = {
  'auth.login': 'Đăng nhập',
  'auth.login_failed': 'Đăng nhập sai',
  'auth.locked': 'Tạm khoá vì sai mật khẩu',
  'auth.logout': 'Đăng xuất',
  'auth.password_changed': 'Đổi mật khẩu',
  'auth.password_change_failed': 'Đổi mật khẩu không được',
  'staff.created': 'Thêm nhân viên',
  'staff.updated': 'Sửa nhân viên',
  'staff.password_reset': 'Đặt lại mật khẩu',
  'staff.sessions_revoked': 'Đăng xuất mọi máy',
  'staff.permission_granted': 'Cấp quyền duyệt',
  'staff.permission_revoked': 'Thu quyền duyệt',
  'hotel.booking_rules_updated': 'Sửa quy tắc nhận khách',
  'hotel.cleaning_minutes_updated': 'Sửa phút dọn phòng',
  'hotel.area_assigned': 'Gán khu vực',
  'hotel.area_unassigned': 'Gỡ khu vực',
  'hotel.room_rate_updated': 'Sửa bảng giá phòng',
  'hotel.room_rate_deleted': 'Xoá giá hạng phòng',
  'hotel.rate_rule_created': 'Thêm giá riêng',
  'hotel.rate_rule_updated': 'Sửa giá riêng',
  'hotel.rate_rule_deleted': 'Xoá giá riêng',
  'hotel.guest_anonymous_updated': 'Bật/tắt ẩn danh khách',
  'hotel.alert_settings_updated': 'Sửa báo lại bằng tin nhắn',
  'hotel.channel_threshold_updated': 'Sửa ngưỡng đóng kênh',
  'room_type.created': 'Thêm hạng phòng',
  'room_type.updated': 'Sửa tên hạng phòng',
  'room.created': 'Thêm phòng',
  'room.activated': 'Bật lại phòng',
  'room.deactivated': 'Ngừng phòng',
  'room.code_updated': 'Sửa mã phòng',
  'room.type_changed': 'Đổi hạng phòng',
  'room.locked': 'Khoá tạm phòng',
  'room.unlocked': 'Mở khoá phòng',
  'room.cleaned': 'Báo phòng đã dọn xong',
  'room_type.sale_cap_set': 'Nhập số phòng mở bán',
  'booking.held': 'Giữ chỗ',
  'booking.confirmed': 'Xác nhận đơn',
  'booking.cancelled': 'Huỷ đơn',
  'booking.acknowledged': 'Nhận đơn',
  'booking.guest_moved': 'Chuyển phòng',
  'booking.walk_in': 'Khách vãng lai',
  'booking.room_assigned': 'Xếp phòng',
  'booking.checked_in': 'Nhận phòng',
  'booking.checked_out': 'Trả phòng',
  'booking.extended': 'Gia hạn',
  'booking.stay_completed': 'Khách đã ở xong',
  'booking.no_show': 'Khách không đến',
  'booking.amended': 'Sửa giờ đơn đã chốt',
  'booking.price_updated': 'Ghi giá thật',
  'payment.recorded': 'Ghi khoản đã thu',
  'payment.corrected': 'Sửa khoản đã thu',
  'payment.reviewed': 'Duyệt chuyển khoản',
  'payment.review_reopened': 'Chờ duyệt lại chuyển khoản',
  'cash_shift.expense_recorded': 'Ghi khoản chi từ két',
  'cash_shift.expense_voided': 'Huỷ khoản chi từ két',
  'cash_shift.closed': 'Kết ca',
  'stay_guest.created': 'Nhập hồ sơ lưu trú',
  'stay_guest.updated': 'Sửa hồ sơ lưu trú',
  'stay_guest.viewed': 'Xem hồ sơ lưu trú',
  'stay_guest.declared': 'Đánh dấu đã khai lưu trú',
  'stay_guest.deleted': 'Xoá hồ sơ lưu trú',
  'guest_lookup.searched': 'Tra khách cũ',
  'booking.external_code_added': 'Bổ sung mã đơn của kênh',
  'hotel.non_refundable_channel_updated': 'Bật/tắt kênh không hoàn tiền',
  'booking.non_refundable_updated': 'Đánh dấu đơn không hoàn tiền',
  'booking.cancelled_by_updated': 'Sửa bên huỷ đơn',
  'settlement.locked': 'Khoá kỳ đối soát',
  'settlement.unlocked': 'Mở khoá kỳ đối soát',
  'alert_contact.created': 'Thêm số nhận tin',
  'alert_contact.removed': 'Xoá số nhận tin',
  'area.created': 'Tạo khu vực',
  'area.updated': 'Sửa khu vực',
  'channel.created': 'Tạo kênh',
  'channel.updated': 'Sửa kênh',
  'channel_terms.created': 'Ghi điều khoản kênh',
  'platform_admin.granted': 'Cấp quyền quản trị hệ thống',
  'platform_admin.revoked': 'Thu quyền quản trị hệ thống',
  'platform_admin.logged_out': 'Quản trị hệ thống đăng xuất',
  'guest_app.anonymous_updated': 'Bật/tắt ẩn danh app Khách',
  'inbound_email.handled': 'Đã xử lý thư đến',
  'inbound_email.raw_viewed': 'Đọc thư gốc của kênh',
};

String _two(int n) => n.toString().padLeft(2, '0');

String formatAuditTime(DateTime t) =>
    '${_two(t.day)}/${_two(t.month)} ${_two(t.hour)}:${_two(t.minute)}';

class _AuditLogScreenState extends State<AuditLogScreen> {
  final List<AuditRecord> _items = [];
  bool _loading = false;

  /// Trang cuối ít hơn [auditPageSize] dòng thì hết.
  bool _done = false;
  String? _error;

  /// Lần "Tải lại" hỏng: danh sách đang hiện là của lần trước.
  String? _reloadError;
  bool _reloading = false;

  static const _badData = 'Dữ liệu từ máy chủ không đúng. Thử lại sau.';

  @override
  void initState() {
    super.initState();
    _more();
  }

  /// Danh sách cũ chỉ bị thay khi trang đầu mới đã về.
  Future<void> _reload() => _more(fromStart: true);

  Future<void> _more({bool fromStart = false}) async {
    if (_loading || (_done && !fromStart)) return;
    final keep = fromStart && _items.isNotEmpty;
    setState(() {
      _loading = true;
      _reloading = keep;
      _error = null;
      _reloadError = null;
    });
    String? error;
    try {
      final page = await widget.api.auditLog(
        before: fromStart || _items.isEmpty ? null : _items.last.id,
      );
      if (!mounted) return;
      if (fromStart) _items.clear();
      _items.addAll(page);
      _done = page.length < auditPageSize;
    } on ApiException catch (e) {
      error = e.message;
      if (e.statusCode == 403) _items.clear();
    } on TypeError {
      error = _badData;
    } on FormatException {
      error = _badData;
    }
    if (mounted) {
      setState(() {
        _loading = false;
        _reloading = false;
        if (keep && _items.isNotEmpty) {
          _reloadError = error;
        } else {
          _error = error;
        }
      });
    }
  }

  static String _details(AuditRecord r) => [
    if (r.targetType != null) '${r.targetType} ${r.targetId ?? ''}'.trim(),
    for (final e in r.details.entries) '${e.key}: ${e.value}',
  ].join(' · ');

  Widget _tile(AuditRecord r) {
    final details = _details(r);
    return ListTile(
      key: ValueKey('audit-${r.id}'),
      dense: true,
      title: Text(auditActionLabels[r.action] ?? r.action),
      subtitle: Text(
        '${formatAuditTime(r.at)} · ${r.actorCode ?? 'hệ thống'}'
        '${details.isEmpty ? '' : '\n$details'}',
      ),
    );
  }

  Widget _footer() {
    final error = _error;
    if (error != null) {
      return ListTile(
        title: Text(error),
        trailing: TextButton(
          // Đã tải hết rồi mới lỗi thì _more bị bỏ qua: tải lại từ đầu.
          onPressed: _items.isEmpty ? _reload : _more,
          child: const Text('Thử lại'),
        ),
      );
    }
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.all(16),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (_done) {
      return ListTile(
        title: Text(_items.isEmpty ? 'Chưa có nhật ký.' : 'Hết nhật ký.'),
      );
    }
    return Center(
      child: TextButton(
        key: const ValueKey('auditMore'),
        onPressed: _more,
        child: const Text('Xem cũ hơn'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Nhật ký thao tác'),
      actions: [
        IconButton(
          tooltip: 'Tải lại',
          onPressed: _loading ? null : _reload,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: Column(
      children: [
        if (_reloading) const LinearProgressIndicator(),
        if (_reloadError case final error?)
          ListTile(
            key: const ValueKey('auditStale'),
            leading: const Icon(Icons.cloud_off),
            title: const Text('Chưa tải lại được, đang hiện danh sách cũ'),
            subtitle: Text(error),
            trailing: TextButton(
              onPressed: _reload,
              child: const Text('Thử lại'),
            ),
          ),
        Expanded(
          child: ListView.builder(
            itemCount: _items.length + 1,
            itemBuilder: (_, index) =>
                index < _items.length ? _tile(_items[index]) : _footer(),
          ),
        ),
      ],
    ),
  );
}
