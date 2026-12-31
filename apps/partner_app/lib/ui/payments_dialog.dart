import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../data/api_client.dart';
import '../data/models.dart';
import '../data/payments_api.dart';
import 'desk_action.dart';
import 'format.dart';
import 'pop_block.dart';

const _tabular = [FontFeature.tabularFigures()];

/// Một dòng nhãn – số: số canh phải, chữ số đều cột.
class MoneyRow extends StatelessWidget {
  const MoneyRow(
    this.label,
    this.value, {
    super.key,
    this.valueKey,
    this.strong = false,
  });

  final String label;
  final String value;
  final Key? valueKey;
  final bool strong;

  @override
  Widget build(BuildContext context) {
    final weight = strong ? FontWeight.bold : null;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      // Không đủ chỗ (chữ phóng to, số lớn) thì số xuống dòng dưới, vẫn canh phải.
      child: OverflowBar(
        alignment: MainAxisAlignment.spaceBetween,
        overflowAlignment: OverflowBarAlignment.end,
        spacing: 8,
        children: [
          Text(label, style: TextStyle(fontWeight: weight)),
          Text(
            value,
            key: valueKey,
            textAlign: TextAlign.end,
            style: TextStyle(fontWeight: weight, fontFeatures: _tabular),
          ),
        ],
      ),
    );
  }
}

/// Vai trò được ghi giá và khoản thu (backend `StaffPolicy.recordPayments`).
/// Kế toán chỉ xem.
bool canRecordPayments(String? role) =>
    role == 'owner' || role == 'manager' || role == 'receptionist';

/// Vai trò được xem (backend `StaffPolicy.viewPayments`).
bool canViewPayments(String? role) =>
    canRecordPayments(role) || role == 'accountant';

/// Vai trò được sửa giá đơn đã khoá (backend `StaffPolicy.editLockedPrice`).
bool canEditLockedPrice(String? role) => role == 'owner' || role == 'manager';

/// Khách trả thẳng khách sạn (docs/nghiep-vu-khach-san.md mục 3: khách tại quầy, app
/// Khách, kênh nhắn tin). Kênh khác có thể đã thu hộ tiền của khách.
bool guestPaysHotel(Booking booking) =>
    booking.paysHotel ||
    const {'walk_in', 'direct'}.contains(booking.channelCode);

/// Tiền phòng khách còn phải trả cho cả đơn. Nơi duy nhất tính số này.
///
/// = khách trả (máy chủ tính) - đã thu tiền phòng (máy chủ cộng, đã trừ hoàn/sửa bớt).
/// Thu thêm là khoản riêng nên không trừ vào đây. Không chắc thì `vnd` là `null`, và
/// `why` nói vì sao (có thể cũng `null`: giá chưa biết thì dòng giá đã nói).
({int? vnd, String? why}) remainingToCollect(
  Booking booking,
  BookingPayments data,
) {
  const unknown = (vnd: null, why: null);
  final total = data.price.guestTotalVnd;
  if (booking.status != BookingStatus.confirmed || booking.stays.isEmpty) {
    return unknown;
  }
  if (!guestPaysHotel(booking)) {
    return (
      vnd: null,
      why:
          'Đơn kênh ${booking.channel}: khách có thể đã trả qua kênh. Kiểm tra '
          'trước khi thu.',
    );
  }
  if (total == null) return unknown;
  if (booking.stays.any(
    (s) => s.status == StayStatus.noShow || s.status == StayStatus.cancelled,
  )) {
    return (
      vnd: null,
      why: 'Đơn có phòng không đến hoặc đã huỷ: tự xem lại số phải thu.',
    );
  }
  // Chuyển khoản ghi trước khi khách nhận phòng phải chờ duyệt, có thể chưa thấy tiền;
  // danh sách khoản thu không cho biết đã duyệt chưa.
  final arrivals = [
    for (final s in [...booking.stays, ...booking.vacated]) ?s.checkedInAt,
  ]..sort();
  // "Khách đã ở xong" lấy giờ đặt làm giờ nhận, không phải giờ quầy bấm: không so được.
  final guessedArrival = [...booking.stays, ...booking.vacated].any(
    (s) => s.status == StayStatus.checkedOut && s.checkedInAt == s.startsAt,
  );
  if (data.payments.any(
    (p) =>
        p.kind == 'booking' &&
        p.method == 'banking' &&
        p.amountVnd > 0 &&
        (guessedArrival ||
            arrivals.isEmpty ||
            p.createdAt.isBefore(arrivals.first)),
  )) {
    return (
      vnd: null,
      why:
          'Có chuyển khoản ghi trước khi nhận phòng, có thể chưa duyệt. Kiểm '
          'tra tiền đã về chưa.',
    );
  }
  final left = total - data.collectedBookingVnd;
  if (left < 0) {
    return (vnd: null, why: 'Đã thu nhiều hơn giá: xem lại giá và khoản thu.');
  }
  return (vnd: left, why: null);
}

/// Lời giải thích khi nút sửa giá bị khoá.
const priceLockedText =
    'Đơn đã huỷ hoặc đã có khoản thu: chỉ Chủ hoặc Quản lý sửa được giá.';

/// Lời nhắn khi lệnh ghi không rõ kết quả, theo việc tải lại có được không.
String paymentErrorText(ApiException error, {required bool reloaded}) =>
    !error.moneyOutcomeUnknown
    ? error.message
    : reloaded
    ? '${error.message}\nChưa rõ máy chủ đã ghi hay chưa. Danh sách đã được tải '
          'lại: kiểm tra rồi gửi lại đúng lệnh này (cùng mã, không ghi trùng) '
          'hoặc bỏ lệnh.'
    : '${error.message}\nChưa rõ máy chủ đã ghi hay chưa và CHƯA tải lại được '
          'danh sách: số liệu bên dưới có thể đã cũ. Tải lại trước khi ghi.';

/// Giá thật và các khoản đã thu của một booking (API #108).
Future<void> showPayments(
  BuildContext context,
  PaymentsApi api,
  String bookingId, {
  required bool canRecord,
  required bool canEditLockedPrice,
  required bool cancelled,
  bool neverConfirmed = false,
  Booking? booking,
}) => showDialog<void>(
  context: context,
  builder: (_) => Dialog(
    insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 520),
      child: PaymentsPanel(
        api: api,
        bookingId: bookingId,
        canRecord: canRecord,
        canEditLockedPrice: canEditLockedPrice,
        cancelled: cancelled,
        neverConfirmed: neverConfirmed,
        booking: booking,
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
    required this.canEditLockedPrice,
    required this.cancelled,
    this.neverConfirmed = false,
    this.booking,
  });

  final PaymentsApi api;
  final String bookingId;
  final bool canRecord;

  /// Chủ, Quản lý: sửa được giá cả khi đơn đã khoá.
  final bool canEditLockedPrice;

  /// Đơn đã huỷ (một trong hai điều kiện khoá giá).
  final bool cancelled;

  /// Chỗ giữ bị bỏ trước khi xác nhận: máy chủ không nhận giá hay khoản thu mới.
  /// Khoản đã lỡ ghi vẫn hoàn hoặc sửa bớt được.
  final bool neverConfirmed;

  /// Đơn đang xem, để gợi ý số còn lại khi ghi thu. `null` thì không gợi ý.
  final Booking? booking;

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

  /// Lệnh ghi chưa rõ kết quả: giữ nguyên (cả requestId) để gửi lại đúng mã.
  /// Còn lệnh treo thì khoá mọi lệnh ghi mới.
  Future<void> Function()? _pending;

  /// Lần tải gần nhất hỏng: số liệu đang hiện có thể đã cũ, khoá ghi.
  bool _stale = true;

  /// Đóng hộp là mất mã của lệnh đang treo, ghi lại sẽ thành khoản thứ hai: hỏi lại.
  /// Đang gửi thì chờ xong (có giới hạn thời gian). Không chặn hẳn, để mất mạng lâu
  /// lễ tân vẫn về được màn nhận đơn.
  Future<void> _close() async {
    if (_busy) return;
    if (_pending != null) {
      final ok = await confirmAction(
        context,
        title: 'Đóng khi chưa rõ đã ghi hay chưa?',
        body:
            'Lệnh vừa rồi có thể đã được ghi. Lần sau mở lại, kiểm tra danh sách '
            'khoản thu trước khi ghi, nếu không sẽ ghi trùng.',
        action: 'Đóng',
      );
      if (!ok) return;
    }
    if (mounted) Navigator.of(context).pop();
  }

  bool get _canWrite => !_busy && !_stale && _pending == null;

  /// Khớp backend `PaymentService.setPrice`: đơn đã huỷ hoặc đã có bất kỳ dòng
  /// khoản thu nào (kể cả dòng hoàn) thì chỉ Chủ, Quản lý sửa giá. Máy chủ vẫn
  /// kiểm lại; đây chỉ để không bày nút vô dụng.
  bool get _priceLocked =>
      !widget.canEditLockedPrice &&
      (widget.cancelled || (_data?.payments.isNotEmpty ?? false));

  /// Trả `true` khi tải được.
  Future<bool> _load() async {
    setState(() => _busy = true);
    try {
      final data = await widget.api.list(widget.bookingId);
      if (!mounted) return false;
      setState(() {
        _data = data;
        _stale = false;
      });
      return true;
    } on ApiException catch (e) {
      if (!mounted) return false;
      setState(() {
        _stale = true;
        _error = 'Chưa tải được danh sách: ${e.message}';
      });
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _reload() async {
    setState(() => _error = null);
    await _load();
  }

  /// Chạy lệnh ghi rồi tải lại. Lỗi không rõ kết quả: giữ lệnh làm lệnh treo,
  /// tải lại để lễ tân thấy máy chủ đã ghi hay chưa.
  ///
  /// Đơn thuộc kỳ đối soát đã qua: hỏi lại rồi gửi đúng lệnh đó kèm xác nhận.
  Future<void> _write(
    Future<Object?> Function(bool confirmEndedPeriod) run, {
    bool confirmed = false,
  }) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await run(confirmed);
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.errorCode == settlementPeriodEnded && !confirmed) {
        setState(() {
          _pending = null;
          _busy = false;
        });
        final proceed = await confirmEndedPeriod(context, e.message);
        if (proceed && mounted) await _write(run, confirmed: true);
        return;
      }
      // Lần gửi đầu nhận 5xx cũng có thể đã ghi. Gửi lại mà nhận 5xx thì nhánh
      // lệnh treo bên dưới giữ lệnh.
      if (e.outcomeUnknown || (_pending == null && e.moneyOutcomeUnknown)) {
        setState(() => _pending = () => _write(run, confirmed: confirmed));
        final ok = await _load();
        if (!mounted) return;
        setState(() => _error = paymentErrorText(e, reloaded: ok));
      } else if (_pending != null) {
        // Gửi lại lệnh treo mà bị từ chối: lần gửi đầu vẫn có thể đã ghi. Tải lại để
        // thấy trước khi mở khoá ghi. Máy chủ bận/lỗi (429, 5xx) hoặc chưa tải lại
        // được: vẫn chưa biết lần gửi đầu đã ghi chưa, lệnh còn treo.
        final ok = await _load();
        if (!mounted) return;
        final status = e.statusCode ?? 500;
        final keep = !ok || status == 429 || status >= 500;
        setState(() {
          if (!keep) _pending = null;
          _error = [
            e.message,
            if (!ok) 'CHƯA tải lại được danh sách. Tải lại trước khi ghi.',
            if (keep)
              'Vẫn chưa rõ máy chủ đã ghi hay chưa: gửi lại đúng lệnh này (cùng '
                  'mã, không ghi trùng), hoặc kiểm tra danh sách rồi bỏ lệnh.'
            else
              'Lần gửi trước có thể đã ghi: kiểm tra danh sách bên dưới trước '
                  'khi ghi tiếp.',
          ].join('\n');
        });
      } else if (e.errorCode == priceChanged) {
        // Người khác vừa sửa giá: hiện giá mới để nhập lại, không gửi đè.
        final ok = await _load();
        if (!mounted) return;
        setState(
          () => _error = ok
              ? e.message
              : '${e.message}\nCHƯA tải lại được danh sách. Tải lại trước khi ghi.',
        );
      } else {
        setState(() {
          _busy = false;
          _error = e.message;
        });
      }
      return;
    }
    if (!mounted) return;
    setState(() => _pending = null);
    await _load();
  }

  Future<void> _resendPending() async => _pending?.call();

  Future<void> _editPrice() async {
    final price = _data?.price;
    if (price == null) return;
    final values = await showDialog<List<int?>>(
      context: context,
      builder: (_) => _PriceForm(price: price),
    );
    if (values == null || !mounted) return;
    await _write(
      (confirmEndedPeriod) => widget.api.setPrice(
        widget.bookingId,
        listPriceVnd: values[0],
        hotelDiscountVnd: values[1],
        channelDiscountVnd: values[2],
        expected: price,
        confirmEndedPeriod: confirmEndedPeriod,
      ),
    );
  }

  /// Mỗi lần mở form là một mã yêu cầu mới; bấm Lưu hai lần trong cùng lệnh
  /// gửi cùng mã nên máy chủ không ghi trùng. Lỗi chưa rõ kết quả thì danh sách
  /// đã tải lại để lễ tân kiểm tra trước khi ghi lần nữa.
  Future<void> _record() async {
    // Quầy khác có thể vừa thu: số "Còn lại" phải lấy từ lần tải ngay trước khi mở form.
    // Tải hỏng thì [_stale] khoá ghi như mọi lần tải hỏng khác, kèm lời báo.
    if (widget.booking != null) {
      setState(() => _error = null);
      if (!await _load() || !mounted) return;
    }
    final requestId = newRequestId();
    final left = switch ((widget.booking, _data)) {
      (final booking?, final data?) => remainingToCollect(booking, data).vnd,
      _ => null,
    };
    final form = await showDialog<_AmountResult>(
      context: context,
      builder: (_) => _AmountForm(
        title: 'Ghi khoản đã thu',
        withKind: true,
        remainingVnd: left,
      ),
    );
    if (form == null || !mounted) return;
    await _write(
      (confirmEndedPeriod) => widget.api.record(
        widget.bookingId,
        requestId: requestId,
        kind: form.kind,
        method: form.method,
        amountVnd: form.amountVnd,
        confirmEndedPeriod: confirmEndedPeriod,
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
      (confirmEndedPeriod) => widget.api.correct(
        widget.bookingId,
        requestId: requestId,
        correctsId: row.id,
        method: form.method,
        amountVnd: form.amountVnd,
        confirmEndedPeriod: confirmEndedPeriod,
      ),
    );
  }

  String _money(int? vnd) => vnd == null ? 'Chưa biết' : formatVnd(vnd);

  @override
  Widget build(BuildContext context) {
    final data = _data;
    // Cả hộp cuộn được: màn thấp vẫn tới được nút "Gửi lại" khi mất mạng.
    final panel = SingleChildScrollView(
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
          if (data != null) ...[
            MoneyRow('Giá thật', _money(data.price.listPriceVnd)),
            MoneyRow('Khách sạn giảm', _money(data.price.hotelDiscountVnd)),
            MoneyRow('Kênh bù', _money(data.price.channelDiscountVnd)),
            MoneyRow(
              'Khách trả',
              _money(data.price.guestTotalVnd),
              strong: true,
            ),
            const SizedBox(height: 8),
            MoneyRow('Đã thu tiền phòng', formatVnd(data.collectedBookingVnd)),
            MoneyRow('Đã thu thêm', formatVnd(data.collectedExtraVnd)),
            const Divider(),
            if (data.payments.isEmpty) const Text('Chưa có khoản thu.'),
            for (final p in data.payments)
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  MoneyRow(
                    '${p.amountVnd < 0 ? 'Hoàn/sửa bớt' : paymentKindLabels[p.kind]}'
                    ' · ${paymentMethodLabels[p.method]}',
                    formatVnd(p.amountVnd),
                    valueKey: ValueKey('amount-${p.id}'),
                  ),
                  if (widget.canRecord && p.amountVnd > 0)
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(
                        key: ValueKey('correct-${p.id}'),
                        onPressed: _canWrite ? () => _correct(p) : null,
                        child: const Text('Hoàn/sửa'),
                      ),
                    ),
                ],
              ),
          ],
          if (widget.neverConfirmed)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                'Đơn bị bỏ trước khi xác nhận: không ghi giá hay khoản thu '
                'mới. Kiểm tra xem khách có đơn khác.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          if (widget.canRecord &&
              !widget.neverConfirmed &&
              data != null &&
              _priceLocked)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                priceLockedText,
                key: const ValueKey('price-locked'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          // Ngay trên hàng nút: lễ tân đang ở cuối hộp vẫn thấy trước khi bấm tiếp.
          if (_error case final error?) _ErrorLine(error),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            alignment: WrapAlignment.end,
            children: [
              if (widget.canRecord &&
                  !widget.neverConfirmed &&
                  data != null) ...[
                OutlinedButton(
                  key: const ValueKey('edit-price'),
                  onPressed: _canWrite && !_priceLocked ? _editPrice : null,
                  child: const Text('Ghi giá thật'),
                ),
                FilledButton(
                  onPressed: _canWrite ? _record : null,
                  child: const Text('Ghi khoản thu'),
                ),
              ],
              if (widget.canRecord && _pending != null) ...[
                FilledButton(
                  key: const ValueKey('resend-pending'),
                  onPressed: _busy || _stale ? null : _resendPending,
                  child: const Text('Gửi lại lệnh vừa rồi'),
                ),
                TextButton(
                  key: const ValueKey('drop-pending'),
                  onPressed: _busy || _stale
                      ? null
                      : () => setState(() {
                          _pending = null;
                          _error = null;
                        }),
                  child: const Text('Bỏ lệnh (đã kiểm tra)'),
                ),
              ],
              if (_stale && !_busy)
                OutlinedButton(
                  key: const ValueKey('reload'),
                  onPressed: _reload,
                  child: const Text('Tải lại'),
                ),
              TextButton(
                onPressed: _busy ? null : _close,
                child: const Text('Đóng'),
              ),
            ],
          ),
        ],
      ),
    );
    setPopBlockReason(
      context,
      _busy || _pending == null
          ? null
          : 'Còn lệnh chưa rõ kết quả: gửi lại hoặc bỏ lệnh rồi bấm lại',
    );
    return PopScope(
      canPop: !_busy && _pending == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_close());
      },
      child: panel,
    );
  }
}

/// Câu lỗi của hộp, tự cuộn tới khi vừa hiện: ở màn thấp nó nằm ngoài phần đang xem.
class _ErrorLine extends StatefulWidget {
  const _ErrorLine(this.message);

  final String message;

  @override
  State<_ErrorLine> createState() => _ErrorLineState();
}

class _ErrorLineState extends State<_ErrorLine> {
  @override
  void initState() {
    super.initState();
    _reveal();
  }

  @override
  void didUpdateWidget(_ErrorLine old) {
    super.didUpdateWidget(old);
    if (old.message != widget.message) _reveal();
  }

  void _reveal() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted) Scrollable.ensureVisible(context);
  });

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Text(
      widget.message,
      style: TextStyle(color: Theme.of(context).colorScheme.error),
    ),
  );
}

/// Đọc số VND gõ tay: chữ số liền, hoặc ngăn nghìn bằng dấu chấm/cách đúng 3
/// số ("500.000", "1 500 000"). Dấu phẩy, số lẻ ("1,5") là sai: trả `-1`.
/// Trống = `null`.
int? parseVnd(String text) {
  final t = text.trim();
  if (t.isEmpty) return null;
  if (!RegExp(r'^(\d+|\d{1,3}([. ]\d{3})+)$').hasMatch(t)) return -1;
  return int.tryParse(t.replaceAll(RegExp(r'[. ]'), '')) ?? -1;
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

  bool _done = false;

  void _submit() {
    if (_done) return;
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
    _done = true;
    Navigator.of(context).pop(values);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    // Bàn phím mở trên điện thoại thì cuộn, không tràn.
    scrollable: true,
    title: const Text('Ghi giá thật'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text('Để trống ô chưa biết (không điền 0).'),
        TextField(
          key: const ValueKey('price-list'),
          controller: _list,
          keyboardType: TextInputType.number,
          textAlign: TextAlign.end,
          style: const TextStyle(fontFeatures: _tabular),
          decoration: const InputDecoration(labelText: 'Giá thật'),
        ),
        TextField(
          key: const ValueKey('price-hotel'),
          controller: _hotel,
          keyboardType: TextInputType.number,
          textAlign: TextAlign.end,
          style: const TextStyle(fontFeatures: _tabular),
          decoration: const InputDecoration(labelText: 'Khách sạn giảm'),
        ),
        TextField(
          key: const ValueKey('price-channel'),
          controller: _channel,
          keyboardType: TextInputType.number,
          textAlign: TextAlign.end,
          style: const TextStyle(fontFeatures: _tabular),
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
    this.remainingVnd,
  });

  final String title;
  final bool withKind;
  final String initialMethod;

  /// Tiền phòng còn lại để gợi ý; người dùng tự bấm mới điền.
  final int? remainingVnd;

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

  bool _done = false;

  void _submit() {
    if (_done) return;
    final v = parseVnd(_amount.text);
    if (v == null || v < 1 || v > maxVnd) {
      setState(() => _error = 'Số tiền phải là số nguyên từ 1 đến $maxVnd');
      return;
    }
    _done = true;
    Navigator.of(context).pop(_AmountResult(_kind, _method, v));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    // Bàn phím mở trên điện thoại thì cuộn, không tràn.
    scrollable: true,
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
          textAlign: TextAlign.end,
          style: const TextStyle(fontFeatures: _tabular),
          decoration: const InputDecoration(labelText: 'Số tiền (VND)'),
        ),
        // Số này là tiền phòng, không gợi ý cho khoản thu thêm.
        if (widget.remainingVnd case final left?
            when left > 0 && _kind == 'booking')
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: OutlinedButton(
              key: const ValueKey('fill-remaining'),
              style: OutlinedButton.styleFrom(minimumSize: const Size(64, 48)),
              onPressed: () => _amount.text = '$left',
              child: Text('Còn lại ${formatVnd(left)}'),
            ),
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
