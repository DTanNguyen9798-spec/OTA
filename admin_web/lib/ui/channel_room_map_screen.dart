import 'package:material_ui/material_ui.dart';

import '../data/admin_api.dart';
import '../data/api_client.dart';

const _unknownOutcome =
    'Không rõ thay đổi vừa gửi đã lưu chưa. Đã tải lại danh sách: '
    'xem lại rồi mới làm lại.';

const _unknownOutcomeNotReloaded =
    'Không rõ thay đổi vừa gửi đã lưu chưa và chưa tải lại được danh sách. '
    'Bấm Tải lại, xem lại rồi mới làm lại.';

/// Ánh xạ tên hạng phòng trong email của kênh sang hạng phòng của một khách sạn.
class ChannelRoomMapScreen extends StatefulWidget {
  const ChannelRoomMapScreen({super.key, required this.api});

  final AdminApi api;

  @override
  State<ChannelRoomMapScreen> createState() => _ChannelRoomMapScreenState();
}

class _ChannelRoomMapScreenState extends State<ChannelRoomMapScreen> {
  final _hotelCode = TextEditingController();
  HotelChannelRoomMap? _data;
  List<Channel> _channels = const [];
  bool _loading = false;

  /// Đang hỏi xoá hoặc đang xoá: khoá các nút để không gửi hai lần.
  bool _busy = false;
  String? _error;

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
        () => _error =
            'Mã khách sạn gồm 2-16 chữ cái hoặc số, bắt đầu bằng chữ.',
      );
    }
    final request = ++_request;
    setState(() {
      _loading = true;
      _error = null;
      // Không để dòng của khách sạn khác nằm lại trên màn.
      if (_data?.hotelCode != code) _data = null;
    });
    try {
      final data = await widget.api.channelRoomMap(code);
      final channels = await widget.api.channels();
      if (mounted && request == _request) {
        setState(() {
          _data = data;
          _channels = channels;
        });
      }
    } on ApiException catch (error) {
      if (mounted && request == _request) {
        setState(() => _error = error.message);
      }
    } catch (error, stack) {
      FlutterError.reportError(
        FlutterErrorDetails(exception: error, stack: stack),
      );
      if (mounted && request == _request) {
        setState(
          () => _error = 'Có lỗi không mong đợi.\nHãy tải lại danh sách.',
        );
      }
    } finally {
      if (mounted && request == _request) setState(() => _loading = false);
    }
  }

  /// Tải lại sau khi ghi, rồi báo [error] hoặc việc chưa rõ kết quả.
  Future<void> _reload(
    String hotelCode, {
    bool unknown = false,
    String? error,
  }) async {
    await _load(hotelCode);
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

  /// [current] `null` là khai dòng mới, có giá trị là đổi hạng phòng của dòng đó.
  Future<void> _edit([ChannelRoomMap? current]) async {
    final data = _data;
    if (data == null) return;
    final result = await showDialog<_DialogResult>(
      context: context,
      barrierDismissible: false,
      builder: (context) => _MapDialog(
        api: widget.api,
        hotel: data,
        // Kênh app Khách và tại quầy không gửi email.
        channels: [
          for (final channel in _channels)
            if (!channel.system) channel,
        ],
        current: current,
      ),
    );
    if (result == null || !mounted) return;
    await _reload(data.hotelCode, unknown: result == _DialogResult.unknown);
  }

  Future<void> _delete(ChannelRoomMap map) async {
    final data = _data;
    if (data == null || _busy) return;
    setState(() => _busy = true);
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Xoá ánh xạ này?'),
          content: Text(
            '"${map.externalName}" (${map.channelName}) → '
            '${map.roomTypeName}.\n'
            'Thư đọc sau này mang tên đó sẽ vào "cần xem tay". '
            'Đơn đã tạo giữ nguyên hạng phòng.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Huỷ'),
            ),
            FilledButton(
              key: const ValueKey('confirmDeleteMap'),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Xoá'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      var unknown = false;
      String? failure;
      try {
        await widget.api.deleteChannelRoomMap(data.hotelCode, map.id);
      } on ApiException catch (error) {
        unknown = error.outcomeUnknown;
        failure = error.message;
      } catch (error, stack) {
        FlutterError.reportError(
          FlutterErrorDetails(exception: error, stack: stack),
        );
        unknown = true;
      }
      if (!mounted) return;
      await _reload(data.hotelCode, unknown: unknown, error: failure);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    final theme = Theme.of(context);
    final locked = _loading || _busy;
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        key: const ValueKey('addMap'),
        onPressed: data == null || data.roomTypes.isEmpty || locked
            ? null
            : () => _edit(),
        icon: const Icon(Icons.add),
        label: const Text('Thêm ánh xạ'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(24, 24, 24, 96),
        children: [
          Text('Hạng phòng kênh', style: theme.textTheme.headlineSmall),
          const SizedBox(height: 8),
          const Text(
            'Tên hạng phòng trong email của kênh ứng với hạng phòng nào của '
            'khách sạn. Không phân biệt hoa thường.',
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              SizedBox(
                width: 240,
                child: TextField(
                  key: const ValueKey('mapHotelCode'),
                  controller: _hotelCode,
                  maxLength: 16,
                  decoration: const InputDecoration(labelText: 'Mã khách sạn'),
                  onSubmitted: locked ? null : (_) => _load(),
                ),
              ),
              const SizedBox(width: 12),
              FilledButton(
                key: const ValueKey('loadMap'),
                onPressed: locked ? null : () => _load(),
                child: const Text('Xem'),
              ),
            ],
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                _error!,
                key: const ValueKey('mapScreenError'),
                style: TextStyle(color: theme.colorScheme.error),
              ),
            ),
          if (data == null && _loading)
            const Center(child: CircularProgressIndicator())
          else if (data != null) ...[
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${data.hotelName} (${data.hotelCode})',
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                IconButton(
                  tooltip: 'Tải lại',
                  onPressed: locked ? null : () => _load(data.hotelCode),
                  icon: const Icon(Icons.refresh),
                ),
              ],
            ),
            if (data.roomTypes.isEmpty)
              const Text('Khách sạn này chưa có hạng phòng nào để ánh xạ.')
            else if (data.maps.isEmpty)
              const Text('Chưa khai tên hạng phòng nào.')
            else
              Card(
                child: Column(
                  children: [
                    for (final map in data.maps)
                      ListTile(
                        key: ValueKey('map-${map.id}'),
                        title: Text(
                          '${map.externalName} → '
                          '${map.roomTypeName} (${map.roomTypeCode})',
                        ),
                        subtitle: Text(map.channelName),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              key: ValueKey('editMap-${map.id}'),
                              tooltip: 'Đổi hạng phòng',
                              onPressed: locked ? null : () => _edit(map),
                              icon: const Icon(Icons.edit_outlined),
                            ),
                            IconButton(
                              key: ValueKey('deleteMap-${map.id}'),
                              tooltip: 'Xoá',
                              onPressed: locked ? null : () => _delete(map),
                              icon: const Icon(Icons.delete_outline),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
          ],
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

class _MapDialog extends StatefulWidget {
  const _MapDialog({
    required this.api,
    required this.hotel,
    required this.channels,
    required this.current,
  });

  final AdminApi api;
  final HotelChannelRoomMap hotel;
  final List<Channel> channels;
  final ChannelRoomMap? current;

  @override
  State<_MapDialog> createState() => _MapDialogState();
}

class _MapDialogState extends State<_MapDialog> {
  final _name = TextEditingController();
  String? _channel;
  late String? _roomType = widget.current?.roomTypeCode;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy) return;
    final current = widget.current;
    final channel = _channel;
    final roomType = _roomType;
    final name = _name.text.trim();
    final error = current == null && channel == null
        ? 'Chọn kênh.'
        : current == null && name.isEmpty
        ? 'Nhập tên hạng phòng đúng như trong email của kênh.'
        : roomType == null
        ? 'Chọn hạng phòng của khách sạn.'
        : null;
    setState(() => _error = error);
    if (error != null || roomType == null) return;

    setState(() => _busy = true);
    try {
      if (current == null) {
        await widget.api.createChannelRoomMap(
          widget.hotel.hotelCode,
          channelCode: channel!,
          externalName: name,
          roomTypeCode: roomType,
        );
      } else {
        await widget.api.updateChannelRoomMap(
          widget.hotel.hotelCode,
          current.id,
          roomTypeCode: roomType,
        );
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
        title: Text(current == null ? 'Thêm ánh xạ' : 'Đổi hạng phòng'),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (current != null)
                  Text('${current.externalName} (${current.channelName})')
                else ...[
                  DropdownButtonFormField<String>(
                    key: const ValueKey('mapChannel'),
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
                  TextField(
                    key: const ValueKey('mapExternalName'),
                    controller: _name,
                    enabled: !_busy,
                    maxLength: externalRoomNameMax,
                    decoration: const InputDecoration(
                      labelText: 'Tên hạng phòng trong email của kênh',
                    ),
                  ),
                ],
                DropdownButtonFormField<String>(
                  key: const ValueKey('mapRoomType'),
                  initialValue: _roomType,
                  decoration: const InputDecoration(
                    labelText: 'Hạng phòng của khách sạn',
                  ),
                  items: [
                    for (final type in widget.hotel.roomTypes)
                      DropdownMenuItem(
                        value: type.code,
                        child: Text('${type.name} (${type.code})'),
                      ),
                  ],
                  onChanged: _busy
                      ? null
                      : (value) => setState(() => _roomType = value),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    _error!,
                    key: const ValueKey('mapError'),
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
            key: const ValueKey('saveMap'),
            onPressed: _busy ? null : _save,
            child: const Text('Lưu'),
          ),
        ],
      ),
    );
  }
}
