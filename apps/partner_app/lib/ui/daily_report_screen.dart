import 'package:material_ui/material_ui.dart';

import '../data/api_client.dart';
import '../data/daily_report_api.dart';
import '../data/hotel_time.dart';
import 'format.dart';
import 'payments_dialog.dart' show MoneyRow;

const _weekdays = [
  'Thứ Hai',
  'Thứ Ba',
  'Thứ Tư',
  'Thứ Năm',
  'Thứ Sáu',
  'Thứ Bảy',
  'Chủ nhật',
];

/// Rộng từ mức này (chia theo cỡ chữ) thì thẻ xếp hai cột.
const _twoColumnsFrom = 640.0;

/// Báo cáo một ngày lịch 00:00–24:00 (docs/nghiep-vu-khach-san.md, mục 3).
/// Chỉ đọc: số do máy chủ tính, app không cộng.
class DailyReportScreen extends StatefulWidget {
  const DailyReportScreen({super.key, required this.api, this.now = hotelNow});

  final DailyReportApi api;

  /// Bây giờ theo giờ khách sạn; test truyền vào.
  final DateTime Function() now;

  @override
  State<DailyReportScreen> createState() => _DailyReportScreenState();
}

class _DailyReportScreenState extends State<DailyReportScreen> {
  late DateTime _date = _today;
  DailyReport? _report;
  String? _error;
  bool _loading = false;

  /// Đổi ngày liên tục: chỉ nhận phản hồi của lần gọi mới nhất.
  int _seq = 0;

  DateTime get _today {
    final now = widget.now();
    return DateTime.utc(now.year, now.month, now.day);
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final seq = ++_seq;
    setState(() {
      _loading = true;
      _error = null;
    });
    DailyReport? report;
    String? error;
    try {
      report = await widget.api.daily(_date.toIso8601String().substring(0, 10));
    } on ApiException catch (e) {
      error = e.message;
    }
    if (!mounted || seq != _seq) return;
    setState(() {
      _loading = false;
      _error = error;
      _report = report;
    });
  }

  void _show(DateTime date) {
    _date = date;
    // Không để số ngày cũ nằm dưới tên ngày mới trong lúc tải.
    _report = null;
    _load();
  }

  void _shift(int days) =>
      _show(DateTime.utc(_date.year, _date.month, _date.day + days));

  static String _two(int n) => n.toString().padLeft(2, '0');

  Widget _dayPicker() {
    final theme = Theme.of(context);
    final today = _today;
    final isToday = _date == today;
    final day = '${_two(_date.day)}/${_two(_date.month)}/${_date.year}';
    // Lấy theo máy chủ khi đã tải: đồng hồ máy có thể lệch lúc nửa đêm.
    final unfinished = _report?.unfinished ?? isToday;
    return OverflowBar(
      alignment: MainAxisAlignment.spaceBetween,
      overflowAlignment: OverflowBarAlignment.center,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              key: const ValueKey('prevDay'),
              tooltip: 'Ngày trước',
              onPressed: () => _shift(-1),
              icon: const Icon(Icons.chevron_left),
            ),
            Flexible(
              child: Column(
                children: [
                  Text(
                    '${isToday ? 'Hôm nay' : _weekdays[_date.weekday - 1]}, $day',
                    key: const ValueKey('dayLabel'),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleMedium!.copyWith(
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  Text(
                    unfinished ? '00:00–24:00 · chưa hết ngày' : '00:00–24:00',
                    key: const ValueKey('dayHours'),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            IconButton(
              key: const ValueKey('nextDay'),
              tooltip: 'Ngày sau',
              onPressed: _date.isBefore(today) ? () => _shift(1) : null,
              icon: const Icon(Icons.chevron_right),
            ),
          ],
        ),
        TextButton(
          key: const ValueKey('goToday'),
          onPressed: isToday ? null : () => _show(today),
          child: const Text('Về hôm nay'),
        ),
      ],
    );
  }

  Widget _heading(String text) => Padding(
    padding: const EdgeInsets.only(top: 8, bottom: 2),
    child: Text(text, style: Theme.of(context).textTheme.labelLarge),
  );

  /// Một thẻ: tên, các dòng số, một dòng giải thích mốc ngày.
  Widget _card(String title, List<Widget> rows, String note) => Card(
    margin: const EdgeInsets.only(top: 12),
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Text(title, style: Theme.of(context).textTheme.titleMedium),
          ),
          const SizedBox(height: 4),
          ...rows,
          const SizedBox(height: 8),
          Text(note, style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
    ),
  );

  Widget _row(String label, String value, String key, {bool strong = true}) =>
      _NumberRow(label, value, valueKey: ValueKey(key), strong: strong);

  Widget _money(DailyReport r) => _card(
    'Tiền khách sạn ghi nhận',
    [
      _heading('Tiền mặt'),
      _row('Thu vào', formatVnd(r.cash.receivedVnd), 'cashReceived'),
      _row(
        'Hoàn/sửa bớt',
        formatVnd(r.cash.reducedVnd),
        'cashReduced',
        strong: false,
      ),
      _heading('Chuyển khoản'),
      _row('Thu vào', formatVnd(r.banking.receivedVnd), 'bankingReceived'),
      _row(
        'Trong đó chưa xác nhận',
        formatVnd(r.banking.unconfirmedVnd),
        'bankingUnconfirmed',
        strong: false,
      ),
      _row(
        'Hoàn/sửa bớt',
        formatVnd(r.banking.reducedVnd),
        'bankingReduced',
        strong: false,
      ),
    ],
    'Tiền ghi nhận trong ngày, không phải số đối soát, không gồm tiền kênh '
        'thu hộ. Tính theo lúc ghi khoản tiền.\n'
        '"Chưa xác nhận": khoản lúc này còn chờ duyệt hoặc duyệt không khớp, '
        'chưa trừ hoàn/sửa bớt. Chuyển khoản sau khi nhận phòng không qua '
        'duyệt nên không nằm trong đó.',
  );

  Widget _stays(DailyReport r) => _card('Khách vào, khách ra', [
    _row('Lượt vào', '${r.checkedIn} phòng', 'checkedIn'),
    _row('Lượt ra', '${r.checkedOut} phòng', 'checkedOut'),
  ], 'Tính theo lúc nhận phòng, trả phòng. Chuyển phòng không thêm lượt.');

  Widget _bookings(DailyReport r) => _card(
    'Huỷ, không đến',
    [
      _row('Huỷ', '${r.cancelled} đơn', 'cancelled'),
      _row('Không đến', '${r.noShow} đơn', 'noShow'),
    ],
    'Huỷ tính theo lúc huỷ, chỉ đơn đã xác nhận. Không đến tính theo giờ hẹn.',
  );

  Widget _now(DailyReport r) => _card('Lúc này', [
    _row(
      'Chuyển khoản chờ duyệt',
      '${r.pendingReviews} khoản',
      'pendingReviews',
    ),
  ], 'Đếm lúc tải màn này, gồm mọi ngày, không theo ngày đang xem.');

  Widget _cards(DailyReport r) => LayoutBuilder(
    builder: (context, constraints) {
      final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
      final others = [_stays(r), _bookings(r), _now(r)];
      if (constraints.maxWidth / scale < _twoColumnsFrom) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [others[0], _money(r), others[1], others[2]],
        );
      }
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: _money(r)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: others,
            ),
          ),
        ],
      );
    },
  );

  @override
  Widget build(BuildContext context) {
    final report = _report;
    final error = _error;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Báo cáo ngày'),
        actions: [
          IconButton(
            key: const ValueKey('reload'),
            tooltip: 'Tải lại',
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Giữ sẵn chỗ để nội dung không nhảy khi tải.
            SizedBox(
              height: 4,
              child: _loading ? const LinearProgressIndicator() : null,
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 960),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _dayPicker(),
                        if (error != null) ...[
                          const SizedBox(height: 16),
                          Text(
                            error,
                            key: const ValueKey('dailyReportError'),
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                            ),
                          ),
                          Center(
                            child: TextButton(
                              onPressed: _loading ? null : _load,
                              child: const Text('Thử lại'),
                            ),
                          ),
                        ],
                        if (report != null) _cards(report),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Như [MoneyRow], nhưng khi phải xuống dòng thì nhãn vẫn canh trái, số canh phải.
class _NumberRow extends StatelessWidget {
  const _NumberRow(
    this.label,
    this.value, {
    required this.valueKey,
    required this.strong,
  });

  final String label;
  final String value;
  final Key valueKey;
  final bool strong;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(
      fontWeight: strong ? FontWeight.bold : null,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    double width(String text) {
      final painter = TextPainter(
        text: TextSpan(
          text: text,
          style: DefaultTextStyle.of(context).style.merge(style),
        ),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
      )..layout();
      final result = painter.width;
      painter.dispose();
      return result;
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        // 8 là khoảng cách trong [MoneyRow], 1 để bù làm tròn.
        if (width(label) + width(value) + 9 <= constraints.maxWidth) {
          return MoneyRow(label, value, valueKey: valueKey, strong: strong);
        }
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(label, style: style),
              Text(
                value,
                key: valueKey,
                textAlign: TextAlign.end,
                style: style,
              ),
            ],
          ),
        );
      },
    );
  }
}
