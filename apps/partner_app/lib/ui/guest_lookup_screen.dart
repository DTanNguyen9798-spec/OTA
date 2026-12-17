import 'package:material_ui/material_ui.dart';

import '../data/api_client.dart';
import '../data/guest_lookup_api.dart';

String _two(int n) => n.toString().padLeft(2, '0');

/// Có năm: khách cũ có thể đến từ năm trước.
String formatVisit(DateTime t) =>
    '${_two(t.hour)}:${_two(t.minute)} ${_two(t.day)}/${_two(t.month)}/${t.year}';

/// Tra khách cũ ở quầy (docs/nghiep-vu-khach-san.md mục 2 bước 1). Gõ đúng số
/// giấy tờ, điện thoại hoặc biệt danh; máy chủ chỉ trả tối đa vài đơn, ghi nhật
/// ký mỗi lần tra. Kết quả chỉ giữ trên màn này, không lưu, không ghi log.
class GuestLookupScreen extends StatefulWidget {
  const GuestLookupScreen({super.key, required this.api});

  final GuestLookupApi api;

  @override
  State<GuestLookupScreen> createState() => _GuestLookupScreenState();
}

class _GuestLookupScreenState extends State<GuestLookupScreen> {
  final _query = TextEditingController();
  GuestLookupResult? _result;
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final query = _query.text.trim();
    if (_busy) return;
    if (query.length < 2) {
      setState(() {
        _error = 'Gõ ít nhất 2 ký tự.';
        _result = null;
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await widget.api.search(query);
      if (!mounted) return;
      setState(() => _result = result);
    } on ApiException catch (e) {
      if (!mounted) return;
      // Kết quả cũ không còn đúng với chuỗi vừa gõ: bỏ đi.
      setState(() {
        _error = e.message;
        _result = null;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _hit(GuestLookupHit hit) {
    final kinds = hit.matchedBy
        .map((k) => guestLookupKindLabels[k] ?? k)
        .join(', ');
    final lines = [
      'Đơn ${hit.bookingCode}'
          '${hit.roomCode == null ? '' : ' · phòng ${hit.roomCode}'}',
      'Lần ở gần nhất: ${formatVisit(hit.lastStayAt)}',
      'Khớp: $kinds',
    ];
    return ListTile(
      key: ValueKey('guest-lookup-hit-${hit.bookingId}'),
      leading: Icon(
        hit.guestAnonymous ? Icons.visibility_off_outlined : Icons.person,
      ),
      title: Text(hit.displayName),
      subtitle: Text(lines.join('\n')),
      isThreeLine: true,
    );
  }

  @override
  Widget build(BuildContext context) {
    final result = _result;
    return Scaffold(
      appBar: AppBar(title: const Text('Tra khách cũ')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            key: const ValueKey('guest-lookup-query'),
            controller: _query,
            enabled: !_busy,
            maxLength: 50,
            autocorrect: false,
            enableSuggestions: false,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => _search(),
            decoration: const InputDecoration(
              labelText: 'Số CCCD/hộ chiếu, điện thoại hoặc biệt danh',
              helperText: 'Gõ đủ và đúng: không tìm theo một phần hay họ tên.',
            ),
          ),
          const SizedBox(height: 8),
          FilledButton.icon(
            key: const ValueKey('guest-lookup-submit'),
            onPressed: _busy ? null : _search,
            icon: const Icon(Icons.search),
            label: const Text('Tra'),
          ),
          if (_busy) const LinearProgressIndicator(),
          if (_error case final error?)
            Padding(
              key: const ValueKey('guest-lookup-error'),
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                error,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          if (result != null) ...[
            const SizedBox(height: 12),
            if (result.results.isEmpty)
              const Text('Không thấy khách cũ khớp.')
            else
              for (final hit in result.results) _hit(hit),
            if (result.truncated)
              const ListTile(
                key: ValueKey('guest-lookup-truncated'),
                leading: Icon(Icons.info_outline),
                title: Text('Còn đơn khớp khác. Gõ cụ thể hơn để thu hẹp.'),
              ),
          ],
        ],
      ),
    );
  }
}
