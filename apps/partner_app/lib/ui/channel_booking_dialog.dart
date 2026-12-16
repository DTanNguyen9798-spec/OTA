import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../data/front_desk_store.dart';
import '../data/models.dart';
import 'desk_action.dart';
import 'format.dart';

/// Nhập tay đơn khách đặt qua kênh (Zalo, điện thoại, G2J, EZ...).
///
/// Hai bước như máy chủ: giữ chỗ (`POST /bookings`) rồi xác nhận kèm mã đơn của kênh
/// (`POST /bookings/:id/confirm`). Đã giữ chỗ thì bấm lại chỉ xác nhận lại đúng đơn đó,
/// không giữ chỗ mới; xác nhận gửi lại nhiều lần vẫn là một đơn.
Future<void> showChannelBookingDialog(
  BuildContext context,
  FrontDeskStore store,
) => showDialog<void>(
  context: context,
  // Đang giữ chỗ thì phải bấm "Bỏ đơn" để nhả phòng, không lỡ tay chạm ra ngoài.
  barrierDismissible: false,
  builder: (_) => ChannelBookingDialog(store: store),
);

class ChannelBookingDialog extends StatefulWidget {
  const ChannelBookingDialog({super.key, required this.store});

  final FrontDeskStore store;

  @override
  State<ChannelBookingDialog> createState() => _ChannelBookingDialogState();
}

class _ChannelBookingDialogState extends State<ChannelBookingDialog> {
  String? _channelCode;
  StayType _stayType = StayType.hour;
  int _hours = 2;
  int _nights = 1;
  late DateTime _start;
  String? _roomTypeId;
  List<RoomTypeAvailability>? _types;
  String? _typesError;
  int _typesSequence = 0;
  final _nickname = TextEditingController();
  final _externalCode = TextEditingController();

  /// Giữ chỗ đã tạo, chưa xác nhận xong, và kênh của nó.
  HeldBooking? _held;
  SaleChannel? _heldChannel;

  /// Đã có lần xác nhận không rõ kết quả: đơn có thể đã xác nhận, không được huỷ.
  bool _confirmUncertain = false;
  bool _sending = false;

  FrontDeskStore get _store => widget.store;

  @override
  void initState() {
    super.initState();
    // Nửa giờ tròn kế tiếp.
    final now = _store.now;
    final minutes = now.minute < 30 ? 30 : 60;
    _start = DateTime(now.year, now.month, now.day, now.hour, minutes);
    _store.addListener(_onStore);
    unawaited(_loadTypes());
  }

  /// Danh sách kênh và trạng thái bận của quầy đổi thì vẽ lại.
  void _onStore() => setState(() {});

  @override
  void dispose() {
    _store.removeListener(_onStore);
    _nickname.dispose();
    _externalCode.dispose();
    super.dispose();
  }

  DateTime get _end =>
      _store.stayEnd(_stayType, _start, hours: _hours, nights: _nights);

  /// Đã giữ chỗ thì giữ nguyên kênh lúc giữ, kể cả khi danh sách kênh tải lại.
  SaleChannel? get _channel =>
      _heldChannel ??
      _store.entryChannels?.where((c) => c.code == _channelCode).firstOrNull;

  RoomTypeAvailability? get _roomType =>
      _types?.where((t) => t.roomTypeId == _roomTypeId).firstOrNull;

  Future<void> _loadTypes() async {
    final sequence = ++_typesSequence;
    if (_typesError != null) setState(() => _typesError = null);
    try {
      final types = await _store.availability(_start, _end);
      if (!mounted || sequence != _typesSequence) return;
      setState(() {
        _types = types;
        // Hạng đã chọn hết phòng ở khung giờ mới thì bỏ chọn.
        if (_roomType case final type? when type.available > 0) return;
        _roomTypeId = null;
      });
    } on FrontDeskException catch (error) {
      if (!mounted || sequence != _typesSequence) return;
      setState(() {
        _types = null;
        _roomTypeId = null;
        _typesError = error.message;
      });
    }
  }

  void _changeWindow(void Function() change) {
    setState(change);
    unawaited(_loadTypes());
  }

  Future<void> _pickDate() async {
    final now = _store.now;
    final today = DateTime(now.year, now.month, now.day);
    final picked = await showDatePicker(
      context: context,
      initialDate: _start.isBefore(today) ? today : _start,
      firstDate: today,
      // Máy chủ chỉ cho xem đơn tới 360 ngày tới.
      lastDate: today.add(const Duration(days: 360)),
      currentDate: now,
    );
    if (picked == null || !mounted) return;
    _changeWindow(
      () => _start = DateTime(
        picked.year,
        picked.month,
        picked.day,
        _start.hour,
        _start.minute,
      ),
    );
  }

  Future<void> _pickTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_start),
    );
    if (picked == null || !mounted) return;
    _changeWindow(
      () => _start = DateTime(
        _start.year,
        _start.month,
        _start.day,
        picked.hour,
        picked.minute,
      ),
    );
  }

  bool get _canSubmit =>
      !_sending &&
      !_store.busy &&
      (_held != null || (_channel != null && _roomType != null));

  Future<void> _submit() async {
    if (!_canSubmit) return;
    final navigator = Navigator.of(context);
    final route = ModalRoute.of(context)!;
    final channel = _channel;
    setState(() => _sending = true);
    try {
      var held = _held;
      if (held == null) {
        try {
          held = await _store.holdChannelBooking(
            channel: channel!,
            roomType: _roomType!,
            stayType: _stayType,
            startsAt: _start,
            endsAt: _end,
            nickname: _nickname.text,
          );
        } on FrontDeskException catch (error) {
          unawaited(_loadTypes());
          await showDeskError(navigator, error.message);
          return;
        }
        if (!mounted) return;
        setState(() {
          _held = held;
          _heldChannel = channel;
        });
      }

      // Kênh không cấp mã (hoặc chưa biết) thì không gửi mã.
      final code = (channel?.hasExternalCode ?? false)
          ? _externalCode.text
          : '';
      try {
        await _store.confirmHeld(held.bookingId, externalCode: code);
      } on FrontDeskException catch (error) {
        final seen = _store.booking(held.bookingId)?.status;
        if (error.outcomeUnknown) _confirmUncertain = true;
        // Mất mạng nhưng máy chủ đã ghi: coi như xong.
        if (!(error.outcomeUnknown && seen == BookingStatus.confirmed)) {
          final expired =
              seen == BookingStatus.expired || seen == BookingStatus.cancelled;
          if (expired && mounted) {
            // Giữ chỗ đã mất: lần bấm sau giữ chỗ lại từ đầu.
            setState(() {
              _held = null;
              _heldChannel = null;
              _confirmUncertain = false;
            });
            unawaited(_loadTypes());
          }
          await showDeskError(
            navigator,
            expired
                ? '${error.message}\nBấm "Lưu đơn" để giữ chỗ lại.'
                : error.message,
          );
          return;
        }
      }

      if (route.isActive) navigator.removeRoute(route);
      if (navigator.mounted) {
        ScaffoldMessenger.maybeOf(navigator.context)
            ?.showSnackBar(SnackBar(content: Text('Đã lưu đơn ${held.code}')));
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  void _close() {
    final held = _held;
    Navigator.pop(context);
    // Chưa xác nhận thì nhả phòng ngay. Xác nhận chưa rõ kết quả thì không huỷ:
    // đơn có thể đã thành, giữ chỗ chưa thành thì tự hết hạn sau 10 phút.
    if (held != null && !_confirmUncertain) {
      unawaited(_store.releaseHold(held.bookingId));
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = _store;
    final channels = store.entryChannels;
    final channel = _channel;
    final held = _held;
    final locked = held != null || _sending;

    return PopScope(
      canPop: held == null && !_sending,
      child: AlertDialog(
        title: const Text('Nhập đơn kênh'),
        content: SizedBox(
          width: 400,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              spacing: 12,
              children: [
                if (held != null)
                  Text(
                    key: const ValueKey('held'),
                    'Đang giữ chỗ đơn ${held.code}'
                    '${held.expiresAt == null ? '' : ' tới ${formatTime(held.expiresAt!)}'}'
                    '. Sửa mã đơn rồi bấm "Lưu đơn" lại, hoặc "Bỏ đơn".',
                  ),
                const Text('Kênh'),
                if (channels == null)
                  Row(
                    children: [
                      const Expanded(
                        child: Text('Chưa tải được danh sách kênh.'),
                      ),
                      TextButton(
                        onPressed: store.refresh,
                        child: const Text('Tải lại'),
                      ),
                    ],
                  )
                else if (channels.isEmpty)
                  const Text('Chưa có kênh nào nhập tay được.')
                else
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final c in channels)
                        ChoiceChip(
                          key: ValueKey('channel-${c.code}'),
                          showCheckmark: false,
                          label: Text(c.name),
                          selected: _channelCode == c.code,
                          onSelected: locked
                              ? null
                              : (_) => setState(() => _channelCode = c.code),
                        ),
                    ],
                  ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final type in StayType.values)
                      ChoiceChip(
                        showCheckmark: false,
                        label: Text(type.label),
                        selected: _stayType == type,
                        onSelected: locked
                            ? null
                            : (_) => _changeWindow(() => _stayType = type),
                      ),
                  ],
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    const Text('Vào lúc'),
                    OutlinedButton(
                      key: const ValueKey('pickDate'),
                      onPressed: locked ? null : _pickDate,
                      child: Text(
                        '${_start.day.toString().padLeft(2, '0')}/'
                        '${_start.month.toString().padLeft(2, '0')}/'
                        '${_start.year}',
                      ),
                    ),
                    OutlinedButton(
                      key: const ValueKey('pickTime'),
                      onPressed: locked ? null : _pickTime,
                      child: Text(formatTime(_start)),
                    ),
                  ],
                ),
                if (_stayType == StayType.hour)
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final hours in const [1, 2, 3, 4, 6])
                        ChoiceChip(
                          showCheckmark: false,
                          label: Text('$hours giờ'),
                          selected: _hours == hours,
                          onSelected: locked
                              ? null
                              : (_) => _changeWindow(() => _hours = hours),
                        ),
                    ],
                  ),
                if (_stayType == StayType.day)
                  Row(
                    children: [
                      IconButton(
                        key: const ValueKey('fewerNights'),
                        tooltip: 'Bớt một đêm',
                        onPressed: locked || _nights <= 1
                            ? null
                            : () => _changeWindow(() => _nights--),
                        icon: const Icon(Icons.remove),
                      ),
                      Text('$_nights đêm'),
                      IconButton(
                        key: const ValueKey('moreNights'),
                        tooltip: 'Thêm một đêm',
                        // Trần chống gõ nhầm, không phải quy định khách sạn.
                        onPressed: locked || _nights >= 30
                            ? null
                            : () => _changeWindow(() => _nights++),
                        icon: const Icon(Icons.add),
                      ),
                    ],
                  ),
                Text('Trả phòng lúc ${formatMoment(_end, _start)}'),
                const Text('Hạng phòng'),
                if (_typesError != null)
                  Row(
                    children: [
                      Expanded(child: Text(_typesError!)),
                      TextButton(
                        onPressed: locked ? null : _loadTypes,
                        child: const Text('Thử lại'),
                      ),
                    ],
                  )
                else if (_types == null)
                  const LinearProgressIndicator()
                else if (_types!.isEmpty)
                  const Text('Khách sạn chưa có hạng phòng.')
                else
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final t in _types!)
                        ChoiceChip(
                          key: ValueKey('type-${t.code}'),
                          showCheckmark: false,
                          label: Text(
                            t.available > 0
                                ? '${t.name} · còn ${t.available}'
                                : '${t.name} · hết',
                          ),
                          selected: _roomTypeId == t.roomTypeId,
                          onSelected: locked || t.available <= 0
                              ? null
                              : (_) =>
                                    setState(() => _roomTypeId = t.roomTypeId),
                        ),
                    ],
                  ),
                TextField(
                  key: const ValueKey('nickname'),
                  controller: _nickname,
                  enabled: !locked,
                  maxLength: 50,
                  decoration: const InputDecoration(
                    labelText: 'Biệt danh (không bắt buộc)',
                    helperText: 'Không ghi họ tên, số điện thoại',
                    border: OutlineInputBorder(),
                  ),
                ),
                if (channel?.hasExternalCode ?? false)
                  TextField(
                    key: const ValueKey('externalCode'),
                    controller: _externalCode,
                    enabled: !_sending,
                    maxLength: 64,
                    textCapitalization: TextCapitalization.characters,
                    decoration: InputDecoration(
                      labelText: 'Mã đơn ${channel!.name} (không bắt buộc)',
                      helperText: 'Có mã thì máy chủ chặn nhập trùng đơn',
                      border: const OutlineInputBorder(),
                    ),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            key: const ValueKey('close'),
            onPressed: _sending ? null : _close,
            child: Text(held == null ? 'Quay lại' : 'Bỏ đơn'),
          ),
          FilledButton(
            key: const ValueKey('save'),
            onPressed: _canSubmit ? _submit : null,
            child: const Text('Lưu đơn'),
          ),
        ],
      ),
    );
  }
}
