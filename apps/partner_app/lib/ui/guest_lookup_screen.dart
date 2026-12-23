import 'package:material_ui/material_ui.dart';

import '../data/api_client.dart';
import '../data/guest_lookup_api.dart';
import '../data/stay_guest_api.dart';
import 'stay_guests_dialog.dart';

String _two(int n) => n.toString().padLeft(2, '0');

/// Có năm: khách cũ có thể đến từ năm trước.
String formatVisit(DateTime t) =>
    '${_two(t.hour)}:${_two(t.minute)} ${_two(t.day)}/${_two(t.month)}/${t.year}';

/// Tra khách cũ ở quầy (docs/nghiep-vu-khach-san.md mục 2 bước 1). Gõ đúng số
/// giấy tờ, điện thoại hoặc biệt danh; máy chủ chỉ trả tối đa vài đơn, ghi nhật
/// ký mỗi lần tra. Kết quả chỉ giữ trên màn này, không lưu, không ghi log.
class GuestLookupScreen extends StatefulWidget {
  const GuestLookupScreen({super.key, required this.api, this.stayGuests});

  final GuestLookupApi api;

  /// Có thì hiện nút mở hồ sơ lưu trú khớp. Máy chủ kiểm quyền ở mỗi lần xem
  /// (khách đã trả phòng cần `viewPastGuestDocuments`) và ghi nhật ký.
  final StayGuestApi? stayGuests;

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

  /// Tải hồ sơ đầy đủ rồi mở form như ở hộp thoại khai lưu trú. Hồ sơ chỉ nằm
  /// trong form đang mở; lỗi (vd không có quyền) báo ở màn, giữ kết quả tra.
  Future<void> _openGuest(StayGuestApi api, String id) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    StayGuest guest;
    try {
      guest = await api.view(id);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
      return;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (!mounted) return;
    await showDialog<bool>(
      context: context,
      builder: (_) => StayGuestForm(
        initial: guest.profile,
        save: (profile) => api.update(guest.id, profile),
      ),
    );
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
    final api = widget.stayGuests;
    final ids = api == null ? const <String>[] : hit.stayGuestIds;
    return ListTile(
      key: ValueKey('guest-lookup-hit-${hit.bookingId}'),
      leading: Icon(
        hit.guestAnonymous ? Icons.visibility_off_outlined : Icons.person,
      ),
      title: Text(hit.displayName),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(lines.join('\n')),
          if (api != null && ids.isNotEmpty)
            Wrap(
              spacing: 8,
              children: [
                for (final (i, id) in ids.indexed)
                  TextButton.icon(
                    key: ValueKey('guest-lookup-open-$id'),
                    onPressed: _busy ? null : () => _openGuest(api, id),
                    icon: const Icon(Icons.folder_open_outlined),
                    label: Text(
                      ids.length == 1 ? 'Mở hồ sơ' : 'Mở hồ sơ ${i + 1}',
                    ),
                  ),
              ],
            ),
        ],
      ),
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
