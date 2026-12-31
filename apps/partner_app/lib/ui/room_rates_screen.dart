import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/api_client.dart';
import '../data/payments_api.dart' show priceChanged;
import '../data/room_rates_api.dart';
import 'discard_guard.dart';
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

  /// Đang lưu giá.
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
    final loaded = list; // né lỗi dart2js, xem apps/README.md
    if (!mounted || seq != _loadSeq) return;
    setState(() {
      _loading = false;
      if (loaded != null) {
        _rates = loaded;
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

  Future<void> _delete(RoomTypeRate type) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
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

  /// Một hạng một thẻ, các giá cùng vị trí để dễ so giữa các hạng.
  Widget _card(RoomTypeRate type) {
    final rate = type.rate;
    final theme = Theme.of(context);
    String? price(int? vnd) => vnd == null ? null : formatVnd(vnd);
    return Card(
      key: ValueKey('rate-${type.roomTypeId}'),
      margin: const EdgeInsets.fromLTRB(12, 6, 12, 6),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      '${type.name} (${type.code})',
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                ),
                if (widget.canManage && rate != null)
                  IconButton(
                    key: ValueKey('delete-${type.roomTypeId}'),
                    tooltip: 'Xoá giá',
                    onPressed: _canEdit ? () => _delete(type) : null,
                    icon: const Icon(Icons.delete_outline),
                  ),
                if (widget.canManage)
                  IconButton(
                    key: ValueKey('edit-${type.roomTypeId}'),
                    tooltip: 'Sửa giá',
                    onPressed: _canEdit ? () => _edit(type) : null,
                    icon: const Icon(Icons.edit_outlined),
                  ),
              ],
            ),
            if (rate == null)
              Text(
                'Chưa có giá',
                style: TextStyle(color: theme.colorScheme.error),
              ),
            Padding(
              padding: const EdgeInsets.only(top: 4, right: 8),
              child: LayoutBuilder(
                builder: (context, box) {
                  final columns = box.maxWidth >= 560 ? 4 : 2;
                  final width =
                      (box.maxWidth - 8 * (columns - 1)) / columns - 0.01;
                  return Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final (label, value) in [
                        (
                          rate == null
                              ? 'Giờ đầu'
                              : '${rate.hourFirstHours} giờ đầu',
                          price(rate?.hourFirstVnd),
                        ),
                        ('Mỗi giờ thêm', price(rate?.hourExtraVnd)),
                        ('Qua đêm', price(rate?.nightVnd)),
                        ('Theo ngày', price(rate?.dayVnd)),
                      ])
                        SizedBox(width: width, child: _price(label, value)),
                    ],
                  );
                },
              ),
            ),
            TextButton.icon(
              key: ValueKey('rules-${type.roomTypeId}'),
              onPressed: _busy ? null : () => _openRules(type),
              icon: const Icon(Icons.event_note_outlined),
              label: const Text('Giá riêng'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _price(String label, String? value) {
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: text.labelMedium),
        // Số quá dài so với ô thì thu nhỏ, không xuống dòng hay cắt.
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            value ?? 'Chưa đặt',
            style: value == null
                ? text.bodyLarge
                : text.titleLarge?.copyWith(
                    fontWeight: FontWeight.bold,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
          ),
        ),
      ],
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
          for (final t in rates) _card(t),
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

  late final _fields = [_hours, _hourFirst, _hourExtra, _night, _day];
  late final List<String> _initial = [for (final c in _fields) c.text];

  bool get _dirty {
    for (var i = 0; i < _fields.length; i++) {
      if (_fields[i].text != _initial[i]) return true;
    }
    return false;
  }

  @override
  void initState() {
    super.initState();
    // Chụp số lúc mở, trước khi người dùng gõ.
    _initial;
  }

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
  Widget build(BuildContext context) => DiscardGuard(
    isDirty: () => _dirty,
    listenable: Listenable.merge(_fields),
    child: _form(context),
  );

  Widget _form(BuildContext context) => AlertDialog(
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
        onPressed: () => Navigator.maybePop(context),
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
