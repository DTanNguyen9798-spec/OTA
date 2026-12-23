import 'package:material_ui/material_ui.dart';

import '../data/admin_api.dart';
import '../data/api_client.dart';

/// Thư của kênh mà máy chủ không nhận ra khách sạn. Chỉ xem; chỉ hiện đúng
/// những gì API trả.
class InboundEmailsScreen extends StatefulWidget {
  const InboundEmailsScreen({super.key, required this.api});

  final AdminApi api;

  @override
  State<InboundEmailsScreen> createState() => _InboundEmailsScreenState();
}

class _InboundEmailsScreenState extends State<InboundEmailsScreen> {
  List<InboundEmail>? _emails;
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// Nút tải lại khoá lúc đang tải nên không có hai lần tải chồng nhau.
  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final emails = await widget.api.inboundEmails();
      if (mounted) setState(() => _emails = emails);
    } on ApiException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      // Không chuyển lỗi gốc ra log: phản hồi có địa chỉ người gửi.
      if (mounted) {
        setState(
          () => _error = 'Có lỗi không mong đợi.\nHãy tải lại danh sách.',
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  static String _reason(String reason) => switch (reason) {
    'not_parsed' => 'Chưa đọc được nội dung thư',
    'no_hotel_code' => 'Thư không có mã khách sạn',
    'unknown_hotel_code' => 'Mã khách sạn không tồn tại',
    'ambiguous_hotel_code' => 'Có nhiều mã khách sạn',
    _ => reason,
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
    final emails = _emails;
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Row(
          children: [
            Expanded(
              child: Text('Thư đến', style: theme.textTheme.headlineSmall),
            ),
            IconButton(
              key: const ValueKey('reloadInbound'),
              tooltip: 'Tải lại',
              icon: const Icon(Icons.refresh),
              onPressed: _loading ? null : _load,
            ),
          ],
        ),
        const SizedBox(height: 8),
        const Text(
          'Thư của kênh cần xem tay mà máy chủ không nhận ra khách sạn, cũ '
          'trước. Tìm thư gốc trong hộp thư Gmail bằng rfc822msgid:<mã thư>.',
        ),
        const SizedBox(height: 16),
        if (_loading) const LinearProgressIndicator(),
        if (_error != null)
          Text(
            _error!,
            key: const ValueKey('inboundError'),
            style: TextStyle(color: theme.colorScheme.error),
          ),
        if (emails != null && emails.isEmpty)
          const Text('Không có thư nào cần xem.'),
        if (emails != null && emails.length >= inboundEmailLimit)
          const Text(
            'Chỉ hiện $inboundEmailLimit thư cũ nhất, có thể còn thư khác.',
          ),
        for (final email in emails ?? const <InboundEmail>[])
          Card(
            key: ValueKey('inbound-${email.id}'),
            child: ListTile(
              title: Text(_reason(email.reason)),
              subtitle: SelectableText(
                'Nhận lúc ${_time(email.receivedAt)}\n'
                'Người gửi: ${email.sender ?? 'không rõ'}\n'
                'Mã thư: ${email.messageId}',
              ),
            ),
          ),
      ],
    );
  }
}
