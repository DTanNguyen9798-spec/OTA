import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../data/api_client.dart';
import '../data/payment_reviews_api.dart';
import '../data/payments_api.dart';
import 'desk_action.dart' show confirmAction;
import 'format.dart';
import 'payments_dialog.dart' show MoneyRow, parseVnd;
import 'pop_block.dart';
import '../data/hotel_time.dart';

/// Lời nhắn khi lệnh duyệt không rõ kết quả, theo việc tải lại có được không.
String reviewErrorText(ApiException error, {required bool reloaded}) =>
    !error.moneyOutcomeUnknown
    ? error.message
    : reloaded
    ? '${error.message}\nChưa rõ máy chủ đã ghi lượt duyệt hay chưa. Hàng chờ đã '
          'được tải lại: kiểm tra rồi gửi lại đúng lượt này (cùng mã, không ghi '
          'trùng) hoặc bỏ lượt.'
    : '${error.message}\nChưa rõ máy chủ đã ghi lượt duyệt hay chưa và CHƯA tải '
          'lại được hàng chờ: số liệu bên dưới có thể đã cũ. Tải lại trước khi '
          'duyệt.';

/// Nhập liệu của một dòng, giữ qua các lần tải lại.
class _Draft {
  _Draft(ReviewQueueItem item)
    : expectedVnd = item.expectedVnd,
      reviewedAt = item.reviewedAt;

  /// Số phải nhận lúc người duyệt nhập liệu; máy chủ đổi số thì bỏ chọn.
  int expectedVnd;

  /// Lần duyệt trước lúc người duyệt nhập liệu; người khác vừa duyệt thì bỏ chọn.
  DateTime? reviewedAt;
  final received = TextEditingController();
  bool selected = false;
  bool cancelled = false;

  void dispose() => received.dispose();
}

/// Hàng chờ duyệt chuyển khoản (docs/nghiep-vu-khach-san.md, mục 3). Người
/// duyệt nhập thực nhận từng khoản; kết quả suy từ số (Đã khớp, Lệch tiền,
/// Chưa thấy tiền) trừ khi chọn "Không nhận tiền – Đã hủy booking".
class PaymentReviewScreen extends StatefulWidget {
  const PaymentReviewScreen({super.key, required this.api});

  final PaymentReviewsApi api;

  @override
  State<PaymentReviewScreen> createState() => _PaymentReviewScreenState();
}

class _PaymentReviewScreenState extends State<PaymentReviewScreen> {
  List<ReviewQueueItem>? _items;

  /// Máy chủ báo [_items] bị cắt, còn khoản khác.
  bool _truncated = false;
  final _drafts = <String, _Draft>{};
  String? _error;
  String? _notice;
  bool _busy = false;

  /// Đang gửi lượt duyệt: không cho đóng màn.
  bool _sending = false;

  /// Đang mở hộp xác nhận: chặn bấm Duyệt lần hai (mỗi lần là một mã mới,
  /// máy chủ sẽ ghi hai lượt duyệt).
  bool _confirming = false;

  /// `null` = chờ duyệt và chờ duyệt lại; `reviewed` = đã duyệt (duyệt lại
  /// được, vd. "Chưa thấy tiền" rồi tiền về).
  String? _filter;

  /// Lượt duyệt chưa rõ kết quả: giữ nguyên (cả requestId và nội dung) để gửi
  /// lại đúng mã. Còn lượt treo thì khoá mọi lượt duyệt mới.
  Future<Object?> Function()? _pending;
  List<String> _pendingIds = const [];

  /// Lần tải gần nhất hỏng: hàng chờ đang hiện có thể đã cũ, khoá duyệt.
  bool _stale = true;

  bool get _canWrite => !_busy && !_stale && !_confirming && _pending == null;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final d in _drafts.values) {
      d.dispose();
    }
    super.dispose();
  }

  _Draft _draft(ReviewQueueItem item) =>
      _drafts.putIfAbsent(item.paymentId, () => _Draft(item));

  /// Trả `true` khi tải được.
  Future<bool> _load() async {
    setState(() => _busy = true);
    try {
      final (:items, :truncated) = await widget.api.queue(status: _filter);
      if (!mounted) return false;
      setState(() {
        _items = items;
        _truncated = truncated;
        _stale = false;
        // Khoản không còn trong hàng chờ thì bỏ nhập liệu của nó.
        final ids = {for (final i in items) i.paymentId};
        _drafts.removeWhere((id, d) {
          if (ids.contains(id)) return false;
          d.dispose();
          return true;
        });
        // Số phải nhận đổi (lễ tân sửa tiền) hoặc vừa có lượt duyệt khác thì lựa
        // chọn cũ không còn đúng: bỏ chọn để người duyệt xem lại.
        final changed = <String>[];
        final reviewed = <String>[];
        for (final i in items) {
          final d = _drafts[i.paymentId];
          if (d == null) continue;
          final amountChanged = d.expectedVnd != i.expectedVnd;
          if (!amountChanged && d.reviewedAt == i.reviewedAt) continue;
          d.expectedVnd = i.expectedVnd;
          d.reviewedAt = i.reviewedAt;
          if (d.selected) {
            d.selected = false;
            (amountChanged ? changed : reviewed).add(i.bookingCode);
          }
        }
        final lines = [
          ?_notice,
          if (changed.isNotEmpty)
            'Số phải nhận đã đổi, đã bỏ chọn: ${changed.join(', ')}.',
          if (reviewed.isNotEmpty)
            'Vừa có lượt duyệt mới, đã bỏ chọn: ${reviewed.join(', ')}.',
        ];
        _notice = lines.isEmpty ? null : lines.join('\n');
      });
      return true;
    } on ApiException catch (e) {
      if (!mounted) return false;
      setState(() {
        _stale = true;
        _error = 'Chưa tải được hàng chờ: ${e.message}';
      });
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _reload() async {
    setState(() {
      _error = null;
      _notice = null;
    });
    await _load();
  }

  Future<void> _setFilter(String? filter) async {
    if (filter == _filter) return;
    setState(() {
      _filter = filter;
      _items = null;
      _error = null;
      _notice = null;
    });
    await _load();
  }

  /// Chạy lượt duyệt rồi tải lại. Lỗi không rõ kết quả: giữ lượt làm lượt treo,
  /// tải lại để người duyệt thấy máy chủ đã ghi hay chưa.
  Future<void> _write(
    Future<Object?> Function() run,
    List<String> paymentIds,
  ) async {
    final count = paymentIds.length;
    setState(() {
      _busy = true;
      _sending = true;
      _error = null;
      _notice = null;
    });
    try {
      await run();
    } on ApiException catch (e) {
      if (!mounted) return;
      // Lần gửi đầu nhận 5xx cũng có thể đã ghi. Gửi lại mà nhận 5xx thì nhánh
      // lệnh treo bên dưới giữ lệnh.
      if (e.outcomeUnknown || (_pending == null && e.moneyOutcomeUnknown)) {
        setState(() {
          _pending = run;
          _pendingIds = paymentIds;
        });
        final ok = await _load();
        if (!mounted) return;
        setState(() => _error = reviewErrorText(e, reloaded: ok));
      } else if (e.errorCode == reviewChanged) {
        // Máy chủ bỏ cả lượt. Lượt đã ghi mà gửi lại thì máy chủ trả kết quả cũ,
        // nên lỗi này chắc chắn là chưa ghi: không giữ lượt treo.
        setState(() => _pending = null);
        final ok = await _load();
        if (!mounted) return;
        setState(
          () => _error = ok
              ? e.message
              : '${e.message}\nCHƯA tải lại được hàng chờ. Tải lại trước khi duyệt.',
        );
      } else if (_pending != null) {
        // Gửi lại lượt treo mà bị từ chối: lần gửi đầu vẫn có thể đã ghi. Máy chủ
        // bận/lỗi (429, 5xx) hoặc chưa tải lại được thì lượt còn treo.
        final ok = await _load();
        if (!mounted) return;
        final status = e.statusCode ?? 500;
        final keep = !ok || status == 429 || status >= 500;
        setState(() {
          if (!keep) _pending = null;
          _error = [
            e.message,
            if (!ok) 'CHƯA tải lại được hàng chờ. Tải lại trước khi duyệt.',
            if (keep)
              'Vẫn chưa rõ máy chủ đã ghi lượt duyệt hay chưa: gửi lại đúng lượt '
                  'này (cùng mã, không ghi trùng), hoặc kiểm tra rồi bỏ lượt.'
            else
              'Lần gửi trước có thể đã ghi: kiểm tra hàng chờ trước khi duyệt '
                  'tiếp.',
          ].join('\n');
        });
      } else {
        setState(() {
          _busy = false;
          _error = e.message;
        });
      }
      return;
    } finally {
      if (mounted) setState(() => _sending = false);
    }
    if (!mounted) return;
    setState(() {
      _pending = null;
      // Khoản vừa duyệt có thể còn trên màn (lọc Đã duyệt): xoá nhập liệu để
      // không bấm Duyệt lần nữa thành duyệt lại.
      for (final id in paymentIds) {
        final d = _drafts[id];
        if (d == null) continue;
        d.selected = false;
        d.cancelled = false;
        d.received.clear();
      }
      _notice = 'Đã duyệt $count khoản.';
    });
    await _load();
  }

  Future<void> _resendPending() async {
    final run = _pending;
    if (run != null) await _write(run, _pendingIds);
  }

  /// Đọc lựa chọn của một dòng. Trả lỗi (chuỗi) nếu chưa hợp lệ.
  (ReviewDecision?, String?) _decision(ReviewQueueItem item) {
    final d = _draft(item);
    final v = parseVnd(d.received.text);
    if (v == null) return (null, 'Chưa nhập thực nhận');
    if (v < 0 || v > maxVnd) {
      return (null, 'Thực nhận phải là số nguyên từ 0 đến $maxVnd');
    }
    final outcome = d.cancelled
        ? 'cancelled'
        : outcomeFromReceived(item.expectedVnd, v);
    return (
      ReviewDecision(
        paymentId: item.paymentId,
        receivedVnd: v,
        outcome: outcome,
        expectedReviewedAt: item.reviewedAt,
        expectedVnd: item.expectedVnd,
      ),
      null,
    );
  }

  Future<void> _approve() async {
    if (!_canWrite) return;
    final items = _items ?? const [];
    final chosen = [
      for (final i in items)
        if (_draft(i).selected) i,
    ];
    if (chosen.isEmpty) {
      setState(() => _error = 'Chọn ít nhất một khoản để duyệt.');
      return;
    }
    if (chosen.length > maxReviewBatch) {
      setState(() => _error = 'Mỗi lần duyệt tối đa $maxReviewBatch khoản.');
      return;
    }
    final decisions = <ReviewDecision>[];
    for (final item in chosen) {
      final (decision, error) = _decision(item);
      if (decision == null) {
        setState(() => _error = 'Khoản ${item.bookingCode}: $error');
        return;
      }
      decisions.add(decision);
    }
    // Mỗi lượt bấm Duyệt là một mã mới; gửi lại lượt treo dùng lại mã này.
    final requestId = newRequestId();
    final expected = chosen.fold(0, (s, i) => s + i.expectedVnd);
    final received = decisions.fold(0, (s, d) => s + d.receivedVnd);
    final counts = <String, int>{};
    for (final d in decisions) {
      counts[d.outcome] = (counts[d.outcome] ?? 0) + 1;
    }
    final codes = [for (final i in chosen) i.bookingCode];
    final shown = codes.length <= 10
        ? codes.join(', ')
        : '${codes.take(10).join(', ')} và ${codes.length - 10} khoản khác';
    setState(() => _confirming = true);
    final bool ok;
    try {
      ok = await confirmAction(
        context,
        title: 'Duyệt ${decisions.length} khoản chuyển khoản?',
        body:
            'Khoản: $shown\n'
            'Phải nhận: ${formatVnd(expected)}\n'
            'Thực nhận: ${formatVnd(received)}\n'
            '${[for (final o in reviewOutcomes)
              if (counts[o] case final n?) '${reviewOutcomeLabels[o]}: $n'].join('\n')}'
            '\n\nKết quả ghi vào nhật ký, không xoá được.',
        action: 'Duyệt',
      );
    } finally {
      if (mounted) setState(() => _confirming = false);
    }
    if (!ok || !mounted || !_canWrite) return;
    final snapshot = List<ReviewDecision>.unmodifiable(decisions);
    await _write(
      () => widget.api.approve(requestId: requestId, items: snapshot),
      [for (final d in snapshot) d.paymentId],
    );
  }

  /// Rời màn khi còn lượt treo thì mất mã gửi lại: hỏi trước.
  Future<void> _leave() async {
    if (_sending || _pending == null) return;
    final navigator = Navigator.of(context);
    final ok = await confirmAction(
      context,
      title: 'Rời màn duyệt?',
      body:
          'Lượt duyệt vừa rồi chưa rõ kết quả. Rời màn thì không gửi lại được '
          'lượt đó, hãy kiểm tra lại hàng chờ sau.',
      action: 'Rời màn',
    );
    if (ok && mounted) navigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    setPopBlockReason(
      context,
      _sending || _pending == null
          ? null
          : 'Còn lượt duyệt chưa rõ kết quả: gửi lại hoặc bỏ lượt rồi bấm lại',
    );
    return PopScope(
      canPop: !_sending && _pending == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_leave());
      },
      child: _screen(context),
    );
  }

  Widget _screen(BuildContext context) {
    final items = _items;
    final scheme = Theme.of(context).colorScheme;
    final selected = items == null
        ? 0
        : items.where((i) => _draft(i).selected).length;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Duyệt chuyển khoản'),
        actions: [
          IconButton(
            key: const ValueKey('reload'),
            tooltip: 'Tải lại',
            onPressed: _busy ? null : _reload,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_busy) const LinearProgressIndicator(),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Wrap(
              spacing: 8,
              children: [
                ChoiceChip(
                  key: const ValueKey('filter-open'),
                  label: const Text('Cần duyệt'),
                  selected: _filter == null,
                  onSelected: _busy ? null : (_) => _setFilter(null),
                ),
                ChoiceChip(
                  key: const ValueKey('filter-reviewed'),
                  label: const Text('Đã duyệt'),
                  selected: _filter == 'reviewed',
                  onSelected: _busy ? null : (_) => _setFilter('reviewed'),
                ),
              ],
            ),
          ),
          if (_notice case final notice?)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Text(notice, key: const ValueKey('review-notice')),
            ),
          if (items != null && _truncated)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Text(
                'Chỉ hiện ${items.length} khoản '
                '${_filter == 'reviewed' ? 'duyệt gần nhất' : 'cũ nhất'}, '
                'còn khoản khác chưa hiện.',
                key: const ValueKey('review-limit'),
              ),
            ),
          if (_error case final error?)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Text(error, style: TextStyle(color: scheme.error)),
            ),
          if (_pending != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Wrap(
                spacing: 8,
                children: [
                  FilledButton(
                    key: const ValueKey('resend-pending'),
                    onPressed: _busy || _stale ? null : _resendPending,
                    child: const Text('Gửi lại lượt vừa rồi'),
                  ),
                  TextButton(
                    key: const ValueKey('drop-pending'),
                    onPressed: _busy || _stale
                        ? null
                        : () => setState(() {
                            _pending = null;
                            _error = null;
                          }),
                    child: const Text('Bỏ lượt (đã kiểm tra)'),
                  ),
                ],
              ),
            ),
          if (_stale && !_busy)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton(
                  key: const ValueKey('reload-stale'),
                  onPressed: _reload,
                  child: const Text('Tải lại'),
                ),
              ),
            ),
          Expanded(
            child: items == null
                ? const SizedBox.shrink()
                : items.isEmpty
                ? const Center(child: Text('Không có khoản nào.'))
                : ListView.builder(
                    padding: const EdgeInsets.all(8),
                    itemCount: items.length,
                    itemBuilder: (_, index) => _row(items[index]),
                  ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: FilledButton(
                key: const ValueKey('approve'),
                onPressed: _canWrite && selected > 0 ? _approve : null,
                child: Text(selected == 0 ? 'Duyệt' : 'Duyệt $selected khoản'),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _row(ReviewQueueItem item) {
    final d = _draft(item);
    final (decision, problem) = _decision(item);
    final theme = Theme.of(context);
    final channel = item.externalCode == null
        ? item.channelCode
        : '${item.channelCode} ${item.externalCode}';
    return Card(
      key: ValueKey('review-${item.paymentId}'),
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Checkbox(
                  key: ValueKey('select-${item.paymentId}'),
                  semanticLabel: 'Chọn khoản của đơn ${item.bookingCode}',
                  value: d.selected,
                  onChanged: _pending != null
                      ? null
                      : (v) => setState(() => d.selected = v ?? false),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${item.bookingCode} · $channel',
                        style: theme.textTheme.titleSmall,
                      ),
                      Text(
                        '${paymentKindLabels[item.kind] ?? item.kind}'
                        ' · ${reviewStatusLabels[item.status]}'
                        ' · ghi lúc ${formatMoment(item.recordedAt, hotelNow())}',
                      ),
                    ],
                  ),
                ),
              ],
            ),
            MoneyRow(
              'Phải nhận',
              formatVnd(item.expectedVnd),
              valueKey: ValueKey('expected-${item.paymentId}'),
              strong: true,
            ),
            if (item.amountVnd != item.expectedVnd)
              MoneyRow('Số ghi lúc thu', formatVnd(item.amountVnd)),
            if (item.outcome case final outcome?) ...[
              Text('Lần duyệt trước: ${reviewOutcomeLabels[outcome]}'),
              if (item.receivedVnd case final received?)
                MoneyRow('Thực nhận lần trước', formatVnd(received)),
            ],
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: TextField(
                    key: ValueKey('received-${item.paymentId}'),
                    controller: d.received,
                    enabled: _pending == null,
                    keyboardType: TextInputType.number,
                    textAlign: TextAlign.end,
                    style: const TextStyle(
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                    decoration: InputDecoration(
                      labelText: 'Thực nhận (VND)',
                      errorMaxLines: 3,
                      errorText: d.received.text.trim().isEmpty
                          ? null
                          : problem,
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                TextButton(
                  key: ValueKey('full-${item.paymentId}'),
                  onPressed: _pending != null
                      ? null
                      : () => setState(() {
                          d.received.text = item.expectedVnd.toString();
                          d.selected = true;
                        }),
                  child: const Text('Đủ tiền'),
                ),
              ],
            ),
            CheckboxListTile(
              key: ValueKey('cancelled-${item.paymentId}'),
              dense: true,
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: Text(reviewOutcomeLabels['cancelled']!),
              value: d.cancelled,
              onChanged: _pending != null
                  ? null
                  : (v) => setState(() => d.cancelled = v ?? false),
            ),
            if (decision != null)
              Text(
                'Kết quả: ${reviewOutcomeLabels[decision.outcome]}',
                key: ValueKey('outcome-${item.paymentId}'),
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: decision.outcome == 'matched'
                      ? null
                      : theme.colorScheme.error,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
