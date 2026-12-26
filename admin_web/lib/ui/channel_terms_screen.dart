import 'package:material_ui/material_ui.dart';

import '../data/admin_api.dart';
import '../data/api_client.dart';

import 'common.dart';

/// Kết quả ô nhập số: [value] `null` và [error] `null` = để trống, tức chưa biết.
typedef ParsedNumber = ({int? value, String? error});

const ParsedNumber _unknown = (value: null, error: null);

final _percentPattern = RegExp(r'^(\d{1,3})(?:[.,](\d{1,2}))?$');
final _vndPattern = RegExp(r'^(\d+|\d{1,3}(\.\d{3})+)$');
final _digitsPattern = RegExp(r'^\d+$');
final _datePattern = RegExp(r'^\d{4}-\d{2}-\d{2}$');

/// "16,2" hoặc "16.2" → 1620 (phần vạn). Tối đa 2 chữ số thập phân, 0..100%.
ParsedNumber parseCommissionBps(String text) {
  final t = text.trim();
  if (t.isEmpty) return _unknown;
  const error =
      'Hoa hồng là phần trăm từ 0 đến 100, '
      'tối đa 2 chữ số thập phân (vd. 16,2).';
  final match = _percentPattern.firstMatch(t);
  if (match == null) return (value: null, error: error);
  // Tính bằng số nguyên, không qua số thực: 16,2 ra đúng 1620.
  final bps =
      int.parse(match[1]!) * 100 +
      int.parse((match[2] ?? '0').padRight(2, '0'));
  if (bps > commissionBpsMax) return (value: null, error: error);
  return (value: bps, error: null);
}

/// Số nguyên VND, cho phép dấu chấm ngăn nghìn ("15.000"). Không nhận số lẻ.
ParsedNumber parseServiceFeeVnd(String text) {
  final t = text.trim();
  if (t.isEmpty) return _unknown;
  const error =
      'Phí dịch vụ là số nguyên VND từ 0 đến 1.000.000.000 '
      '(chỉ chữ số, có thể dùng dấu chấm ngăn nghìn).';
  if (!_vndPattern.hasMatch(t)) return (value: null, error: error);
  final digits = t.replaceAll('.', '');
  if (digits.length > 10) return (value: null, error: error);
  final value = int.parse(digits);
  if (value > serviceFeeVndMax) return (value: null, error: error);
  return (value: value, error: null);
}

/// Số phút nguyên không âm. 0 = huỷ miễn phí tới đúng giờ vào.
ParsedNumber parseFreeCancelMinutes(String text) {
  final t = text.trim();
  if (t.isEmpty) return _unknown;
  const error = 'Hạn huỷ miễn phí là số phút nguyên, không âm.';
  if (!_digitsPattern.hasMatch(t) || t.length > 10) {
    return (value: null, error: error);
  }
  final value = int.parse(t);
  if (value > freeCancelMinutesMax) return (value: null, error: error);
  return (value: value, error: null);
}

/// Ngày `YYYY-MM-DD` có thật (không nhận 2026-02-30).
DateTime? parseIsoDate(String text) {
  if (!_datePattern.hasMatch(text)) return null;
  final date = DateTime.utc(
    int.parse(text.substring(0, 4)),
    int.parse(text.substring(5, 7)),
    int.parse(text.substring(8, 10)),
  );
  return formatIsoDate(date) == text ? date : null;
}

String formatIsoDate(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-'
    '${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';

/// Ngày sau [today] (`YYYY-MM-DD`). Tính theo UTC nên không lệch vì giờ máy.
String? nextIsoDate(String today) {
  final date = parseIsoDate(today);
  return date == null ? null : formatIsoDate(date.add(const Duration(days: 1)));
}

/// `YYYY-MM-DD` → `DD/MM/YYYY`; sai dạng thì giữ nguyên.
String showDate(String iso) => _datePattern.hasMatch(iso)
    ? '${iso.substring(8, 10)}/${iso.substring(5, 7)}/${iso.substring(0, 4)}'
    : iso;

String formatCommission(int? bps) {
  if (bps == null) return 'chưa biết';
  final whole = bps ~/ 100;
  final frac = bps % 100;
  if (frac == 0) return '$whole%';
  var digits = frac.toString().padLeft(2, '0');
  if (digits.endsWith('0')) digits = digits.substring(0, 1);
  return '$whole,$digits%';
}

String formatVnd(int? vnd) {
  if (vnd == null) return 'chưa biết';
  final text = vnd.toString();
  final out = StringBuffer();
  for (var i = 0; i < text.length; i++) {
    if (i > 0 && (text.length - i) % 3 == 0) out.write('.');
    out.write(text[i]);
  }
  return '$out đ';
}

String settlementLabel(String? cycle) => switch (cycle) {
  null => 'chưa biết',
  'semi_monthly' => 'nửa tháng',
  'monthly' => 'hàng tháng',
  final String other => other,
};

String formatFreeCancel(int? minutes) => switch (minutes) {
  null => 'chưa biết',
  0 => 'tới đúng giờ vào',
  final int m => 'trước giờ vào $m phút',
};

String describeTerms({
  required int? commissionBps,
  required int? serviceFeeVnd,
  required String? settlementCycle,
  required int? freeCancelMinutes,
}) => [
  'Hoa hồng ${formatCommission(commissionBps)}',
  'Phí dịch vụ ${formatVnd(serviceFeeVnd)}',
  'Đối soát ${settlementLabel(settlementCycle)}',
  'Huỷ miễn phí ${formatFreeCancel(freeCancelMinutes)}',
].join(' · ');

const _unknownOutcome =
    'Không rõ dòng vừa thêm đã lưu chưa. Đã tải lại danh sách: '
    'xem dòng đó đã có chưa rồi mới thêm lại.';

const _unknownOutcomeNotReloaded =
    'Không rõ dòng vừa thêm đã lưu chưa và chưa tải lại được danh sách. '
    'Bấm Tải lại, xem dòng đó đã có chưa rồi mới thêm lại.';

/// Điều khoản kênh của một khách sạn (hoa hồng, phí, kỳ đối soát, hạn huỷ).
/// Chỉ xem và thêm dòng hiệu lực từ ngày mai; không sửa, không xoá, để booking
/// đã ra giữ nguyên số tiền.
class ChannelTermsScreen extends StatefulWidget {
  const ChannelTermsScreen({super.key, required this.api});

  final AdminApi api;

  @override
  State<ChannelTermsScreen> createState() => _ChannelTermsScreenState();
}

class _ChannelTermsScreenState extends State<ChannelTermsScreen> {
  final _hotelCode = TextEditingController();
  HotelChannelTerms? _data;
  List<Channel>? _channels;
  bool _loading = false;
  String? _error;
  String _query = '';
  bool _loadFailed = false;

  /// Chỉ nhận phản hồi của lần tải mới nhất (đổi mã khách sạn giữa chừng).
  int _request = 0;

  @override
  void dispose() {
    _hotelCode.dispose();
    super.dispose();
  }

  Future<void> _load([String? hotelCode]) async {
    final code = hotelCode ?? _hotelCode.text.trim().toUpperCase();
    if (!hotelCodePattern.hasMatch(code)) {
      return setState(
        () =>
            _error = 'Mã khách sạn gồm 2-16 chữ cái hoặc số, bắt đầu bằng chữ.',
      );
    }
    final request = ++_request;
    setState(() {
      _loading = true;
      _error = null;
      _loadFailed = false;
      // Không để dòng của khách sạn khác nằm lại trên màn.
      if (_data?.hotelCode != code) {
        _data = null;
        _query = '';
      }
    });
    try {
      final data = await widget.api.channelTerms(code);
      final channels = await widget.api.channels();
      if (mounted && request == _request) {
        setState(() {
          _data = data;
          _channels = channels;
        });
      }
    } on ApiException catch (error) {
      if (mounted && request == _request) {
        setState(() {
          _error = error.message;
          _loadFailed = true;
        });
      }
    } catch (error, stack) {
      // Vd. phản hồi sai kiểu: vẫn báo lỗi ra màn hình.
      FlutterError.reportError(
        FlutterErrorDetails(exception: error, stack: stack),
      );
      if (mounted && request == _request) {
        setState(() {
          _error = 'Có lỗi không mong đợi.\nHãy tải lại danh sách.';
          _loadFailed = true;
        });
      }
    } finally {
      if (mounted && request == _request) setState(() => _loading = false);
    }
  }

  Future<void> _add() async {
    final data = _data;
    final channels = _channels;
    if (data == null || channels == null) return;
    final result = await showAppDialog<TermsDialogResult>(
      context: context,
      barrierDismissible: false,
      builder: (context) =>
          ChannelTermsDialog(api: widget.api, hotel: data, channels: channels),
    );
    if (result == null || !mounted) return;
    // Kể cả khi không rõ kết quả: tải lại để thấy dòng đã vào chưa, không tự gửi lại.
    await _load(data.hotelCode);
    if (result == TermsDialogResult.unknown && mounted) {
      setState(
        () => _error = _error == null
            ? _unknownOutcome
            : '$_unknownOutcomeNotReloaded\n$_error',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    final theme = Theme.of(context);
    final shown = filterRows(
      data?.terms ?? const <ChannelTerms>[],
      _query,
      (t) => [t.channelName, t.channelCode, showDate(t.effectiveFrom)],
    );
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        key: const ValueKey('addTerms'),
        onPressed: data == null || _loading ? null : _add,
        icon: const Icon(Icons.add),
        label: const Text('Thêm dòng'),
      ),
      body: ListView(
        padding: pagePadding(context, fab: true),
        children: [
          const PageHeader('Điều khoản kênh'),
          const SizedBox(height: 8),
          const Text(
            'Mỗi dòng áp dụng từ ngày hiệu lực tới khi có dòng mới hơn. '
            'Chỉ thêm được dòng từ ngày mai; không sửa, không xoá.',
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            children: [
              SizedBox(
                width: 240,
                child: TextField(
                  key: const ValueKey('hotelCode'),
                  controller: _hotelCode,
                  maxLength: 16,
                  decoration: const InputDecoration(labelText: 'Mã khách sạn'),
                  onSubmitted: _loading ? null : (_) => _load(),
                ),
              ),
              FilledButton(
                key: const ValueKey('loadTerms'),
                onPressed: _loading ? null : () => _load(),
                child: const Text('Xem'),
              ),
            ],
          ),
          if (_loading && data != null) const Reloading(),
          if (_error != null)
            ErrorNotice(
              _error!,
              textKey: const ValueKey('termsScreenError'),
              onRetry: _loadFailed && !_loading
                  ? () => _load(data?.hotelCode)
                  : null,
            ),
          if (data == null && _loading)
            const Loading()
          else if (data != null) ...[
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${data.hotelName} (${data.hotelCode}) · '
                    'hôm nay ${showDate(data.today)}',
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                IconButton(
                  tooltip: 'Tải lại',
                  onPressed: _loading ? null : () => _load(data.hotelCode),
                  icon: const Icon(Icons.refresh),
                ),
              ],
            ),
            if (data.terms.isNotEmpty)
              SearchField(
                query: _query,
                label: 'Tìm theo kênh, ngày',
                onChanged: (value) => setState(() => _query = value),
              ),
            if (data.terms.isEmpty)
              const EmptyState('Khách sạn này chưa có điều khoản kênh nào.')
            else if (shown.isEmpty)
              NoMatch(_query)
            else
              Card(
                child: Column(
                  children: [
                    for (final terms in shown)
                      _TermsTile(terms: terms, today: data.today),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _TermsTile extends StatelessWidget {
  const _TermsTile({required this.terms, required this.today});

  final ChannelTerms terms;
  final String today;

  @override
  Widget build(BuildContext context) {
    final id = '${terms.channelCode}-${terms.effectiveFrom}';
    final Widget status;
    if (terms.current) {
      status = Chip(
        key: ValueKey('current-$id'),
        label: const Text('Đang áp dụng'),
      );
    } else if (terms.effectiveFrom.compareTo(today) > 0) {
      status = const Text('Sắp áp dụng');
    } else {
      status = const Text('Đã thay');
    }
    final narrow = MediaQuery.sizeOf(context).width < wideBreakpoint;
    return ListTile(
      key: ValueKey('terms-$id'),
      selected: terms.current,
      title: Text('${terms.channelName} · từ ${showDate(terms.effectiveFrom)}'),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            describeTerms(
              commissionBps: terms.commissionBps,
              serviceFeeVnd: terms.serviceFeeVnd,
              settlementCycle: terms.settlementCycle,
              freeCancelMinutes: terms.freeCancelMinutes,
            ),
          ),
          // Màn hẹp: nhãn xuống dưới để không ép chữ.
          if (narrow) status,
        ],
      ),
      trailing: narrow ? null : status,
    );
  }
}

enum TermsDialogResult {
  /// Máy chủ đã ghi.
  saved,

  /// Mất mạng hoặc phản hồi lạ: không biết đã ghi chưa, phải tải lại.
  unknown,
}

/// Thêm một dòng điều khoản. Ô để trống gửi `null` (chưa biết), không tự điền số.
class ChannelTermsDialog extends StatefulWidget {
  const ChannelTermsDialog({
    super.key,
    required this.api,
    required this.hotel,
    required this.channels,
  });

  final AdminApi api;
  final HotelChannelTerms hotel;
  final List<Channel> channels;

  @override
  State<ChannelTermsDialog> createState() => _ChannelTermsDialogState();
}

class _ChannelTermsDialogState extends State<ChannelTermsDialog> {
  late final _date = TextEditingController(
    text: nextIsoDate(widget.hotel.today) ?? '',
  );
  final _commission = TextEditingController();
  final _fee = TextEditingController();
  final _minutes = TextEditingController();
  String? _channel;
  String? _cycle;
  bool _busy = false;

  /// Đang hỏi xác nhận: bấm đúp không mở hai hộp thoại.
  bool _confirming = false;
  String? _error;

  @override
  void dispose() {
    _date.dispose();
    _commission.dispose();
    _fee.dispose();
    _minutes.dispose();
    super.dispose();
  }

  String _channelName(String code) {
    for (final channel in widget.channels) {
      if (channel.code == code) return channel.name;
    }
    return code;
  }

  Future<void> _save() async {
    if (_busy || _confirming) return;
    final hotel = widget.hotel;
    final channel = _channel;
    final date = _date.text.trim();
    final commission = parseCommissionBps(_commission.text);
    final fee = parseServiceFeeVnd(_fee.text);
    final minutes = parseFreeCancelMinutes(_minutes.text);
    String? error;
    if (channel == null) {
      error = 'Chọn kênh.';
    } else if (parseIsoDate(date) == null || date.compareTo(hotel.today) <= 0) {
      error =
          'Ngày hiệu lực dạng YYYY-MM-DD, sau hôm nay '
          '(${hotel.today}) của khách sạn.';
    } else {
      error = commission.error ?? fee.error ?? minutes.error;
    }
    if (error != null || channel == null) {
      return setState(() => _error = error);
    }
    setState(() => _error = null);

    _confirming = true;
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('Thêm điều khoản này?'),
        content: SizedBox(
          width: 420,
          child: Text(
            [
              'Khách sạn: ${hotel.hotelName} (${hotel.hotelCode})',
              'Kênh: ${_channelName(channel)}',
              'Hiệu lực từ: ${showDate(date)}',
              'Hoa hồng: ${formatCommission(commission.value)}',
              'Phí dịch vụ: ${formatVnd(fee.value)}',
              'Đối soát: ${settlementLabel(_cycle)}',
              'Huỷ miễn phí: ${formatFreeCancel(minutes.value)}',
              '',
              'Sau khi thêm không sửa, không xoá được. Muốn đổi thì thêm '
                  'dòng mới từ ngày sau.',
            ].join('\n'),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Xem lại'),
          ),
          FilledButton(
            key: const ValueKey('confirmAddTerms'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Thêm'),
          ),
        ],
      ),
    );
    _confirming = false;
    if (confirmed != true || !mounted) return;

    setState(() => _busy = true);
    try {
      await widget.api.createChannelTerms(
        hotel.hotelCode,
        channelCode: channel,
        effectiveFrom: date,
        commissionBps: commission.value,
        serviceFeeVnd: fee.value,
        settlementCycle: _cycle,
        freeCancelMinutes: minutes.value,
      );
      if (mounted) Navigator.pop(context, TermsDialogResult.saved);
    } on ApiException catch (error) {
      if (!mounted) return;
      // Không rõ đã ghi chưa: đóng hộp thoại để màn tải lại, không cho bấm gửi lần nữa.
      if (error.outcomeUnknown) {
        return Navigator.pop(context, TermsDialogResult.unknown);
      }
      setState(() {
        _busy = false;
        _error = error.message;
      });
    } catch (error, stack) {
      FlutterError.reportError(
        FlutterErrorDetails(exception: error, stack: stack),
      );
      if (mounted) Navigator.pop(context, TermsDialogResult.unknown);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: AlertDialog(
      title: Text('Thêm điều khoản · ${widget.hotel.hotelName}'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DropdownButtonFormField<String>(
                isExpanded: true,
                key: const ValueKey('termsChannel'),
                initialValue: _channel,
                decoration: const InputDecoration(labelText: 'Kênh'),
                items: [
                  for (final channel in widget.channels)
                    DropdownMenuItem(
                      value: channel.code,
                      child: Text(
                        channel.isActive
                            ? channel.name
                            : '${channel.name} (đang tắt)',
                      ),
                    ),
                ],
                onChanged: _busy
                    ? null
                    : (value) => setState(() => _channel = value),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('termsEffectiveFrom'),
                controller: _date,
                enabled: !_busy,
                keyboardType: TextInputType.datetime,
                decoration: const InputDecoration(
                  labelText: 'Hiệu lực từ ngày',
                  helperText:
                      'Dạng YYYY-MM-DD. Mặc định ngày mai theo giờ khách sạn.',
                ),
              ),
              const SizedBox(height: 12),
              Text(
                'Ô nào chưa biết thì để trống, đừng điền 0.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('termsCommission'),
                controller: _commission,
                enabled: !_busy,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: 'Hoa hồng (%)',
                  helperText: 'Vd. 16,2. Để trống = chưa biết.',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('termsServiceFee'),
                controller: _fee,
                enabled: !_busy,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Phí mỗi booking (đ)',
                  helperText:
                      'Phí dịch vụ, chỉ tính khi khách trả tại khách sạn. '
                      'Để trống = chưa biết.',
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String?>(
                isExpanded: true,
                key: const ValueKey('termsSettlement'),
                initialValue: _cycle,
                decoration: const InputDecoration(labelText: 'Kỳ đối soát'),
                items: [
                  const DropdownMenuItem<String?>(
                    value: null,
                    child: Text('Chưa biết'),
                  ),
                  for (final cycle in settlementCycles)
                    DropdownMenuItem<String?>(
                      value: cycle,
                      child: Text(_capitalize(settlementLabel(cycle))),
                    ),
                ],
                onChanged: _busy
                    ? null
                    : (value) => setState(() => _cycle = value),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('termsFreeCancel'),
                controller: _minutes,
                enabled: !_busy,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Huỷ miễn phí (phút)',
                  helperText: 'Số phút trước giờ vào. 0 = tới đúng giờ vào. Để trống = chưa biết.',
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(
                  _error!,
                  key: const ValueKey('termsError'),
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: const Text('Huỷ'),
        ),
        FilledButton(
          key: const ValueKey('saveTerms'),
          onPressed: _busy ? null : _save,
          child: const Text('Thêm'),
        ),
      ],
    ),
  );

  static String _capitalize(String text) =>
      text.isEmpty ? text : text[0].toUpperCase() + text.substring(1);
}
