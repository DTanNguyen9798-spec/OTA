import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/admin_api.dart';
import '../data/api_client.dart';

import 'common.dart';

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
  bool _loadingMore = false;
  String? _error;
  String _query = '';

  /// Lần tải lỗi là "Xem cũ hơn": "Thử lại" tải đúng trang đó.
  bool _failedMore = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// Các nút khoá lúc đang tải nên không có hai lần tải chồng nhau.
  Future<void> _load({bool more = false}) async {
    _loadingMore = more;
    final old = more ? _entries! : const <PlatformAuditEntry>[];
    setState(() {
      _loading = true;
      _error = null;
    });
    String? failure;
    try {
      final page = await widget.api.auditLog(before: more ? old.last.id : null);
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
      _failedMore = more;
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
    'hotel.created' => 'Tạo khách sạn',
    'hotel.location_updated' => 'Sửa địa chỉ, toạ độ, số điện thoại khách sạn',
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

  static final _uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
    caseSensitive: false,
  );

  /// UUID chỉ hiện 8 ký tự đầu; mã đọc được (mã kênh...) giữ nguyên.
  static String _shortId(String id) =>
      _uuid.hasMatch(id) ? '${id.substring(0, 8)}…' : id;

  Future<void> _copy(String id) async {
    await Clipboard.setData(ClipboardData(text: id));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Đã chép mã đầy đủ.')));
  }

  /// Giờ của máy đang mở web.
  static String _time(DateTime value) {
    final t = value.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(t.day)}/${two(t.month)}/${t.year} '
        '${two(t.hour)}:${two(t.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final entries = _entries;
    final shown = filterRows(
      entries ?? const <PlatformAuditEntry>[],
      _query,
      (e) => [
        _action(e.action),
        e.actorCode ?? 'Lệnh trên máy chủ',
        if (e.targetType case final type?) _target(type),
        e.targetId,
        _time(e.at),
      ],
    );
    return ListView(
      padding: pagePadding(context),
      children: [
        PageHeader(
          'Nhật ký quản trị',
          action: IconButton(
            key: const ValueKey('reloadAudit'),
            tooltip: 'Tải lại',
            icon: const Icon(Icons.refresh),
            onPressed: _loading ? null : _load,
          ),
        ),
        const SizedBox(height: 8),
        const Text('Thao tác của quản trị hệ thống, mới nhất trước.'),
        const SizedBox(height: 8),
        if (_loading && !_loadingMore && entries != null) const Reloading(),
        if (entries != null && entries.isNotEmpty)
          SearchField(
            query: _query,
            label: 'Tìm thao tác, người làm, đối tượng',
            onChanged: (value) => setState(() => _query = value),
          ),
        if (entries != null && _hasMore)
          Text(
            'Chỉ tìm trong ${entries.length} dòng đã tải. Bấm "Xem cũ hơn" ở '
            'cuối để tải thêm.',
          ),
        if (entries == null && _loading) const Loading(),
        if (entries != null && entries.isEmpty)
          const EmptyState('Chưa có thao tác nào.'),
        if (entries != null && entries.isNotEmpty && shown.isEmpty)
          NoMatch(_query),
        for (final entry in shown)
          Card(
            key: ValueKey('audit-${entry.id}'),
            child: ListTile(
              title: Text(_action(entry.action)),
              subtitle: SelectableText(
                '${_time(entry.at)} · ${entry.actorCode ?? 'Lệnh trên máy chủ'}'
                '${entry.targetType == null ? '' : '\n${_target(entry.targetType!)}: ${_shortId(entry.targetId!)}'}',
              ),
              trailing: _uuid.hasMatch(entry.targetId ?? '')
                  ? IconButton(
                      key: ValueKey('copyTarget-${entry.id}'),
                      tooltip: 'Chép mã đầy đủ: ${entry.targetId}',
                      icon: const Icon(Icons.copy),
                      onPressed: () => _copy(entry.targetId!),
                    )
                  : null,
            ),
          ),
        if (_loading && _loadingMore) const Reloading(label: 'Đang tải thêm…'),
        if (_error != null)
          ErrorNotice(
            _error!,
            textKey: const ValueKey('auditError'),
            onRetry: () => _load(more: _failedMore),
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
