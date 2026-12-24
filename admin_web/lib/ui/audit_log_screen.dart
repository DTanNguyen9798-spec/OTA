import 'package:material_ui/material_ui.dart';

import '../data/admin_api.dart';
import '../data/api_client.dart';

/// Nhật ký quản trị hệ thống: ai làm gì, lúc nào, trên đối tượng nào. Chỉ đọc.
class AuditLogScreen extends StatefulWidget {
  const AuditLogScreen({super.key, required this.api});

  final AdminApi api;

  @override
  State<AuditLogScreen> createState() => _AuditLogScreenState();
}

class _AuditLogScreenState extends State<AuditLogScreen> {
  List<PlatformAuditEntry>? _entries;

  /// Trang vừa tải đầy thì có thể còn dòng cũ hơn.
  bool _hasMore = false;
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// Các nút khoá lúc đang tải nên không có hai lần tải chồng nhau.
  Future<void> _load({bool more = false}) async {
    final old = more ? _entries! : const <PlatformAuditEntry>[];
    setState(() {
      _loading = true;
      _error = null;
    });
    String? failure;
    try {
      final page = await widget.api.auditLog(
        before: more ? old.last.id : null,
      );
      _entries = [...old, ...page];
      _hasMore = page.length >= auditLogPageSize;
    } on ApiException catch (error) {
      failure = error.message;
    } catch (_) {
      failure = 'Có lỗi không mong đợi.\nHãy tải lại nhật ký.';
    }
    if (!mounted) return;
    setState(() {
      _loading = false;
      _error = failure;
    });
  }

  /// Mã chưa có tên thì hiện nguyên mã.
  static String _action(String action) => switch (action) {
    'platform_admin.granted' => 'Cấp quyền quản trị',
    'platform_admin.revoked' => 'Thu quyền quản trị',
    'platform_admin.logged_out' => 'Đăng xuất',
    'area.created' => 'Thêm khu vực',
    'area.updated' => 'Sửa khu vực',
    'area.deleted' => 'Xoá khu vực',
    'hotel.location_updated' => 'Sửa toạ độ khách sạn',
    'channel.created' => 'Thêm kênh',
    'channel.updated' => 'Sửa kênh',
    'channel_terms.created' => 'Thêm điều khoản kênh',
    'channel_room_map.created' => 'Khai hạng phòng kênh',
    'channel_room_map.updated' => 'Sửa hạng phòng kênh',
    'channel_room_map.deleted' => 'Xoá hạng phòng kênh',
    'channel_sender.created' => 'Khai người gửi kênh',
    'channel_sender.updated' => 'Sửa người gửi kênh',
    'inbound_email.handled' => 'Đánh dấu thư đã xử lý',
    'guest_app.anonymous_updated' => 'Đổi nút ẩn danh app Khách',
    'guest_device.no_show_reset' => 'Mở chặn máy khách',
    _ => action,
  };

  static String _target(String type) => switch (type) {
    'platform_admin' => 'Quản trị viên',
    'area' => 'Khu vực',
    'hotel' => 'Khách sạn',
    'channel' => 'Kênh',
    'inbound_email' => 'Thư đến',
    'booking' => 'Đơn',
    _ => type,
  };

  /// Giờ của máy đang mở web.
  static String _time(DateTime value) {
    final t = value.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(t.day)}/${two(t.month)}/${t.year} '
        '${two(t.hour)}:${two(t.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final entries = _entries;
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Nhật ký quản trị',
                style: theme.textTheme.headlineSmall,
              ),
            ),
            IconButton(
              key: const ValueKey('reloadAudit'),
              tooltip: 'Tải lại',
              icon: const Icon(Icons.refresh),
              onPressed: _loading ? null : _load,
            ),
          ],
        ),
        const SizedBox(height: 8),
        const Text('Thao tác của quản trị hệ thống, mới nhất trước.'),
        const SizedBox(height: 16),
        if (entries != null && entries.isEmpty)
          const Text('Chưa có thao tác nào.'),
        for (final entry in entries ?? const <PlatformAuditEntry>[])
          Card(
            key: ValueKey('audit-${entry.id}'),
            child: ListTile(
              title: Text(_action(entry.action)),
              subtitle: SelectableText(
                '${_time(entry.at)} · ${entry.actorCode ?? 'Lệnh trên máy chủ'}'
                '${entry.targetType == null ? '' : '\n${_target(entry.targetType!)}: ${entry.targetId}'}',
              ),
            ),
          ),
        if (_loading) const LinearProgressIndicator(),
        if (_error != null)
          Text(
            _error!,
            key: const ValueKey('auditError'),
            style: TextStyle(color: theme.colorScheme.error),
          ),
        if (_hasMore)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              key: const ValueKey('moreAudit'),
              onPressed: _loading ? null : () => _load(more: true),
              child: const Text('Xem cũ hơn'),
            ),
          ),
      ],
    );
  }
}
