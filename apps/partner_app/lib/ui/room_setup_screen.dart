import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/api_client.dart';
import '../data/front_desk_store.dart';
import '../data/room_setup_api.dart';

const _badData = 'Dữ liệu từ máy chủ không đúng. Thử lại sau.';

/// Thêm hạng phòng và phòng, sửa tên hạng, chỉ chủ và quản lý (máy chủ cũng chặn). Danh sách
/// phòng lấy từ [FrontDeskStore], thêm xong thì tải lại cho sơ đồ phòng.
class RoomSetupScreen extends StatefulWidget {
  const RoomSetupScreen({super.key, required this.api, required this.desk});

  final RoomSetupApi api;
  final FrontDeskStore desk;

  @override
  State<RoomSetupScreen> createState() => _RoomSetupScreenState();
}

class _RoomSetupScreenState extends State<RoomSetupScreen> {
  List<SetupRoomType>? _types;

  /// Lỗi lần tải gần nhất; danh sách cũ vẫn giữ.
  String? _error;
  bool _loading = false;

  /// Lần tải mới nhất; phản hồi của lần cũ hơn bị bỏ.
  int _loadSeq = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// `true` khi tải được.
  Future<bool> _load() async {
    final seq = ++_loadSeq;
    setState(() {
      _error = null;
      _loading = true;
    });
    String? error;
    List<SetupRoomType>? types;
    try {
      types = await widget.api.roomTypes();
    } on ApiException catch (e) {
      error = e.message;
    } on TypeError {
      error = _badData;
    } on FormatException {
      error = _badData;
    }
    if (!mounted || seq != _loadSeq) return false;
    setState(() {
      _loading = false;
      _types = types ?? _types;
      _error = error;
    });
    return types != null;
  }

  Future<void> _reload() async {
    unawaited(widget.desk.refresh());
    await _load();
  }

  Future<void> _addType() async {
    String? code;
    final result = await showDialog<_Result>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _AddDialog(
        title: 'Thêm hạng phòng',
        codeLabel: 'Mã hạng',
        codeHelper: 'Chữ không dấu, số, gạch dưới; bắt đầu bằng chữ',
        codePattern: RegExp(r'^[A-Z][A-Z0-9_]{0,31}$'),
        codeMaxLength: 32,
        codeCharacters: RegExp('[A-Za-z0-9_]'),
        withName: true,
        note: 'Mã hạng không đổi được sau khi tạo.',
        send: (value, name) {
          code = value;
          return widget.api.createRoomType(code: value, name: name);
        },
      ),
    );
    if (result == null || !mounted) return;
    await _finish(
      result,
      done: 'Đã thêm hạng $code',
      what: 'hạng $code',
      exists: () => _types?.any((t) => t.code == code) ?? false,
    );
  }

  Future<void> _addRoom(SetupRoomType type) async {
    String? code;
    final result = await showDialog<_Result>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _AddDialog(
        title: 'Thêm phòng ${type.name}',
        codeLabel: 'Mã phòng',
        codeHelper: 'Ví dụ 101 hoặc A-01, tối đa 16 ký tự',
        codePattern: RegExp(r'^[A-Z0-9]+(-[A-Z0-9]+)*$'),
        codeMaxLength: 16,
        codeCharacters: RegExp('[A-Za-z0-9-]'),
        note:
            'Phòng mới dùng được ngay (app Khách vẫn theo số phòng mở bán đã '
            'nhập). App chưa sửa mã hay ngừng phòng được, kiểm kỹ trước khi '
            'thêm.',
        send: (value, _) {
          code = value;
          return widget.api.createRoom(roomTypeId: type.id, code: value);
        },
      ),
    );
    if (result == null || !mounted) return;
    await _finish(
      result,
      done: 'Đã thêm phòng $code',
      what: 'phòng $code',
      exists: () => widget.desk.rooms.any((r) => r.code == code),
    );
  }

  Future<void> _rename(SetupRoomType type) async {
    String? name;
    final result = await showDialog<_Result>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _AddDialog(
        title: 'Sửa tên hạng ${type.code}',
        initialName: type.name,
        withName: true,
        note: 'Chỉ đổi tên hiển thị. Mã hạng, phòng, giá và đơn giữ nguyên.',
        send: (_, value) {
          name = value;
          return widget.api.renameRoomType(roomTypeId: type.id, name: value);
        },
      ),
    );
    if (result == null || !mounted) return;
    final failure = result.unknownFailure;
    if (failure == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Đã đổi tên hạng')));
      await _reload();
      return;
    }
    final (loaded, _) = await (_load(), widget.desk.refresh()).wait;
    if (!mounted) return;
    final String state;
    if (!loaded) {
      state = 'Chưa tải lại được danh sách. Tải lại khi có mạng rồi kiểm tra.';
    } else if (_types?.any((t) => t.id == type.id && t.name == name) ?? false) {
      state = 'Danh sách đã tải lại và đã có tên mới.';
    } else {
      state = 'Danh sách đã tải lại, chưa thấy tên mới. Sửa lại nếu cần.';
    }
    await _explainUnknown('Chưa biết đã lưu hay chưa', '$failure\n\n$state');
  }

  Future<void> _explainUnknown(String title, String message) =>
      showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: Text(title),
          content: Text(message),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Đã hiểu'),
            ),
          ],
        ),
      );

  /// Tải lại sau khi gửi. Chưa rõ kết quả thì tải xong mới báo, kèm việc [what]
  /// đã có trong danh sách hay chưa ([exists]).
  Future<void> _finish(
    _Result result, {
    required String done,
    required String what,
    required bool Function() exists,
  }) async {
    final failure = result.unknownFailure;
    if (failure == null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(done)));
      await _reload();
      return;
    }
    final (loaded, _) = await (_load(), widget.desk.refresh()).wait;
    if (!mounted) return;
    final String state;
    if (!loaded || widget.desk.loadError != null) {
      state =
          'Chưa tải lại được danh sách. Tải lại khi có mạng rồi kiểm tra '
          'trước khi thêm lại.';
    } else if (exists()) {
      state = 'Danh sách đã tải lại và đã có $what.';
    } else {
      state =
          'Danh sách đã tải lại, chưa thấy $what. Nếu thêm lại, dùng đúng mã '
          'vừa nhập để không bị thừa.';
    }
    await _explainUnknown('Chưa biết đã thêm hay chưa', '$failure\n\n$state');
  }

  Widget _type(SetupRoomType type) {
    final rooms =
        widget.desk.rooms.where((r) => r.type.code == type.code).toList()
          ..sort((a, b) => a.code.compareTo(b.code));
    final loaded = widget.desk.loadedAt != null;
    return Padding(
      key: ValueKey('type-${type.id}'),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '${type.name} (${type.code})',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              IconButton(
                key: ValueKey('rename-${type.id}'),
                tooltip: 'Sửa tên hạng',
                onPressed: () => _rename(type),
                icon: const Icon(Icons.edit_outlined),
              ),
            ],
          ),
          if (loaded && rooms.isEmpty)
            const Text('Chưa có phòng nên chưa bán được.'),
          if (rooms.isNotEmpty)
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final room in rooms)
                  Chip(
                    label: Text(
                      room.active ? room.code : '${room.code} (ngừng)',
                    ),
                  ),
              ],
            ),
          TextButton.icon(
            key: ValueKey('addRoom-${type.id}'),
            onPressed: () => _addRoom(type),
            icon: const Icon(Icons.add),
            label: const Text('Thêm phòng'),
          ),
          const Divider(height: 1),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final types = _types;
    final Widget body;
    if (types == null) {
      body = Center(
        child: _error == null
            ? const CircularProgressIndicator()
            : Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 12,
                  children: [
                    Text(_error!, textAlign: TextAlign.center),
                    FilledButton(
                      onPressed: _reload,
                      child: const Text('Thử lại'),
                    ),
                  ],
                ),
              ),
      );
    } else {
      body = ListenableBuilder(
        listenable: widget.desk,
        builder: (context, _) => ListView(
          // Chừa chỗ cho nút nổi.
          padding: const EdgeInsets.only(bottom: 88),
          children: [
            if (_error != null)
              ListTile(
                key: const ValueKey('setupReloadError'),
                leading: const Icon(Icons.cloud_off),
                title: const Text('Chưa tải lại được, đang hiện danh sách cũ'),
                subtitle: Text(_error!),
                trailing: TextButton(
                  onPressed: _reload,
                  child: const Text('Thử lại'),
                ),
              ),
            if (widget.desk.loadError case final error?)
              ListTile(
                leading: const Icon(Icons.cloud_off),
                title: const Text('Danh sách phòng có thể chưa mới nhất'),
                subtitle: Text(error),
                trailing: TextButton(
                  onPressed: widget.desk.refresh,
                  child: const Text('Thử lại'),
                ),
              ),
            if (types.isEmpty)
              const ListTile(title: Text('Chưa có hạng phòng nào.')),
            for (final type in types) _type(type),
          ],
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text('Hạng phòng và phòng'),
        actions: [
          IconButton(
            key: const ValueKey('reloadSetup'),
            tooltip: 'Tải lại',
            onPressed: _loading ? null : _reload,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      floatingActionButton: types == null
          ? null
          : FloatingActionButton.extended(
              key: const ValueKey('addRoomType'),
              onPressed: _addType,
              icon: const Icon(Icons.add),
              label: const Text('Thêm hạng phòng'),
            ),
      body: Column(
        children: [
          if (_loading && types != null) const LinearProgressIndicator(),
          Expanded(child: body),
        ],
      ),
    );
  }
}

/// Kết quả đã gửi: [unknownFailure] `null` là máy chủ đã thêm.
typedef _Result = ({String? unknownFailure});

/// Nhập mã (và tên) rồi gửi ngay trong hộp thoại: máy chủ từ chối (vd. trùng mã)
/// thì giữ chữ đã gõ để sửa. Chưa rõ kết quả thì đóng, màn chính tải lại.
class _AddDialog extends StatefulWidget {
  const _AddDialog({
    required this.title,
    this.codeLabel = '',
    this.codeHelper = '',
    this.codePattern,
    this.codeMaxLength = 0,
    this.codeCharacters,
    required this.note,
    required this.send,
    this.withName = false,
    this.initialName,
  });

  final String title;
  final String codeLabel;
  final String codeHelper;

  /// Giống schema của backend, so với mã đã viết hoa. `null`: không hỏi mã.
  final RegExp? codePattern;
  final int codeMaxLength;
  final RegExp? codeCharacters;

  /// Có giá trị là đang sửa tên, nút thành "Lưu".
  final String? initialName;
  final bool withName;
  final String note;
  final Future<void> Function(String code, String name) send;

  @override
  State<_AddDialog> createState() => _AddDialogState();
}

class _AddDialogState extends State<_AddDialog> {
  final _code = TextEditingController();
  late final _name = TextEditingController(text: widget.initialName);
  bool _busy = false;
  String? _failure;

  @override
  void dispose() {
    _code.dispose();
    _name.dispose();
    super.dispose();
  }

  String get _codeValue => _code.text.trim().toUpperCase();

  bool get _ready =>
      (widget.codePattern?.hasMatch(_codeValue) ?? true) &&
      (!widget.withName || _name.text.trim().isNotEmpty) &&
      (widget.initialName == null || _name.text.trim() != widget.initialName);

  Future<void> _submit() async {
    if (_busy || !_ready) return;
    setState(() {
      _busy = true;
      _failure = null;
    });
    String? failure;
    var unknown = false;
    try {
      await widget.send(_codeValue, _name.text.trim());
    } on ApiException catch (e) {
      failure = e.message;
      unknown = e.outcomeUnknown;
    } on TypeError {
      failure = _badData;
      unknown = true;
    } on FormatException {
      failure = _badData;
      unknown = true;
    }
    if (!mounted) return;
    if (failure == null || unknown) {
      Navigator.pop<_Result>(context, (unknownFailure: failure));
      return;
    }
    setState(() {
      _busy = false;
      _failure = failure;
    });
  }

  /// Sửa chữ thì bỏ lời báo lỗi cũ.
  void _changed(String _) => setState(() => _failure = null);

  @override
  Widget build(BuildContext context) {
    final codeText = _code.text.trim();
    return PopScope(
      // Đang gửi thì không cho đóng: mất kết quả.
      canPop: !_busy,
      child: AlertDialog(
        // Bàn phím mở trên điện thoại thì cuộn được, không tràn.
        scrollable: true,
        title: Text(widget.title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            if (widget.codePattern case final pattern?)
              TextField(
                key: const ValueKey('setupCode'),
                controller: _code,
                enabled: !_busy,
                autofocus: true,
                maxLength: widget.codeMaxLength,
                textCapitalization: TextCapitalization.characters,
                inputFormatters: [
                  FilteringTextInputFormatter.allow(widget.codeCharacters!),
                ],
                decoration: InputDecoration(
                  labelText: widget.codeLabel,
                  helperText: widget.codeHelper,
                  helperMaxLines: 3,
                  errorText:
                      codeText.isNotEmpty && !pattern.hasMatch(_codeValue)
                      ? 'Mã chưa đúng dạng'
                      : null,
                ),
                onChanged: _changed,
                onSubmitted: (_) => _submit(),
              ),
            if (widget.withName)
              TextField(
                key: const ValueKey('setupName'),
                controller: _name,
                enabled: !_busy,
                autofocus: widget.initialName != null,
                maxLength: 100,
                decoration: const InputDecoration(labelText: 'Tên hạng'),
                onChanged: _changed,
                onSubmitted: (_) => _submit(),
              ),
            Text(widget.note),
            if (_failure case final failure?)
              Text(
                failure,
                key: const ValueKey('setupError'),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            if (_busy) const LinearProgressIndicator(),
          ],
        ),
        actions: [
          TextButton(
            onPressed: _busy ? null : () => Navigator.pop(context),
            child: const Text('Huỷ'),
          ),
          FilledButton(
            key: const ValueKey('setupSubmit'),
            onPressed: _ready && !_busy ? _submit : null,
            child: Text(widget.initialName == null ? 'Thêm' : 'Lưu'),
          ),
        ],
      ),
    );
  }
}
