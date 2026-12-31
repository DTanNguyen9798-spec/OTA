import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/api_client.dart';
import '../data/hotel_time.dart';
import '../data/room_rates_api.dart';
import 'discard_guard.dart';
import 'format.dart';

const rateRulesNote =
    'Tính theo giờ nhận phòng. Giá theo ngày cụ thể thắng giá theo thứ và '
    'khung giờ. Chỉ áp cho giá app Khách. Muốn phủ cả đêm (khách vào sau '
    '0 giờ) thì khai khung qua nửa đêm, ví dụ 22:00-06:00.';

const _weekdayLabels = ['T2', 'T3', 'T4', 'T5', 'T6', 'T7', 'CN'];

String _two(int n) => n.toString().padLeft(2, '0');

/// "2026-12-31" -> "31/12/2026".
String _showDate(String iso) => iso.split('-').reversed.join('/');

/// Điều kiện áp dụng, ví dụ "T7, CN · 22:00–02:00 (qua đêm)".
String describeRateRule(RateRuleInput rule) => [
  if (rule.dateFrom != null && rule.dateTo != null)
    '${_showDate(rule.dateFrom!)} – ${_showDate(rule.dateTo!)}',
  if (rule.weekdays != null)
    rule.weekdays!.map((d) => _weekdayLabels[d - 1]).join(', '),
  if (rule.timeFrom != null && rule.timeTo != null)
    '${rule.timeFrom}–${rule.timeTo}'
        '${rule.timeTo!.compareTo(rule.timeFrom!) < 0 ? ' (qua đêm)' : ''}',
].join(' · ');

/// Giá riêng của một hạng. Mọi nhân viên xem được; chỉ chủ và quản lý thêm, sửa,
/// xoá (máy chủ cũng chặn).
class RateRulesScreen extends StatefulWidget {
  const RateRulesScreen({
    super.key,
    required this.api,
    required this.types,
    required this.type,
    required this.canManage,
  });

  final RoomRatesApi api;

  /// Mọi hạng, để chọn trong form.
  final List<RoomTypeRate> types;

  /// Hạng đang xem.
  final RoomTypeRate type;
  final bool canManage;

  @override
  State<RateRulesScreen> createState() => _RateRulesScreenState();
}

class _RateRulesScreenState extends State<RateRulesScreen> {
  List<RateRule>? _rules;
  String? _error;
  bool _busy = false;
  bool _loading = false;

  /// Danh sách đang hiện có thể không phải mới nhất: khoá sửa tới khi tải lại được.
  bool _stale = false;
  int _loadSeq = 0;

  static const _badData = 'Dữ liệu từ máy chủ không đúng. Thử lại sau.';

  bool get _canEdit => !_busy && !_loading && !_stale && _rules != null;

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
    List<RateRule>? list;
    try {
      list = await widget.api.rateRules();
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
        _rules = loaded;
        _stale = false;
      } else {
        _error = error;
        if (_rules != null) _stale = true;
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

  Future<void> _edit(RateRule? rule) async {
    final input = await showDialog<RateRuleInput>(
      context: context,
      builder: (context) =>
          _RuleDialog(types: widget.types, type: widget.type, rule: rule),
    );
    if (input == null) return;
    await _write(
      () => rule == null
          ? widget.api.createRateRule(input)
          : widget.api.updateRateRule(
              rule.id,
              input,
              expectedUpdatedAt: rule.updatedAt,
            ),
      done: 'Đã lưu giá riêng ${input.name}',
      verb: 'lưu',
    );
  }

  Future<void> _delete(RateRule rule) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text('Xoá giá riêng ${rule.name}?'),
        content: const Text('Đơn đã có và chỗ đang giữ không đổi.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Huỷ'),
          ),
          FilledButton(
            key: const ValueKey('ruleDeleteConfirm'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Xoá'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _write(
      () =>
          widget.api.deleteRateRule(rule.id, expectedUpdatedAt: rule.updatedAt),
      done: 'Đã xoá giá riêng ${rule.name}',
      verb: 'xoá',
    );
  }

  /// Gửi lệnh ghi rồi tải lại danh sách.
  Future<void> _write(
    Future<void> Function() send, {
    required String done,
    required String verb,
  }) async {
    if (!mounted || !_canEdit) return;
    String? failure;
    var outcomeUnknown = false;
    var outdated = false;
    setState(() => _busy = true);
    try {
      await send();
    } on ApiException catch (e) {
      failure = e.message;
      outcomeUnknown = e.outcomeUnknown;
      outdated =
          e.errorCode == rateRuleChanged ||
          e.errorCode == 'rate_rule_not_found' ||
          e.errorCode == 'room_type_not_found';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (!mounted) return;
    if (failure == null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(done)));
      await _load();
      return;
    }
    if (outcomeUnknown) {
      setState(() => _stale = true);
      await _fail(
        'Chưa biết đã $verb hay chưa',
        '$failure\nĐang tải lại để xem giá riêng thật trước khi sửa tiếp.',
      );
    } else {
      if (outdated) setState(() => _stale = true);
      await _fail('Chưa $verb được', failure);
      if (!outdated) return;
    }
    if (mounted) await _load();
  }

  Widget _tile(RateRule rule) {
    final rate = rule.rate;
    return ListTile(
      key: ValueKey('rule-${rule.id}'),
      title: Text(rule.name),
      subtitle: Text(
        '${describeRateRule(rule)}\n'
        '${rate.hourFirstHours} giờ đầu: ${formatVnd(rate.hourFirstVnd)}'
        ' · Mỗi giờ thêm: ${formatVnd(rate.hourExtraVnd)}\n'
        'Qua đêm: ${formatVnd(rate.nightVnd)}'
        ' · Theo ngày: ${formatVnd(rate.dayVnd)}',
      ),
      trailing: widget.canManage
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  key: ValueKey('deleteRule-${rule.id}'),
                  tooltip: 'Xoá giá riêng',
                  onPressed: _canEdit ? () => _delete(rule) : null,
                  icon: const Icon(Icons.delete_outline),
                ),
                IconButton(
                  key: ValueKey('editRule-${rule.id}'),
                  tooltip: 'Sửa giá riêng',
                  onPressed: _canEdit ? () => _edit(rule) : null,
                  icon: const Icon(Icons.edit_outlined),
                ),
              ],
            )
          : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final rules = _rules
        ?.where((r) => r.roomTypeId == widget.type.roomTypeId)
        .toList();
    final Widget body;
    if (rules == null) {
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
        // Chừa chỗ để nút thêm không che dòng cuối.
        padding: const EdgeInsets.only(bottom: 88),
        children: [
          if (_stale && !_loading)
            ListTile(
              key: const ValueKey('staleRules'),
              leading: const Icon(Icons.warning_amber),
              title: const Text(
                'Danh sách dưới đây có thể chưa phải mới nhất. Chưa sửa được.',
              ),
              subtitle: _error == null ? null : Text(_error!),
              trailing: TextButton(
                onPressed: _load,
                child: const Text('Thử lại'),
              ),
            ),
          const ListTile(dense: true, title: Text(rateRulesNote)),
          if (widget.type.rate == null)
            const ListTile(
              title: Text(
                'Hạng này chưa có giá thường nên giá riêng chưa có tác dụng.',
              ),
            ),
          if (!widget.canManage)
            const ListTile(title: Text('Chỉ chủ hoặc quản lý sửa được.')),
          if (rules.isEmpty) const ListTile(title: Text('Chưa có giá riêng.')),
          for (final r in rules) _tile(r),
        ],
      );
    }
    return PopScope(
      // Đang gửi thì không cho đóng, để lỗi (nếu có) còn chỗ hiện.
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(
          title: Text('Giá riêng ${widget.type.name}'),
          actions: [
            IconButton(
              key: const ValueKey('reloadRules'),
              tooltip: 'Tải lại',
              onPressed: _busy || _loading ? null : _load,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        floatingActionButton: widget.canManage && rules != null
            ? FloatingActionButton.extended(
                key: const ValueKey('addRule'),
                onPressed: _canEdit ? () => _edit(null) : null,
                icon: const Icon(Icons.add),
                label: const Text('Thêm'),
              )
            : null,
        body: Column(
          children: [
            if (_busy || (_loading && rules != null))
              const LinearProgressIndicator(),
            Expanded(child: body),
          ],
        ),
      ),
    );
  }
}

/// Thêm hoặc sửa một giá riêng. Chỉ trả về dữ liệu đã hợp lệ.
class _RuleDialog extends StatefulWidget {
  const _RuleDialog({required this.types, required this.type, this.rule});

  final List<RoomTypeRate> types;
  final RoomTypeRate type;
  final RateRule? rule;

  @override
  State<_RuleDialog> createState() => _RuleDialogState();
}

class _RuleDialogState extends State<_RuleDialog> {
  late String _typeId = widget.rule?.roomTypeId ?? widget.type.roomTypeId;
  late final _name = TextEditingController(text: widget.rule?.name ?? '');
  late String? _dateFrom = widget.rule?.dateFrom;
  late String? _dateTo = widget.rule?.dateTo;
  late final _weekdays = <int>{...?widget.rule?.weekdays};
  late String? _timeFrom = widget.rule?.timeFrom;
  late String? _timeTo = widget.rule?.timeTo;
  final _hours = TextEditingController();
  final _hourFirst = TextEditingController();
  final _hourExtra = TextEditingController();
  final _night = TextEditingController();
  final _day = TextEditingController();
  final _errors = <String, String>{};

  /// Năm giá điền sẵn lần gần nhất, để biết người dùng đã sửa tay chưa.
  List<String> _filled = const [];

  List<TextEditingController> get _prices => [
    _hours,
    _hourFirst,
    _hourExtra,
    _night,
    _day,
  ];

  @override
  void initState() {
    super.initState();
    _fill(widget.rule?.rate ?? widget.type.rate);
    _initial = _snapshot();
  }

  /// Nội dung form lúc mở, để biết đã sửa gì chưa.
  late final String _initial;

  String _snapshot() => [
    _typeId,
    _name.text,
    _dateFrom,
    _dateTo,
    (_weekdays.toList()..sort()).join(','),
    _timeFrom,
    _timeTo,
    for (final c in _prices) c.text,
  ].join('\n');

  /// Diễn lại điều đang nhập thành một câu, không tính giá cuối. Thiếu hoặc sai
  /// thì nói còn gì phải làm.
  String _summary() {
    final todo = <String>[];
    if (_name.text.trim().isEmpty) todo.add('nhập tên');
    if ((_dateFrom == null) != (_dateTo == null)) {
      todo.add(_dateFrom == null ? 'chọn từ ngày' : 'chọn đến ngày');
    } else if (_dateFrom != null && _dateTo!.compareTo(_dateFrom!) < 0) {
      todo.add('sửa đến ngày (đang trước từ ngày)');
    }
    if ((_timeFrom == null) != (_timeTo == null)) {
      todo.add(_timeFrom == null ? 'chọn từ giờ' : 'chọn đến giờ');
    } else if (_timeFrom != null && _timeFrom == _timeTo) {
      todo.add('sửa khung giờ (hai giờ đang trùng nhau)');
    }
    if (_dateFrom == null &&
        _dateTo == null &&
        _weekdays.isEmpty &&
        _timeFrom == null &&
        _timeTo == null) {
      todo.add('chọn ngày, thứ hoặc khung giờ');
    }
    int? read(int i, ({int min, int max}) limit, String what) {
      final v = int.tryParse(_prices[i].text.trim());
      if (v != null && v >= limit.min && v <= limit.max) return v;
      todo.add(_prices[i].text.trim().isEmpty ? 'nhập $what' : 'sửa $what');
      return null;
    }

    final m = roomRateLimits.vnd;
    final hours = read(0, roomRateLimits.hourFirstHours, 'số giờ đầu');
    final first = read(1, m, 'giá gói giờ đầu');
    final extra = read(2, m, 'giá giờ thêm');
    final night = read(3, m, 'giá qua đêm');
    final day = read(4, m, 'giá theo ngày');
    if (todo.isNotEmpty) return 'Còn phải: ${todo.join('; ')}.';

    final type = widget.types.where((t) => t.roomTypeId == _typeId).firstOrNull;
    final days = _weekdays.toList()..sort();
    final when = [
      if (_dateFrom != null)
        'từ ngày ${_showDate(_dateFrom!)} đến ${_showDate(_dateTo!)}',
      if (days.isNotEmpty)
        'vào ${days.map((d) => _weekdayLabels[d - 1]).join(', ')}',
      if (_timeFrom != null)
        'nhận phòng $_timeFrom–$_timeTo'
            '${_timeTo!.compareTo(_timeFrom!) < 0 ? ' (qua đêm)' : ''}',
    ].join(', ');
    return 'Hạng ${type?.name ?? widget.type.name}, $when: '
        '$hours giờ đầu ${formatVnd(first!)}, '
        'mỗi giờ thêm ${formatVnd(extra!)}, '
        'qua đêm ${formatVnd(night!)}, theo ngày ${formatVnd(day!)}.';
  }

  void _fill(RoomRate? rate) {
    _filled = rate == null
        ? const ['', '', '', '', '']
        : [
            '${rate.hourFirstHours}',
            '${rate.hourFirstVnd}',
            '${rate.hourExtraVnd}',
            '${rate.nightVnd}',
            '${rate.dayVnd}',
          ];
    for (var i = 0; i < _filled.length; i++) {
      _prices[i].text = _filled[i];
    }
  }

  void _changeType(String? id) {
    if (id == null) return;
    var untouched = widget.rule == null;
    for (var i = 0; i < _filled.length; i++) {
      untouched = untouched && _prices[i].text == _filled[i];
    }
    setState(() {
      _typeId = id;
      // Đã sửa tay thì giữ số đang gõ.
      if (untouched) {
        _fill(widget.types.firstWhere((t) => t.roomTypeId == id).rate);
      }
    });
  }

  @override
  void dispose() {
    _name.dispose();
    for (final c in _prices) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _pickDate(bool from) async {
    final now = hotelNow();
    final today = DateTime.utc(now.year, now.month, now.day);
    final current = from ? _dateFrom : _dateTo ?? _dateFrom;
    final initial = current == null
        ? today
        : DateTime.parse('${current}T00:00:00Z');
    final first = DateTime.utc(today.year - 1);
    final last = DateTime.utc(today.year + 5, 12, 31);
    final picked = await showDatePicker(
      // Bản dịch có sẵn gợi ý mm/dd/yyyy trong khi ô gõ tay đọc ngày trước.
      fieldHintText: 'ngày/tháng/năm',
      context: context,
      initialDate: initial,
      firstDate: initial.isBefore(first) ? initial : first,
      lastDate: initial.isAfter(last) ? initial : last,
      currentDate: today,
    );
    if (picked == null || !mounted) return;
    final iso = '${picked.year}-${_two(picked.month)}-${_two(picked.day)}';
    setState(() => from ? _dateFrom = iso : _dateTo = iso);
  }

  Future<void> _pickTime(bool from) async {
    final current = from ? _timeFrom : _timeTo;
    final parts = current?.split(':');
    final picked = await showTimePicker(
      context: context,
      initialTime: parts == null
          ? TimeOfDay(hour: from ? 18 : 22, minute: 0)
          : TimeOfDay(hour: int.parse(parts[0]), minute: int.parse(parts[1])),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true),
        child: child!,
      ),
    );
    if (picked == null || !mounted) return;
    final text = '${_two(picked.hour)}:${_two(picked.minute)}';
    setState(() => from ? _timeFrom = text : _timeTo = text);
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
    final name = _name.text.trim();
    if (name.isEmpty) _errors['name'] = 'Nhập tên';
    if ((_dateFrom == null) != (_dateTo == null)) {
      _errors['date'] = 'Chọn đủ ngày từ và đến';
    } else if (_dateFrom != null && _dateTo!.compareTo(_dateFrom!) < 0) {
      _errors['date'] = 'Ngày đến phải từ ngày bắt đầu trở đi';
    }
    if ((_timeFrom == null) != (_timeTo == null)) {
      _errors['time'] = 'Chọn đủ giờ từ và đến';
    } else if (_timeFrom != null && _timeFrom == _timeTo) {
      _errors['time'] = 'Giờ từ và giờ đến phải khác nhau';
    }
    if (_dateFrom == null &&
        _dateTo == null &&
        _weekdays.isEmpty &&
        _timeFrom == null &&
        _timeTo == null) {
      _errors['condition'] = 'Chọn ít nhất ngày, thứ hoặc khung giờ';
    }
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
      RateRuleInput(
        roomTypeId: _typeId,
        name: name,
        dateFrom: _dateFrom,
        dateTo: _dateTo,
        weekdays: _weekdays.isEmpty ? null : (_weekdays.toList()..sort()),
        timeFrom: _timeFrom,
        timeTo: _timeTo,
        rate: RoomRate(
          hourFirstHours: hours!,
          hourFirstVnd: first!,
          hourExtraVnd: extra!,
          nightVnd: night!,
          dayVnd: day!,
        ),
      ),
    );
  }

  Widget _number(String key, TextEditingController c, String label) =>
      TextField(
        key: ValueKey(key),
        controller: c,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        decoration: InputDecoration(labelText: label, errorText: _errors[key]),
      );

  /// Một ô chọn ngày hoặc giờ; đã chọn thì xoá được.
  Widget _pick(
    String key,
    String label,
    String? value,
    VoidCallback onPick,
    VoidCallback onClear,
  ) => InputChip(
    key: ValueKey(key),
    label: Text(value == null ? label : '$label: $value'),
    onPressed: onPick,
    onDeleted: value == null ? null : () => setState(onClear),
    deleteButtonTooltipMessage: 'Bỏ chọn',
  );

  Widget _errorText(String key) => _errors[key] == null
      ? const SizedBox.shrink()
      : Text(
          _errors[key]!,
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        );

  @override
  Widget build(BuildContext context) => DiscardGuard(
    isDirty: () => _snapshot() != _initial,
    listenable: Listenable.merge([_name, ..._prices]),
    child: _form(context),
  );

  Widget _form(BuildContext context) => AlertDialog(
    title: Text(widget.rule == null ? 'Thêm giá riêng' : 'Sửa giá riêng'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          TextField(
            key: const ValueKey('ruleName'),
            controller: _name,
            maxLength: 60,
            decoration: InputDecoration(
              labelText: 'Tên (ví dụ: Tết, Cuối tuần)',
              errorText: _errors['name'],
            ),
          ),
          DropdownButtonFormField<String>(
            key: const ValueKey('ruleType'),
            initialValue: _typeId,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Hạng phòng'),
            items: [
              for (final t in widget.types)
                DropdownMenuItem(value: t.roomTypeId, child: Text(t.name)),
            ],
            onChanged: _changeType,
          ),
          const Text('Ngày (cho ngày lễ, không bắt buộc)'),
          Wrap(
            spacing: 8,
            children: [
              _pick(
                'ruleDateFrom',
                'Từ ngày',
                _dateFrom == null ? null : _showDate(_dateFrom!),
                () => _pickDate(true),
                () => _dateFrom = null,
              ),
              _pick(
                'ruleDateTo',
                'Đến ngày',
                _dateTo == null ? null : _showDate(_dateTo!),
                () => _pickDate(false),
                () => _dateTo = null,
              ),
            ],
          ),
          _errorText('date'),
          const Text('Thứ trong tuần (không bắt buộc)'),
          Wrap(
            spacing: 4,
            runSpacing: 4,
            children: [
              for (var d = 1; d <= 7; d++)
                FilterChip(
                  key: ValueKey('ruleDay$d'),
                  label: Text(_weekdayLabels[d - 1]),
                  selected: _weekdays.contains(d),
                  onSelected: (on) => setState(
                    () => on ? _weekdays.add(d) : _weekdays.remove(d),
                  ),
                ),
            ],
          ),
          const Text('Khung giờ nhận phòng (không bắt buộc, qua đêm được)'),
          Wrap(
            spacing: 8,
            children: [
              _pick(
                'ruleTimeFrom',
                'Từ giờ',
                _timeFrom,
                () => _pickTime(true),
                () => _timeFrom = null,
              ),
              _pick(
                'ruleTimeTo',
                'Đến giờ',
                _timeTo,
                () => _pickTime(false),
                () => _timeTo = null,
              ),
            ],
          ),
          _errorText('time'),
          _errorText('condition'),
          _number('hourFirstHours', _hours, 'Số giờ của gói giờ đầu'),
          _number('hourFirstVnd', _hourFirst, 'Giá gói giờ đầu (đ)'),
          _number('hourExtraVnd', _hourExtra, 'Giá mỗi giờ thêm (đ)'),
          _number('nightVnd', _night, 'Giá qua đêm (đ)'),
          _number('dayVnd', _day, 'Giá theo ngày (đ)'),
          Card.filled(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: ListenableBuilder(
                listenable: Listenable.merge([_name, ..._prices]),
                builder: (context, _) => Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 4,
                  children: [
                    Text(
                      'Tóm tắt',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    Text(_summary(), key: const ValueKey('ruleSummary')),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.maybePop(context),
        child: const Text('Huỷ'),
      ),
      FilledButton(
        key: const ValueKey('ruleSubmit'),
        onPressed: _submit,
        child: const Text('Lưu'),
      ),
    ],
  );
}
