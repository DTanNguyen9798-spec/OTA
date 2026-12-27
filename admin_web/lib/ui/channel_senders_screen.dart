import 'package:material_ui/material_ui.dart';

import '../data/admin_api.dart';
import '../data/api_client.dart';

import 'common.dart';

const _unknownOutcome =
    'Không rõ thay đổi vừa gửi đã lưu chưa. Đã tải lại danh sách: '
    'xem lại rồi mới làm lại.';

const _unknownOutcomeNotReloaded =
    'Không rõ thay đổi vừa gửi đã lưu chưa và chưa tải lại được danh sách. '
    'Bấm Tải lại, xem lại rồi mới làm lại.';

/// Địa chỉ email mà kênh dùng để gửi booking. Thêm, đổi tên miền DKIM, bật/tắt;
/// không xoá. Máy chủ chưa dùng danh sách này để lọc thư.
class ChannelSendersScreen extends StatefulWidget {
  const ChannelSendersScreen({super.key, required this.api});

  final AdminApi api;

  @override
  State<ChannelSendersScreen> createState() => _ChannelSendersScreenState();
}

class _ChannelSendersScreenState extends State<ChannelSendersScreen> {
  List<ChannelSender>? _senders;
  List<Channel> _channels = const [];
  bool _loading = false;

  /// Đang bật/tắt một dòng: khoá các nút để không gửi hai lần.
  bool _busy = false;
  String? _error;
  String _query = '';
  bool _loadFailed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
      _loadFailed = false;
    });
    try {
      final senders = await widget.api.channelSenders();
      final channels = await widget.api.channels();
      if (mounted) {
        setState(() {
          _senders = senders;
          _channels = channels;
        });
      }
    } on ApiException catch (error) {
      if (mounted) {
        setState(() {
          _error = error.message;
          _loadFailed = true;
        });
      }
    } catch (error, stack) {
      FlutterError.reportError(
        FlutterErrorDetails(exception: error, stack: stack),
      );
      if (mounted) {
        setState(() {
          _error = 'Có lỗi không mong đợi.\nHãy tải lại danh sách.';
          _loadFailed = true;
        });
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// Tải lại sau khi ghi, rồi báo [error] hoặc việc chưa rõ kết quả.
  Future<void> _reload({bool unknown = false, String? error}) async {
    await _load();
    if (!mounted || (!unknown && error == null)) return;
    setState(() {
      final loadError = _error;
      final message = !unknown
          ? error!
          : loadError == null
          ? _unknownOutcome
          : _unknownOutcomeNotReloaded;
      _error = loadError == null ? message : '$message\n$loadError';
    });
  }

  /// [current] `null` là khai dòng mới, có giá trị là đổi tên miền DKIM.
  Future<void> _edit([ChannelSender? current]) async {
    final result = await showAppDialog<_DialogResult>(
      context: context,
      barrierDismissible: false,
      builder: (context) => _SenderDialog(
        api: widget.api,
        // Kênh app Khách và tại quầy không gửi email.
        channels: [
          for (final channel in _channels)
            if (!channel.system) channel,
        ],
        current: current,
      ),
    );
    if (result == null || !mounted) return;
    await _reload(unknown: result == _DialogResult.unknown);
  }

  Future<void> _setActive(ChannelSender sender, bool active) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      // Dòng của kênh hệ thống tắt rồi là không bật lại được.
      final permanent =
          !active &&
          _channels.any((c) => c.system && c.code == sender.channelCode);
      if (permanent) {
        final ok = await confirmAction(
          context,
          title: 'Tắt địa chỉ này?',
          message:
              '${sender.address} thuộc kênh không nhận đơn qua email nên tắt '
              'rồi không bật lại được.',
          action: 'Tắt',
          actionKey: const ValueKey('confirmDisableSender'),
        );
        if (!ok || !mounted) return;
      }
      var unknown = false;
      String? failure;
      try {
        await widget.api.updateChannelSender(sender.id, isActive: active);
      } on ApiException catch (error) {
        unknown = error.outcomeUnknown;
        failure = error.message;
      } catch (error, stack) {
        FlutterError.reportError(
          FlutterErrorDetails(exception: error, stack: stack),
        );
        unknown = true;
      }
      if (mounted) await _reload(unknown: unknown, error: failure);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final senders = _senders;
    final locked = _loading || _busy;
    // Dòng cũ của kênh app Khách và tại quầy: máy chủ chỉ cho tắt.
    final systemCodes = {
      for (final channel in _channels)
        if (channel.system) channel.code,
    };
    final shown = filterRows(
      senders ?? const <ChannelSender>[],
      _query,
      (s) => [s.address, s.channelName, s.channelCode, s.dkimDomain],
    );
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        key: const ValueKey('addSender'),
        onPressed: senders == null || locked ? null : () => _edit(),
        icon: const Icon(Icons.add),
        label: const Text('Thêm địa chỉ'),
      ),
      body: ListView(
        padding: pagePadding(context, fab: true),
        children: [
          PageHeader(
            'Người gửi của kênh',
            action: IconButton(
              tooltip: 'Tải lại',
              onPressed: locked ? null : _load,
              icon: const Icon(Icons.refresh),
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'Địa chỉ email mà kênh dùng để gửi booking, chung cho mọi khách '
            'sạn. Hiện mới lưu danh sách, chưa dùng để lọc thư: mọi thư vẫn '
            'vào "cần xem tay".',
          ),
          if (_loading && senders != null) const Reloading(),
          if (_error != null)
            ErrorNotice(
              _error!,
              textKey: const ValueKey('sendersError'),
              onRetry: _loadFailed && !locked ? _load : null,
            ),
          const SizedBox(height: 8),
          if (senders != null && senders.isNotEmpty)
            SearchField(
              query: _query,
              label: 'Tìm địa chỉ, kênh, tên miền',
              onChanged: (value) => setState(() => _query = value),
            ),
          if (senders == null && _loading)
            const Loading()
          else if (senders != null && senders.isEmpty)
            const EmptyState('Chưa khai địa chỉ nào.')
          else if (senders != null && shown.isEmpty)
            NoMatch(_query)
          else if (senders != null)
            Card(
              child: Column(
                children: [
                  for (final sender in shown)
                    ListTile(
                      key: ValueKey('sender-${sender.id}'),
                      title: Text(sender.address),
                      subtitle: Text(
                        [
                          sender.channelName,
                          'DKIM ${sender.dkimDomain}',
                          if (!sender.isActive) 'đang tắt',
                          if (systemCodes.contains(sender.channelCode))
                            'kênh không nhận đơn qua email, chỉ tắt được',
                        ].join(' · '),
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Tooltip(
                            message: sender.isActive
                                ? 'Tắt địa chỉ'
                                : systemCodes.contains(sender.channelCode)
                                ? 'Kênh không nhận đơn qua email, không bật được'
                                : 'Bật địa chỉ',
                            child: Switch(
                              key: ValueKey('senderActive-${sender.id}'),
                              value: sender.isActive,
                              onChanged:
                                  locked ||
                                      (!sender.isActive &&
                                          systemCodes.contains(
                                            sender.channelCode,
                                          ))
                                  ? null
                                  : (value) => _setActive(sender, value),
                            ),
                          ),
                          IconButton(
                            key: ValueKey('editSender-${sender.id}'),
                            tooltip: 'Đổi tên miền DKIM',
                            onPressed:
                                locked ||
                                    systemCodes.contains(sender.channelCode)
                                ? null
                                : () => _edit(sender),
                            icon: const Icon(Icons.edit_outlined),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

enum _DialogResult {
  /// Máy chủ đã ghi.
  saved,

  /// Mất mạng hoặc phản hồi lạ: không biết đã ghi chưa, phải tải lại.
  unknown,
}

class _SenderDialog extends StatefulWidget {
  const _SenderDialog({
    required this.api,
    required this.channels,
    required this.current,
  });

  final AdminApi api;
  final List<Channel> channels;
  final ChannelSender? current;

  @override
  State<_SenderDialog> createState() => _SenderDialogState();
}

class _SenderDialogState extends State<_SenderDialog> {
  final _address = TextEditingController();
  late final _domain = TextEditingController(text: widget.current?.dkimDomain);
  String? _channel;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _address.dispose();
    _domain.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy) return;
    final current = widget.current;
    final channel = _channel;
    // Máy chủ cũng cắt khoảng trắng, đưa về chữ thường và kiểm định dạng đầy đủ.
    final address = _address.text.trim().toLowerCase();
    final domain = _domain.text.trim().toLowerCase();
    final error = current == null && channel == null
        ? 'Chọn kênh.'
        : current == null && !address.contains('@')
        ? 'Nhập địa chỉ email người gửi.'
        : domain.isEmpty
        ? 'Nhập tên miền DKIM.'
        : null;
    setState(() => _error = error);
    if (error != null) return;

    setState(() => _busy = true);
    try {
      if (current == null) {
        await widget.api.createChannelSender(
          channelCode: channel!,
          address: address,
          dkimDomain: domain,
        );
      } else if (domain != current.dkimDomain) {
        // Không đổi gì thì không gửi: người khác có thể vừa sửa, gửi lại là đè mất.
        await widget.api.updateChannelSender(current.id, dkimDomain: domain);
      }
      if (mounted) Navigator.pop(context, _DialogResult.saved);
    } on ApiException catch (error) {
      if (!mounted) return;
      if (error.outcomeUnknown) {
        return Navigator.pop(context, _DialogResult.unknown);
      }
      setState(() {
        _busy = false;
        _error = error.message;
      });
    } catch (error, stack) {
      FlutterError.reportError(
        FlutterErrorDetails(exception: error, stack: stack),
      );
      if (mounted) Navigator.pop(context, _DialogResult.unknown);
    }
  }

  @override
  Widget build(BuildContext context) {
    final current = widget.current;
    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        title: Text(current == null ? 'Thêm địa chỉ' : 'Đổi tên miền DKIM'),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (current != null)
                  Text('${current.address} (${current.channelName})')
                else ...[
                  DropdownButtonFormField<String>(
                    isExpanded: true,
                    key: const ValueKey('senderChannel'),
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
                    key: const ValueKey('senderAddress'),
                    controller: _address,
                    enabled: !_busy,
                    maxLength: senderAddressMax,
                    keyboardType: TextInputType.emailAddress,
                    decoration: const InputDecoration(
                      labelText: 'Email người gửi',
                      helperText:
                          'Không đổi được sau khi khai. Khai sai thì tắt và '
                          'khai dòng mới.',
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                TextField(
                  key: const ValueKey('senderDomain'),
                  controller: _domain,
                  enabled: !_busy,
                  maxLength: dkimDomainMax,
                  decoration: const InputDecoration(
                    labelText: 'Tên miền DKIM',
                    helperText:
                        'Trong Gmail: mở thư của kênh, "Hiển thị thư gốc", '
                        'dòng DKIM.',
                  ),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    _error!,
                    key: const ValueKey('senderError'),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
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
            key: const ValueKey('saveSender'),
            onPressed: _busy ? null : _save,
            child: const Text('Lưu'),
          ),
        ],
      ),
    );
  }
}
