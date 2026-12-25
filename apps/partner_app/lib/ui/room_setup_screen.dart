import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/api_client.dart';
import '../data/front_desk_store.dart';
import '../data/models.dart';
import '../data/room_setup_api.dart';
import 'code_point_limit.dart';

const _badData = 'Dữ liệu từ máy chủ không đúng. Thử lại sau.';

/// Giống schema của backend, so với mã đã viết hoa.
final _roomCodePattern = RegExp(r'^[A-Z0-9]+(-[A-Z0-9]+)*$');
final _roomCodeCharacters = RegExp('[A-Za-z0-9-]');

/// Giống giới hạn của backend.
const _descriptionMax = 500;
const _amenitiesMax = 20;
const _amenityMax = 40;

/// Gợi ý bấm thêm cho nhanh, khách sạn gõ mục khác tuỳ ý. Trùng nhãn thì app Khách hiện
/// biểu tượng riêng (`amenityIcon`).
const _amenitySuggestions = [
  'Máy lạnh',
  'Wi-Fi',
  'TV',
  'Nước nóng',
  'Tủ lạnh',
  'Cách âm',
  'Bồn tắm',
  'Chỗ để xe',
];

/// Thêm hạng phòng và phòng, sửa tên, mô tả, tiện ích của hạng, sửa mã, đổi hạng, ngừng và bật lại phòng, chỉ chủ
/// và quản lý (máy chủ cũng chặn). Danh sách phòng lấy từ [FrontDeskStore], sửa xong thì tải lại cho sơ đồ phòng.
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
    final loaded = types; // né lỗi dart2js, xem apps/README.md
    if (!mounted || seq != _loadSeq) return false;
    setState(() {
      _loading = false;
      _types = loaded ?? _types;
      _error = error;
    });
    return loaded != null;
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
        codePattern: _roomCodePattern,
        codeMaxLength: 16,
        codeCharacters: _roomCodeCharacters,
        note:
            'Phòng mới dùng được ngay (app Khách vẫn theo số phòng mở bán đã '
            'nhập). Phòng đã có lượt ở thì không đổi hạng được.',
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

  Future<void> _editInfo(SetupRoomType type) async {
    String? description;
    List<String>? amenities;
    var changedByOther = false;
    final result = await showDialog<_Result>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _InfoDialog(
        type: type,
        send: (text, items) async {
          description = text;
          amenities = items;
          try {
            await widget.api.updateRoomTypeInfo(
              seen: type,
              description: text,
              amenities: items,
            );
          } on ApiException catch (e) {
            changedByOther = e.errorCode == roomTypeInfoChanged;
            rethrow;
          }
        },
      ),
    );
    if (result == null || !mounted) return;
    final failure = result.unknownFailure;
    if (failure == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Đã lưu mô tả và tiện ích')));
      await _reload();
      return;
    }
    final (loaded, _) = await (_load(), widget.desk.refresh()).wait;
    if (!mounted) return;
    if (changedByOther) {
      await _explainUnknown(
        'Chưa lưu',
        loaded
            ? failure
            : '$failure\n\nChưa tải lại được danh sách. Tải lại khi có mạng.',
      );
      return;
    }
    final now = _types?.where((t) => t.id == type.id).firstOrNull;
    final String state;
    if (!loaded) {
      state = 'Chưa tải lại được danh sách. Tải lại khi có mạng rồi kiểm tra.';
    } else if (now != null &&
        (description == null || now.description == description) &&
        (amenities == null || listEquals(now.amenities, amenities))) {
      state = 'Danh sách đã tải lại và đã có nội dung mới.';
    } else {
      state = 'Danh sách đã tải lại, chưa thấy nội dung mới. Sửa lại nếu cần.';
    }
    await _explainUnknown('Chưa biết đã lưu hay chưa', '$failure\n\n$state');
  }

  /// Sửa mã, đổi hạng, ngừng hoặc bật lại một phòng.
  Future<void> _editRoom(SetupRoomType type, Room room) async {
    _RoomChange? change;
    final result = await showDialog<_RoomResult>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _RoomDialog(
        room: room,
        typeId: type.id,
        types: _types!,
        send: (value) {
          change = value;
          return widget.api.updateRoom(
            roomId: room.id,
            code: value.code,
            roomTypeId: value.type?.id,
            active: value.active,
          );
        },
      ),
    );
    if (result == null || !mounted) return;
    final (code: newCode, type: newType, :active) = change!;
    final code = newCode ?? room.code;
    final failure = result.failure;
    if (failure == null) {
      final onlyActive = newCode == null && newType == null;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            !onlyActive
                ? 'Đã lưu phòng $code${switch (active) {
                    null => '',
                    true => ', đã bật lại',
                    false => ', đã ngừng',
                  }}'
                : active!
                ? 'Đã bật lại phòng $code'
                : 'Đã ngừng phòng $code',
          ),
        ),
      );
      await _reload();
      return;
    }
    final (loaded, _) = await (_load(), widget.desk.refresh()).wait;
    if (!mounted) return;
    if (!result.unknown) {
      await _explainUnknown('Chưa lưu', failure);
      return;
    }
    final now = widget.desk.rooms.where((r) => r.id == room.id).firstOrNull;
    final String state;
    if (!loaded || widget.desk.loadError != null) {
      state = 'Chưa tải lại được danh sách. Tải lại khi có mạng rồi kiểm tra.';
    } else if (now != null &&
        (newCode == null || now.code == newCode) &&
        (newType == null || now.type.code == newType.code) &&
        (active == null || now.active == active)) {
      state = 'Danh sách đã tải lại, phòng $code đã đổi như vừa chọn.';
    } else {
      state =
          'Danh sách đã tải lại, phòng ${room.code} chưa đổi. Làm lại nếu cần.';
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
          if (type.description.isNotEmpty)
            Text(
              type.description,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
          if (type.amenities.isNotEmpty)
            Text('Tiện ích: ${type.amenities.join(', ')}'),
          TextButton.icon(
            key: ValueKey('info-${type.id}'),
            onPressed: () => _editInfo(type),
            icon: const Icon(Icons.notes),
            label: const Text('Mô tả và tiện ích'),
          ),
          if (loaded && rooms.isEmpty)
            const Text('Chưa có phòng nên chưa bán được.'),
          if (rooms.isNotEmpty)
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final room in rooms)
                  // Phòng ngừng khác cả chữ lẫn biểu tượng, không chỉ màu.
                  ActionChip(
                    key: ValueKey('room-${room.id}'),
                    avatar: room.active ? null : const Icon(Icons.block),
                    label: Text(
                      room.active ? room.code : '${room.code} (ngừng)',
                    ),
                    tooltip: 'Sửa phòng ${room.code}',
                    onPressed: () => _editRoom(type, room),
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

/// Kết quả đã gửi: [unknownFailure] `null` là máy chủ đã nhận.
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
    final message = failure; // né lỗi dart2js, xem apps/README.md
    if (!mounted) return;
    if (message == null || unknown) {
      Navigator.pop<_Result>(context, (unknownFailure: message));
      return;
    }
    setState(() {
      _busy = false;
      _failure = message;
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

/// Sửa mô tả và tiện ích của hạng, gửi ngay trong hộp thoại. Chỉ gửi trường đã đổi.
class _InfoDialog extends StatefulWidget {
  const _InfoDialog({required this.type, required this.send});

  final SetupRoomType type;
  final Future<void> Function(String? description, List<String>? amenities)
  send;

  @override
  State<_InfoDialog> createState() => _InfoDialogState();
}

class _InfoDialogState extends State<_InfoDialog> {
  late final _description = TextEditingController(
    text: widget.type.description,
  );
  final _amenity = TextEditingController();
  late final _items = [...widget.type.amenities];
  bool _busy = false;
  String? _failure;

  @override
  void dispose() {
    _description.dispose();
    _amenity.dispose();
    super.dispose();
  }

  bool _has(String value) =>
      _items.any((i) => i.toLowerCase() == value.toLowerCase());

  bool get _full => _items.length >= _amenitiesMax;

  /// Đang gõ một mục mới khi danh sách đã đủ: không lưu, để khỏi bỏ mất mà không báo.
  bool get _overflow {
    final typed = _amenity.text.trim();
    return _full && typed.isNotEmpty && !_has(typed);
  }

  /// Mục đang gõ mà chưa bấm thêm cũng được lưu.
  List<String> get _amenities {
    final typed = _amenity.text.trim();
    return [..._items, if (typed.isNotEmpty && !_full && !_has(typed)) typed];
  }

  String? get _newDescription {
    final value = _description.text.trim();
    return value == widget.type.description ? null : value;
  }

  List<String>? get _newAmenities {
    final value = _amenities;
    return listEquals(value, widget.type.amenities) ? null : value;
  }

  bool get _ready =>
      !_overflow && (_newDescription != null || _newAmenities != null);

  void _edit(VoidCallback change) => setState(() {
    change();
    _failure = null;
  });

  void _add(String value) {
    final item = value.trim();
    if (item.isEmpty || _full) return;
    _edit(() {
      if (!_has(item)) _items.add(item);
    });
  }

  void _addTyped() {
    if (_full) return;
    _add(_amenity.text);
    _amenity.clear();
  }

  Future<void> _submit() async {
    if (_busy || !_ready) return;
    setState(() {
      _busy = true;
      _failure = null;
    });
    String? failure;
    var unknown = false;
    var stale = false;
    try {
      await widget.send(_newDescription, _newAmenities);
    } on ApiException catch (e) {
      failure = e.message;
      unknown = e.outcomeUnknown;
      stale = e.errorCode == roomTypeInfoChanged;
    } on TypeError {
      failure = _badData;
      unknown = true;
    } on FormatException {
      failure = _badData;
      unknown = true;
    }
    final message = failure; // né lỗi dart2js, xem apps/README.md
    if (!mounted) return;
    // Nội dung đang sửa đã cũ: đóng để màn chính tải lại rồi báo.
    if (message == null || unknown || stale) {
      Navigator.pop<_Result>(context, (unknownFailure: message));
      return;
    }
    setState(() {
      _busy = false;
      _failure = message;
    });
  }

  @override
  Widget build(BuildContext context) {
    final suggestions = _amenitySuggestions.where((s) => !_has(s));
    return PopScope(
      // Đang gửi thì không cho đóng: mất kết quả.
      canPop: !_busy,
      child: AlertDialog(
        scrollable: true,
        title: Text('Mô tả và tiện ích: ${widget.type.name}'),
        content: SizedBox(
          width: 400,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [
              const Text('Khách thấy nội dung này trên app đặt phòng.'),
              TextField(
                key: const ValueKey('typeDescription'),
                controller: _description,
                enabled: !_busy,
                minLines: 2,
                maxLines: 5,
                inputFormatters: const [CodePointLimit(_descriptionMax)],
                buildCounter: codePointCounter(_description, _descriptionMax),
                decoration: const InputDecoration(labelText: 'Mô tả'),
                onChanged: (_) => _edit(() {}),
              ),
              Text('Tiện ích (${_items.length}/$_amenitiesMax)'),
              if (_items.isNotEmpty)
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    for (final item in _items)
                      _AmenityChip(
                        label: item,
                        onDeleted: _busy
                            ? null
                            : () => _edit(() => _items.remove(item)),
                      ),
                  ],
                ),
              TextField(
                key: const ValueKey('typeAmenity'),
                controller: _amenity,
                // Còn chữ thì vẫn mở để xoá được.
                enabled: !_busy && (!_full || _amenity.text.isNotEmpty),
                inputFormatters: const [CodePointLimit(_amenityMax)],
                buildCounter: codePointCounter(_amenity, _amenityMax),
                decoration: InputDecoration(
                  labelText: 'Thêm tiện ích',
                  errorText: _overflow
                      ? 'Đã đủ $_amenitiesMax tiện ích, mục đang gõ chưa được '
                            'thêm. Bỏ bớt một mục hoặc xoá chữ này.'
                      : null,
                  errorMaxLines: 4,
                  suffixIcon: IconButton(
                    key: const ValueKey('addAmenity'),
                    tooltip: 'Thêm tiện ích',
                    onPressed: _busy || _full ? null : _addTyped,
                    icon: const Icon(Icons.add),
                  ),
                ),
                onChanged: (_) => _edit(() {}),
                onSubmitted: (_) => _addTyped(),
              ),
              if (suggestions.isNotEmpty && !_full)
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    for (final s in suggestions)
                      ActionChip(
                        avatar: const Icon(Icons.add),
                        label: Text(s),
                        onPressed: _busy ? null : () => _add(s),
                      ),
                  ],
                ),
              if (_failure case final failure?)
                Text(
                  failure,
                  key: const ValueKey('setupError'),
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              if (_busy) const LinearProgressIndicator(),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _busy ? null : () => Navigator.pop(context),
            child: const Text('Huỷ'),
          ),
          FilledButton(
            key: const ValueKey('setupSubmit'),
            onPressed: _ready && !_busy ? _submit : null,
            child: const Text('Lưu'),
          ),
        ],
      ),
    );
  }
}

/// Một tiện ích đã thêm, có nút bỏ. Không dùng InputChip: nhãn dài xuống dòng
/// thì chip nới nút xoá theo chiều cao, chữ còn rất ít chỗ.
class _AmenityChip extends StatelessWidget {
  const _AmenityChip({required this.label, required this.onDeleted});

  final String label;
  final VoidCallback? onDeleted;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Padding(
      padding: const EdgeInsets.only(left: 12),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(child: Text(label)),
          IconButton(
            tooltip: 'Bỏ $label',
            onPressed: onDeleted,
            iconSize: 18,
            icon: const Icon(Icons.close),
          ),
        ],
      ),
    ),
  );
}

/// Các trường đã đổi; `null` là giữ nguyên, không gửi.
typedef _RoomChange = ({String? code, SetupRoomType? type, bool? active});

/// [failure] `null` là máy chủ đã nhận. [unknown]: chưa rõ đã lưu chưa; không thì
/// là người khác vừa sửa phòng, cần tải lại.
typedef _RoomResult = ({String? failure, bool unknown});

/// Sửa một phòng rồi gửi ngay trong hộp thoại: máy chủ từ chối (vd. trùng mã,
/// phòng đang có khách) thì hiện lý do tại chỗ. Chưa rõ kết quả hoặc người khác
/// vừa sửa thì đóng, màn chính tải lại.
class _RoomDialog extends StatefulWidget {
  const _RoomDialog({
    required this.room,
    required this.typeId,
    required this.types,
    required this.send,
  });

  final Room room;

  /// Hạng hiện tại của phòng.
  final String typeId;
  final List<SetupRoomType> types;
  final Future<void> Function(_RoomChange change) send;

  @override
  State<_RoomDialog> createState() => _RoomDialogState();
}

class _RoomDialogState extends State<_RoomDialog> {
  late final _code = TextEditingController(text: widget.room.code);
  late String _typeId = widget.typeId;
  late bool _active = widget.room.active;
  bool _busy = false;
  String? _failure;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  String get _codeValue => _code.text.trim().toUpperCase();

  _RoomChange get _change => (
    code: _codeValue == widget.room.code ? null : _codeValue,
    type: _typeId == widget.typeId
        ? null
        : widget.types.firstWhere((t) => t.id == _typeId),
    active: _active == widget.room.active ? null : _active,
  );

  bool get _ready {
    final (:code, :type, :active) = _change;
    if (code != null && !_roomCodePattern.hasMatch(code)) return false;
    return code != null || type != null || active != null;
  }

  Future<void> _submit() async {
    if (_busy || !_ready) return;
    setState(() {
      _busy = true;
      _failure = null;
    });
    String? failure;
    var unknown = false;
    var stale = false;
    try {
      await widget.send(_change);
    } on ApiException catch (e) {
      failure = e.message;
      unknown = e.outcomeUnknown;
      stale = e.errorCode == 'room_changed';
    } on TypeError {
      failure = _badData;
      unknown = true;
    } on FormatException {
      failure = _badData;
      unknown = true;
    }
    final message = failure; // né lỗi dart2js, xem apps/README.md
    if (!mounted) return;
    if (message == null || unknown || stale) {
      Navigator.pop<_RoomResult>(context, (failure: message, unknown: unknown));
      return;
    }
    setState(() {
      _busy = false;
      _failure = message;
    });
  }

  /// Sửa gì thì bỏ lời báo lỗi cũ.
  void _edit(VoidCallback change) => setState(() {
    change();
    _failure = null;
  });

  @override
  Widget build(BuildContext context) {
    final (code: _, :type, :active) = _change;
    return PopScope(
      // Đang gửi thì không cho đóng: mất kết quả.
      canPop: !_busy,
      child: AlertDialog(
        scrollable: true,
        title: Text('Phòng ${widget.room.code}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            TextField(
              key: const ValueKey('setupCode'),
              controller: _code,
              enabled: !_busy,
              maxLength: 16,
              textCapitalization: TextCapitalization.characters,
              inputFormatters: [
                FilteringTextInputFormatter.allow(_roomCodeCharacters),
              ],
              decoration: InputDecoration(
                labelText: 'Mã phòng',
                errorText: _roomCodePattern.hasMatch(_codeValue)
                    ? null
                    : 'Mã chưa đúng dạng',
              ),
              onChanged: (_) => _edit(() {}),
              onSubmitted: (_) => _submit(),
            ),
            DropdownButtonFormField<String>(
              key: const ValueKey('roomType'),
              initialValue: _typeId,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Hạng phòng'),
              items: [
                for (final t in widget.types)
                  DropdownMenuItem(
                    value: t.id,
                    child: Text(
                      '${t.name} (${t.code})',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: _busy ? null : (id) => _edit(() => _typeId = id!),
            ),
            if (type != null)
              const Text(
                'Chỉ đổi hạng được khi phòng chưa từng có lượt ở, không '
                'đang khoá bán trên app và hạng cũ còn đủ phòng cho đơn.',
              ),
            SwitchListTile(
              key: const ValueKey('roomActive'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Đang hoạt động'),
              value: _active,
              onChanged: _busy ? null : (value) => _edit(() => _active = value),
            ),
            if (active == false)
              const Text(
                'Lưu là ngừng phòng: thôi bán và không xếp khách được, cho tới '
                'khi bật lại.',
              ),
            if (active == true)
              const Text(
                'Lưu là bật lại: phòng dùng được ngay; app Khách vẫn theo số mở '
                'bán đã nhập. Phòng đang khoá bán trên app thì vẫn khoá.',
              ),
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
            child: const Text('Lưu'),
          ),
        ],
      ),
    );
  }
}
