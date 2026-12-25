import 'package:material_ui/material_ui.dart';

import '../data/api_client.dart';
import '../data/guest_lookup_api.dart';
import '../data/stay_guest_api.dart';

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

  /// Mở hồ sơ lưu trú từ kết quả tra. `null` thì không hiện nút mở hồ sơ.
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

  /// Tải hồ sơ (máy chủ kiểm quyền và ghi nhật ký "đã xem") rồi hiện chỉ đọc.
  /// Hồ sơ chỉ nằm trong hộp thoại, không lưu, không ghi log.
  Future<void> _openProfile(StayGuestApi api, String id) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    StayGuest guest;
    try {
      guest = await api.view(id);
    } on ApiException catch (e) {
      // Giữ kết quả tra: lỗi chỉ thuộc hồ sơ này.
      if (mounted) setState(() => _error = e.message);
      return;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (_) => StayGuestProfileDialog(guest: guest),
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
    // Đơn đang ẩn danh: khách sạn chỉ thấy mã đơn, mã check-in, biệt danh
    // (CLAUDE.md), nên không cho mở hồ sơ lưu trú từ màn tra.
    final api = hit.guestAnonymous ? null : widget.stayGuests;
    final ids = api == null ? const <String>[] : hit.stayGuestIds;
    // Một hồ sơ thì chạm cả dòng là mở; nhiều hồ sơ thì mỗi hồ sơ một nút.
    final only = api != null && ids.length == 1 ? ids.first : null;
    final tile = ListTile(
      key: ValueKey('guest-lookup-hit-${hit.bookingId}'),
      leading: Icon(
        hit.guestAnonymous ? Icons.visibility_off_outlined : Icons.person,
      ),
      title: Text(hit.displayName),
      subtitle: Text(lines.join('\n')),
      isThreeLine: true,
      trailing: only == null ? null : const Icon(Icons.chevron_right),
      onTap: only == null || _busy ? null : () => _openProfile(api!, only),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (only == null)
          tile
        else
          MergeSemantics(
            child: Semantics(
              button: true,
              enabled: !_busy,
              hint: 'Mở hồ sơ lưu trú',
              child: tile,
            ),
          ),
        if (api != null && ids.length > 1)
          Padding(
            padding: const EdgeInsets.only(left: 56),
            child: Wrap(
              spacing: 8,
              children: [
                for (final (index, id) in ids.indexed)
                  OutlinedButton.icon(
                    key: ValueKey('guest-lookup-open-$id'),
                    onPressed: _busy ? null : () => _openProfile(api, id),
                    icon: const Icon(Icons.badge_outlined),
                    label: Text('Mở hồ sơ ${index + 1}'),
                  ),
              ],
            ),
          ),
      ],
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
            if (result.results.isEmpty) ...const [
              Text('Không thấy khách cũ khớp.'),
              // Máy chủ lược khách của đơn đang ẩn danh.
              Text(
                'Khách cũ của đơn đang ẩn danh chỉ tìm được theo biệt danh.',
              ),
            ] else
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

const _choiceLabels = {
  'male': 'Nam',
  'female': 'Nữ',
  'cccd': 'Căn cước',
  'passport': 'Hộ chiếu',
  'other': 'Khác',
};

/// Hồ sơ lưu trú của khách cũ, chỉ đọc. Sửa hồ sơ làm ở màn lượt ở.
class StayGuestProfileDialog extends StatelessWidget {
  const StayGuestProfileDialog({super.key, required this.guest});

  final StayGuest guest;

  @override
  Widget build(BuildContext context) => AlertDialog(
    key: ValueKey('guest-lookup-profile-${guest.id}'),
    title: const Text('Hồ sơ lưu trú'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final f in stayGuestFields)
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: Text(stayGuestFieldLabels[f] ?? f),
              // Text, không SelectableText: không chép số giấy tờ/điện thoại.
              subtitle: Text(switch (guest.profile[f]) {
                null => 'Chưa nhập',
                final String v when stayGuestChoices[f] != null =>
                  _choiceLabels[v] ?? v,
                final String v => v,
              }, key: ValueKey('guest-lookup-profile-$f')),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Đóng'),
      ),
    ],
  );
}
