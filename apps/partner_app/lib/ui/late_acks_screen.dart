import 'package:material_ui/material_ui.dart';

import '../data/api_client.dart';
import '../data/hotel_settings_api.dart';
import '../data/hotel_time.dart';

/// Đơn nhận trễ theo lễ tân trong một tháng, để đánh giá KPI (chủ dự án chốt câu 53):
/// chỉ mã đơn, mã nhân viên và thời gian. Chỉ đọc: số do máy chủ tính.
class LateAcksScreen extends StatefulWidget {
  const LateAcksScreen({super.key, required this.api, this.now});

  final HotelSettingsApi api;

  /// Chọn tháng mặc định; `null` = hôm nay. Test truyền vào.
  final DateTime? now;

  @override
  State<LateAcksScreen> createState() => _LateAcksScreenState();
}

class _LateAcksScreenState extends State<LateAcksScreen> {
  /// Ngày đầu tháng đang xem.
  late DateTime _month;
  List<LateAckStaff>? _staff;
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

  static String _two(int n) => n.toString().padLeft(2, '0');

  Future<void> _load() async {
    final seq = ++_seq;
    setState(() {
      _loading = true;
      _error = null;
    });
    List<LateAckStaff>? staff;
    String? error;
    var denied = false;
    try {
      staff = await widget.api.lateAcks('${_month.year}-${_two(_month.month)}');
    } on ApiException catch (e) {
      error = e.message;
      denied = e.statusCode == 403;
    } on TypeError {
      // Máy chủ trả sai dạng: vẫn phải tắt cờ đang tải để bấm thử lại được.
      error = 'Dữ liệu máy chủ trả về không đúng, thử lại sau.';
    }
    final loaded = staff; // né lỗi dart2js, xem apps/README.md
    if (!mounted || seq != _seq) return;
    setState(() {
      _loading = false;
      _error = error;
      // Đổi tháng đã bỏ số cũ, nên tải lại hỏng thì giữ, trừ khi bị từ chối quyền.
      if (loaded != null || denied) _staff = loaded;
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
    // Không để số tháng khác nằm dưới tiêu đề tháng mới.
    _staff = null;
    _load();
  }

  Widget _monthPicker() => Row(
    children: [
      IconButton(
        key: const ValueKey('prevMonth'),
        tooltip: 'Tháng trước',
        onPressed: _canShift(-1) ? () => _shiftMonth(-1) : null,
        icon: const Icon(Icons.chevron_left),
      ),
      Text(
        'Tháng ${_two(_month.month)}/${_month.year}',
        key: const ValueKey('monthLabel'),
      ),
      IconButton(
        key: const ValueKey('nextMonth'),
        tooltip: 'Tháng sau',
        onPressed: _canShift(1) ? () => _shiftMonth(1) : null,
        icon: const Icon(Icons.chevron_right),
      ),
      const Spacer(),
      const Tooltip(
        key: ValueKey('lateAcksHelp'),
        message:
            'Nhận trễ: bấm nhận sau 60 giây kể từ lúc đơn được xác nhận.\n'
            'Đơn tính vào tháng nó bắt đầu chờ, theo giờ khách sạn. Đơn huỷ '
            'hoặc hết hạn không tính. Đơn chưa ai nhận không tính cho ai.',
        triggerMode: TooltipTriggerMode.tap,
        showDuration: Duration(seconds: 8),
        child: Padding(
          padding: EdgeInsets.all(12),
          child: Row(
            children: [
              Text('Cách tính'),
              SizedBox(width: 6),
              Icon(Icons.help_outline, size: 18),
            ],
          ),
        ),
      ),
    ],
  );

  /// `2026-12-05 21:04:09` -> `05/12 21:04:09`; khác dạng thì để nguyên.
  static String _moment(String s) => s.length == 19
      ? '${s.substring(8, 10)}/${s.substring(5, 7)} ${s.substring(11)}'
      : s;

  /// 75 -> "1 phút 15 giây".
  static String _waited(int seconds) {
    final m = seconds ~/ 60;
    final s = seconds % 60;
    return [if (m > 0) '$m phút', if (s > 0 || m == 0) '$s giây'].join(' ');
  }

  Widget _staffTile(LateAckStaff s) {
    final percent = s.acknowledged == 0
        ? 0
        : (s.late * 100 / s.acknowledged).round();
    final title = Text(s.staffCode);
    final subtitle = Text(
      'Trễ ${s.late}/${s.acknowledged} đơn đã nhận ($percent%)',
    );
    final key = ValueKey('lateStaff-${s.staffCode}');
    if (s.lateOrders.isEmpty) {
      return ListTile(key: key, title: title, subtitle: subtitle);
    }
    return ExpansionTile(
      key: key,
      title: title,
      subtitle: subtitle,
      children: [
        for (final o in s.lateOrders)
          ListTile(
            dense: true,
            title: Text(o.bookingCode),
            subtitle: Text(
              'Chờ từ ${_moment(o.waitingSince)}, '
              'nhận ${_moment(o.acknowledgedAt)}',
            ),
            trailing: Text(_waited(o.waitedSeconds)),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final staff = _staff;
    final error = _error;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Đơn nhận trễ theo lễ tân'),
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
          Expanded(
            child: ListView(
              // Đổi tháng thì dựng lại, không giữ dòng đang mở của tháng cũ.
              key: ValueKey(_month),
              children: [
                _monthPicker(),
                if (error != null)
                  ListTile(
                    title: Text(
                      error,
                      key: const ValueKey('lateAcksError'),
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                    trailing: TextButton(
                      onPressed: _loading ? null : _load,
                      child: const Text('Thử lại'),
                    ),
                  ),
                if (staff != null && staff.isEmpty)
                  const ListTile(
                    title: Text('Chưa ai nhận đơn nào trong tháng này.'),
                  ),
                if (staff != null)
                  for (final s in staff) _staffTile(s),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
