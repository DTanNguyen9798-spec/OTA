import 'package:material_ui/material_ui.dart';

import '../data/admin_api.dart';
import '../data/api_client.dart';

import 'common.dart';

/// Kênh bán (G2J, EZ, Zalo...). Thêm, đổi tên, bật/tắt; không xoá, không đổi
/// mã. Tắt kênh chỉ chặn booking mới, booking đã có vẫn chạy.
class ChannelsScreen extends StatefulWidget {
  const ChannelsScreen({super.key, required this.api});

  final AdminApi api;

  @override
  State<ChannelsScreen> createState() => _ChannelsScreenState();
}

class _ChannelsScreenState extends State<ChannelsScreen> {
  List<Channel>? _channels;
  bool _loading = false;

  /// Lần tải sau cùng: danh sách cũ về muộn không đè danh sách mới.
  int _loadSequence = 0;

  /// Số thứ tự lượt bật/tắt đang chờ máy chủ; lượt cũ xong muộn không mở khoá
  /// lượt mới.
  int? _toggling;
  int _toggleSequence = 0;
  String? _error;
  String _query = '';

  /// Lỗi đang hiện là lỗi tải (không phải lỗi ghi) thì mới có "Thử lại".
  bool _loadFailed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final sequence = ++_loadSequence;
    bool current() => mounted && sequence == _loadSequence;
    setState(() {
      _loading = true;
      _error = null;
      _loadFailed = false;
    });
    try {
      final channels = await widget.api.channels();
      if (current()) setState(() => _channels = channels);
    } on ApiException catch (error) {
      if (current()) {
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
      if (current()) {
        setState(() {
          _error = 'Có lỗi không mong đợi.\nHãy tải lại danh sách.';
          _loadFailed = true;
        });
      }
    } finally {
      if (current()) setState(() => _loading = false);
    }
  }

  Future<void> _edit([Channel? channel]) async {
    final saved = await showAppDialog<bool>(
      context: context,
      builder: (context) => ChannelDialog(api: widget.api, channel: channel),
    );
    // null: bấm ra ngoài hoặc Esc, có thể sau một lần gửi không rõ kết quả.
    if (saved != false && mounted) await _load();
  }

  Future<void> _setActive(Channel channel, bool active) async {
    if (!active) {
      final ok = await showAppDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: Text('Tắt kênh ${channel.name}?'),
          content: const Text(
            'Lễ tân sẽ không tạo được booking mới cho kênh này. '
            'Booking đã có vẫn xác nhận, nhận phòng, huỷ và đối soát bình thường. '
            'Bật lại lúc nào cũng được.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Không'),
            ),
            FilledButton(
              key: const ValueKey('confirmDisable'),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Tắt kênh'),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    final sequence = ++_toggleSequence;
    setState(() {
      _toggling = sequence;
      _error = null;
      _loadFailed = false;
    });
    try {
      final saved = await widget.api.updateChannel(
        channel.code,
        isActive: active,
      );
      // Hiện ngay trạng thái máy chủ: tải lại có thể lỗi.
      if (mounted) {
        setState(() {
          _toggling = null;
          _channels = [
            for (final c in _channels!) c.code == saved.code ? saved : c,
          ];
        });
      }
      if (mounted) await _load();
    } on ApiException catch (error) {
      if (mounted) {
        setState(
          () => _error = error.outcomeUnknown
              ? '${error.message}\nTải lại danh sách để xem đã lưu chưa.'
              : error.message,
        );
      }
    } catch (error, stack) {
      FlutterError.reportError(
        FlutterErrorDetails(exception: error, stack: stack),
      );
      if (mounted) {
        setState(
          () => _error =
              'Có lỗi không mong đợi.\nTải lại danh sách để xem đã lưu chưa.',
        );
      }
    } finally {
      if (mounted && _toggling == sequence) setState(() => _toggling = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final channels = _channels;
    final shown = filterRows(
      channels ?? const <Channel>[],
      _query,
      (c) => [c.name, _describe(c)],
    );
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        key: const ValueKey('addChannel'),
        onPressed: _loading ? null : () => _edit(),
        icon: const Icon(Icons.add),
        label: const Text('Thêm kênh'),
      ),
      body: ListView(
        padding: pagePadding(context, fab: true),
        children: [
          PageHeader(
            'Kênh bán',
            action: IconButton(
              tooltip: 'Tải lại',
              onPressed: _loading ? null : _load,
              icon: const Icon(Icons.refresh),
            ),
          ),
          if (_loading && channels != null) const Reloading(),
          if (_error != null)
            ErrorNotice(
              _error!,
              textKey: const ValueKey('channelsError'),
              onRetry: _loadFailed ? _load : null,
            ),
          if (channels != null && channels.isNotEmpty)
            SearchField(
              query: _query,
              label: 'Tìm kênh (tên, mã)',
              onChanged: (value) => setState(() => _query = value),
            ),
          if (channels == null && _loading)
            const Loading()
          else if (channels != null && channels.isEmpty)
            const EmptyState('Chưa có kênh nào.')
          else if (channels != null && shown.isEmpty)
            NoMatch(_query)
          else if (channels != null)
            Card(
              child: Column(
                children: [
                  for (final channel in shown)
                    ListTile(
                      key: ValueKey('channel-${channel.code}'),
                      title: Text(channel.name),
                      subtitle: Text(_describe(channel)),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Tooltip(
                            message: channel.system
                                ? 'Kênh hệ thống luôn bật'
                                : (channel.isActive ? 'Tắt kênh' : 'Bật kênh'),
                            child: Switch(
                              key: ValueKey('active-${channel.code}'),
                              value: channel.isActive,
                              onChanged:
                                  channel.system ||
                                      _toggling != null ||
                                      _loading
                                  ? null
                                  : (v) => _setActive(channel, v),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Đổi tên',
                            icon: const Icon(Icons.edit_outlined),
                            onPressed: () => _edit(channel),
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

  static String _describe(Channel channel) => [
    'Mã ${channel.code}',
    if (channel.hasExternalCode) 'có mã đơn của kênh',
    if (channel.isMessaging) 'kênh nhắn tin',
    if (channel.system) 'kênh hệ thống',
    if (!channel.isActive) 'đang tắt',
  ].join(' · ');
}

/// Thêm ([channel] null) hoặc đổi tên kênh. Trả `true` khi máy chủ đã ghi.
class ChannelDialog extends StatefulWidget {
  const ChannelDialog({super.key, required this.api, this.channel});

  final AdminApi api;
  final Channel? channel;

  @override
  State<ChannelDialog> createState() => _ChannelDialogState();
}

class _ChannelDialogState extends State<ChannelDialog> {
  late final _code = TextEditingController(text: widget.channel?.code ?? '');
  late final _name = TextEditingController(text: widget.channel?.name ?? '');
  late bool _hasExternalCode = widget.channel?.hasExternalCode ?? false;
  late bool _isMessaging = widget.channel?.isMessaging ?? false;
  bool _busy = false;
  String? _error;

  /// Đã có lần gửi không rõ kết quả: danh sách đang hiện có thể cũ, nên đóng hộp thoại
  /// là tải lại, và không dựa vào giá trị cũ để coi là "không đổi gì".
  bool _unknown = false;

  bool get _creating => widget.channel == null;

  @override
  void dispose() {
    _code.dispose();
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy) return;
    final code = _code.text.trim();
    final name = _name.text.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (_creating && !channelCodePattern.hasMatch(code)) {
      return setState(
        () => _error = 'Mã kênh gồm 2 đến 32 ký tự a-z, 0-9, dấu gạch dưới, bắt đầu bằng chữ.',
      );
    }
    if (name.isEmpty) return setState(() => _error = 'Nhập tên kênh.');
    final channel = widget.channel;
    if (!_unknown && channel != null && name == channel.name) {
      return Navigator.pop(context, false);
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (channel == null) {
        await widget.api.createChannel(
          code: code,
          name: name,
          hasExternalCode: _hasExternalCode,
          isMessaging: _isMessaging,
        );
      } else {
        await widget.api.updateChannel(channel.code, name: name);
      }
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _unknown = _unknown || error.outcomeUnknown;
        _error = error.outcomeUnknown
            ? '${error.message}\nĐóng hộp thoại để xem đã lưu chưa.'
            : error.message;
      });
    } catch (error, stack) {
      // Vd. phản hồi sai kiểu: vẫn báo lỗi ra, không để hộp thoại kẹt bận.
      FlutterError.reportError(
        FlutterErrorDetails(exception: error, stack: stack),
      );
      if (!mounted) return;
      setState(() {
        _busy = false;
        _unknown = true;
        _error = 'Có lỗi không mong đợi.\nĐóng hộp thoại để xem đã lưu chưa.';
      });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    // Đang gửi thì không đóng được, kể cả bấm ra ngoài: phải thấy kết quả.
    canPop: !_busy,
    child: AlertDialog(
      title: Text(_creating ? 'Thêm kênh' : 'Đổi tên kênh'),
      content: SizedBox(
        width: 380,
        // Hai ô chọn chỉ đặt lúc tạo: màn hình thấp vẫn cuộn được tới nút Lưu.
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                key: const ValueKey('channelCode'),
                controller: _code,
                enabled: _creating && !_busy,
                maxLength: 32,
                decoration: InputDecoration(
                  labelText: 'Mã kênh',
                  helperText: _creating
                      ? 'Ví dụ: traveloka. Không đổi được sau khi tạo.'
                      : 'Mã kênh không đổi được.',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('channelName'),
                controller: _name,
                enabled: !_busy,
                maxLength: 100,
                decoration: const InputDecoration(labelText: 'Tên kênh'),
              ),
              CheckboxListTile(
                key: const ValueKey('channelHasExternalCode'),
                contentPadding: EdgeInsets.zero,
                value: _hasExternalCode,
                onChanged: _creating && !_busy
                    ? (v) => setState(() => _hasExternalCode = v ?? false)
                    : null,
                title: const Text('Kênh cấp mã đơn (như G2J, EZ)'),
                subtitle: Text(
                  _creating
                      ? 'Lễ tân nhập mã đơn của kênh lúc xác nhận. Chỉ chọn lúc tạo.'
                      : 'Chỉ chọn lúc tạo kênh.',
                ),
              ),
              CheckboxListTile(
                key: const ValueKey('channelIsMessaging'),
                contentPadding: EdgeInsets.zero,
                value: _isMessaging,
                onChanged: _creating && !_busy
                    ? (v) => setState(() => _isMessaging = v ?? false)
                    : null,
                title: const Text('Kênh nhắn tin (như Zalo, Facebook)'),
                subtitle: Text(
                  _creating
                      ? 'Khách trả thẳng khách sạn, đối soát như Zalo. Chỉ chọn lúc '
                            'tạo: đổi sau sẽ làm lệch số đối soát cũ.'
                      : 'Chỉ chọn lúc tạo kênh.',
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(
                  _error!,
                  key: const ValueKey('channelError'),
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context, _unknown),
          child: const Text('Huỷ'),
        ),
        FilledButton(
          key: const ValueKey('saveChannel'),
          onPressed: _busy ? null : _save,
          child: const Text('Lưu'),
        ),
      ],
    ),
  );
}
