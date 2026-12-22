import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/admin_api.dart';
import '../data/api_client.dart';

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
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final areas = await widget.api.areas();
      if (mounted) setState(() => _areas = areas);
    } on ApiException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (error, stack) {
      // Vd. phản hồi sai kiểu: vẫn báo lỗi ra màn hình.
      FlutterError.reportError(
        FlutterErrorDetails(exception: error, stack: stack),
      );
      if (mounted) {
        setState(
          () => _error = 'Có lỗi không mong đợi.\nHãy tải lại danh sách.',
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _edit([Area? area]) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => AreaDialog(api: widget.api, area: area),
    );
    if (saved == true && mounted) await _load();
  }

  Future<void> _delete(Area area) async {
    final deleted = await showDialog<bool>(
      context: context,
      builder: (context) => DeleteAreaDialog(api: widget.api, area: area),
    );
    if (deleted == true && mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final areas = _areas;
    final theme = Theme.of(context);
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        key: const ValueKey('addArea'),
        onPressed: _loading ? null : () => _edit(),
        icon: const Icon(Icons.add),
        label: const Text('Thêm khu vực'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Row(
            children: [
              Expanded(
                child: Text('Khu vực', style: theme.textTheme.headlineSmall),
              ),
              IconButton(
                tooltip: 'Tải lại',
                onPressed: _loading ? null : _load,
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                _error!,
                key: const ValueKey('areasError'),
                style: TextStyle(color: theme.colorScheme.error),
              ),
            ),
          if (areas == null && _loading)
            const Center(child: CircularProgressIndicator())
          else if (areas != null && areas.isEmpty)
            const Text('Chưa có khu vực nào.')
          else if (areas != null)
            Card(
              child: Column(
                children: [
                  for (final area in areas)
                    ListTile(
                      key: ValueKey('area-${area.id}'),
                      title: Text(area.name),
                      subtitle: Text(
                        area.center == null
                            ? 'Thứ tự ${area.sortOrder} · chưa có toạ độ'
                            : 'Thứ tự ${area.sortOrder} · '
                                  '${formatCenter(area.center!)}',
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

/// Dạng "vĩ độ, kinh độ" như nút chép toạ độ của Google Maps.
String formatCenter(AreaCenter center) => '${center.lat}, ${center.lng}';

/// Đọc "10.7769, 106.7009". Sai dạng hoặc ngoài khoảng thì `null`.
AreaCenter? parseCenter(String text) {
  final match = RegExp(
    r'^\s*\(?\s*(-?\d+(?:\.\d+)?)\s*[,;\s]\s*(-?\d+(?:\.\d+)?)\s*\)?\s*$',
  ).firstMatch(text);
  if (match == null) return null;
  final lat = double.parse(match[1]!);
  final lng = double.parse(match[2]!);
  if (lat.abs() > 90 || lng.abs() > 180) return null;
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
    text: switch (widget.area?.center) {
      final center? => formatCenter(center),
      null => '',
    },
  );
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _center.dispose();
    _name.dispose();
    _order.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _name.text.trim().replaceAll(RegExp(r'\s+'), ' ');
    final order = int.tryParse(_order.text.trim());
    if (name.isEmpty) return setState(() => _error = 'Nhập tên khu vực.');
    if (order == null || order < 0 || order > areaSortOrderMax) {
      return setState(
        () => _error = 'Thứ tự là số nguyên từ 0 đến $areaSortOrderMax.',
      );
    }
    final centerText = _center.text.trim();
    final center = parseCenter(centerText);
    if (centerText.isNotEmpty && center == null) {
      return setState(
        () => _error =
            'Toạ độ gồm vĩ độ rồi kinh độ, vd. 10.7769, 106.7009. '
            'Để trống nếu chưa có.',
      );
    }
    final area = widget.area;
    if (area != null &&
        name == area.name &&
        order == area.sortOrder &&
        center == area.center) {
      return Navigator.pop(context, false);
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
          name: name == area.name ? null : name,
          sortOrder: order == area.sortOrder ? null : order,
          center: center == area.center ? null : () => center,
        );
      }
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = error.outcomeUnknown
            ? '${error.message}\nĐóng rồi tải lại danh sách để xem đã lưu chưa.'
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
        _error = 'Có lỗi không mong đợi.\nĐóng rồi tải lại danh sách để xem đã lưu chưa.';
      });
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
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
          TextField(
            key: const ValueKey('areaOrder'),
            controller: _order,
            enabled: !_busy,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: const InputDecoration(
              labelText: 'Thứ tự (số nhỏ đứng trước)',
            ),
          ),
          TextField(
            key: const ValueKey('areaCenter'),
            controller: _center,
            enabled: !_busy,
            decoration: const InputDecoration(
              labelText: 'Toạ độ tâm (vĩ độ, kinh độ)',
              hintText: '10.7769, 106.7009',
              helperText:
                  'Dán từ Google Maps. Để trống nếu chưa có: app Khách '
                  'không hiện khoảng cách.',
              helperMaxLines: 2,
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
        onPressed: _busy ? null : () => Navigator.pop(context, false),
        child: const Text('Huỷ'),
      ),
      FilledButton(
        key: const ValueKey('saveArea'),
        onPressed: _busy ? null : _save,
        child: const Text('Lưu'),
      ),
    ],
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

  Future<void> _delete() async {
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
        _error = error.outcomeUnknown
            ? '${error.message}\nĐóng rồi tải lại danh sách để xem đã xoá chưa.'
            : error.message;
      });
    } catch (error, stack) {
      FlutterError.reportError(
        FlutterErrorDetails(exception: error, stack: stack),
      );
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'Có lỗi không mong đợi.\nĐóng rồi tải lại danh sách để xem đã xoá chưa.';
      });
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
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
        onPressed: _busy ? null : () => Navigator.pop(context, false),
        child: const Text('Huỷ'),
      ),
      FilledButton(
        key: const ValueKey('confirmDeleteArea'),
        onPressed: _busy ? null : _delete,
        child: const Text('Xoá'),
      ),
    ],
  );
}
