import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/admin_api.dart';
import '../data/api_client.dart';

import 'common.dart';

/// Khu vực chung (quận, khu) để chủ khách sạn chọn. Thêm, sửa, xoá; chỉ xoá
/// được khu vực chưa gắn khách sạn nào (máy chủ kiểm).
class AreasScreen extends StatefulWidget {
  const AreasScreen({super.key, required this.api});

  final AdminApi api;

  @override
  State<AreasScreen> createState() => _AreasScreenState();
}

class _AreasScreenState extends State<AreasScreen> {
  List<Area>? _areas;
  bool _loading = false;

  /// Lần tải sau cùng: danh sách cũ về muộn không đè danh sách mới.
  int _loadSequence = 0;
  String? _error;
  String _query = '';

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
    });
    try {
      final areas = await widget.api.areas();
      if (current()) setState(() => _areas = areas);
    } on ApiException catch (error) {
      if (current()) setState(() => _error = error.message);
    } catch (error, stack) {
      // Vd. phản hồi sai kiểu: vẫn báo lỗi ra màn hình.
      FlutterError.reportError(
        FlutterErrorDetails(exception: error, stack: stack),
      );
      if (current()) {
        setState(
          () => _error = 'Có lỗi không mong đợi.\nHãy tải lại danh sách.',
        );
      }
    } finally {
      if (current()) setState(() => _loading = false);
    }
  }

  Future<void> _edit([Area? area]) async {
    final saved = await showAppDialog<bool>(
      context: context,
      builder: (context) => AreaDialog(api: widget.api, area: area),
    );
    // null: bấm ra ngoài hoặc Esc, có thể sau một lần gửi không rõ kết quả.
    if (saved != false && mounted) await _load();
  }

  Future<void> _delete(Area area) async {
    final deleted = await showAppDialog<bool>(
      context: context,
      builder: (context) => DeleteAreaDialog(api: widget.api, area: area),
    );
    if (deleted != false && mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final areas = _areas;
    final shown = filterRows(
      areas ?? const <Area>[],
      _query,
      (a) => [a.name, formatCenter(a.center)],
    );
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        key: const ValueKey('addArea'),
        onPressed: _loading ? null : () => _edit(),
        icon: const Icon(Icons.add),
        label: const Text('Thêm khu vực'),
      ),
      body: ListView(
        padding: pagePadding(context, fab: true),
        children: [
          PageHeader(
            'Khu vực',
            action: IconButton(
              tooltip: 'Tải lại',
              onPressed: _loading ? null : _load,
              icon: const Icon(Icons.refresh),
            ),
          ),
          if (_loading && areas != null) const Reloading(),
          if (_error != null)
            ErrorNotice(
              _error!,
              textKey: const ValueKey('areasError'),
              onRetry: _load,
            ),
          if (areas != null && areas.isNotEmpty)
            SearchField(
              query: _query,
              label: 'Tìm khu vực',
              onChanged: (value) => setState(() => _query = value),
            ),
          if (areas == null && _loading)
            const Loading()
          else if (areas != null && areas.isEmpty)
            const EmptyState('Chưa có khu vực nào.')
          else if (areas != null && shown.isEmpty)
            NoMatch(_query)
          else if (areas != null)
            Card(
              child: Column(
                children: [
                  for (final area in shown)
                    ListTile(
                      key: ValueKey('area-${area.id}'),
                      title: Text(area.name),
                      subtitle: Text(
                        area.center == noAreaCenter
                            ? 'Thứ tự ${area.sortOrder}'
                            : 'Thứ tự ${area.sortOrder} · tâm '
                                  '${formatCenter(area.center)}',
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: 'Sửa',
                            icon: const Icon(Icons.edit_outlined),
                            onPressed: () => _edit(area),
                          ),
                          IconButton(
                            key: ValueKey('deleteArea-${area.id}'),
                            tooltip: 'Xoá',
                            icon: const Icon(Icons.delete_outline),
                            onPressed: () => _delete(area),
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

/// `10.7725, 106.6678`, cùng dạng Google Maps chép ra; chưa có thì trống.
String formatCenter(AreaCenter center) =>
    center == noAreaCenter ? '' : '${center.lat}, ${center.lng}';

/// Đọc ô toạ độ: trống là không có, sai dạng hoặc ngoài khoảng thì null.
AreaCenter? parseCenter(String text) {
  if (text.trim().isEmpty) return noAreaCenter;
  final parts = text.split(',');
  if (parts.length != 2) return null;
  final lat = double.tryParse(parts[0].trim());
  final lng = double.tryParse(parts[1].trim());
  if (lat == null || lng == null) return null;
  if (!(lat.abs() <= 90 && lng.abs() <= 180)) return null;
  return (lat: lat, lng: lng);
}

/// Thêm ([area] null) hoặc sửa khu vực. Trả `true` khi máy chủ đã ghi.
class AreaDialog extends StatefulWidget {
  const AreaDialog({super.key, required this.api, this.area});

  final AdminApi api;
  final Area? area;

  @override
  State<AreaDialog> createState() => _AreaDialogState();
}

class _AreaDialogState extends State<AreaDialog> {
  late final _name = TextEditingController(text: widget.area?.name ?? '');
  late final _order = TextEditingController(
    text: '${widget.area?.sortOrder ?? 0}',
  );
  late final _center = TextEditingController(
    text: formatCenter(widget.area?.center ?? noAreaCenter),
  );
  bool _busy = false;
  String? _error;

  /// Đã có lần gửi không rõ kết quả: danh sách đang hiện có thể cũ, nên đóng hộp thoại
  /// là tải lại, và không dựa vào giá trị cũ để coi là "không đổi gì".
  bool _unknown = false;

  bool _sentName = false;
  bool _sentOrder = false;
  bool _sentCenter = false;

  @override
  void dispose() {
    _center.dispose();
    _name.dispose();
    _order.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy) return;
    final name = _name.text.trim().replaceAll(RegExp(r'\s+'), ' ');
    final order = int.tryParse(_order.text.trim());
    if (name.isEmpty) return setState(() => _error = 'Nhập tên khu vực.');
    if (order == null || order < 0 || order > areaSortOrderMax) {
      return setState(
        () => _error = 'Thứ tự là số nguyên từ 0 đến $areaSortOrderMax.',
      );
    }
    final center = parseCenter(_center.text);
    if (center == null) {
      return setState(
        () => _error = 'Toạ độ dạng "vĩ độ, kinh độ", vd. 10.7725, 106.6678.',
      );
    }
    final area = widget.area;
    final sentBefore = (_sentName, _sentOrder, _sentCenter);
    if (area != null) {
      // Không đổi thì không gửi, để không đè phần người khác vừa sửa.
      _sentName = _sentName || name != area.name;
      _sentOrder = _sentOrder || order != area.sortOrder;
      _sentCenter = _sentCenter || center != area.center;
      // Chưa gửi trường nào thì cũng chưa thể có lần gửi không rõ kết quả.
      if (!_sentName && !_sentOrder && !_sentCenter) {
        return Navigator.pop(context, false);
      }
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (area == null) {
        await widget.api.createArea(
          name: name,
          sortOrder: order,
          center: center,
        );
      } else {
        await widget.api.updateArea(
          area.id,
          name: _sentName ? name : null,
          sortOrder: _sentOrder ? order : null,
          center: _sentCenter ? center : null,
        );
      }
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (error) {
      if (!mounted) return;
      // Máy chủ từ chối rõ là chưa ghi gì: chỉ giữ cờ của các lần không rõ trước.
      if (!error.outcomeUnknown) {
        _sentName = sentBefore.$1;
        _sentOrder = sentBefore.$2;
        _sentCenter = sentBefore.$3;
      }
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
      scrollable: true,
      title: Text(widget.area == null ? 'Thêm khu vực' : 'Sửa khu vực'),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const ValueKey('areaName'),
              controller: _name,
              enabled: !_busy,
              maxLength: 100,
              decoration: const InputDecoration(labelText: 'Tên khu vực'),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('areaOrder'),
              controller: _order,
              enabled: !_busy,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: const InputDecoration(
                labelText: 'Thứ tự',
                helperText: 'Số nhỏ đứng trước.',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('areaCenter'),
              controller: _center,
              enabled: !_busy,
              decoration: const InputDecoration(
                labelText: 'Toạ độ tâm',
                helperText:
                    'Vĩ độ, kinh độ. Không bắt buộc, để trống là chưa có.',
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                key: const ValueKey('areaError'),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context, _unknown),
          child: const Text('Huỷ'),
        ),
        FilledButton(
          key: const ValueKey('saveArea'),
          onPressed: _busy ? null : _save,
          child: const Text('Lưu'),
        ),
      ],
    ),
  );
}

/// Xác nhận xoá [area]. Trả `true` khi máy chủ đã xoá. Còn khách sạn gắn thì
/// máy chủ từ chối (409) và hộp thoại hiện lý do.
class DeleteAreaDialog extends StatefulWidget {
  const DeleteAreaDialog({super.key, required this.api, required this.area});

  final AdminApi api;
  final Area area;

  @override
  State<DeleteAreaDialog> createState() => _DeleteAreaDialogState();
}

class _DeleteAreaDialogState extends State<DeleteAreaDialog> {
  bool _busy = false;
  String? _error;

  /// Đã có lần gửi không rõ kết quả: danh sách đang hiện có thể cũ, nên đóng hộp thoại
  /// là tải lại, và không dựa vào giá trị cũ để coi là "không đổi gì".
  bool _unknown = false;

  Future<void> _delete() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.api.deleteArea(widget.area.id);
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _unknown = _unknown || error.outcomeUnknown;
        _error = error.outcomeUnknown
            ? '${error.message}\nĐóng hộp thoại để xem đã xoá chưa.'
            : error.message;
      });
    } catch (error, stack) {
      FlutterError.reportError(
        FlutterErrorDetails(exception: error, stack: stack),
      );
      if (!mounted) return;
      setState(() {
        _busy = false;
        _unknown = true;
        _error = 'Có lỗi không mong đợi.\nĐóng hộp thoại để xem đã xoá chưa.';
      });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    // Đang gửi thì không đóng được, kể cả bấm ra ngoài: phải thấy kết quả.
    canPop: !_busy,
    child: AlertDialog(
      scrollable: true,
      title: const Text('Xoá khu vực'),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Xoá khu vực "${widget.area.name}"? Chỉ xoá được khi chưa có '
              'khách sạn nào gắn khu vực này.',
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                key: const ValueKey('deleteAreaError'),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context, _unknown),
          child: const Text('Huỷ'),
        ),
        FilledButton(
          key: const ValueKey('confirmDeleteArea'),
          onPressed: _busy ? null : _delete,
          child: const Text('Xoá'),
        ),
      ],
    ),
  );
}
