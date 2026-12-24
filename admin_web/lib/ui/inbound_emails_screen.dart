import 'package:material_ui/material_ui.dart';

import '../data/admin_api.dart';
import '../data/api_client.dart';

import 'common.dart';

/// Thư của kênh mà máy chủ không nhận ra khách sạn: xem và đánh dấu đã xử lý.
/// Chỉ hiện đúng những gì API trả.
class InboundEmailsScreen extends StatefulWidget {
  const InboundEmailsScreen({super.key, required this.api});

  final AdminApi api;

  @override
  State<InboundEmailsScreen> createState() => _InboundEmailsScreenState();
}

class _InboundEmailsScreenState extends State<InboundEmailsScreen> {
  List<InboundEmail>? _emails;
  InboundEmailStatus _status = InboundEmailStatus.needsManual;
  MailboxStatus? _mailbox;
  bool _mailboxFailed = false;
  bool _loading = false;
  String? _error;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// Các nút khoá lúc đang tải nên không có hai lần tải chồng nhau.
  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    await Future.wait([_loadEmails(), _loadMailbox()]);
    if (mounted) setState(() => _loading = false);
  }

  /// Lỗi ở đây không che danh sách thư.
  Future<void> _loadMailbox() async {
    MailboxStatus? status;
    try {
      status = await widget.api.mailboxStatus();
    } catch (_) {
      // Báo bằng một dòng ở dưới.
    }
    final checked = status; // né lỗi dart2js, xem admin_web/README.md
    if (!mounted) return;
    // Kiểm tra lỗi thì giữ kết quả lần trước, không làm mất cảnh báo đang hiện.
    setState(() {
      if (checked != null) _mailbox = checked;
      _mailboxFailed = checked == null;
    });
  }

  Future<void> _loadEmails() async {
    try {
      final emails = await widget.api.inboundEmails(_status);
      if (mounted) setState(() => _emails = emails);
    } on ApiException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      // Không chuyển lỗi gốc ra log: phản hồi có địa chỉ người gửi.
      if (mounted) {
        setState(
          () => _error = 'Có lỗi không mong đợi.\nHãy tải lại danh sách.',
        );
      }
    }
  }

  Future<void> _filter(InboundEmailStatus status) async {
    // Bỏ danh sách cũ: tải lỗi thì không hiện nhầm thư của bộ lọc trước.
    _status = status;
    _emails = null;
    await _load();
  }

  Future<void> _handle(InboundEmail email) async {
    final handled = await showAppDialog<bool>(
      context: context,
      builder: (context) => HandleInboundDialog(api: widget.api, email: email),
    );
    // null: không rõ kết quả (bấm Huỷ sau lỗi, bấm ra ngoài, Esc): chỉ tải lại.
    if (handled == false || !mounted) return;
    // Máy chủ đã nhận: bỏ thư ngay, tải lại lỗi cũng không còn nút đánh dấu.
    if (handled == true) {
      setState(
        () => _emails = _emails?.where((e) => e.id != email.id).toList(),
      );
    }
    await _load();
  }

  static String _reason(String reason) => switch (reason) {
    'not_parsed' => 'Chưa đọc được nội dung thư',
    'no_hotel_code' => 'Thư không có mã khách sạn',
    'unknown_hotel_code' => 'Mã khách sạn không tồn tại',
    'ambiguous_hotel_code' => 'Có nhiều mã khách sạn',
    // Dòng giữ chỗ: mã thư không tìm được trong Gmail, giờ là lúc máy chủ bỏ qua.
    'unreadable' =>
      'Không đọc được thư. Mở hộp thư, tìm thư về trước giờ dưới đây',
    _ => reason,
  };

  /// Dòng giữ chỗ: `receivedAt` là giờ máy chủ bỏ qua thư, `messageId` là mã băm
  /// không tìm được trong Gmail nên không hiện.
  static bool _unreadable(InboundEmail email) => email.reason == 'unreadable';

  /// Giờ của máy đang mở web.
  static String _time(DateTime value) {
    final t = value.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(t.day)}/${two(t.month)}/${t.year} '
        '${two(t.hour)}:${two(t.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final emails = _emails;
    final showHandled = _status == InboundEmailStatus.handled;
    final shown = filterRows(
      emails ?? const <InboundEmail>[],
      _query,
      (e) => [
        _reason(e.reason),
        e.sender,
        if (!_unreadable(e)) e.messageId,
        _time(e.receivedAt),
      ],
    );
    return ListView(
      padding: pagePadding(context),
      children: [
        PageHeader(
          'Thư đến',
          action: IconButton(
            key: const ValueKey('reloadInbound'),
            tooltip: 'Tải lại',
            icon: const Icon(Icons.refresh),
            onPressed: _loading ? null : _load,
          ),
        ),
        const SizedBox(height: 8),
        const Text(
          'Thư của kênh cần xem tay mà máy chủ không nhận ra khách sạn. '
          'Tìm thư gốc trong hộp thư Gmail bằng rfc822msgid:<mã thư>.',
        ),
        if (_mailbox?.misconfigured ?? false) ...[
          const SizedBox(height: 16),
          Card(
            key: const ValueKey('mailboxMisconfigured'),
            color: theme.colorScheme.errorContainer,
            child: ListTile(
              textColor: theme.colorScheme.onErrorContainer,
              iconColor: theme.colorScheme.onErrorContainer,
              leading: const Icon(Icons.warning_amber),
              title: const Text('Cấu hình hộp thư kênh bị thiếu hoặc sai'),
              subtitle: const Text(
                'Máy chủ đang không đọc thư của kênh: hãy mở thẳng hộp thư để '
                'xem, và báo người vận hành kiểm tra cấu hình và log máy chủ.',
              ),
            ),
          ),
        ],
        if (_mailbox case MailboxStatus(stuck: true, :final lastReadAt)) ...[
          const SizedBox(height: 16),
          Card(
            key: const ValueKey('mailboxStuck'),
            color: theme.colorScheme.errorContainer,
            child: ListTile(
              textColor: theme.colorScheme.onErrorContainer,
              iconColor: theme.colorScheme.onErrorContainer,
              leading: const Icon(Icons.warning_amber),
              title: const Text('Máy chủ không đọc được hộp thư kênh'),
              subtitle: Text(
                '${lastReadAt == null ? 'Chưa đọc được lần nào.' : 'Lần đọc được gần nhất: ${_time(lastReadAt)}.'} '
                'Thư mới của kênh chưa vào hệ thống: hãy mở thẳng hộp thư để '
                'xem, và báo người vận hành kiểm tra log máy chủ.',
              ),
            ),
          ),
        ],
        if (_mailboxFailed && _error == null) ...[
          const SizedBox(height: 16),
          const Text('Không kiểm tra được tình trạng đọc hộp thư.'),
        ],
        const SizedBox(height: 16),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SegmentedButton<InboundEmailStatus>(
            key: const ValueKey('inboundFilter'),
            segments: const [
              ButtonSegment(
                value: InboundEmailStatus.needsManual,
                label: Text('Cần xem'),
              ),
              ButtonSegment(
                value: InboundEmailStatus.handled,
                label: Text('Thư đã xử lý'),
              ),
            ],
            selected: {_status},
            onSelectionChanged: _loading
                ? null
                : (selection) => _filter(selection.single),
          ),
        ),
        const SizedBox(height: 16),
        if (_loading && emails != null) const Reloading(),
        if (_loading && emails == null) const Loading(),
        if (_error != null)
          ErrorNotice(
            _error!,
            textKey: const ValueKey('inboundError'),
            onRetry: _loading ? null : _load,
          ),
        if (emails != null && emails.isNotEmpty)
          SearchField(
            query: _query,
            label: 'Tìm người gửi, mã thư, lý do',
            onChanged: (value) => setState(() => _query = value),
          ),
        if (_error == null && emails != null && emails.isEmpty)
          EmptyState(
            showHandled
                ? 'Chưa có thư nào đã xử lý.'
                : 'Không có thư nào cần xem.',
          ),
        if (emails != null && emails.length >= inboundEmailLimit) ...[
          Text(
            'Chỉ hiện $inboundEmailLimit thư '
            '${showHandled ? 'xử lý gần nhất' : 'mới nhất'}, '
            'có thể còn thư khác.',
          ),
          const Text('Ô tìm chỉ tìm trong các thư đang hiện.'),
        ],
        if (emails != null && emails.isNotEmpty && shown.isEmpty)
          NoMatch(_query),
        for (final email in shown)
          Card(
            key: ValueKey('inbound-${email.id}'),
            child: ListTile(
              title: Text(_reason(email.reason)),
              subtitle: SelectableText(
                '${_unreadable(email) ? 'Bỏ qua lúc' : 'Nhận lúc'} '
                '${_time(email.receivedAt)}\n'
                'Người gửi: ${email.sender ?? 'không rõ'}'
                '${_unreadable(email) ? '' : '\nMã thư: ${email.messageId}'}'
                '${email.handledAt == null ? '' : '\nXử lý lúc ${_time(email.handledAt!)}'}',
              ),
              trailing: showHandled
                  ? null
                  : TextButton(
                      key: ValueKey('handle-${email.id}'),
                      onPressed: _loading ? null : () => _handle(email),
                      child: const Text('Đã xử lý'),
                    ),
            ),
          ),
      ],
    );
  }
}

/// Hỏi lại trước khi đánh dấu: máy chủ không có đường hoàn tác.
class HandleInboundDialog extends StatefulWidget {
  const HandleInboundDialog({
    super.key,
    required this.api,
    required this.email,
  });

  final AdminApi api;
  final InboundEmail email;

  @override
  State<HandleInboundDialog> createState() => _HandleInboundDialogState();
}

class _HandleInboundDialogState extends State<HandleInboundDialog> {
  bool _busy = false;
  String? _error;

  /// Đã có lần gửi không rõ kết quả: đóng hộp thoại là tải lại danh sách.
  bool _unknown = false;

  Future<void> _handle() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.api.handleInboundEmail(widget.email.id);
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _unknown = _unknown || error.outcomeUnknown;
        _error = error.outcomeUnknown
            ? '${error.message}\nĐóng hộp thoại để xem đã đánh dấu chưa.'
            : error.message;
      });
    } catch (_) {
      // Không chuyển lỗi gốc ra log: phản hồi có địa chỉ người gửi.
      if (!mounted) return;
      setState(() {
        _busy = false;
        _unknown = true;
        _error =
            'Có lỗi không mong đợi.\nĐóng hộp thoại để xem đã đánh dấu chưa.';
      });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    // Đang gửi thì không đóng được, kể cả bấm ra ngoài: phải thấy kết quả.
    canPop: !_busy,
    child: AlertDialog(
      scrollable: true,
      title: const Text('Đánh dấu đã xử lý'),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${_InboundEmailsScreenState._unreadable(widget.email) ? 'Thư không đọc được' : 'Thư ${widget.email.messageId}'} '
              'đã được xử lý xong? Thư sẽ rời '
              'danh sách cần xem và không hoàn tác được.',
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                key: const ValueKey('handleInboundError'),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy
              ? null
              : () => Navigator.pop(context, _unknown ? null : false),
          child: const Text('Huỷ'),
        ),
        FilledButton(
          key: const ValueKey('confirmHandleInbound'),
          onPressed: _busy ? null : _handle,
          child: const Text('Đã xử lý'),
        ),
      ],
    ),
  );
}
