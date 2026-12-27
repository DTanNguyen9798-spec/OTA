import 'package:material_ui/material_ui.dart';

import '../data/api_client.dart';
import '../data/stay_guest_api.dart';
import 'format.dart';
import 'stay_guests_dialog.dart';
import '../data/hotel_time.dart';

/// Ai còn thiếu khai lưu trú (docs/nghiep-vu-khach-san.md mục 5). App không gửi
/// gì đi: quầy khai ở nơi khác rồi bấm "Đánh dấu đã khai". Danh sách không có dữ
/// liệu khách (chỉ phòng, mã đơn, thứ tự khách); chạm ô của phòng mới mở hộp thoại
/// hồ sơ của phòng đó.
class StayDeclarationScreen extends StatefulWidget {
  const StayDeclarationScreen({
    super.key,
    required this.api,
    required this.canViewPast,
    this.canDelete = false,
    this.clock = hotelNow,
  });

  final StayGuestApi api;

  /// Xem khách đã trả phòng: chủ, quản lý (`viewPastGuestDocuments`). Chỉ để
  /// ẩn hiện lựa chọn; máy chủ kiểm lại.
  final bool canViewPast;

  /// Hiện nút xoá trong hộp thoại hồ sơ: chỉ chủ (`deleteStayGuests`).
  final bool canDelete;
  final DateTime Function() clock;

  @override
  State<StayDeclarationScreen> createState() => _StayDeclarationScreenState();
}

class _StayDeclarationScreenState extends State<StayDeclarationScreen> {
  PendingDeclarations? _data;
  String? _error;
  bool _busy = false;

  /// Đang gửi "đã khai" (khác [_busy]: lúc tải vẫn thoát được).
  bool _sending = false;
  bool _past = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final data = await widget.api.pending(past: _past);
      if (mounted) setState(() => _data = data);
    } on ApiException catch (error) {
      // Danh sách cũ có thể đã sai: không giữ lại.
      if (mounted) {
        setState(() {
          _data = null;
          _error = error.message;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _setPast(bool past) async {
    if (past == _past) return;
    setState(() {
      _past = past;
      _data = null;
    });
    await _load();
  }

  /// Máy chủ bỏ qua lần bấm trùng, từ chối khi hồ sơ vừa đổi: lỗi nào cũng chỉ cần tải lại.
  Future<void> _declare(PendingGuest guest) async {
    setState(() {
      _busy = true;
      _sending = true;
      _error = null;
    });
    String? failed;
    try {
      await widget.api.declare(guest.id, seen: guest.updatedAt);
    } on ApiException catch (error) {
      failed = error.message;
    } finally {
      if (mounted) setState(() => _sending = false);
    }
    final message = failed; // né lỗi dart2js, xem apps/README.md
    if (!mounted) return;
    await _load();
    if (message != null && mounted) {
      setState(() => _error = _error == null ? message : '$message\n$_error');
    }
  }

  Future<void> _openStay(PendingStay stay) async {
    await showStayGuests(
      context,
      widget.api,
      stay.bookingRoomId,
      'Phòng ${stay.roomCode}',
      canDelete: widget.canDelete,
      checkedOut: stay.checkedOutAt != null,
    );
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    // Đang ghi thì không cho đóng, để lỗi (nếu có) còn chỗ hiện.
    canPop: !_sending,
    child: _screen(context),
  );

  Widget _screen(BuildContext context) {
    final data = _data;
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Khai lưu trú'),
        actions: [
          IconButton(
            key: const ValueKey('declarations-reload'),
            tooltip: 'Tải lại',
            onPressed: _busy ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_busy) const LinearProgressIndicator(),
          if (widget.canViewPast)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Wrap(
                spacing: 8,
                children: [
                  ChoiceChip(
                    key: const ValueKey('declarations-current'),
                    label: const Text('Đang ở'),
                    selected: !_past,
                    onSelected: _busy ? null : (_) => _setPast(false),
                  ),
                  ChoiceChip(
                    key: const ValueKey('declarations-past'),
                    label: const Text('Đã trả phòng'),
                    selected: _past,
                    onSelected: _busy ? null : (_) => _setPast(true),
                  ),
                ],
              ),
            ),
          if (_error case final error?)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Text(
                error,
                key: const ValueKey('declarations-error'),
                style: TextStyle(color: scheme.error),
              ),
            ),
          if (data != null && data.truncated)
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Text(
                'Chỉ hiện một phần danh sách. Khai bớt rồi tải lại để thấy tiếp.',
                key: ValueKey('declarations-truncated'),
              ),
            ),
          Expanded(
            child: data == null
                ? const SizedBox.shrink()
                : data.stays.isEmpty
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text('Không còn ai chưa khai.'),
                        // Máy chủ lược khách cũ của đơn đang ẩn danh.
                        if (_past)
                          const Padding(
                            padding: EdgeInsets.fromLTRB(16, 8, 16, 0),
                            child: Text(
                              'Đơn đang ẩn danh không hiện ở đây.',
                              key: ValueKey('declarations-hidden-note'),
                              textAlign: TextAlign.center,
                            ),
                          ),
                      ],
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.all(8),
                    itemCount: data.stays.length,
                    itemBuilder: (_, index) => _stay(data.stays[index]),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _stay(PendingStay stay) {
    final now = widget.clock();
    final theme = Theme.of(context);
    final checkedOut = stay.checkedOutAt;
    return Card(
      key: ValueKey('declaration-stay-${stay.bookingRoomId}'),
      clipBehavior: Clip.antiAlias,
      semanticContainer: false,
      // Chạm cả ô là mở hồ sơ; nút "Đánh dấu đã khai" bên trong vẫn riêng.
      child: InkWell(
        key: ValueKey('declaration-open-${stay.bookingRoomId}'),
        onTap: _busy ? null : () => _openStay(stay),
        child: Semantics(
          button: true,
          enabled: !_busy,
          hint: 'Mở hồ sơ lưu trú phòng ${stay.roomCode}',
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Phòng ${stay.roomCode} · đơn ${stay.bookingCode}',
                            style: theme.textTheme.titleSmall,
                          ),
                          Text(
                            checkedOut == null
                                ? 'Nhận phòng ${formatMoment(stay.checkedInAt, now)}'
                                : 'Trả phòng ${formatMoment(checkedOut, now)}',
                          ),
                        ],
                      ),
                    ),
                    const Icon(Icons.chevron_right),
                  ],
                ),
                if (stay.guestCount == 0)
                  Text(
                    'Chưa nhập khách nào.',
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                for (final guest in stay.guests)
                  ListTile(
                    key: ValueKey('declaration-guest-${guest.id}'),
                    contentPadding: EdgeInsets.zero,
                    title: Text('Khách ${guest.position}'),
                    subtitle: Text(
                      '${stayDeclarationLabels[guest.declarationStatus]} · '
                      '${missingText(guest.missingFields)}',
                    ),
                    trailing: TextButton(
                      key: ValueKey('declaration-declare-${guest.id}'),
                      onPressed: _busy ? null : () => _declare(guest),
                      child: const Text('Đánh dấu đã khai'),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
