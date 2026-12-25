import 'package:material_ui/material_ui.dart';

import '../data/api_client.dart';
import '../data/hotel_time.dart';
import '../data/inbound_emails_api.dart';
import 'desk_action.dart' show confirmAction;
import 'format.dart';

/// Hàng "Cần xem tay" (docs/thiet-ke-nhan-don-email.md, mục 7): thư của kênh
/// không tạo được đơn, kèm lý do. Lễ tân mở thư gốc trong hộp thư, nhập đơn rồi
/// đánh dấu đã xử lý.
class InboundEmailsScreen extends StatefulWidget {
  const InboundEmailsScreen({
    super.key,
    required this.api,
    this.onEnterBooking,
    this.canViewRaw = false,
  });

  final InboundEmailsApi api;

  /// Mở form "Nhập đơn kênh"; `null` = người này không được tạo đơn.
  final void Function(BuildContext context)? onEnterBooking;

  /// Hiện nút "Đọc thư gốc" (chỉ Chủ, máy chủ cũng chặn).
  final bool canViewRaw;

  @override
  State<InboundEmailsScreen> createState() => _InboundEmailsScreenState();
}

class _InboundEmailsScreenState extends State<InboundEmailsScreen> {
  List<InboundEmail>? _items;

  /// Máy chủ báo [_items] bị cắt, còn thư khác.
  bool _truncated = false;
  bool _handled = false;
  String? _error;
  bool _busy = false;

  /// Đang mở hộp xác nhận hoặc đang gửi: chặn bấm lần hai.
  bool _marking = false;

  /// Đổi bộ lọc liên tục: chỉ nhận phản hồi của lần gọi mới nhất.
  int _seq = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// [error] là lỗi của lần đánh dấu vừa rồi, giữ lại trên màn sau khi tải.
  Future<void> _load({String? error}) async {
    final seq = ++_seq;
    setState(() {
      _busy = true;
      _error = error;
    });
    InboundEmailList? list;
    var message = error;
    try {
      list = await widget.api.list(handled: _handled);
    } on ApiException catch (e) {
      message = [
        ?error,
        'Chưa tải được danh sách thư: ${e.message}',
      ].join('\n');
    }
    final loaded = list; // né lỗi dart2js, xem apps/README.md
    final shown = message;
    if (!mounted || seq != _seq) return;
    setState(() {
      _busy = false;
      _error = shown;
      // Tải hỏng thì giữ danh sách cũ, có câu báo lỗi ở trên.
      if (loaded != null) {
        _items = loaded.items;
        _truncated = loaded.truncated;
      }
    });
  }

  Future<void> _setFilter(bool handled) async {
    if (handled == _handled) return;
    setState(() {
      _handled = handled;
      _items = null;
    });
    await _load();
  }

  Future<void> _markHandled(InboundEmail email) async {
    if (_marking) return;
    setState(() => _marking = true);
    try {
      final ok = await confirmAction(
        context,
        title: 'Đánh dấu đã xử lý?',
        body:
            'Thư rời khỏi hàng "Cần xem tay". Việc này không tạo hay sửa đơn '
            'nào: nhập đơn trước nếu cần.',
        action: 'Đã xử lý',
      );
      if (!ok || !mounted) return;
      setState(() => _busy = true);
      String? error;
      try {
        await widget.api.markHandled(email.id);
      } on ApiException catch (e) {
        error = e.message;
      }
      // Lỗi không rõ kết quả cũng tải lại: danh sách cho biết đã đóng chưa.
      if (mounted) await _load(error: error);
    } finally {
      if (mounted) setState(() => _marking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    final enter = widget.onEnterBooking;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Cần xem tay'),
        actions: [
          if (enter != null)
            IconButton(
              key: const ValueKey('enterChannelBooking'),
              tooltip: 'Nhập đơn kênh',
              onPressed: () => enter(context),
              icon: const Icon(Icons.post_add),
            ),
          IconButton(
            key: const ValueKey('reload'),
            tooltip: 'Tải lại',
            onPressed: _busy ? null : _load,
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
                  label: const Text('Cần xem'),
                  selected: !_handled,
                  onSelected: (_) => _setFilter(false),
                ),
                ChoiceChip(
                  key: const ValueKey('filter-handled'),
                  label: const Text('Đã xử lý'),
                  selected: _handled,
                  onSelected: (_) => _setFilter(true),
                ),
              ],
            ),
          ),
          if (_error case final error?)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Text(
                error,
                key: const ValueKey('emailsError'),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          if (items != null && _truncated)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Text(
                'Chỉ hiện ${items.length} thư '
                '${_handled ? 'xử lý gần nhất' : 'mới nhất'}, '
                'còn thư khác chưa hiện.',
                key: const ValueKey('emailsLimit'),
              ),
            ),
          Expanded(
            child: items == null
                ? const SizedBox.shrink()
                : items.isEmpty
                ? Center(
                    child: Text(
                      _handled
                          ? 'Chưa có thư nào đã xử lý.'
                          : 'Không có thư nào cần xem tay.',
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.all(8),
                    itemCount: items.length,
                    itemBuilder: (_, index) => _row(items[index]),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _row(InboundEmail email) {
    final now = hotelNow();
    void openRaw() => Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => RawEmailScreen(api: widget.api, emailId: email.id),
      ),
    );
    // Thư đã xử lý chỉ còn việc đọc thư gốc: chạm cả ô là mở. Chưa xử lý thì
    // còn nút "Đã xử lý" nên giữ nút từng việc.
    final viewOnly = widget.canViewRaw && email.handledAt != null;
    final reason = Text(
      inboundEmailReasonLabels[email.reason] ?? email.reason,
      style: Theme.of(context).textTheme.titleSmall,
    );
    final content = Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 4,
        children: [
          if (viewOnly)
            Row(
              children: [
                Expanded(child: reason),
                const Icon(Icons.chevron_right),
              ],
            )
          else
            reason,
          Text('Nhận lúc ${formatMoment(email.receivedAt, now)}'),
          if (email.sender case final sender?) Text('Người gửi: $sender'),
          // Chép được để tìm thư gốc.
          SelectableText(
            'Tìm trong Gmail của khách sạn: rfc822msgid:${email.messageId}',
            // Chạm vào chữ cũng mở; giữ lâu vẫn chọn để chép được.
            onTap: viewOnly ? openRaw : null,
          ),
          if (widget.canViewRaw && !viewOnly)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                key: ValueKey('raw-${email.id}'),
                onPressed: openRaw,
                icon: const Icon(Icons.description_outlined),
                label: const Text('Đọc thư gốc'),
              ),
            ),
          if (email.handledAt case final at?)
            Text('Đã xử lý lúc ${formatMoment(at, now)}')
          else
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.tonal(
                key: ValueKey('handled-${email.id}'),
                onPressed: _busy || _marking ? null : () => _markHandled(email),
                child: const Text('Đã xử lý'),
              ),
            ),
        ],
      ),
    );
    return Card(
      key: ValueKey('email-${email.id}'),
      clipBehavior: Clip.antiAlias,
      semanticContainer: !viewOnly,
      child: viewOnly
          ? InkWell(
              key: ValueKey('raw-${email.id}'),
              onTap: openRaw,
              child: Semantics(
                button: true,
                hint: 'Đọc thư gốc',
                child: content,
              ),
            )
          : content,
    );
  }
}

/// Thư gốc dạng chữ thô, chỉ Chủ. Không dựng HTML, không mở liên kết: ai cũng gửi
/// được thư vào hộp này. Nội dung chỉ giữ trong màn, đóng màn là hết.
class RawEmailScreen extends StatefulWidget {
  const RawEmailScreen({super.key, required this.api, required this.emailId});

  final InboundEmailsApi api;
  final String emailId;

  @override
  State<RawEmailScreen> createState() => _RawEmailScreenState();
}

class _RawEmailScreenState extends State<RawEmailScreen> {
  RawInboundEmail? _raw;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    RawInboundEmail? raw;
    String? error;
    try {
      raw = await widget.api.raw(widget.emailId);
    } on ApiException catch (e) {
      error = e.message;
    }
    if (!mounted) return;
    setState(() {
      _raw = raw;
      _error = error;
    });
  }

  void _retry() {
    // Bỏ lỗi trước: nút "Thử lại" biến mất nên không gọi chồng được.
    setState(() => _error = null);
    _load();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Thư gốc')),
    body: switch ((_raw, _error)) {
      (final raw?, _) => ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            'Có thông tin riêng của khách. Mỗi lần mở đều ghi nhật ký. '
            'Thư gốc tự xoá lúc ${formatMoment(raw.expiresAt, hotelNow())}.',
          ),
          if (raw.truncated)
            const Text(
              'Thư dài, chỉ lưu được phần đầu.',
              key: ValueKey('rawTruncated'),
            ),
          const SizedBox(height: 12),
          SelectableText(raw.content, key: const ValueKey('rawContent')),
        ],
      ),
      (_, final error?) => Center(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: 12,
            children: [
              Text(
                error,
                key: const ValueKey('rawError'),
                textAlign: TextAlign.center,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
              FilledButton.tonal(
                key: const ValueKey('rawRetry'),
                onPressed: _retry,
                child: const Text('Thử lại'),
              ),
            ],
          ),
        ),
      ),
      _ => const Center(child: CircularProgressIndicator()),
    },
  );
}
