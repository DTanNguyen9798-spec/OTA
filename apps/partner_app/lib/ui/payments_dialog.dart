import 'package:material_ui/material_ui.dart';

import '../data/api_client.dart';
import '../data/payments_api.dart';
import 'format.dart';

/// Vai trò được ghi giá và khoản thu (backend `StaffPolicy.recordPayments`).
/// Kế toán chỉ xem.
bool canRecordPayments(String? role) =>
    role == 'owner' || role == 'manager' || role == 'receptionist';

/// Vai trò được xem (backend `StaffPolicy.viewPayments`).
bool canViewPayments(String? role) =>
    canRecordPayments(role) || role == 'accountant';

/// Lời nhắn khi lệnh ghi không rõ kết quả: tải lại rồi kiểm tra trước khi ghi lại.
String paymentErrorText(ApiException error) => error.outcomeUnknown
    ? '${error.message}\nChưa rõ máy chủ đã ghi hay chưa. Danh sách đã được tải '
          'lại: kiểm tra trước khi ghi lại.'
    : error.message;

/// Giá thật và các khoản đã thu của một booking (API #108).
Future<void> showPayments(
  BuildContext context,
  PaymentsApi api,
  String bookingId, {
  required bool canRecord,
}) => showDialog<void>(
  context: context,
  builder: (_) => Dialog(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 520),
      child: PaymentsPanel(
        api: api,
        bookingId: bookingId,
        canRecord: canRecord,
      ),
    ),
  ),
);

class PaymentsPanel extends StatefulWidget {
  const PaymentsPanel({
    super.key,
    required this.api,
    required this.bookingId,
    required this.canRecord,
  });

  final PaymentsApi api;
  final String bookingId;
  final bool canRecord;

  @override
  State<PaymentsPanel> createState() => _PaymentsPanelState();
}

class _PaymentsPanelState extends State<PaymentsPanel> {
  BookingPayments? _data;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({String? keepError}) async {
    setState(() {
      _busy = true;
      _error = keepError;
    });
    try {
      final data = await widget.api.list(widget.bookingId);
      if (!mounted) return;
      setState(() => _data = data);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _error = keepError ?? e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Chạy lệnh ghi rồi tải lại. Lỗi không rõ kết quả vẫn tải lại để lễ tân
  /// thấy máy chủ đã ghi hay chưa. Trả `true` khi ghi được.
  Future<bool> _write(Future<Object?> Function() run) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await run();
    } on ApiException catch (e) {
      if (!mounted) return false;
      if (e.outcomeUnknown) {
        await _load(keepError: paymentErrorText(e));
      } else {
        setState(() {
          _busy = false;
          _error = e.message;
        });
      }
      return false;
    }
    if (mounted) await _load();
    return true;
  }

  Future<void> _editPrice() async {
    final price = _data?.price;
    final values = await showDialog<List<int?>>(
      context: context,
      builder: (_) => _PriceForm(price: price),
    );
    if (values == null || !mounted) return;
    await _write(
      () => widget.api.setPrice(
        widget.bookingId,
        listPriceVnd: values[0],
        hotelDiscountVnd: values[1],
        channelDiscountVnd: values[2],
      ),
    );
  }

  /// Mỗi lần mở form là một mã yêu cầu mới; bấm Lưu hai lần trong cùng lệnh
  /// gửi cùng mã nên máy chủ không ghi trùng. Lỗi chưa rõ kết quả thì danh sách
  /// đã tải lại để lễ tân kiểm tra trước khi ghi lần nữa.
  Future<void> _record() async {
    final requestId = newRequestId();
    final form = await showDialog<_AmountResult>(
      context: context,
      builder: (_) =>
          const _AmountForm(title: 'Ghi khoản đã thu', withKind: true),
    );
    if (form == null || !mounted) return;
    await _write(
      () => widget.api.record(
        widget.bookingId,
        requestId: requestId,
        kind: form.kind,
        method: form.method,
        amountVnd: form.amountVnd,
      ),
    );
  }

  Future<void> _correct(PaymentRow row) async {
    final requestId = newRequestId();
    final form = await showDialog<_AmountResult>(
      context: context,
      builder: (_) => _AmountForm(
        title: 'Hoàn/sửa bớt ${formatVnd(row.amountVnd)}',
        withKind: false,
        initialMethod: row.method,
      ),
    );
    if (form == null || !mounted) return;
    await _write(
      () => widget.api.correct(
        widget.bookingId,
        requestId: requestId,
        correctsId: row.id,
        method: form.method,
        amountVnd: form.amountVnd,
      ),
    );
  }

  String _money(int? vnd) => vnd == null ? 'Chưa biết' : formatVnd(vnd);

  @override
  Widget build(BuildContext context) {
    final data = _data;
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Giá và khoản thu',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          if (_busy) const LinearProgressIndicator(),
          if (_error case final error?)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(error, style: TextStyle(color: scheme.error)),
            ),
          if (data != null) ...[
            Text('Giá thật: ${_money(data.price.listPriceVnd)}'),
            Text('Khách sạn giảm: ${_money(data.price.hotelDiscountVnd)}'),
            Text('Kênh bù: ${_money(data.price.channelDiscountVnd)}'),
            Text('Khách trả: ${_money(data.price.guestTotalVnd)}'),
            const SizedBox(height: 8),
            Text('Đã thu tiền phòng: ${formatVnd(data.collectedBookingVnd)}'),
            Text('Đã thu thêm: ${formatVnd(data.collectedExtraVnd)}'),
            const Divider(),
            if (data.payments.isEmpty) const Text('Chưa có khoản thu.'),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final p in data.payments)
                    ListTile(
                      dense: true,
                      title: Text(
                        '${p.amountVnd < 0 ? 'Hoàn/sửa bớt' : paymentKindLabels[p.kind]}'
                        ' · ${paymentMethodLabels[p.method]}',
                      ),
                      subtitle: Text(formatVnd(p.amountVnd)),
                      trailing: widget.canRecord && p.amountVnd > 0
                          ? TextButton(
                              key: ValueKey('correct-${p.id}'),
                              onPressed: _busy ? null : () => _correct(p),
                              child: const Text('Hoàn/sửa'),
                            )
                          : null,
                    ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            alignment: WrapAlignment.end,
            children: [
              if (widget.canRecord && data != null) ...[
                OutlinedButton(
                  onPressed: _busy ? null : _editPrice,
                  child: const Text('Ghi giá thật'),
                ),
                FilledButton(
                  onPressed: _busy ? null : _record,
                  child: const Text('Ghi khoản thu'),
                ),
              ],
              if (data == null && !_busy)
                OutlinedButton(onPressed: _load, child: const Text('Tải lại')),
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Đóng'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Đọc số VND gõ tay (cho phép dấu chấm, phẩy, khoảng trắng). Trống = `null`.
int? parseVnd(String text) {
  final digits = text.replaceAll(RegExp(r'[.,\s]'), '');
  if (digits.isEmpty) return null;
  return int.tryParse(digits);
}

class _PriceForm extends StatefulWidget {
  const _PriceForm({required this.price});

  final BookingPrice? price;

  @override
  State<_PriceForm> createState() => _PriceFormState();
}

class _PriceFormState extends State<_PriceForm> {
  late final _list = TextEditingController(
    text: widget.price?.listPriceVnd?.toString() ?? '',
  );
  late final _hotel = TextEditingController(
    text: widget.price?.hotelDiscountVnd?.toString() ?? '',
  );
  late final _channel = TextEditingController(
    text: widget.price?.channelDiscountVnd?.toString() ?? '',
  );
  String? _error;

  @override
  void dispose() {
    _list.dispose();
    _hotel.dispose();
    _channel.dispose();
    super.dispose();
  }

  void _submit() {
    final raw = [_list.text, _hotel.text, _channel.text];
    final values = raw.map(parseVnd).toList();
    for (var i = 0; i < 3; i++) {
      final v = values[i];
      if (raw[i].trim().isNotEmpty && (v == null || v < 0 || v > maxVnd)) {
        setState(() => _error = 'Số tiền phải là số nguyên từ 0 đến $maxVnd');
        return;
      }
    }
    if (values[0] case final list?
        when (values[1] ?? 0) + (values[2] ?? 0) > list) {
      setState(() => _error = 'Tổng giảm không được lớn hơn giá thật');
      return;
    }
    Navigator.of(context).pop(values);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Ghi giá thật'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text('Để trống ô chưa biết (không điền 0).'),
        TextField(
          key: const ValueKey('price-list'),
          controller: _list,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(labelText: 'Giá thật'),
        ),
        TextField(
          key: const ValueKey('price-hotel'),
          controller: _hotel,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(labelText: 'Khách sạn giảm'),
        ),
        TextField(
          key: const ValueKey('price-channel'),
          controller: _channel,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(labelText: 'Kênh bù'),
        ),
        if (_error case final error?)
          Text(
            error,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Huỷ'),
      ),
      FilledButton(onPressed: _submit, child: const Text('Lưu giá')),
    ],
  );
}

class _AmountResult {
  const _AmountResult(this.kind, this.method, this.amountVnd);

  final String kind;
  final String method;
  final int amountVnd;
}

class _AmountForm extends StatefulWidget {
  const _AmountForm({
    required this.title,
    required this.withKind,
    this.initialMethod = 'cash',
  });

  final String title;
  final bool withKind;
  final String initialMethod;

  @override
  State<_AmountForm> createState() => _AmountFormState();
}

class _AmountFormState extends State<_AmountForm> {
  final _amount = TextEditingController();
  String _kind = 'booking';
  late String _method = widget.initialMethod;
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  void _submit() {
    final v = parseVnd(_amount.text);
    if (v == null || v < 1 || v > maxVnd) {
      setState(() => _error = 'Số tiền phải là số nguyên từ 1 đến $maxVnd');
      return;
    }
    Navigator.of(context).pop(_AmountResult(_kind, _method, v));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (widget.withKind)
          Wrap(
            spacing: 8,
            children: [
              for (final k in paymentKinds)
                ChoiceChip(
                  label: Text(paymentKindLabels[k]!),
                  selected: _kind == k,
                  onSelected: (_) => setState(() => _kind = k),
                ),
            ],
          ),
        Wrap(
          spacing: 8,
          children: [
            for (final m in paymentMethods)
              ChoiceChip(
                label: Text(paymentMethodLabels[m]!),
                selected: _method == m,
                onSelected: (_) => setState(() => _method = m),
              ),
          ],
        ),
        TextField(
          key: const ValueKey('payment-amount'),
          controller: _amount,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(labelText: 'Số tiền (VND)'),
        ),
        if (_error case final error?)
          Text(
            error,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Huỷ'),
      ),
      FilledButton(onPressed: _submit, child: const Text('Lưu')),
    ],
  );
}
