import 'package:material_ui/material_ui.dart';

import '../data/api_client.dart';
import '../data/settlements_api.dart';
import 'channel_report_screen.dart';
import 'format.dart';
import 'payments_dialog.dart' show MoneyRow;
import 'settlement_locks_screen.dart';
import '../data/hotel_time.dart';

/// `2026-12-15` -> `15/12/2026`. Chuỗi lạ thì hiện nguyên.
String formatIsoDate(String iso) {
  final p = iso.split('-');
  return p.length == 3 ? '${p[2]}/${p[1]}/${p[0]}' : iso;
}

/// Lý do một đơn không vào tổng, suy từ trạng thái máy chủ trả
/// (view `booking_settlement`). Không đổi số, chỉ giải thích.
String settlementReason(G2jLine line) => switch (line.state) {
  'open' => 'Chưa trả phòng hoặc chưa kết thúc',
  'not_counted' => 'Huỷ đúng hạn hoặc khách sạn huỷ: không tính',
  // Đơn không hoàn tiền đã huỷ thiếu giá thì chưa tính được: nói đúng việc cần làm.
  'needs_review'
      when line.bookingStatus == 'cancelled' &&
          line.nonRefundable &&
          line.commissionBaseVnd == null =>
    'Cần xem: thiếu giá thật hoặc phần khách sạn giảm (không giảm thì ghi 0); '
        'nếu khách sạn huỷ thì còn phải xem tiền đang giữ',
  'needs_review' when line.bookingStatus == 'cancelled' =>
    'Cần xem: huỷ trễ chưa có quy tắc (câu 14 mục 10), hoặc khách sạn huỷ mà '
        'còn giữ tiền khách',
  'needs_review' when line.commissionBaseVnd == null =>
    'Cần xem: thiếu giá thật hoặc phần khách sạn giảm (không giảm thì ghi 0)',
  'needs_review' =>
    'Cần xem: không đến hoặc chưa ở đủ phòng, chưa có quy tắc (câu 14 mục 10)',
  _ => 'Cần xem: điều khoản G2J thiếu hoa hồng hoặc phí dịch vụ',
};

String _vnd(int? v) => v == null ? '—' : formatVnd(v);

/// Báo cáo đối soát G2J theo kỳ nửa tháng (docs/nghiep-vu-khach-san.md, mục
/// 3 và 12), và lối vào khoá kỳ. Báo cáo chỉ đọc: số do máy chủ tính, app không cộng hay
/// sửa; muốn sửa giá, khoản thu thì bấm vào dòng để mở đơn.
class SettlementScreen extends StatefulWidget {
  const SettlementScreen({
    super.key,
    required this.api,
    this.canLock = false,
    this.canUnlock = false,
    this.openLine,
    this.now,
  });

  final SettlementsApi api;

  /// Khoá, mở khoá kỳ (backend `lockSettlements`, `unlockSettlements`).
  final bool canLock;
  final bool canUnlock;

  /// Mở đơn của một dòng, xong khi người dùng đã đóng và mọi thao tác đã ghi. `null`:
  /// người này không xem được đơn lẫn khoản thu, dòng không bấm được.
  final Future<void> Function(BuildContext context, G2jLine line)? openLine;

  /// Chọn kỳ mặc định (kỳ chứa ngày này); `null` = hôm nay. Test truyền vào.
  final DateTime? now;

  @override
  State<SettlementScreen> createState() => _SettlementScreenState();
}

class _SettlementScreenState extends State<SettlementScreen> {
  late int _year;
  late int _month;
  late int _half;
  G2jReport? _report;
  String? _error;
  bool _loading = false;

  /// Đổi kỳ liên tục: chỉ nhận phản hồi của lần gọi mới nhất.
  int _seq = 0;

  String get _monthKey => '$_year-${_month.toString().padLeft(2, '0')}';

  @override
  void initState() {
    super.initState();
    final now = widget.now ?? hotelNow();
    _year = now.year;
    _month = now.month;
    _half = now.day <= 15 ? 1 : 2;
    _load();
  }

  Future<void> _load() async {
    final seq = ++_seq;
    setState(() {
      _loading = true;
      _error = null;
    });
    G2jReport? report;
    String? error;
    try {
      report = await widget.api.g2j(month: _monthKey, half: _half);
    } on ApiException catch (e) {
      error = e.message;
    }
    if (!mounted || seq != _seq) return;
    setState(() {
      _loading = false;
      _error = error;
      // Lỗi thì bỏ số cũ: không để số kỳ khác nằm dưới tiêu đề kỳ mới.
      _report = report;
    });
  }

  /// Máy chủ chỉ nhận năm 2000–2099.
  bool _canShift(int delta) {
    final year = (_year * 12 + _month - 1 + delta) ~/ 12;
    return year >= 2000 && year <= 2099;
  }

  void _shiftMonth(int delta) {
    final index = _year * 12 + _month - 1 + delta;
    setState(() {
      _year = index ~/ 12;
      _month = index % 12 + 1;
      // Số kỳ cũ không được đứng dưới tiêu đề kỳ mới.
      _report = null;
    });
    _load();
  }

  void _setHalf(int half) {
    if (half == _half) return;
    setState(() {
      _half = half;
      _report = null;
    });
    _load();
  }

  Widget _periodPicker() => Padding(
    padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
    child: Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      children: [
        IconButton(
          key: const ValueKey('prevMonth'),
          tooltip: 'Tháng trước',
          onPressed: _canShift(-1) ? () => _shiftMonth(-1) : null,
          icon: const Icon(Icons.chevron_left),
        ),
        Text(
          'Tháng ${_month.toString().padLeft(2, '0')}/$_year',
          key: const ValueKey('monthLabel'),
        ),
        IconButton(
          key: const ValueKey('nextMonth'),
          tooltip: 'Tháng sau',
          onPressed: _canShift(1) ? () => _shiftMonth(1) : null,
          icon: const Icon(Icons.chevron_right),
        ),
        ChoiceChip(
          key: const ValueKey('half-1'),
          label: const Text('Ngày 01–15'),
          selected: _half == 1,
          onSelected: (_) => _setHalf(1),
        ),
        ChoiceChip(
          key: const ValueKey('half-2'),
          label: const Text('Ngày 16–cuối tháng'),
          selected: _half == 2,
          onSelected: (_) => _setHalf(2),
        ),
      ],
    ),
  );

  Widget _totals(G2jReport r) {
    final t = r.totals;
    return Card(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Kỳ ${formatIsoDate(r.period.from)} – ${formatIsoDate(r.period.to)}',
              key: const ValueKey('periodRange'),
            ),
            const SizedBox(height: 8),
            MoneyRow('Số đơn vào tổng', '${t.bookings}'),
            MoneyRow('Gốc hoa hồng', formatVnd(t.commissionBaseVnd)),
            MoneyRow('Kênh thu hộ (DEBT)', formatVnd(t.debtVnd)),
            MoneyRow('Hoa hồng', formatVnd(t.commissionVnd)),
            MoneyRow('Phí dịch vụ', formatVnd(t.serviceFeeVnd)),
            MoneyRow(
              t.channelNetVnd < 0
                  ? 'Công nợ ròng (khách sạn nợ kênh)'
                  : 'Công nợ ròng (kênh trả khách sạn)',
              formatVnd(t.channelNetVnd),
              valueKey: const ValueKey('totalNet'),
              strong: true,
            ),
            if (r.pending.extraNotCommissionedVnd > 0)
              MoneyRow(
                'Thu thêm chưa tính hoa hồng',
                formatVnd(r.pending.extraNotCommissionedVnd),
              ),
          ],
        ),
      ),
    );
  }

  Widget _header(String text, {Key? key}) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
    child: Text(text, key: key, style: Theme.of(context).textTheme.titleSmall),
  );

  /// Đang mở một đơn: chặn bấm hai lần mở hai hộp.
  bool _lineOpen = false;

  Future<void> _openLine(G2jLine line) async {
    if (_lineOpen) return;
    _lineOpen = true;
    try {
      await widget.openLine!(context, line);
    } finally {
      _lineOpen = false;
    }
    // Hết phiên hoặc bấm "Xem đơn mới" thì màn này cũng đang đóng: không tải nữa.
    if (!mounted || !(ModalRoute.of(context)?.isActive ?? true)) return;
    await _load();
  }

  String _code(G2jLine l) => [l.bookingCode, ?l.externalCode].join(' · ');

  Widget _line(G2jLine l, List<Widget> children) => InkWell(
    key: ValueKey('line-${l.bookingId}'),
    onTap: widget.openLine == null ? null : () => _openLine(l),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  _code(l),
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
              if (widget.openLine != null) const Icon(Icons.chevron_right),
            ],
          ),
          ...children,
        ],
      ),
    ),
  );

  Widget _countedTile(G2jLine l) => _line(l, [
    Text(
      'Ra ${formatIsoDate(l.settleOn)}'
      '${l.nonRefundable ? ' · không hoàn tiền' : ''}',
    ),
    MoneyRow(
      'Công nợ ròng',
      _vnd(l.channelNetVnd),
      valueKey: ValueKey('net-${l.bookingId}'),
      strong: true,
    ),
    MoneyRow('Gốc HH', _vnd(l.commissionBaseVnd)),
    MoneyRow('KS thu', formatVnd(l.hotelCollectedVnd)),
    MoneyRow('HH', _vnd(l.commissionVnd)),
    MoneyRow('Phí', _vnd(l.serviceFeeVnd)),
    if (l.extraCollectedVnd != 0)
      MoneyRow('Thu thêm (chưa tính hoa hồng)', formatVnd(l.extraCollectedVnd)),
    if (l.bankingUnconfirmed > 0)
      Text('Còn ${l.bankingUnconfirmed} chuyển khoản chưa duyệt hoặc lệch'),
  ]);

  Widget _pendingTile(G2jLine l) => _line(l, [
    Text(settlementReason(l), key: ValueKey('reason-${l.bookingId}')),
    Text('Ra ${formatIsoDate(l.settleOn)}'),
    MoneyRow('KS thu', formatVnd(l.hotelCollectedVnd)),
    if (l.extraCollectedVnd != 0)
      MoneyRow(
        'Thu thêm',
        formatVnd(l.extraCollectedVnd),
        valueKey: ValueKey('extra-${l.bookingId}'),
      ),
  ]);

  List<Widget> _body() {
    final r = _report;
    final error = _error;
    return [
      _periodPicker(),
      if (error != null)
        ListTile(
          title: Text(
            error,
            key: const ValueKey('settlementError'),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
          trailing: TextButton(
            onPressed: _loading ? null : _load,
            child: const Text('Thử lại'),
          ),
        ),
      if (r == null && _loading)
        const Padding(
          padding: EdgeInsets.all(24),
          child: Center(child: CircularProgressIndicator()),
        ),
      if (r != null) ...[
        _totals(r),
        if (r.notes.isNotEmpty) ...[
          _header('Ghi chú'),
          for (final n in r.notes)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 2, 16, 2),
              child: Text('• $n'),
            ),
        ],
        ..._lines(r),
      ],
    ];
  }

  List<Widget> _lines(G2jReport r) {
    final counted = [
      for (final l in r.lines)
        if (l.inTotals) l,
    ];
    final others = [
      for (final l in r.lines)
        if (!l.inTotals) l,
    ];
    if (r.lines.isEmpty) {
      return [
        const ListTile(title: Text('Không có đơn G2J nào trong kỳ này.')),
      ];
    }
    return [
      _header(
        'Đã vào tổng (${counted.length})',
        key: const ValueKey('countedHeader'),
      ),
      if (counted.isEmpty)
        const ListTile(dense: true, title: Text('Chưa có đơn nào.')),
      for (final l in counted) _countedTile(l),
      if (others.isNotEmpty) ...[
        _header(
          'Chưa tính (${others.length})',
          key: const ValueKey('pendingHeader'),
        ),
        for (final l in others) _pendingTile(l),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Đối soát G2J'),
      actions: [
        IconButton(
          key: const ValueKey('reload'),
          tooltip: 'Tải lại',
          onPressed: _loading ? null : _load,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_loading) const LinearProgressIndicator(),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton(
                key: const ValueKey('channelReport'),
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) =>
                        ChannelReportScreen(api: widget.api, now: widget.now),
                  ),
                ),
                child: const Text('Theo kênh'),
              ),
              OutlinedButton(
                key: const ValueKey('settlementLocks'),
                onPressed: () async {
                  await Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => SettlementLocksScreen(
                        api: widget.api,
                        canLock: widget.canLock,
                        canUnlock: widget.canUnlock,
                        year: _year,
                        month: _month,
                      ),
                    ),
                  );
                  // Ghi chú của báo cáo nói kỳ đã khoá hay chưa.
                  if (mounted) await _load();
                },
                child: const Text('Khoá kỳ'),
              ),
            ],
          ),
        ),
        Expanded(child: ListView(children: _body())),
      ],
    ),
  );
}
