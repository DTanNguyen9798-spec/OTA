import 'package:material_ui/material_ui.dart';

import '../data/api_client.dart';
import '../data/settlements_api.dart';
import 'desk_action.dart';
import 'settlement_screen.dart' show formatIsoDate;

/// Khoá kỳ đối soát theo kênh. Kỳ đã khoá thì đơn trong kỳ không sửa được giá,
/// tiền, giờ (máy chủ chặn).
class SettlementLocksScreen extends StatefulWidget {
  const SettlementLocksScreen({
    super.key,
    required this.api,
    required this.canLock,
    required this.canUnlock,
    required this.year,
    required this.month,
  });

  final SettlementsApi api;
  final bool canLock;
  final bool canUnlock;

  /// Tháng mở đầu tiên.
  final int year;
  final int month;

  @override
  State<SettlementLocksScreen> createState() => _SettlementLocksScreenState();
}

class _SettlementLocksScreenState extends State<SettlementLocksScreen> {
  late int _index = widget.year * 12 + widget.month - 1;
  List<SettlementPeriod>? _periods;
  String? _error;
  bool _busy = false;

  /// Đang gửi lệnh khoá, mở (khác [_busy]: lúc tải vẫn thoát được).
  bool _sending = false;

  /// Đổi tháng liên tục: chỉ nhận phản hồi của lần gọi mới nhất.
  int _seq = 0;

  int get _year => _index ~/ 12;
  String get _month => (_index % 12 + 1).toString().padLeft(2, '0');

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// [error]: lỗi của lệnh vừa gửi, giữ lại sau khi tải xong.
  Future<void> _load({String? error}) async {
    final seq = ++_seq;
    setState(() => _busy = true);
    List<SettlementPeriod>? periods;
    try {
      periods = await widget.api.periods(month: '$_year-$_month');
    } on ApiException catch (e) {
      error = [?error, e.message].join('\n');
    }
    if (!mounted || seq != _seq) return;
    setState(() {
      _busy = false;
      _error = error;
      _periods = periods;
    });
  }

  /// Máy chủ chỉ nhận năm 2000–2099.
  bool _canShift(int delta) {
    final year = (_index + delta) ~/ 12;
    return !_busy && year >= 2000 && year <= 2099;
  }

  void _shift(int delta) {
    setState(() {
      _index += delta;
      _periods = null;
    });
    _load();
  }

  /// Lỗi cũng tải lại: gửi lại lệnh khoá, mở là an toàn nên chỉ cần xem kỳ đang ra sao.
  Future<void> _send(Future<void> Function() run) async {
    setState(() => _busy = _sending = true);
    String? error;
    try {
      await run();
    } on ApiException catch (e) {
      error = e.message;
    } finally {
      if (mounted) setState(() => _sending = false);
    }
    if (mounted) await _load(error: error);
  }

  static String _range(SettlementPeriod p) =>
      '${formatIsoDate(p.from)} – ${formatIsoDate(p.to)}';

  Future<void> _lock(SettlementPeriod p) async {
    final ok = await confirmAction(
      context,
      title: 'Khoá kỳ ${p.channelName}?',
      body: [
        'Kỳ ${_range(p)}. Đơn trong kỳ sẽ không sửa được giá, tiền, giờ hay '
            'đánh dấu không hoàn tiền nữa. Chỉ Chủ mở khoá được.',
        if (p.needsReview > 0)
          'Còn ${p.needsReview} đơn cần xem, chưa nằm trong tổng.',
        if (p.missingTerms > 0)
          'Còn ${p.missingTerms} đơn chưa tính được công nợ vì điều khoản kênh '
              'thiếu hoa hồng hoặc phí.',
      ].join('\n'),
      action: 'Khoá kỳ',
    );
    if (ok && mounted) await _send(() => widget.api.lockPeriod(p));
  }

  Future<void> _unlock(SettlementPeriod p) async {
    final reason = await showDialog<String>(
      context: context,
      builder: (_) =>
          _ReasonDialog(title: 'Mở khoá kỳ ${p.channelName}, ${_range(p)}?'),
    );
    if (reason == null || !mounted) return;
    await _send(() => widget.api.unlockPeriod(p, reason: reason));
  }

  String _status(SettlementPeriod p) {
    final at = p.lockedAt;
    if (at != null) {
      return 'Đã khoá ${at.day.toString().padLeft(2, '0')}/'
          '${at.month.toString().padLeft(2, '0')}/${at.year}'
          '${p.lockedBy == null ? '' : ' bởi ${p.lockedBy}'}';
    }
    if (!p.ended) return 'Kỳ chưa hết';
    if (p.open > 0) return 'Còn ${p.open} đơn chưa kết thúc, chưa khoá được';
    return 'Chưa khoá';
  }

  Widget _tile(SettlementPeriod p) {
    final id = '${p.channelCode}-${p.from}';
    final button = p.locked
        ? widget.canUnlock
              ? OutlinedButton(
                  key: ValueKey('unlock-$id'),
                  onPressed: _busy ? null : () => _unlock(p),
                  child: const Text('Mở khoá'),
                )
              : null
        : widget.canLock && p.ended && p.open == 0
        ? FilledButton(
            key: ValueKey('lock-$id'),
            onPressed: _busy ? null : () => _lock(p),
            child: const Text('Khoá'),
          )
        : null;
    // Nút nằm dưới nội dung: màn hẹp, chữ to vẫn đủ chỗ cho tên kênh và kỳ.
    final tile = ListTile(
      key: ValueKey('period-$id'),
      leading: Icon(p.locked ? Icons.lock : Icons.lock_open),
      title: Text('${p.channelName}: ${_range(p)}'),
      subtitle: Text(
        [
          _status(p),
          '${p.counted} đơn đã tính'
              '${p.needsReview > 0 ? ', ${p.needsReview} đơn cần xem' : ''}'
              '${p.missingTerms > 0 ? ', ${p.missingTerms} đơn thiếu điều khoản kênh' : ''}',
        ].join('\n'),
      ),
    );
    if (button == null) return tile;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        tile,
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: button,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
    // Đang gửi thì không cho đóng, để lỗi (nếu có) còn chỗ hiện.
    canPop: !_sending,
    child: _screen(context),
  );

  Widget _screen(BuildContext context) {
    final periods = _periods;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Khoá kỳ đối soát'),
        actions: [
          IconButton(
            key: const ValueKey('reload'),
            tooltip: 'Tải lại',
            onPressed: _busy ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: ListView(
        children: [
          if (_busy) const LinearProgressIndicator(),
          Row(
            children: [
              IconButton(
                key: const ValueKey('prevMonth'),
                tooltip: 'Tháng trước',
                onPressed: _canShift(-1) ? () => _shift(-1) : null,
                icon: const Icon(Icons.chevron_left),
              ),
              Flexible(
                child: Text(
                  'Tháng $_month/$_year',
                  key: const ValueKey('monthLabel'),
                ),
              ),
              IconButton(
                key: const ValueKey('nextMonth'),
                tooltip: 'Tháng sau',
                onPressed: _canShift(1) ? () => _shift(1) : null,
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
          if (_error case final error?)
            ListTile(
              title: Text(
                error,
                key: const ValueKey('locksError'),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          if (periods != null && periods.isEmpty)
            const ListTile(
              title: Text('Tháng này không có kênh nào cần đối soát.'),
            ),
          for (final p in periods ?? const <SettlementPeriod>[]) _tile(p),
        ],
      ),
    );
  }
}

/// Trả về lý do, `null` nếu quay lại.
class _ReasonDialog extends StatefulWidget {
  const _ReasonDialog({required this.title});

  final String title;

  @override
  State<_ReasonDialog> createState() => _ReasonDialogState();
}

class _ReasonDialogState extends State<_ReasonDialog> {
  final _reason = TextEditingController();

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text(widget.title),
    content: TextField(
      key: const ValueKey('unlock-reason'),
      controller: _reason,
      maxLength: 500,
      decoration: const InputDecoration(
        labelText: 'Lý do (bắt buộc)',
        helperText: 'Ghi vào nhật ký. Không ghi tên, số điện thoại khách.',
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Quay lại'),
      ),
      ListenableBuilder(
        listenable: _reason,
        builder: (context, _) => FilledButton(
          key: const ValueKey('unlock-confirm'),
          onPressed: _reason.text.trim().isEmpty
              ? null
              : () => Navigator.pop(context, _reason.text.trim()),
          child: const Text('Mở khoá'),
        ),
      ),
    ],
  );
}
