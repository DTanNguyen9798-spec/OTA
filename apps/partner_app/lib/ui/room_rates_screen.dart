import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/api_client.dart';
import '../data/payments_api.dart' show priceChanged;
import '../data/room_rates_api.dart';
import 'format.dart';
import 'rate_rules_screen.dart';

/// Bảng giá thường theo hạng phòng. Mọi nhân viên xem được; chỉ chủ và quản lý
/// sửa được (máy chủ cũng chặn).
class RoomRatesScreen extends StatefulWidget {
  const RoomRatesScreen({
    super.key,
    required this.api,
    required this.canManage,
  });

  final RoomRatesApi api;
  final bool canManage;

  @override
  State<RoomRatesScreen> createState() => _RoomRatesScreenState();
}

class _RoomRatesScreenState extends State<RoomRatesScreen> {
  List<RoomTypeRate>? _rates;

  /// Lỗi lần tải gần nhất.
  String? _error;

  /// Đang lưu giá hoặc tên hạng.
  bool _busy = false;

  /// Đang tải danh sách.
  bool _loading = false;

  /// Giá đang hiện có thể không phải mới nhất (tải lại lỗi, hoặc lưu chưa rõ
  /// kết quả). Khoá sửa cho tới khi tải lại được.
  bool _stale = false;

  /// Lần tải mới nhất; phản hồi của lần cũ hơn bị bỏ.
  int _loadSeq = 0;

  static const _badData = 'Dữ liệu từ máy chủ không đúng. Thử lại sau.';

  bool get _canEdit => !_busy && !_loading && !_stale;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final seq = ++_loadSeq;
    setState(() {
      _error = null;
      _loading = true;
    });
    String? error;
    List<RoomTypeRate>? list;
    try {
      list = await widget.api.roomRates();
    } on ApiException catch (e) {
      error = e.message;
    } on TypeError {
      error = _badData;
    } on FormatException {
      error = _badData;
    }
    if (!mounted || seq != _loadSeq) return;
    setState(() {
      _loading = false;
      if (list != null) {
        _rates = list;
        _stale = false;
      } else {
        _error = error;
        if (_rates != null) _stale = true;
      }
    });
  }

  Future<void> _fail(String title, String message) async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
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
  }

  Future<void> _edit(RoomTypeRate type) async {
    final rate = await showDialog<RoomRate>(
      context: context,
      builder: (context) => _RateDialog(type: type),
    );
    if (rate == null) return;
    await _write(
      () =>
          widget.api.updateRoomRate(type.roomTypeId, rate, expected: type.rate),
      done: 'Đã lưu giá ${type.name}',
      verb: 'lưu',
    );
  }

  Future<void> _rename(RoomTypeRate type) async {
    final name = await showDialog<String>(
      context: context,
      builder: (context) => _NameDialog(name: type.name),
    );
    if (name == null || name == type.name || !mounted || !_canEdit) return;
    String? failure;
    var reload = false;
    setState(() => _busy = true);
    try {
      final saved = await widget.api.renameRoomType(type.roomTypeId, name);
      if (mounted) {
        // Bỏ mọi phản hồi tải danh sách gửi trước lúc lưu.
        _loadSeq++;
        setState(() {
          _loading = false;
          _rates = [
            for (final t in _rates ?? const <RoomTypeRate>[])
              t.roomTypeId == type.roomTypeId
                  ? RoomTypeRate(
                      roomTypeId: t.roomTypeId,
                      code: t.code,
                      name: saved,
                      rate: t.rate,
                    )
                  : t,
          ];
        });
      }
    } on ApiException catch (e) {
      failure = e.outcomeUnknown
          ? 'Chưa biết đã đổi tên hay chưa. ${e.message}'
          : 'Chưa đổi được tên. ${e.message}';
      // Máy chủ từ chối rõ ràng thì tên cũ vẫn đúng, trừ khi hạng không còn.
      reload = e.outcomeUnknown || e.statusCode == 404;
    } on TypeError {
      failure = 'Chưa biết đã đổi tên hay chưa. $_badData';
      reload = true;
    } on FormatException {
      failure = 'Chưa biết đã đổi tên hay chưa. $_badData';
      reload = true;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(failure ?? 'Đã đổi tên hạng thành $name')),
    );
    if (reload) {
      setState(() => _stale = true);
      await _load();
    }
  }

  Future<void> _delete(RoomTypeRate type) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Xoá giá ${type.name}?'),
        content: const Text(
          'Hạng này sẽ về "Chưa có giá". Đơn đã có và chỗ đang giữ không đổi.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Huỷ'),
          ),
          FilledButton(
            key: const ValueKey('rateDeleteConfirm'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Xoá giá'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _write(
      () => widget.api.deleteRoomRate(type.roomTypeId, expected: type.rate!),
      done: 'Đã xoá giá ${type.name}',
      verb: 'xoá',
    );
  }

  /// Gửi lệnh ghi giá (lưu hoặc xoá) rồi cập nhật hạng theo kết quả máy chủ trả.
  Future<void> _write(
    Future<RoomTypeRate> Function() send, {
    required String done,
    required String verb,
  }) async {
    if (!mounted || !_canEdit) return;
    String? failure;
    var outcomeUnknown = false;
    var changedByOther = false;
    setState(() => _busy = true);
    try {
      final saved = await send();
      if (mounted) {
        // Bỏ mọi phản hồi tải danh sách gửi trước lúc lưu.
        _loadSeq++;
        setState(() {
          _loading = false;
          _rates = [
            for (final t in _rates ?? const <RoomTypeRate>[])
              t.roomTypeId == saved.roomTypeId ? saved : t,
          ];
        });
      }
    } on ApiException catch (e) {
      failure = e.message;
      outcomeUnknown = e.outcomeUnknown;
      changedByOther = e.errorCode == priceChanged;
    } on TypeError {
      // Máy chủ đã nhận nhưng trả dữ liệu lạ: chưa chắc giá đang là gì.
      failure = _badData;
      outcomeUnknown = true;
    } on FormatException {
      failure = _badData;
      outcomeUnknown = true;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (!mounted) return;
    if (failure == null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(done)));
      return;
    }
    if (!outcomeUnknown) {
      // Giá đã bị người khác đổi: khoá sửa và tải lại để lần sau sửa trên giá mới.
      if (changedByOther) setState(() => _stale = true);
      await _fail('Chưa $verb được', failure);
      if (changedByOther && mounted) await _load();
      return;
    }
    // Chưa biết máy chủ đã ghi chưa: đánh dấu giá có thể cũ, tải lại.
    setState(() => _stale = true);
    await _fail(
      'Chưa biết đã $verb hay chưa',
      '$failure\nĐang tải lại bảng giá để xem giá thật trước khi sửa tiếp.',
    );
    if (mounted) await _load();
  }

  void _openRules(RoomTypeRate type) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => RateRulesScreen(
        api: widget.api,
        types: _rates!,
        type: type,
        canManage: widget.canManage,
      ),
    ),
  );

  Widget _tile(RoomTypeRate type) {
    final rate = type.rate;
    return ListTile(
      key: ValueKey('rate-${type.roomTypeId}'),
      title: Text('${type.name} (${type.code})'),
      subtitle: Text(
        rate == null
            ? 'Chưa có giá'
            : '${rate.hourFirstHours} giờ đầu: ${formatVnd(rate.hourFirstVnd)}'
                  ' · Mỗi giờ thêm: ${formatVnd(rate.hourExtraVnd)}\n'
                  'Qua đêm: ${formatVnd(rate.nightVnd)}'
                  ' · Theo ngày: ${formatVnd(rate.dayVnd)}',
      ),
      isThreeLine: rate != null,
      trailing: widget.canManage
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (rate != null)
                  IconButton(
                    key: ValueKey('delete-${type.roomTypeId}'),
                    tooltip: 'Xoá giá',
                    onPressed: _canEdit ? () => _delete(type) : null,
                    icon: const Icon(Icons.delete_outline),
                  ),
                IconButton(
                  key: ValueKey('edit-${type.roomTypeId}'),
                  tooltip: 'Sửa giá',
                  onPressed: _canEdit ? () => _edit(type) : null,
                  icon: const Icon(Icons.edit_outlined),
                ),
              ],
            )
          : null,
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
    // Đang gửi thì không cho đóng, để lỗi (nếu có) còn chỗ hiện.
    canPop: !_busy,
    child: _screen(context),
  );

  Widget _screen(BuildContext context) {
    final rates = _rates;
    final Widget body;
    if (rates == null) {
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
      body = ListView(
        children: [
          if (_stale && !_loading)
            ListTile(
              key: const ValueKey('staleRates'),
              leading: const Icon(Icons.warning_amber),
              title: const Text(
                'Giá dưới đây có thể chưa phải mới nhất. Chưa sửa được.',
              ),
              subtitle: _error == null ? null : Text(_error!),
              trailing: TextButton(
                onPressed: _load,
                child: const Text('Thử lại'),
              ),
            ),
          if (!widget.canManage)
            const ListTile(title: Text('Chỉ chủ hoặc quản lý sửa được.')),
          if (rates.isEmpty)
            const ListTile(title: Text('Chưa có hạng phòng nào.')),
          for (final t in rates) ...[
            _tile(t),
            Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.only(left: 8),
                child: Wrap(
                  children: [
                    TextButton.icon(
                      key: ValueKey('rules-${t.roomTypeId}'),
                      onPressed: _busy ? null : () => _openRules(t),
                      icon: const Icon(Icons.event_note_outlined),
                      label: const Text('Giá riêng'),
                    ),
                    if (widget.canManage)
                      TextButton.icon(
                        key: ValueKey('rename-${t.roomTypeId}'),
                        onPressed: _canEdit ? () => _rename(t) : null,
                        icon: const Icon(Icons.drive_file_rename_outline),
                        label: const Text('Đổi tên'),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ],
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text('Bảng giá phòng'),
        actions: [
          IconButton(
            key: const ValueKey('reloadRates'),
            tooltip: 'Tải lại',
            onPressed: _busy || _loading ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: Column(
        children: [
          if (_busy || (_loading && rates != null))
            const LinearProgressIndicator(),
          Expanded(child: body),
        ],
      ),
    );
  }
}

/// Nhập tên mới của hạng. Chỉ trả về tên đã cắt khoảng trắng và không rỗng.
class _NameDialog extends StatefulWidget {
  const _NameDialog({required this.name});

  final String name;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final _name = TextEditingController(text: widget.name);
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Nhập tên hạng phòng');
      return;
    }
    Navigator.pop(context, name);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Đổi tên hạng phòng'),
    content: TextField(
      key: const ValueKey('typeName'),
      controller: _name,
      autofocus: true,
      // Giống `displayNameSchema` của backend.
      maxLength: 100,
      decoration: InputDecoration(labelText: 'Tên hạng', errorText: _error),
      onSubmitted: (_) => _submit(),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Huỷ'),
      ),
      FilledButton(
        key: const ValueKey('renameSubmit'),
        onPressed: _submit,
        child: const Text('Lưu'),
      ),
    ],
  );
}

/// Sửa đủ năm trường của một hạng. Chỉ trả về giá đã nằm trong giới hạn backend.
class _RateDialog extends StatefulWidget {
  const _RateDialog({required this.type});

  final RoomTypeRate type;

  @override
  State<_RateDialog> createState() => _RateDialogState();
}

class _RateDialogState extends State<_RateDialog> {
  late final _hours = TextEditingController(
    text: _text(widget.type.rate?.hourFirstHours),
  );
  late final _hourFirst = TextEditingController(
    text: _text(widget.type.rate?.hourFirstVnd),
  );
  late final _hourExtra = TextEditingController(
    text: _text(widget.type.rate?.hourExtraVnd),
  );
  late final _night = TextEditingController(
    text: _text(widget.type.rate?.nightVnd),
  );
  late final _day = TextEditingController(
    text: _text(widget.type.rate?.dayVnd),
  );
  final _errors = <String, String>{};

  static String _text(int? v) => v == null ? '' : '$v';

  @override
  void dispose() {
    _hours.dispose();
    _hourFirst.dispose();
    _hourExtra.dispose();
    _night.dispose();
    _day.dispose();
    super.dispose();
  }

  int? _check(
    String key,
    TextEditingController c,
    ({int min, int max}) limit,
    String message,
  ) {
    final v = int.tryParse(c.text.trim());
    if (v == null || v < limit.min || v > limit.max) {
      _errors[key] = message;
      return null;
    }
    return v;
  }

  void _submit() {
    _errors.clear();
    final h = roomRateLimits.hourFirstHours;
    final m = roomRateLimits.vnd;
    final money = 'Từ ${formatVnd(m.min)} đến ${formatVnd(m.max)}';
    final hours = _check(
      'hourFirstHours',
      _hours,
      h,
      'Từ ${h.min} đến ${h.max}',
    );
    final first = _check('hourFirstVnd', _hourFirst, m, money);
    final extra = _check('hourExtraVnd', _hourExtra, m, money);
    final night = _check('nightVnd', _night, m, money);
    final day = _check('dayVnd', _day, m, money);
    if (_errors.isNotEmpty) {
      setState(() {});
      return;
    }
    Navigator.pop(
      context,
      RoomRate(
        hourFirstHours: hours!,
        hourFirstVnd: first!,
        hourExtraVnd: extra!,
        nightVnd: night!,
        dayVnd: day!,
      ),
    );
  }

  Widget _field(String key, TextEditingController c, String label) => TextField(
    key: ValueKey(key),
    controller: c,
    keyboardType: TextInputType.number,
    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
    decoration: InputDecoration(labelText: label, errorText: _errors[key]),
  );

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Giá ${widget.type.name}'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _field('hourFirstHours', _hours, 'Số giờ của gói giờ đầu'),
          _field('hourFirstVnd', _hourFirst, 'Giá gói giờ đầu (đ)'),
          _field('hourExtraVnd', _hourExtra, 'Giá mỗi giờ thêm (đ)'),
          _field('nightVnd', _night, 'Giá qua đêm (đ)'),
          _field('dayVnd', _day, 'Giá theo ngày (đ)'),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Huỷ'),
      ),
      FilledButton(
        key: const ValueKey('rateSubmit'),
        onPressed: _submit,
        child: const Text('Lưu'),
      ),
    ],
  );
}
