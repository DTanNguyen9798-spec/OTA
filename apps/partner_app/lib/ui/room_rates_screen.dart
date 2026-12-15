import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/api_client.dart';
import '../data/front_desk_store.dart';
import '../data/room_rates_api.dart';
import 'desk_action.dart';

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

/// 150000 -> "150.000 đ".
String formatVnd(int vnd) {
  final digits = vnd.toString();
  final out = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) out.write('.');
    out.write(digits[i]);
  }
  return '$out đ';
}

class _RoomRatesScreenState extends State<RoomRatesScreen> {
  List<RoomTypeRate>? _rates;
  String? _error;
  bool _busy = false;

  static const _badData = 'Dữ liệu từ máy chủ không đúng. Thử lại sau.';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final list = await widget.api.roomRates();
      if (mounted) setState(() => _rates = list);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } on TypeError {
      if (mounted) setState(() => _error = _badData);
    } on FormatException {
      if (mounted) setState(() => _error = _badData);
    }
  }

  Future<void> _fail(String message) =>
      runDeskAction(context, () async => throw FrontDeskException(message));

  Future<void> _edit(RoomTypeRate type) async {
    final rate = await showDialog<RoomRate>(
      context: context,
      builder: (context) => _RateDialog(type: type),
    );
    if (rate == null || !mounted) return;
    String? failure;
    var outcomeUnknown = false;
    setState(() => _busy = true);
    try {
      final saved = await widget.api.updateRoomRate(type.roomTypeId, rate);
      if (mounted) {
        setState(() {
          _rates = [
            for (final t in _rates ?? const <RoomTypeRate>[])
              t.roomTypeId == saved.roomTypeId ? saved : t,
          ];
        });
      }
    } on ApiException catch (e) {
      failure = e.message;
      outcomeUnknown = e.outcomeUnknown;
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
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Đã lưu giá ${type.name}')));
      return;
    }
    await _fail(failure);
    // Chưa biết máy chủ đã lưu chưa: tải lại để thấy giá thật trước khi sửa tiếp.
    if (outcomeUnknown && mounted) await _load();
  }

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
          ? IconButton(
              key: ValueKey('edit-${type.roomTypeId}'),
              tooltip: 'Sửa giá',
              onPressed: _busy ? null : () => _edit(type),
              icon: const Icon(Icons.edit_outlined),
            )
          : null,
    );
  }

  @override
  Widget build(BuildContext context) {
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
          if (!widget.canManage)
            const ListTile(title: Text('Chỉ chủ hoặc quản lý sửa được.')),
          if (rates.isEmpty)
            const ListTile(title: Text('Chưa có hạng phòng nào.')),
          for (final t in rates) _tile(t),
        ],
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text('Bảng giá phòng'),
        actions: [
          IconButton(
            tooltip: 'Tải lại',
            onPressed: _busy ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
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
