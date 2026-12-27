import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/api_client.dart';
import '../data/stay_guest_api.dart';
import 'desk_action.dart' show confirmAction;

/// "Đủ thông tin" hoặc "Còn thiếu: ..." theo tên trường tiếng Việt.
String missingText(List<String> fields) => fields.isEmpty
    ? 'Đủ thông tin'
    : 'Còn thiếu: ${fields.map((f) => stayGuestFieldLabels[f] ?? f).join(', ')}';

/// Hồ sơ khai lưu trú của một lượt ở (mục 5). Danh sách không có dữ liệu khách;
/// bấm "Xem" mới tải hồ sơ đầy đủ (máy chủ ghi nhật ký mỗi lần xem). Hồ sơ chỉ nằm
/// trong hộp thoại đang mở. [canDelete] hiện nút xoá (chỉ chủ); máy chủ kiểm lại.
Future<void> showStayGuests(
  BuildContext context,
  StayGuestApi api,
  String bookingRoomId,
  String title, {
  bool canDelete = false,
  bool checkedOut = false,
}) => showDialog<void>(
  context: context,
  builder: (_) => Dialog(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 520),
      child: StayGuestsPanel(
        api: api,
        bookingRoomId: bookingRoomId,
        title: title,
        canDelete: canDelete,
        checkedOut: checkedOut,
      ),
    ),
  ),
);

class StayGuestsPanel extends StatefulWidget {
  const StayGuestsPanel({
    super.key,
    required this.api,
    required this.bookingRoomId,
    required this.title,
    this.canDelete = false,
    this.checkedOut = false,
  });

  final StayGuestApi api;
  final String bookingRoomId;
  final String title;
  final bool canDelete;

  /// Khách của lượt này đã trả phòng.
  final bool checkedOut;

  @override
  State<StayGuestsPanel> createState() => _StayGuestsPanelState();
}

class _StayGuestsPanelState extends State<StayGuestsPanel> {
  StayGuestList? _list;
  String? _error;
  bool _busy = false;

  /// Đang xoá hoặc đánh dấu đã khai, kể cả lúc tải lại sau đó: không cho đóng,
  /// để lỗi (nếu có) còn chỗ hiện.
  bool _sending = false;

  /// Bản hồ sơ đã mở xem hoặc vừa lưu ở đây. Người khác sửa sau đó thì danh sách tải
  /// lại có bản mới, nhưng người bấm "Đã khai" mới chỉ thấy bản này.
  final _seen = <String, String?>{};

  /// Lượt ở có lần xoá chưa rõ kết quả: máy chủ có thể đã xoá và các khách sau dồn
  /// số lên. Khoá Xoá mọi khách của lượt, trừ mã hồ sơ chủ đã bấm Xem kiểm tra
  /// (giá trị của map). Gắn với [StayGuestApi] để đóng mở lại hộp thoại vẫn khoá.
  static final _deleteUnknown = Expando<Map<String, Set<String>>>();

  Map<String, Set<String>> get _unknownStays =>
      _deleteUnknown[widget.api] ??= {};

  /// Đã từng khai (kể cả `outdated`) thì máy chủ không cho xoá: không hiện nút.
  bool _deletable(StayGuestSummary guest) =>
      widget.canDelete && guest.declarationStatus == 'not_declared';

  bool _deleteLocked(StayGuestSummary guest) =>
      _unknownStays[widget.bookingRoomId]?.contains(guest.id) == false;

  static const _deleteUnknownHint =
      'Chưa rõ đã xoá chưa, số thứ tự có thể đã đổi, bấm Xem để kiểm tra trước '
      'khi xoá lại.';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final list = await widget.api.list(widget.bookingRoomId);
      if (mounted) setState(() => _list = list);
    } on ApiException catch (error) {
      // Tải lại lỗi thì bỏ danh sách cũ: có thể thiếu hồ sơ vừa lưu, giữ lại
      // sẽ cho bấm Thêm khách và nhập trùng.
      if (mounted) {
        setState(() {
          _list = null;
          // Máy chủ trả 404 cho khách cũ khi đang ẩn danh; câu "Không tìm thấy
          // lượt ở" làm quầy tưởng mất dữ liệu.
          _error = widget.checkedOut && error.statusCode == 404
              ? 'Khách đã trả phòng và khách sạn đang bật ẩn danh, nên không '
                    'xem được hồ sơ.'
              : error.message;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Đánh dấu đã khai. Máy chủ bỏ qua lần bấm trùng.
  Future<void> _declare(StayGuestSummary guest) => _runThenLoad(
    () =>
        widget.api.declare(guest.id, seen: _seen[guest.id] ?? guest.updatedAt),
  );

  /// Hỏi lại rồi xoá. Hồ sơ đã khai thì máy chủ từ chối (409) kèm lý do. Chỉ gọi
  /// khách theo thứ tự: danh sách không có tên.
  Future<void> _delete(StayGuestSummary guest, int position) async {
    final ok = await confirmAction(
      context,
      title: 'Xoá hồ sơ Khách $position?',
      body: 'Chỉ xoá hồ sơ nhập nhầm. Xoá rồi không khôi phục được.',
      action: 'Xoá hồ sơ',
    );
    if (!ok || !mounted) return;
    await _runThenLoad(() async {
      try {
        await widget.api.delete(guest.id);
      } on ApiException catch (error) {
        if (error.outcomeUnknown) _unknownStays[widget.bookingRoomId] = {};
        rethrow;
      }
    });
  }

  /// Chạy lệnh ghi rồi luôn tải lại: lỗi mạng thì chưa rõ máy chủ đã ghi chưa,
  /// danh sách mới cho thấy trạng thái thật.
  Future<void> _runThenLoad(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _sending = true;
      _error = null;
    });
    try {
      String? failed;
      try {
        await action();
      } on ApiException catch (error) {
        failed = error.message;
      } finally {
        if (mounted) setState(() => _busy = false);
      }
      final message = failed; // né lỗi dart2js, xem apps/README.md
      if (!mounted) return;
      await _load();
      if (message != null && mounted) {
        setState(() => _error = _error == null ? message : '$message\n$_error');
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _open(StayGuestSummary? guest) async {
    StayGuest? current;
    if (guest != null) {
      setState(() => _busy = true);
      try {
        current = await widget.api.view(guest.id);
        _seen[guest.id] = current.updatedAt;
      } on ApiException catch (error) {
        if (mounted) setState(() => _error = error.message);
        return;
      } finally {
        if (mounted) setState(() => _busy = false);
      }
    }
    final viewed = current; // né lỗi dart2js, xem apps/README.md
    if (!mounted) return;
    // Không chặn được việc máy chủ đã lưu dù trả lỗi (vd mất mạng giữa chừng),
    // nên đóng form kiểu gì cũng tải lại để lễ tân thấy đúng danh sách, không
    // nhập trùng hồ sơ.
    await showDialog<bool>(
      context: context,
      builder: (_) => StayGuestForm(
        initial: viewed?.profile,
        save: (profile) async {
          final saved = viewed == null
              ? await widget.api.create(widget.bookingRoomId, profile)
              : await widget.api.update(
                  viewed.id,
                  profile,
                  seen: viewed.updatedAt,
                );
          _seen[saved.id] = saved.updatedAt;
        },
      ),
    );
    if (!mounted) return;
    // Chủ đã kiểm tra đúng khách này: chỉ mở khoá xoá cho khách này.
    if (guest != null) _unknownStays[widget.bookingRoomId]?.add(guest.id);
    await _load();
  }

  /// Chỉ còn mỗi việc xem thì chạm cả dòng; còn thao tác khác thì giữ nút.
  Widget _guestTile(int index, StayGuestSummary guest, bool canEdit) {
    final viewOnly = guest.declared && !_deletable(guest);
    final open = _busy || !canEdit ? null : () => _open(guest);
    final tile = ListTile(
      key: ValueKey('stay-guest-${guest.id}'),
      contentPadding: EdgeInsets.zero,
      title: Text('Khách ${index + 1}'),
      subtitle: Text(
        '${stayDeclarationLabels[guest.declarationStatus]} · '
        '${missingText(guest.missingFields)}',
        key: ValueKey('stay-guest-status-${guest.id}'),
      ),
      onTap: viewOnly ? open : null,
      trailing: viewOnly
          ? const Icon(Icons.chevron_right)
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!guest.declared)
                  TextButton(
                    key: ValueKey('stay-guest-declare-${guest.id}'),
                    onPressed: _busy || !canEdit ? null : () => _declare(guest),
                    child: const Text('Đánh dấu đã khai'),
                  ),
                TextButton(onPressed: open, child: const Text('Xem')),
              ],
            ),
    );
    return viewOnly
        ? MergeSemantics(
            child: Semantics(
              button: true,
              enabled: open != null,
              hint: 'Xem hồ sơ',
              child: tile,
            ),
          )
        : tile;
  }

  @override
  Widget build(BuildContext context) =>
      PopScope(canPop: !_sending, child: _panel(context));

  Widget _panel(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final list = _list;
    final canEdit = list != null;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        spacing: 8,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Hồ sơ lưu trú · ${widget.title}',
                  style: text.titleLarge,
                ),
              ),
              IconButton(
                tooltip: 'Đóng',
                onPressed: _sending ? null : () => Navigator.pop(context),
                icon: const Icon(Icons.close),
              ),
            ],
          ),
          if (_error case final error?)
            Text(
              error,
              key: const ValueKey('stay-guests-error'),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          if (list == null && _error != null && !_busy)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                key: const ValueKey('stay-guests-retry'),
                onPressed: _load,
                child: const Text('Thử lại'),
              ),
            ),
          // Danh sách trống, hoặc khách nào cũng đã xem lại, thì khỏi nhắc.
          if (list == null
              ? _unknownStays.containsKey(widget.bookingRoomId)
              : list.guests.any((g) => _deletable(g) && _deleteLocked(g)))
            Text(
              _deleteUnknownHint,
              key: const ValueKey('stay-guests-delete-unknown'),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          if (list != null && list.guests.isEmpty)
            const Text('Chưa nhập khách nào.'),
          if (list != null)
            for (final (index, guest) in list.guests.indexed) ...[
              _guestTile(index, guest, canEdit),
              // Dòng riêng: trên điện thoại hàng nút của ListTile đã hết chỗ.
              if (_deletable(guest))
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    key: ValueKey('stay-guest-delete-${guest.id}'),
                    style: TextButton.styleFrom(
                      foregroundColor: Theme.of(context).colorScheme.error,
                    ),
                    onPressed: _busy || !canEdit || _deleteLocked(guest)
                        ? null
                        : () => _delete(guest, index + 1),
                    icon: const Icon(Icons.delete_outline),
                    label: const Text('Xoá hồ sơ'),
                  ),
                ),
            ],
          FilledButton.icon(
            key: const ValueKey('stay-guest-add'),
            onPressed: _busy || !canEdit ? null : () => _open(null),
            icon: const Icon(Icons.person_add),
            label: const Text('Thêm khách'),
          ),
        ],
      ),
    );
  }
}

/// Nhập hoặc sửa một hồ sơ. Trả `true` khi đã lưu.
class StayGuestForm extends StatefulWidget {
  const StayGuestForm({super.key, required this.save, this.initial});

  final Map<String, String?>? initial;
  final Future<void> Function(Map<String, String?> profile) save;

  @override
  State<StayGuestForm> createState() => _StayGuestFormState();
}

class _StayGuestFormState extends State<StayGuestForm> {
  static const _textFields = [
    'fullName',
    'birthDate',
    'documentNumber',
    'nationality',
    'address',
    'phone',
  ];
  static const _hints = {
    'birthDate': 'YYYY-MM-DD',
    'nationality': 'Mã 2 chữ cái, vd VN',
  };

  late final Map<String, TextEditingController> _controllers = {
    for (final f in _textFields)
      f: TextEditingController(text: widget.initial?[f] ?? ''),
  };
  late String? _gender = widget.initial?['gender'];
  late String? _documentType = widget.initial?['documentType'];
  String? _error;
  bool _busy = false;

  /// Lần lưu trước chưa rõ kết quả (mất mạng, phản hồi sai dạng): máy chủ có thể
  /// đã ghi. Khoá Lưu để không nhập trùng; đóng form thì danh sách tải lại.
  bool _outcomeUnknown = false;

  static const _unknownHint =
      ' Chưa rõ hồ sơ đã được lưu hay chưa. Bấm Huỷ để tải lại danh sách và '
      'kiểm tra trước khi nhập lại.';

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final profile = <String, String?>{
      for (final f in _textFields)
        f: _controllers[f]!.text.trim().isEmpty
            ? null
            : _controllers[f]!.text.trim(),
      'gender': _gender,
      'documentType': _documentType,
    };
    try {
      await widget.save(profile);
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (error) {
      if (mounted) {
        setState(() {
          _outcomeUnknown = error.outcomeUnknown;
          _error = error.outcomeUnknown
              ? error.message + _unknownHint
              : error.message;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _field(String f) => TextField(
    key: ValueKey('stay-guest-$f'),
    controller: _controllers[f],
    // Khớp giới hạn của máy chủ (`stay-guest.schemas.ts`).
    // Dán quá dài thì bộ đếm báo đỏ, không cắt im lặng.
    maxLength: const {'fullName': 100, 'address': 255}[f],
    maxLengthEnforcement: MaxLengthEnforcement.none,
    keyboardType: const {
      'phone': TextInputType.phone,
      'birthDate': TextInputType.datetime,
    }[f],
    textCapitalization:
        const {
          'fullName': TextCapitalization.words,
          'nationality': TextCapitalization.characters,
        }[f] ??
        TextCapitalization.none,
    autocorrect: false,
    enableSuggestions: false,
    decoration: InputDecoration(
      labelText: stayGuestFieldLabels[f],
      helperText: _hints[f],
    ),
  );

  @override
  Widget build(BuildContext context) => PopScope(
    // Đang lưu thì không cho đóng (chạm ra ngoài, nút quay lại) để kết quả lưu
    // luôn về tới danh sách.
    canPop: !_busy,
    child: AlertDialog(
      title: Text(widget.initial == null ? 'Thêm khách' : 'Hồ sơ khách'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 8,
          children: [
            _field('fullName'),
            _field('birthDate'),
            DropdownButtonFormField<String?>(
              key: const ValueKey('stay-guest-gender'),
              initialValue: _gender,
              decoration: InputDecoration(
                labelText: stayGuestFieldLabels['gender'],
              ),
              items: const [
                DropdownMenuItem(value: null, child: Text('Chưa nhập')),
                DropdownMenuItem(value: 'male', child: Text('Nam')),
                DropdownMenuItem(value: 'female', child: Text('Nữ')),
              ],
              onChanged: (value) => setState(() => _gender = value),
            ),
            DropdownButtonFormField<String?>(
              key: const ValueKey('stay-guest-documentType'),
              initialValue: _documentType,
              decoration: InputDecoration(
                labelText: stayGuestFieldLabels['documentType'],
              ),
              items: const [
                DropdownMenuItem(value: null, child: Text('Chưa nhập')),
                DropdownMenuItem(value: 'cccd', child: Text('Căn cước')),
                DropdownMenuItem(value: 'passport', child: Text('Hộ chiếu')),
                DropdownMenuItem(value: 'other', child: Text('Khác')),
              ],
              onChanged: (value) => setState(() => _documentType = value),
            ),
            _field('documentNumber'),
            _field('nationality'),
            _field('address'),
            _field('phone'),
            if (_error case final error?)
              Text(
                error,
                key: const ValueKey('stay-guest-form-error'),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('stay-guest-cancel'),
          onPressed: _busy ? null : () => Navigator.pop(context, false),
          child: const Text('Huỷ'),
        ),
        FilledButton(
          key: const ValueKey('stay-guest-save'),
          onPressed: _busy || _outcomeUnknown ? null : _save,
          child: const Text('Lưu'),
        ),
      ],
    ),
  );
}
