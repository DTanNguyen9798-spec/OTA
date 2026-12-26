import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../data/api_client.dart';
import '../data/cash_shift_api.dart';
import '../data/payments_api.dart' show maxVnd, newRequestId, paymentKindLabels;
import 'code_point_limit.dart';
import 'desk_action.dart';
import 'format.dart';
import 'payments_dialog.dart' show MoneyRow, parseVnd;
import 'pop_block.dart';

const _tabular = [FontFeature.tabularFigures()];

/// Rộng từ mức này (chia theo cỡ chữ) thì két và phần kết ca nằm hai cột.
const _twoColumnsFrom = 720.0;

const _closeLabel = 'kết ca';

String _two(int n) => n.toString().padLeft(2, '0');
String _moment(DateTime t) =>
    '${_two(t.hour)}:${_two(t.minute)} ${_two(t.day)}/${_two(t.month)}';

/// Màn hẹp so với cỡ chữ: số tiền không đứng cạnh nội dung được.
/// Không dùng LayoutBuilder: hộp phiếu đo bề rộng tự nhiên của nội dung.
bool _narrow(BuildContext context) =>
    MediaQuery.sizeOf(context).width /
        (MediaQuery.textScalerOf(context).scale(14) / 14) <
    300;

/// Màu của dòng thừa/thiếu: thiếu đỏ, thừa và khớp như chữ thường.
Color? _differenceColor(BuildContext context, int difference) =>
    difference < 0 ? Theme.of(context).colorScheme.error : null;

/// "Kết ca" (câu 102: A; docs/nghiep-vu-khach-san.md mục 3): xem tiền mặt đã
/// ghi của két đang mở, ghi khoản chi lấy từ két, nhập tiền đầu ca và tiền đếm
/// được rồi chốt. Số do máy chủ cộng; app chỉ tính thử để người kết ca xem
/// trước. [onOpenHistory] có khi người dùng được xem lại phiếu (Chủ, Quản lý).
class CashShiftScreen extends StatefulWidget {
  const CashShiftScreen({super.key, required this.api, this.onOpenHistory});

  final CashShiftApi api;
  final VoidCallback? onOpenHistory;

  @override
  State<CashShiftScreen> createState() => _CashShiftScreenState();
}

class _CashShiftScreenState extends State<CashShiftScreen> {
  CurrentCashShift? _shift;
  String? _error;
  bool _loading = false;
  bool _busy = false;

  /// Lệnh ghi chưa rõ kết quả (mất mạng, máy chủ lỗi 5xx): gửi lại đúng lệnh đó, cùng mã yêu
  /// cầu, nên máy chủ không ghi hai lần. Còn lệnh treo thì khoá mọi lệnh ghi mới.
  Future<void> Function()? _pending;
  String? _pendingLabel;

  /// Lần tải gần nhất hỏng: số đang hiện có thể đã cũ, khoá ghi.
  bool _stale = true;

  bool get _canWrite => !_busy && !_loading && !_stale && _pending == null;

  final _opening = TextEditingController();
  final _counted = TextEditingController();
  final _note = TextEditingController();

  @override
  void initState() {
    super.initState();
    _opening.addListener(_redraw);
    _counted.addListener(_redraw);
    _load();
  }

  @override
  void dispose() {
    _opening.dispose();
    _counted.dispose();
    _note.dispose();
    super.dispose();
  }

  void _redraw() => setState(() {});

  /// Số đếm của lệnh kết ca đã bỏ không được kết luôn vào két mới.
  void _clearCloseForm() {
    _opening.clear();
    _counted.clear();
    _note.clear();
  }

  /// `true` khi tải được.
  Future<bool> _load() async {
    setState(() => _loading = true);
    CurrentCashShift? shift;
    String? error;
    try {
      shift = await widget.api.current();
    } on ApiException catch (e) {
      error = e.message;
    }
    if (!mounted) return false;
    setState(() {
      _loading = false;
      if (shift != null) _shift = shift;
      _stale = shift == null;
      _error = error;
    });
    return shift != null;
  }

  /// Chạy một lệnh ghi, tải lại két rồi [onDone]. Lỗi chưa rõ kết quả thì giữ
  /// lệnh để gửi lại đúng lệnh đó (cùng mã yêu cầu).
  ///
  /// `_busy` giữ tới khi tải lại xong, để không lệnh nào chen vào giữa rồi bị
  /// lời báo của lệnh cũ đè lên.
  Future<void> _write<T>(
    String label,
    Future<T> Function() run, [
    Future<void> Function(T result)? onDone,
  ]) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final T result;
    try {
      result = await run();
    } on ApiException catch (e) {
      if (!mounted) return;
      // Lần gửi đầu nhận 5xx cũng có thể đã ghi. Gửi lại mà nhận 5xx thì nhánh
      // lệnh treo bên dưới giữ lệnh.
      if (e.outcomeUnknown || (_pending == null && e.moneyOutcomeUnknown)) {
        setState(() {
          _pending = () => _write(label, run, onDone);
          _pendingLabel = label;
        });
        final ok = await _load();
        if (!mounted) return;
        setState(() {
          _busy = false;
          _error =
              'Chưa rõ đã $label chưa. Bấm "Gửi lại" (không ghi hai lần); '
              'kiểm két rồi mới bỏ lệnh'
              '${ok ? '' : '. CHƯA tải lại được két'}.';
        });
        return;
      }
      final resent = _pending != null;
      final reload =
          resent ||
          e.errorCode == cashShiftChanged ||
          e.errorCode == cashShiftClosed;
      final ok = !reload || await _load();
      if (!mounted) return;
      // Gửi lại mà máy chủ bận/lỗi (429, 5xx) hoặc chưa thấy được két: vẫn chưa
      // biết lần gửi đầu đã ghi chưa, lệnh còn treo.
      final status = e.statusCode ?? 500;
      final keep = resent && (!ok || status == 429 || status >= 500);
      setState(() {
        _busy = false;
        if (!keep) {
          if (resent && label == _closeLabel) _clearCloseForm();
          _pending = null;
          _pendingLabel = null;
        }
        _error = [
          e.message,
          if (!ok) 'CHƯA tải lại được két. Tải lại trước khi ghi.',
          if (keep)
            'Vẫn chưa rõ đã $label chưa: bấm "Gửi lại" (không ghi hai lần).'
          else if (resent)
            'Lần gửi trước có thể đã ghi: kiểm tra két trước khi ghi tiếp.',
        ].join('\n');
      });
      return;
    }
    if (!mounted) return;
    setState(() {
      _pending = null;
      _pendingLabel = null;
    });
    final ok = await _load();
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (!ok) {
        _error =
            'Đã $label nhưng CHƯA tải lại được két. Tải lại trước khi ghi.';
      }
    });
    await onDone?.call(result);
  }

  /// Rời màn là mất mã của lệnh đang treo, ghi lại sẽ thành khoản thứ hai: hỏi
  /// lại. Đang gửi thì chờ xong (có giới hạn thời gian).
  Future<void> _leave() async {
    if (_busy || _pending == null) return;
    final navigator = Navigator.of(context);
    final ok = await confirmAction(
      context,
      title: 'Rời màn khi chưa rõ đã $_pendingLabel chưa?',
      body:
          'Lệnh vừa rồi có thể đã được ghi. Rời màn thì không gửi lại được lệnh '
          'đó: lần sau mở lại, kiểm tra két trước khi ghi, nếu không sẽ ghi '
          'trùng.',
      action: 'Rời màn',
    );
    if (ok && mounted) navigator.pop();
  }

  Future<void> _addExpense() async {
    final requestId = newRequestId();
    final form = await showDialog<({int amountVnd, String reason})>(
      context: context,
      builder: (_) => const _ExpenseForm(),
    );
    if (form == null || !mounted) return;
    await _write(
      'ghi khoản chi',
      () => widget.api.addExpense(
        requestId: requestId,
        amountVnd: form.amountVnd,
        reason: form.reason,
      ),
    );
  }

  Future<void> _voidExpense(CashExpense expense) async {
    final ok = await confirmAction(
      context,
      title: 'Huỷ khoản chi',
      body:
          'Huỷ khoản chi ${formatVnd(expense.amountVnd)} (${expense.reason})? '
          'Khoản này vẫn hiện, ghi là đã huỷ, không tính vào chi.',
      action: 'Huỷ khoản chi',
    );
    if (!ok || !mounted) return;
    await _write('huỷ khoản chi', () => widget.api.voidExpense(expense.id));
  }

  int? _amount(TextEditingController c) {
    final v = parseVnd(c.text);
    return v == null || v < 0 || v > maxVnd ? null : v;
  }

  bool _invalid(TextEditingController c) =>
      c.text.trim().isNotEmpty && _amount(c) == null;

  Future<void> _close() async {
    final shift = _shift;
    final opening = _amount(_opening);
    final counted = _amount(_counted);
    if (shift == null || opening == null || counted == null) return;
    final typed = _note.text.trim();
    final note = typed.isEmpty ? null : typed;
    final expected = shift.expectedWith(opening);
    final ok = await confirmAction(
      context,
      title: 'Kết ca',
      body:
          'Tiền phải có ${formatVnd(expected)}, đếm được ${formatVnd(counted)}: '
          '${cashDifferenceLabel(counted - expected, formatVnd)}.\n'
          '${note == null ? '' : 'Ghi chú: $note\n'}'
          'Kết rồi thì không sửa được. Khoản ghi sau lúc này vào ca mới.',
      action: 'Kết ca',
    );
    if (!ok || !mounted) return;
    final requestId = newRequestId();
    await _write(
      _closeLabel,
      () => widget.api.close(
        requestId: requestId,
        openingCashVnd: opening,
        countedCashVnd: counted,
        seen: shift,
        note: note,
      ),
      (slip) async {
        _clearCloseForm();
        await showCashShiftSlip(context, slip, title: 'Đã kết ca');
      },
    );
  }

  Widget _card(String title, List<Widget> children, {Key? key}) => Card(
    key: key,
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
          ...children,
        ],
      ),
    ),
  );

  Widget _drawer(CurrentCashShift s) {
    final small = Theme.of(context).textTheme.bodySmall;
    return _card('Két đang mở', [
      Text(
        s.openedAt != null
            ? 'Từ ${_moment(s.openedAt!)} (khoản đầu tiên sau lần kết trước)'
            : s.previousClosedAt != null
            ? 'Chưa ghi tiền mặt hay khoản chi nào từ lần kết '
                  '${_moment(s.previousClosedAt!)}'
            : 'Chưa ghi tiền mặt hay khoản chi nào',
        key: const ValueKey('shiftSince'),
        style: small,
      ),
      const SizedBox(height: 8),
      MoneyRow(
        'Tiền mặt thu vào',
        formatVnd(s.cashInVnd),
        valueKey: const ValueKey('cashIn'),
        strong: true,
      ),
      MoneyRow(
        'Hoàn/sửa bớt bằng tiền mặt',
        formatVnd(s.cashOutVnd),
        valueKey: const ValueKey('cashOut'),
      ),
      MoneyRow(
        'Khoản chi từ két',
        formatVnd(s.expensesVnd),
        valueKey: const ValueKey('expenses'),
      ),
      const Divider(height: 24),
      // Chật (chữ to) thì nút xuống dòng dưới.
      Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text('Khoản chi', style: Theme.of(context).textTheme.labelLarge),
          TextButton.icon(
            key: const ValueKey('addExpense'),
            onPressed: _canWrite ? _addExpense : null,
            icon: const Icon(Icons.add),
            label: const Text('Ghi khoản chi'),
          ),
        ],
      ),
      if (s.expenses.isEmpty) Text('Chưa có khoản chi.', style: small),
      for (final e in s.expenses)
        _ExpenseTile(
          expense: e,
          onVoid: _canWrite ? () => _voidExpense(e) : null,
        ),
      const SizedBox(height: 8),
      Text(
        'Tiền mặt tính theo két lúc ghi khoản: thu, hoàn, sửa bớt bằng tiền '
        'mặt của mọi người. Tiền ghi trước khi có Kết ca không tính.',
        style: small,
      ),
    ]);
  }

  Widget _closing(CurrentCashShift s) {
    final opening = _amount(_opening);
    final counted = _amount(_counted);
    final expected = opening == null ? null : s.expectedWith(opening);
    final difference = expected == null || counted == null
        ? null
        : counted - expected;
    final error = Theme.of(context).colorScheme.error;
    return _card('Kết ca', [
      TextField(
        key: const ValueKey('openingCash'),
        controller: _opening,
        enabled: !_busy && _pending == null,
        keyboardType: TextInputType.number,
        textAlign: TextAlign.end,
        style: const TextStyle(fontFeatures: _tabular),
        decoration: InputDecoration(
          labelText: 'Tiền đầu ca (VND)',
          errorText: _invalid(_opening) ? 'Số nguyên từ 0 đến $maxVnd' : null,
        ),
      ),
      TextField(
        key: const ValueKey('countedCash'),
        controller: _counted,
        enabled: !_busy && _pending == null,
        keyboardType: TextInputType.number,
        textAlign: TextAlign.end,
        style: const TextStyle(fontFeatures: _tabular),
        decoration: InputDecoration(
          labelText: 'Tiền đếm được (VND)',
          errorText: _invalid(_counted) ? 'Số nguyên từ 0 đến $maxVnd' : null,
        ),
      ),
      const SizedBox(height: 12),
      MoneyRow(
        'Tiền phải có',
        expected == null ? '—' : formatVnd(expected),
        valueKey: const ValueKey('expectedCash'),
        strong: true,
      ),
      Text(
        'Đầu ca + thu vào − hoàn/sửa bớt − khoản chi.',
        style: Theme.of(context).textTheme.bodySmall,
      ),
      if (difference != null)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            cashDifferenceLabel(difference, formatVnd),
            key: const ValueKey('cashDifference'),
            style: Theme.of(context).textTheme.titleMedium!.copyWith(
              color: difference < 0 ? error : null,
              fontFeatures: _tabular,
            ),
          ),
        ),
      const SizedBox(height: 8),
      TextField(
        key: const ValueKey('closeNote'),
        controller: _note,
        enabled: !_busy && _pending == null,
        inputFormatters: const [CodePointLimit(cashShiftNoteMax)],
        buildCounter: codePointCounter(_note, cashShiftNoteMax),
        decoration: const InputDecoration(
          labelText: 'Ghi chú thừa/thiếu (không bắt buộc)',
          helperText: 'Không ghi tên, số điện thoại khách.',
          helperMaxLines: 4,
        ),
      ),
      const SizedBox(height: 12),
      FilledButton(
        key: const ValueKey('closeShift'),
        onPressed: _canWrite && difference != null ? _close : null,
        child: const Text('Kết ca'),
      ),
    ]);
  }

  Widget _body(CurrentCashShift s) => LayoutBuilder(
    builder: (context, constraints) {
      final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
      if (constraints.maxWidth / scale < _twoColumnsFrom) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [_closing(s), _drawer(s)],
        );
      }
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: _drawer(s)),
          const SizedBox(width: 12),
          Expanded(child: _closing(s)),
        ],
      );
    },
  );

  @override
  Widget build(BuildContext context) {
    setPopBlockReason(
      context,
      _busy || _pending == null
          ? null
          : 'Còn lệnh chưa rõ kết quả: gửi lại hoặc bỏ lệnh rồi bấm lại',
    );
    return PopScope(
      canPop: !_busy && _pending == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_leave());
      },
      child: _screen(context),
    );
  }

  Widget _screen(BuildContext context) {
    final shift = _shift;
    final error = _error;
    final roomy =
        MediaQuery.sizeOf(context).width >=
        MediaQuery.textScalerOf(context).scale(320);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Kết ca'),
        actions: [
          if (widget.onOpenHistory case final open?)
            // Chữ lớn trên điện thoại: chỉ để biểu tượng, chừa chỗ cho tiêu đề.
            if (roomy)
              TextButton.icon(
                key: const ValueKey('cashShiftHistory'),
                onPressed: open,
                icon: const Icon(Icons.history),
                label: const Text('Phiếu đã kết'),
              )
            else
              IconButton(
                key: const ValueKey('cashShiftHistory'),
                tooltip: 'Phiếu đã kết',
                onPressed: open,
                icon: const Icon(Icons.history),
              ),
          IconButton(
            key: const ValueKey('reload'),
            tooltip: 'Tải lại',
            onPressed: _loading || _busy ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: 4,
              child: _loading || _busy ? const LinearProgressIndicator() : null,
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
                        if (error != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Text(
                              error,
                              key: const ValueKey('cashShiftError'),
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.error,
                              ),
                            ),
                          ),
                        if (_pending case final resend?)
                          Wrap(
                            alignment: WrapAlignment.center,
                            spacing: 8,
                            children: [
                              FilledButton.tonal(
                                key: const ValueKey('resend'),
                                onPressed: _busy || _loading ? null : resend,
                                child: Text('Gửi lại: $_pendingLabel'),
                              ),
                              TextButton(
                                key: const ValueKey('dropPending'),
                                onPressed: _busy || _loading || _stale
                                    ? null
                                    : () => setState(() {
                                        if (_pendingLabel == _closeLabel) {
                                          _clearCloseForm();
                                        }
                                        _pending = null;
                                        _pendingLabel = null;
                                        _error = null;
                                      }),
                                child: const Text('Bỏ lệnh (đã kiểm tra)'),
                              ),
                            ],
                          )
                        else if (error != null && shift == null)
                          Center(
                            child: TextButton(
                              onPressed: _loading ? null : _load,
                              child: const Text('Thử lại'),
                            ),
                          ),
                        if (shift != null) _body(shift),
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

/// Một khoản tiền: nội dung bên trái, số tiền bên phải. Chật (màn hẹp, chữ to)
/// thì số tiền xuống dưới nội dung, để không tràn và nội dung còn chỗ đọc.
class _AmountRow extends StatelessWidget {
  const _AmountRow({
    super.key,
    required this.children,
    required this.amount,
    this.trailing,
  });

  final List<Widget> children;
  final Widget amount;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final stacked = _narrow(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [...children, if (stacked) amount],
            ),
          ),
          if (!stacked) ...[const SizedBox(width: 8), amount],
          ?trailing,
        ],
      ),
    );
  }
}

class _ExpenseTile extends StatelessWidget {
  const _ExpenseTile({required this.expense, this.onVoid});

  final CashExpense expense;

  /// `null` khi không huỷ được (đang ghi, ca đã kết).
  final VoidCallback? onVoid;

  @override
  Widget build(BuildContext context) {
    final e = expense;
    final small = Theme.of(context).textTheme.bodySmall;
    final struck = e.voided
        ? const TextStyle(decoration: TextDecoration.lineThrough)
        : null;
    return _AmountRow(
      key: ValueKey('expense-${e.id}'),
      amount: Text(
        formatVnd(e.amountVnd),
        style: const TextStyle(fontFeatures: _tabular).merge(struck),
      ),
      trailing: e.voided || onVoid == null
          ? null
          : IconButton(
              key: ValueKey('void-${e.id}'),
              tooltip: 'Huỷ khoản chi ghi nhầm',
              onPressed: onVoid,
              icon: const Icon(Icons.undo),
            ),
      children: [
        Text(e.reason, style: struck),
        Text(
          '${_moment(e.createdAt)} · ${e.createdBy.code}'
          '${e.voided ? ' · đã huỷ bởi ${e.voidedBy?.code ?? ''} lúc '
                    '${_moment(e.voidedAt!)}' : ''}',
          style: small,
        ),
      ],
    );
  }
}

class _ExpenseForm extends StatefulWidget {
  const _ExpenseForm();

  @override
  State<_ExpenseForm> createState() => _ExpenseFormState();
}

class _ExpenseFormState extends State<_ExpenseForm> {
  final _amount = TextEditingController();
  final _reason = TextEditingController();
  String? _error;
  bool _done = false;

  @override
  void dispose() {
    _amount.dispose();
    _reason.dispose();
    super.dispose();
  }

  void _submit() {
    if (_done) return;
    final v = parseVnd(_amount.text);
    final reason = _reason.text.trim();
    if (v == null || v < 1 || v > maxVnd) {
      setState(() => _error = 'Số tiền phải là số nguyên từ 1 đến $maxVnd');
      return;
    }
    if (reason.isEmpty) {
      setState(() => _error = 'Phải ghi lý do');
      return;
    }
    _done = true;
    Navigator.of(context).pop((amountVnd: v, reason: reason));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('Ghi khoản chi từ két'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        TextField(
          key: const ValueKey('expenseAmount'),
          controller: _amount,
          autofocus: true,
          keyboardType: TextInputType.number,
          textAlign: TextAlign.end,
          style: const TextStyle(fontFeatures: _tabular),
          decoration: const InputDecoration(labelText: 'Số tiền (VND)'),
        ),
        TextField(
          key: const ValueKey('expenseReason'),
          controller: _reason,
          maxLength: 200,
          inputFormatters: const [CodePointLimit(200)],
          buildCounter: codePointCounter(_reason, 200),
          decoration: const InputDecoration(
            labelText: 'Lý do',
            helperText: 'Không ghi tên, số điện thoại khách.',
          ),
          onSubmitted: (_) => _submit(),
        ),
        if (_error case final error?)
          Text(
            error,
            key: const ValueKey('expenseFormError'),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Huỷ'),
      ),
      FilledButton(
        key: const ValueKey('saveExpense'),
        onPressed: _submit,
        child: const Text('Lưu'),
      ),
    ],
  );
}

/// Một phiếu kết ca: đủ số, ghi chú và (nếu có) các khoản chi. Có [api] (người
/// được xem lại phiếu) thì kèm danh sách từng khoản tiền mặt.
class CashShiftSlip extends StatelessWidget {
  const CashShiftSlip({super.key, required this.slip, this.api});

  final ClosedCashShift slip;
  final CashShiftApi? api;

  @override
  Widget build(BuildContext context) {
    final s = slip;
    final small = Theme.of(context).textTheme.bodySmall;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Kết lúc ${_moment(s.closedAt)} · ${s.closedBy.displayName} '
          '(${s.closedBy.code})\nKét từ ${_moment(s.openedAt)}',
          style: small,
        ),
        const SizedBox(height: 8),
        MoneyRow('Tiền đầu ca', formatVnd(s.openingCashVnd)),
        MoneyRow('Tiền mặt thu vào', formatVnd(s.cashInVnd)),
        MoneyRow('Hoàn/sửa bớt bằng tiền mặt', formatVnd(s.cashOutVnd)),
        MoneyRow(
          'Khoản chi (${s.expenseCount} khoản)',
          formatVnd(s.expensesVnd),
        ),
        const Divider(),
        MoneyRow(
          'Tiền phải có',
          formatVnd(s.expectedCashVnd),
          valueKey: const ValueKey('slipExpected'),
          strong: true,
        ),
        MoneyRow(
          'Tiền đếm được',
          formatVnd(s.countedCashVnd),
          valueKey: const ValueKey('slipCounted'),
          strong: true,
        ),
        const SizedBox(height: 4),
        Text(
          cashDifferenceLabel(s.differenceVnd, formatVnd),
          key: const ValueKey('slipDifference'),
          textAlign: TextAlign.end,
          style: Theme.of(context).textTheme.titleMedium!.copyWith(
            color: _differenceColor(context, s.differenceVnd),
            fontFeatures: _tabular,
          ),
        ),
        if (s.note case final note?)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text('Ghi chú: $note', key: const ValueKey('slipNote')),
          ),
        if (s.expenses case final expenses? when expenses.isNotEmpty) ...[
          const Divider(height: 24),
          Text('Khoản chi', style: Theme.of(context).textTheme.labelLarge),
          for (final e in expenses) _ExpenseTile(expense: e),
        ],
        // Cả hai số 0 thì ca không có khoản tiền mặt nào.
        if (api case final api? when s.cashInVnd > 0 || s.cashOutVnd > 0) ...[
          const Divider(height: 24),
          _SlipPayments(api: api, shiftId: s.id),
        ],
      ],
    );
  }
}

/// Từng khoản tiền mặt của phiếu, cũ nhất trước, tải từng trang. Chỉ đọc.
class _SlipPayments extends StatefulWidget {
  const _SlipPayments({required this.api, required this.shiftId});

  final CashShiftApi api;
  final String shiftId;

  @override
  State<_SlipPayments> createState() => _SlipPaymentsState();
}

class _SlipPaymentsState extends State<_SlipPayments> {
  final List<CashShiftPayment> _items = [];
  bool _loading = false;
  bool _done = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _more();
  }

  Future<void> _more() async {
    if (_loading || _done) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    List<CashShiftPayment>? page;
    String? error;
    try {
      page = await widget.api.payments(
        widget.shiftId,
        after: _items.isEmpty ? null : _items.last.id,
      );
    } on ApiException catch (e) {
      error = e.message;
    }
    if (!mounted) return;
    setState(() {
      _loading = false;
      _error = error;
      if (page != null) {
        _items.addAll(page);
        _done = page.length < cashShiftPaymentsPageSize;
      }
    });
  }

  Widget _tile(CashShiftPayment p) {
    final kind = paymentKindLabels[p.kind] ?? p.kind;
    return _AmountRow(
      key: ValueKey('cashPayment-${p.id}'),
      amount: Text(
        formatVnd(p.amountVnd),
        style: const TextStyle(fontFeatures: _tabular),
      ),
      children: [
        Text(p.amountVnd < 0 ? 'Hoàn/sửa bớt ($kind)' : kind),
        Text(
          '${_moment(p.createdAt)} · Đơn ${p.bookingCode}',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text('Khoản tiền mặt', style: Theme.of(context).textTheme.labelLarge),
      for (final p in _items) _tile(p),
      if (_loading)
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 8),
          child: LinearProgressIndicator(),
        ),
      if (_error case final error?)
        Text(
          error,
          key: const ValueKey('cashPaymentsError'),
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
      if (!_loading && !_done)
        Center(
          child: TextButton(
            key: const ValueKey('moreCashPayments'),
            onPressed: _more,
            child: Text(_error == null ? 'Xem thêm' : 'Thử lại'),
          ),
        ),
    ],
  );
}

Future<void> showCashShiftSlip(
  BuildContext context,
  ClosedCashShift slip, {
  String title = 'Phiếu kết ca',
  CashShiftApi? api,
}) => showDialog<void>(
  context: context,
  builder: (context) => AlertDialog(
    scrollable: true,
    title: Text(title),
    content: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 480),
      child: CashShiftSlip(slip: slip, api: api),
    ),
    actions: [
      FilledButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Đóng'),
      ),
    ],
  ),
);

/// Chủ, Quản lý xem lại các phiếu kết ca, mới nhất trước. Chỉ đọc.
class CashShiftsScreen extends StatefulWidget {
  const CashShiftsScreen({super.key, required this.api});

  final CashShiftApi api;

  @override
  State<CashShiftsScreen> createState() => _CashShiftsScreenState();
}

class _CashShiftsScreenState extends State<CashShiftsScreen> {
  final List<ClosedCashShift> _items = [];
  bool _loading = false;
  bool _done = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _more();
  }

  Future<void> _more({bool fromStart = false}) async {
    if (_loading || (_done && !fromStart)) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    List<ClosedCashShift>? page;
    String? error;
    try {
      page = await widget.api.list(
        before: fromStart || _items.isEmpty ? null : _items.last.seq,
      );
    } on ApiException catch (e) {
      error = e.message;
    }
    if (!mounted) return;
    setState(() {
      _loading = false;
      _error = error;
      if (page != null) {
        if (fromStart) _items.clear();
        _items.addAll(page);
        _done = page.length < cashShiftPageSize;
      }
    });
  }

  Future<void> _open(ClosedCashShift s) async {
    ClosedCashShift detail;
    try {
      detail = await widget.api.detail(s.id);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
      return;
    }
    if (!mounted) return;
    await showCashShiftSlip(context, detail, api: widget.api);
  }

  Widget _tile(ClosedCashShift s) {
    final narrow = _narrow(context);
    final difference = Text(
      cashDifferenceLabel(s.differenceVnd, formatVnd),
      style: TextStyle(
        color: _differenceColor(context, s.differenceVnd),
        fontWeight: FontWeight.bold,
        fontFeatures: _tabular,
      ),
    );
    final detail = Text(
      'Phải có ${formatVnd(s.expectedCashVnd)} · đếm ${formatVnd(s.countedCashVnd)}'
      '${s.expenseCount > 0 ? ' · ${s.expenseCount} khoản chi' : ''}'
      '${s.note != null ? ' · có ghi chú' : ''}',
    );
    return ListTile(
      key: ValueKey('slip-${s.id}'),
      title: Text('${_moment(s.closedAt)} · ${s.closedBy.code}'),
      // Chật thì thừa/thiếu xuống dưới: để bên phải sẽ ép mất phần còn lại.
      subtitle: narrow
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [detail, difference],
            )
          : detail,
      trailing: narrow ? null : difference,
      onTap: () => _open(s),
    );
  }

  @override
  Widget build(BuildContext context) {
    final error = _error;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Phiếu kết ca'),
        actions: [
          IconButton(
            tooltip: 'Tải lại',
            onPressed: _loading ? null : () => _more(fromStart: true),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListView(
              children: [
                if (_loading) const LinearProgressIndicator(),
                if (error != null)
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      error,
                      key: const ValueKey('cashShiftsError'),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                if (_items.isEmpty && !_loading && error == null)
                  const Padding(
                    padding: EdgeInsets.all(24),
                    child: Text(
                      'Chưa có phiếu kết ca nào.',
                      textAlign: TextAlign.center,
                    ),
                  ),
                for (final s in _items) _tile(s),
                if (!_done && _items.isNotEmpty)
                  Center(
                    child: TextButton(
                      key: const ValueKey('moreSlips'),
                      onPressed: _loading ? null : _more,
                      child: const Text('Xem thêm'),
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
