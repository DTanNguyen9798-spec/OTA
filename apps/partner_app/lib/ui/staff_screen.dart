import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/api_client.dart';
import '../data/front_desk_store.dart';
import '../data/session.dart';
import '../data/staff_api.dart';
import 'desk_action.dart';
import 'pop_block.dart';

/// Quản lý tài khoản nhân viên. Chủ quản lý mọi vai trò, quản lý chỉ quản lý
/// lễ tân; không tự sửa tài khoản mình ở đây. Máy chủ vẫn kiểm lại quyền.
/// Mật khẩu tạm chỉ hiện trong hộp thoại một lần: không ghi log, không giữ lại.
/// Chủ thấy thêm công tắc quyền duyệt ở từng nhân viên không phải Chủ.
class StaffScreen extends StatefulWidget {
  const StaffScreen({super.key, required this.api, required this.me});

  final StaffApi api;

  /// Người đang đăng nhập.
  final Staff me;

  @override
  State<StaffScreen> createState() => _StaffScreenState();
}

class _StaffScreenState extends State<StaffScreen> {
  List<StaffAccount>? _list;
  String? _error;
  bool _busy = false;

  /// Lần `_run` gần nhất lỗi mà chưa biết máy chủ đã làm chưa.
  bool _outcomeUnknown = false;

  /// Lần tải mới nhất, và số lần [_replace]: danh sách đọc trước khi một tài khoản
  /// vừa đổi thì đọc lại, không đè bản cũ lên.
  int _loadSeq = 0;
  int _edits = 0;

  static const _badData = 'Dữ liệu từ máy chủ không đúng. Thử lại sau.';
  static const _unknownReloaded =
      '\n\nChưa rõ máy chủ đã làm chưa. Danh sách đã được tải lại, '
      'kiểm tra trước khi làm lại.';
  static const _unknownNotReloaded =
      '\n\nChưa rõ máy chủ đã làm chưa, và tải lại danh sách cũng không '
      'được. Tải lại khi có mạng rồi kiểm tra trước khi làm lại.';

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// true khi tải được. Lỗi lúc đã có danh sách thì hiện dòng báo phía trên,
  /// danh sách cũ vẫn giữ.
  Future<bool> _load() async {
    final seq = ++_loadSeq;
    setState(() => _error = null);
    String? error;
    try {
      List<StaffAccount> list;
      int edits;
      do {
        edits = _edits;
        list = await widget.api.list();
      } while (mounted && seq == _loadSeq && edits != _edits);
      if (mounted && seq == _loadSeq) setState(() => _list = list);
    } on ApiException catch (e) {
      error = e.message;
    } on TypeError {
      error = _badData;
    } on FormatException {
      error = _badData;
    }
    final message = error; // né lỗi dart2js, xem apps/README.md
    if (message != null && mounted && seq == _loadSeq) {
      setState(() => _error = message);
    }
    return message == null && seq == _loadSeq;
  }

  /// Chạy thao tác, báo lỗi bằng hộp thoại. Lỗi chưa rõ kết quả thì tải lại
  /// danh sách để lễ tân thấy đúng trước khi bấm lại.
  /// [unknownHint] thêm vào lời báo khi chưa rõ kết quả.
  Future<bool> _run(
    Future<void> Function() action, {
    String unknownHint = '',
  }) async {
    String? failure;
    _outcomeUnknown = false;
    setState(() => _busy = true);
    try {
      await action();
    } on ApiException catch (e) {
      failure = e.message;
      _outcomeUnknown = e.outcomeUnknown;
    } on TypeError {
      // Máy chủ trả 2xx nhưng sai dạng: có thể đã làm rồi.
      failure = _badData;
      _outcomeUnknown = true;
    } on FormatException {
      failure = _badData;
      _outcomeUnknown = true;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (failure == null) return true;
    if (!mounted) return false;
    if (_outcomeUnknown) {
      final reloaded = await _load();
      failure +=
          (reloaded ? _unknownReloaded : _unknownNotReloaded) + unknownHint;
    }
    if (mounted) await _fail(failure);
    return false;
  }

  Future<void> _fail(String message) =>
      runDeskAction(context, () async => throw FrontDeskException(message));

  void _replace(StaffAccount updated) {
    final list = _list;
    if (!mounted || list == null) return;
    _edits++;
    setState(() {
      _list = [for (final s in list) s.id == updated.id ? updated : s];
    });
  }

  List<String> get _assignableRoles =>
      staffRoles.where(widget.me.canManageRole).toList();

  Future<void> _create() async {
    final input = await showDialog<_StaffInput>(
      context: context,
      builder: (_) => _StaffDialog(roles: _assignableRoles),
    );
    if (input == null || !mounted) return;
    String? password;
    final ok = await _run(() async {
      final result = await widget.api.create(
        code: input.code,
        displayName: input.displayName,
        role: input.role,
      );
      password = result.temporaryPassword;
    }, unknownHint: _createUnknownHint(input.code));
    if (!ok || !mounted) return;
    // Hiện mật khẩu trước: tải lại trước thì thoát màn lúc chờ là mất mật khẩu.
    await _showPassword(input.code, password!);
    if (mounted) await _load();
  }

  /// Thêm mà chưa rõ kết quả: mật khẩu tạm (nếu đã tạo) đã mất, không lấy lại được.
  static String _createUnknownHint(String code) =>
      '\n\nNếu đã có $code trong danh sách thì tài khoản đã được tạo nhưng '
      'không nhận được mật khẩu tạm: chọn "Đặt lại mật khẩu" cho $code '
      'để lấy mật khẩu mới.';

  /// Đặt lại mà chưa rõ kết quả: mật khẩu cũ có thể đã hết dùng.
  static String _resetUnknownHint(String code) =>
      '\n\nMật khẩu của $code có thể đã được đặt lại mà không nhận được '
      'mật khẩu tạm: chọn "Đặt lại mật khẩu" cho $code lần nữa để lấy '
      'mật khẩu mới.';

  Future<void> _edit(StaffAccount s) async {
    final input = await showDialog<_StaffInput>(
      context: context,
      builder: (_) => _StaffDialog(roles: _assignableRoles, current: s),
    );
    if (input == null || !mounted) return;
    final name = input.displayName == s.displayName ? null : input.displayName;
    final role = input.role == s.role ? null : input.role;
    if (name == null && role == null) return;
    if (role != null) {
      final sure = await confirmAction(
        context,
        title: 'Đổi vai trò?',
        body: '${s.code} sẽ bị đăng xuất khỏi mọi máy.${_losesApprovals(s)}',
        action: 'Đổi',
      );
      if (!sure || !mounted) return;
    }
    await _runOwnerPassword(
      s,
      () async => _replace(
        await widget.api.update(s.id, displayName: name, role: role),
      ),
      what: 'đổi vai trò',
    );
  }

  /// Chạy [action]; máy chủ đòi mật khẩu do Chủ đặt thì hỏi, đặt lại rồi chạy lại.
  /// [what] là việc đang làm, để ghi vào hộp xác nhận.
  Future<void> _runOwnerPassword(
    StaffAccount s,
    Future<void> Function() action, {
    required String what,
  }) async {
    var needsReset = false;
    await _run(() async {
      try {
        await action();
      } on ApiException catch (error) {
        if (error.errorCode != ownerPasswordResetRequired) rethrow;
        needsReset = true;
      }
    });
    if (!needsReset || !mounted) return;
    final sure = await confirmAction(
      context,
      title: 'Đặt lại mật khẩu ${s.code} trước?',
      body:
          'Người khác có thể đang biết mật khẩu của ${s.code}, nên Chủ phải tự '
          'đặt lại rồi mới $what được. ${s.code} bị đăng xuất khỏi mọi '
          'máy và phải đổi mật khẩu ở lần đăng nhập tới. Đưa mật khẩu tạm trực '
          'tiếp cho ${s.code}, không qua người khác.',
      action: 'Đặt lại và $what',
    );
    if (!sure || !mounted || !await _doReset(s) || !mounted) return;
    final ok = await _run(action);
    // Mật khẩu đã đặt lại dù việc sau chưa xong: tải lại cho đúng trạng thái.
    if (!ok && mounted) await _load();
  }

  Future<void> _toggleActive(StaffAccount s) async {
    final lock = s.isActive;
    final sure = await confirmAction(
      context,
      title: lock ? 'Khoá tài khoản ${s.code}?' : 'Mở khoá ${s.code}?',
      body: lock
          ? 'Người này bị đăng xuất khỏi mọi máy và không đăng nhập được '
                'nữa.${_losesApprovals(s)}'
          : 'Người này đăng nhập lại được bằng mật khẩu đang có.',
      action: lock ? 'Khoá' : 'Mở khoá',
    );
    if (!sure || !mounted) return;
    await _run(
      () async => _replace(await widget.api.update(s.id, isActive: !lock)),
    );
  }

  /// Đổi vai trò, khoá, hoặc người không phải Chủ đặt lại mật khẩu thì máy chủ
  /// thu mọi quyền duyệt đã cấp.
  static String _losesApprovals(StaffAccount s) => s.permissions.isEmpty
      ? ''
      : '\nQuyền duyệt đã cấp (${s.permissions.map(permissionLabel).join(', ')}) '
            'sẽ bị thu, muốn giữ thì cấp lại.';

  /// Cấp phải xác nhận; thu thì làm ngay (bớt quyền, có hiệu lực tức thì).
  Future<void> _setPermission(
    StaffAccount s,
    String permission,
    bool granted,
  ) async {
    if (granted) {
      final sure = await confirmAction(
        context,
        title: 'Cấp quyền "${permissionLabel(permission)}" cho ${s.code}?',
        body:
            'Từ giờ ${s.code} duyệt được như Chủ ở việc này. Thu lại lúc nào '
            'cũng được, có hiệu lực ngay. Việc cấp, thu được ghi nhật ký.',
        action: 'Cấp quyền',
      );
      if (!sure || !mounted) return;
    }
    await _runOwnerPassword(
      s,
      () async => _replace(
        await widget.api.setPermission(s.id, permission, granted: granted),
      ),
      what: 'cấp quyền',
    );
  }

  Future<void> _resetPassword(StaffAccount s) async {
    final sure = await confirmAction(
      context,
      title: 'Đặt lại mật khẩu ${s.code}?',
      body:
          'Mật khẩu cũ hết dùng, người này bị đăng xuất khỏi mọi máy và phải '
          'đổi mật khẩu ở lần đăng nhập tới.'
          // Chủ đặt lại thì máy chủ giữ quyền; người khác đặt lại thì thu.
          '${widget.me.role == 'owner' ? '' : _losesApprovals(s)}',
      action: 'Đặt lại',
    );
    if (!sure || !mounted) return;
    if (await _doReset(s) && mounted) await _load();
  }

  /// Đặt lại và hiện mật khẩu tạm; `false` nếu máy chủ không làm được.
  Future<bool> _doReset(StaffAccount s) async {
    String? password;
    final ok = await _run(
      () async => password = await widget.api.resetPassword(s.id),
      unknownHint: _resetUnknownHint(s.code),
    );
    if (!ok || !mounted) return false;
    await _showPassword(s.code, password!);
    return true;
  }

  Future<void> _revokeSessions(StaffAccount s) async {
    final sure = await confirmAction(
      context,
      title: 'Đăng xuất ${s.code} khỏi mọi máy?',
      body: 'Người này phải đăng nhập lại.',
      action: 'Đăng xuất',
    );
    if (!sure || !mounted) return;
    int? count;
    final ok = await _run(
      () async => count = await widget.api.revokeSessions(s.id),
    );
    if (ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Đã đăng xuất $count phiên của ${s.code}')),
      );
    }
  }

  /// Mật khẩu chỉ nằm trong hộp thoại này; đóng là mất.
  Future<void> _showPassword(String code, String password) => showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) {
      setPopBlockReason(
        context,
        'Ghi lại mật khẩu tạm, bấm "Đã ghi lại" rồi bấm lại',
      );
      return PopScope(
        // Chỉ đóng bằng "Đã ghi lại".
        canPop: false,
        child: _passwordDialog(context, code, password),
      );
    },
  );

  Widget _passwordDialog(BuildContext context, String code, String password) =>
      AlertDialog(
        scrollable: true,
        title: Text('Mật khẩu tạm của $code'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 12,
          children: [
            SelectableText(
              password,
              key: const ValueKey('temporaryPassword'),
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const Text(
              'Chỉ hiện một lần. Đưa tận tay người dùng; họ phải đổi ở lần '
              'đăng nhập đầu. Quên thì đặt lại mật khẩu.',
            ),
          ],
        ),
        actions: [
          FilledButton(
            key: const ValueKey('passwordDone'),
            onPressed: () => Navigator.pop(context),
            child: const Text('Đã ghi lại'),
          ),
        ],
      );

  Widget _tile(StaffAccount s) {
    final isMe = s.id == widget.me.id;
    final canManage = !isMe && widget.me.canManageRole(s.role);
    final notes = [
      roleLabel(s.role),
      if (!s.isActive) 'đã khoá',
      if (s.mustChangePassword) 'chưa đổi mật khẩu tạm',
      if (isMe) 'bạn',
    ];
    final tile = ListTile(
      key: ValueKey('staff-${s.id}'),
      leading: Icon(s.isActive ? Icons.person : Icons.person_off),
      title: Text('${s.code} · ${s.displayName}'),
      subtitle: Text(notes.join(' · ')),
      trailing: canManage
          ? PopupMenuButton<String>(
              key: ValueKey('menu-${s.id}'),
              enabled: !_busy,
              tooltip: 'Thao tác',
              onSelected: (value) => switch (value) {
                'edit' => _edit(s),
                'active' => _toggleActive(s),
                'reset' => _resetPassword(s),
                _ => _revokeSessions(s),
              },
              itemBuilder: (_) => [
                const PopupMenuItem(
                  value: 'edit',
                  child: Text('Sửa tên, vai trò'),
                ),
                PopupMenuItem(
                  value: 'active',
                  child: Text(s.isActive ? 'Khoá tài khoản' : 'Mở khoá'),
                ),
                const PopupMenuItem(
                  value: 'reset',
                  child: Text('Đặt lại mật khẩu'),
                ),
                const PopupMenuItem(
                  value: 'revoke',
                  child: Text('Đăng xuất mọi máy'),
                ),
              ],
            )
          : null,
    );
    // Chủ luôn có mọi quyền duyệt; chỉ Chủ cấp, thu cho người khác.
    if (!widget.me.canGrantApprovals || isMe || s.role == 'owner') return tile;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        tile,
        for (final permission in staffPermissions)
          SwitchListTile(
            key: ValueKey('perm-${s.id}-$permission'),
            dense: true,
            contentPadding: const EdgeInsets.only(left: 72, right: 16),
            title: Text(permissionLabel(permission)),
            subtitle: s.isActive ? null : const Text('Mở khoá rồi mới cấp'),
            value: s.permissions.contains(permission),
            // Tài khoản khoá: không cấp được, nhưng vẫn thu được.
            onChanged:
                _busy || (!s.isActive && !s.permissions.contains(permission))
                ? null
                : (on) => _setPermission(s, permission, on),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
    // Đang gửi thì không cho đóng: mất kết quả và mật khẩu tạm.
    canPop: !_busy,
    child: _screen(context),
  );

  Widget _screen(BuildContext context) {
    final list = _list;
    final Widget body;
    if (list == null) {
      body = Center(
        child: _error == null
            ? const CircularProgressIndicator()
            : Column(
                mainAxisSize: MainAxisSize.min,
                spacing: 12,
                children: [
                  Text(_error!, textAlign: TextAlign.center),
                  FilledButton(onPressed: _load, child: const Text('Thử lại')),
                ],
              ),
      );
    } else {
      body = RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          children: [
            if (_error != null)
              ListTile(
                key: const ValueKey('reloadError'),
                leading: const Icon(Icons.cloud_off),
                title: const Text('Chưa tải lại được, đang hiện danh sách cũ'),
                subtitle: Text(_error!),
                trailing: TextButton(
                  onPressed: _load,
                  child: const Text('Thử lại'),
                ),
              ),
            if (widget.me.role == 'manager')
              const ListTile(
                leading: Icon(Icons.info_outline),
                title: Text('Quản lý chỉ thêm và sửa được tài khoản lễ tân.'),
              ),
            for (final s in list) _tile(s),
            if (list.isEmpty) const ListTile(title: Text('Chưa có nhân viên.')),
          ],
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Nhân viên')),
      floatingActionButton: list == null
          ? null
          : FloatingActionButton.extended(
              key: const ValueKey('addStaff'),
              onPressed: _busy ? null : _create,
              icon: const Icon(Icons.person_add),
              label: const Text('Thêm'),
            ),
      body: Column(
        children: [
          if (_busy) const LinearProgressIndicator(),
          Expanded(child: body),
        ],
      ),
    );
  }
}

typedef _StaffInput = ({String code, String displayName, String role});

/// Thêm mới ([current] null) hoặc sửa tên, vai trò. Mã không sửa được.
class _StaffDialog extends StatefulWidget {
  const _StaffDialog({required this.roles, this.current});

  final List<String> roles;
  final StaffAccount? current;

  @override
  State<_StaffDialog> createState() => _StaffDialogState();
}

class _StaffDialogState extends State<_StaffDialog> {
  late final _code = TextEditingController(text: widget.current?.code);
  late final _name = TextEditingController(text: widget.current?.displayName);
  late String _role =
      widget.current?.role ??
      (widget.roles.contains('receptionist')
          ? 'receptionist'
          : widget.roles.first);

  /// Giống `codeSchema` của backend.
  static final _codePattern = RegExp(r'^[A-Z][A-Z0-9]{1,15}$');

  @override
  void dispose() {
    _code.dispose();
    _name.dispose();
    super.dispose();
  }

  String get _codeValue => _code.text.trim().toUpperCase();

  bool get _ready =>
      _codePattern.hasMatch(_codeValue) &&
      _name.text.trim().isNotEmpty &&
      _name.text.trim().length <= 100;

  @override
  Widget build(BuildContext context) {
    final editing = widget.current != null;
    final codeText = _code.text.trim();
    return AlertDialog(
      // Bàn phím mở trên điện thoại thì cuộn được, không tràn.
      scrollable: true,
      title: Text(editing ? 'Sửa ${widget.current!.code}' : 'Thêm nhân viên'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            key: const ValueKey('staffCode'),
            controller: _code,
            enabled: !editing,
            maxLength: 16,
            textCapitalization: TextCapitalization.characters,
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp('[A-Za-z0-9]')),
            ],
            decoration: InputDecoration(
              labelText: 'Mã nhân viên',
              helperText: 'Để đăng nhập. 2-16 chữ hoặc số, bắt đầu bằng chữ',
              errorText:
                  codeText.isNotEmpty && !_codePattern.hasMatch(_codeValue)
                  ? 'Mã chưa đúng dạng'
                  : null,
            ),
            onChanged: (_) => setState(() {}),
          ),
          TextField(
            key: const ValueKey('staffName'),
            controller: _name,
            maxLength: 100,
            decoration: const InputDecoration(labelText: 'Tên hiển thị'),
            onChanged: (_) => setState(() {}),
          ),
          DropdownButtonFormField<String>(
            key: const ValueKey('staffRole'),
            initialValue: _role,
            decoration: const InputDecoration(labelText: 'Vai trò'),
            items: [
              for (final r in widget.roles)
                DropdownMenuItem(value: r, child: Text(roleLabel(r))),
            ],
            onChanged: (r) => setState(() => _role = r ?? _role),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Huỷ'),
        ),
        FilledButton(
          key: const ValueKey('staffSubmit'),
          onPressed: _ready
              ? () => Navigator.pop<_StaffInput>(context, (
                  code: _codeValue,
                  displayName: _name.text.trim(),
                  role: _role,
                ))
              : null,
          child: Text(editing ? 'Lưu' : 'Thêm'),
        ),
      ],
    );
  }
}
