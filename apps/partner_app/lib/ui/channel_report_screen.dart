import 'package:material_ui/material_ui.dart';

import '../data/api_client.dart';
import '../data/settlements_api.dart';
import 'format.dart';
import '../data/hotel_time.dart';

/// Báo cáo tổng theo kênh của một tháng (docs/nghiep-vu-khach-san.md, mục 3).
/// Chỉ đọc: số do máy chủ tính, app không cộng hay sửa.
class ChannelReportScreen extends StatefulWidget {
  const ChannelReportScreen({super.key, required this.api, this.now});

  final SettlementsApi api;

  /// Chọn tháng mặc định; `null` = hôm nay. Test truyền vào.
  final DateTime? now;

  @override
  State<ChannelReportScreen> createState() => _ChannelReportScreenState();
}

class _ChannelReportScreenState extends State<ChannelReportScreen> {
  /// Ngày đầu tháng đang xem.
  late DateTime _month;
  ChannelReport? _report;
  String? _error;
  bool _loading = false;

  /// Đổi tháng liên tục: chỉ nhận phản hồi của lần gọi mới nhất.
  int _seq = 0;

  @override
  void initState() {
    super.initState();
    final now = widget.now ?? hotelNow();
    _month = DateTime.utc(now.year, now.month);
    _load();
  }

  static String _iso(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  Future<void> _load() async {
    final seq = ++_seq;
    setState(() {
      _loading = true;
      _error = null;
    });
    ChannelReport? report;
    String? error;
    try {
      report = await widget.api.channels(
        from: _iso(_month),
        // Ngày 0 của tháng sau = ngày cuối của tháng này.
        to: _iso(DateTime.utc(_month.year, _month.month + 1, 0)),
      );
    } on ApiException catch (e) {
      error = e.message;
    }
    if (!mounted || seq != _seq) return;
    setState(() {
      _loading = false;
      _error = error;
      // Lỗi thì bỏ số cũ: không để số tháng khác nằm dưới tiêu đề tháng mới.
      _report = report;
    });
  }

  DateTime _shifted(int delta) =>
      DateTime.utc(_month.year, _month.month + delta);

  /// Máy chủ chỉ nhận năm 2000–2099.
  bool _canShift(int delta) {
    final year = _shifted(delta).year;
    return year >= 2000 && year <= 2099;
  }

  void _shiftMonth(int delta) {
    _month = _shifted(delta);
    _load();
  }

  Widget _monthPicker() => Padding(
    padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
    child: Row(
      children: [
        IconButton(
          key: const ValueKey('prevMonth'),
          tooltip: 'Tháng trước',
          onPressed: _canShift(-1) ? () => _shiftMonth(-1) : null,
          icon: const Icon(Icons.chevron_left),
        ),
        Text(
          'Tháng ${_month.month.toString().padLeft(2, '0')}/${_month.year}',
          key: const ValueKey('monthLabel'),
        ),
        IconButton(
          key: const ValueKey('nextMonth'),
          tooltip: 'Tháng sau',
          onPressed: _canShift(1) ? () => _shiftMonth(1) : null,
          icon: const Icon(Icons.chevron_right),
        ),
      ],
    ),
  );

  Widget _row(String label, String value, {Key? key, bool strong = false}) {
    final style = strong ? const TextStyle(fontWeight: FontWeight.bold) : null;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Expanded(child: Text(label, style: style)),
          Text(value, key: key, style: style),
        ],
      ),
    );
  }

  Widget _section(String text) => Padding(
    padding: const EdgeInsets.only(top: 8, bottom: 2),
    child: Text(text, style: Theme.of(context).textTheme.labelMedium),
  );

  /// Đơn không vào tổng, bỏ mục bằng 0. Rỗng thì không hiện dòng.
  List<Widget> _left(List<(int, String)> parts) {
    final shown = [
      for (final (count, label) in parts)
        if (count > 0) '$count $label',
    ];
    return [
      if (shown.isNotEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Text(
            'Chưa tính: ${shown.join(' · ')}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
    ];
  }

  List<Widget> _unconfirmed(int count) => [
    if (count > 0)
      Text(
        '$count đơn còn chuyển khoản chưa duyệt hoặc lệch: số có thể đổi',
        style: Theme.of(context).textTheme.bodySmall,
      ),
  ];

  List<Widget> _recorded(ChannelRecorded r, String key) => [
    _section('Theo ngày ghi nhận'),
    _row('Số đơn', '${r.bookings}'),
    _row(
      'Giá trị đơn',
      formatVnd(r.valueVnd),
      key: ValueKey('value-$key'),
      strong: true,
    ),
    _row('Khách sạn thu (lễ tân ghi)', formatVnd(r.hotelCollectedVnd)),
    if (r.extraCollectedVnd != 0)
      _row('Thu thêm tại quầy', formatVnd(r.extraCollectedVnd)),
    ..._unconfirmed(r.bookingsWithUnconfirmedBanking),
    ..._left([
      (r.open, 'chưa xong'),
      (r.notCounted, 'huỷ đúng hạn'),
      (r.needsReview, 'cần xem'),
    ]),
  ];

  List<Widget> _settled(ChannelSettled? s, String key) {
    if (s == null) {
      return [_section('Khách trả thẳng khách sạn: không có công nợ kênh')];
    }
    // Chưa đơn nào tính được thì không hiện 0 đ như số đã chốt.
    final net = s.bookings == 0 ? null : s.channelNetVnd;
    final partial = s.missingTerms > 0 ? ', chưa đủ đơn' : '';
    return [
      _section('Công nợ theo ngày trả phòng'),
      _row('Số đơn', '${s.bookings}'),
      _row('Hoa hồng', net == null ? '—' : formatVnd(s.commissionVnd)),
      _row('Phí dịch vụ', net == null ? '—' : formatVnd(s.serviceFeeVnd)),
      _row(
        net == null
            ? 'Công nợ ròng'
            : net < 0
            ? 'Công nợ ròng (khách sạn nợ kênh$partial)'
            : 'Công nợ ròng (kênh trả khách sạn$partial)',
        net != null
            ? formatVnd(net)
            : s.missingTerms > 0
            ? 'Chưa biết'
            : 'Chưa có đơn',
        key: ValueKey('net-$key'),
        strong: true,
      ),
      ..._left([
        (s.missingTerms, 'đơn kênh thiếu điều khoản'),
        (s.open, 'chưa xong'),
        (s.needsReview, 'cần xem'),
      ]),
      ..._unconfirmed(s.bookingsWithUnconfirmedBanking),
    ];
  }

  Widget _card(String title, List<Widget> children, {Key? key}) => Card(
    key: key,
    margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleMedium),
          ...children,
        ],
      ),
    ),
  );

  List<Widget> _body() {
    final r = _report;
    final error = _error;
    return [
      _monthPicker(),
      if (error != null)
        ListTile(
          title: Text(
            error,
            key: const ValueKey('channelReportError'),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
          trailing: TextButton(
            onPressed: _loading ? null : _load,
            child: const Text('Thử lại'),
          ),
        ),
      if (r != null && r.channels.isEmpty)
        const ListTile(title: Text('Không có đơn nào trong tháng này.')),
      if (r != null && r.channels.isNotEmpty) ...[
        _card('Tất cả kênh', _recorded(r.totals, 'all')),
        for (final c in r.channels)
          _card(c.channelName, [
            ..._recorded(c.recorded, c.channelCode),
            ..._settled(c.settled, c.channelCode),
          ], key: ValueKey('channel-${c.channelCode}')),
        const Padding(
          padding: EdgeInsets.all(16),
          child: Text(
            'Giá trị đơn tính theo ngày ghi nhận, công nợ tính theo ngày trả '
            'phòng, nên hai phần có thể lệch ở đơn vắt qua tháng. Số chưa '
            'chốt kỳ, còn đổi khi đơn được sửa. Công nợ chưa tính VAT 8%; '
            'tiền thu thêm tại quầy chưa tính hoa hồng (chờ xác nhận).',
          ),
        ),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Báo cáo theo kênh'),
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
        Expanded(child: ListView(children: _body())),
      ],
    ),
  );
}
