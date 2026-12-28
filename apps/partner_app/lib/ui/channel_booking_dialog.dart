import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../data/front_desk_store.dart';
import '../data/models.dart';
import 'desk_action.dart';
import 'format.dart';
import 'pop_block.dart';

/// Nhập tay đơn khách đặt qua kênh (Zalo, điện thoại, G2J, EZ...).
///
/// Một đơn có thể gồm nhiều phòng, khác hạng được (vd "2 phòng Standard + 1 phòng
/// Deluxe"), mọi phòng chung loại khách và khung giờ. Máy chủ giữ đủ mọi phòng hoặc
/// không giữ phòng nào.
///
/// Hai bước như máy chủ: giữ chỗ (`POST /bookings`) rồi xác nhận kèm mã đơn của kênh
/// (`POST /bookings/:id/confirm`). Đã giữ chỗ thì bấm lại chỉ xác nhận lại đúng đơn đó,
/// không giữ chỗ mới; xác nhận gửi lại nhiều lần vẫn là một đơn.
///
/// Chủ, quản lý, lễ tân đánh dấu được "không hoàn tiền" lúc nhập: xác nhận xong app gửi
/// thêm `PUT /bookings/:id/non-refundable` (máy chủ kiểm quyền, kênh, trạng thái).
/// Bước này hỏng thì đơn vẫn đã lưu: đóng màn (không giữ chỗ lại, không tạo đơn trùng)
/// và báo để đánh dấu trong chi tiết đơn.
/// [start], [typeCode]: điền sẵn giờ vào và một phòng của hạng (chạm từ sơ đồ giờ),
/// lễ tân vẫn đổi được.
Future<void> showChannelBookingDialog(
  BuildContext context,
  FrontDeskStore store, {
  DateTime? start,
  String? typeCode,
}) => showDialog<void>(
  context: context,
  // Đang giữ chỗ thì phải bấm "Bỏ đơn" để nhả phòng, không lỡ tay chạm ra ngoài.
  barrierDismissible: false,
  builder: (_) =>
      ChannelBookingDialog(store: store, start: start, typeCode: typeCode),
);

class ChannelBookingDialog extends StatefulWidget {
  const ChannelBookingDialog({
    super.key,
    required this.store,
    this.start,
    this.typeCode,
  });

  final FrontDeskStore store;
  final DateTime? start;
  final String? typeCode;

  @override
  State<ChannelBookingDialog> createState() => _ChannelBookingDialogState();
}

class _ChannelBookingDialogState extends State<ChannelBookingDialog> {
  String? _channelCode;
  StayType _stayType = StayType.hour;
  int _hours = 2;
  int _nights = 1;
  late DateTime _start;

  /// Hạng cần chọn sẵn, bỏ đi sau lần tải đầu.
  late String? _presetType = widget.typeCode;

  /// Số phòng chọn theo từng hạng (`roomTypeId`), chỉ giữ hạng có ít nhất một phòng.
  final _rooms = <String, int>{};
  List<RoomTypeAvailability>? _types;
  String? _typesError;
  int _typesSequence = 0;
  final _nickname = TextEditingController();
  final _externalCode = TextEditingController();

  /// Giữ chỗ đã tạo, chưa xác nhận xong, và kênh của nó.
  HeldBooking? _held;
  SaleChannel? _heldChannel;
  bool _sending = false;

  /// Có lần xác nhận mất phản hồi: đơn đang giữ này có thể đã thành.
  bool _confirmUnknown = false;

  /// Đánh dấu đơn không hoàn tiền ngay sau khi xác nhận (ô chỉ hiện khi kênh được bật).
  bool _nonRefundable = false;

  /// Số đêm tối đa của "Theo ngày": trần chống gõ nhầm, không phải quy định khách sạn.
  static const maxNights = 30;

  /// Số phòng tối đa một đơn, bằng giới hạn của máy chủ (`holdSchema`).
  static const maxRooms = 20;

  /// Qua đêm, theo ngày mà ở ngắn hơn chừng này thì nhắc kiểm lại giờ vào. Chỉ là
  /// cảnh báo trên màn hình, không chặn, không đổi cách tính giờ ra.
  static const shortStayWarning = Duration(hours: 6);

  /// Giờ vào mặc định của "Theo ngày" (phòng ngày 14:00 tới 12:00 hôm sau, mục 12).
  static const dayCheckInHour = 14;

  /// Vẽ lại theo giờ: màn mở lâu thì cảnh báo giờ vào đã qua vẫn hiện đúng lúc.
  late final Timer _clock;

  FrontDeskStore get _store => widget.store;

  @override
  void initState() {
    super.initState();
    // Nửa giờ tròn kế tiếp.
    final now = _store.now;
    final minutes = now.minute < 30 ? 30 : 60;
    _start =
        widget.start ??
        DateTime.utc(now.year, now.month, now.day, now.hour, minutes);
    _store.addListener(_onStore);
    _clock = Timer.periodic(
      const Duration(seconds: 30),
      (_) => setState(() {}),
    );
    unawaited(_loadTypes());
  }

  /// Danh sách kênh và trạng thái bận của quầy đổi thì vẽ lại.
  void _onStore() => setState(() {});

  @override
  void dispose() {
    _clock.cancel();
    _store.removeListener(_onStore);
    _nickname.dispose();
    _externalCode.dispose();
    super.dispose();
  }

  /// Ngày vào xa nhất chọn được: giờ ra vẫn nằm trong khoảng danh sách đơn đã tải
  /// ([FrontDeskStore.listAhead]), để app thấy lại được đơn vừa nhập.
  DateTime get _lastDate {
    final now = _store.now;
    return DateTime.utc(
      now.year,
      now.month,
      now.day,
    ).add(FrontDeskStore.listAhead - const Duration(days: maxNights + 1));
  }

  /// Ngày vào sớm nhất chọn được: khách vào từ hôm trước mà giờ ra còn ở phía trước.
  /// Theo ngày thì lùi được bằng số đêm.
  DateTime get _firstDate {
    final now = _store.now;
    final back = _stayType == StayType.day ? _nights : 1;
    return DateTime.utc(now.year, now.month, now.day - back);
  }

  /// Lỗi khung giờ, kiểm cả lúc vẽ lẫn lúc bấm gửi (màn có thể mở lâu).
  String? get _windowError {
    final now = _store.now;
    // Hết giờ thì máy chủ không cho nhận phòng nữa.
    if (!_end.isAfter(now)) {
      return 'Giờ ra ${formatMoment(_end, now)} đã qua nên không lưu được đơn. '
          '${_held == null ? 'Kiểm tra lại ngày giờ vào và thời gian ở.' : 'Bấm "Bỏ đơn" để nhả phòng.'}';
    }
    if (_end.isAfter(now.add(FrontDeskStore.listAhead))) {
      return 'Ngày ra quá xa, hãy chọn ngày gần hơn.';
    }
    return null;
  }

  /// Đơn nhập muộn: giờ vào đã qua, giờ ra còn ở phía trước. Chỉ cảnh báo, không chặn.
  String? get _lateWarning {
    final now = _store.now;
    final thisMinute = DateTime.utc(
      now.year,
      now.month,
      now.day,
      now.hour,
      now.minute,
    );
    if (!_start.isBefore(thisMinute)) return null;
    return 'Giờ vào đã qua (${formatMoment(_start, now)}), vẫn lưu được. '
        'Số phòng trống tính từ giờ vào này.';
  }

  /// Sau nửa đêm (trước 6 giờ sáng) mà giờ vào qua đêm lại rơi vào tối nay: có thể
  /// lễ tân đang nhập khách vào từ tối qua. Trả giờ vào tối qua để gợi ý, không tự đổi.
  DateTime? get _lastNightStart {
    final now = _store.now;
    if (_stayType != StayType.night || now.hour >= 6) return null;
    final today = DateTime.utc(now.year, now.month, now.day);
    if (DateTime.utc(_start.year, _start.month, _start.day) != today) {
      return null;
    }
    final lastNight = _start.subtract(const Duration(days: 1));
    // Giờ vào buổi sáng (vd. 00:30) thì lượt hôm qua đã hết giờ, không gợi ý.
    return _store.stayEnd(StayType.night, lastNight).isAfter(now)
        ? lastNight
        : null;
  }

  /// Qua đêm, theo ngày mà giờ ra quá gần giờ vào (vd qua đêm vào 11:30 ra 12:00).
  String? get _shortStayWarning {
    if (_stayType == StayType.hour) return null;
    final length = _end.difference(_start);
    if (length >= shortStayWarning) return null;
    return 'Giờ ra ${formatMoment(_end, _start)} chỉ cách giờ vào '
        '${formatDuration(length)}. Kiểm tra lại ngày giờ vào.';
  }

  void _selectStayType(StayType type) => _changeWindow(() {
    _stayType = type;
    // Theo ngày: mặc định vào lúc 14:00 cùng ngày nếu giờ đó chưa qua.
    if (type == StayType.day && _start.hour < dayCheckInHour) {
      final checkIn = DateTime.utc(
        _start.year,
        _start.month,
        _start.day,
        dayCheckInHour,
      );
      if (!checkIn.isBefore(_store.now)) _start = checkIn;
    }
  });

  DateTime get _end =>
      _store.stayEnd(_stayType, _start, hours: _hours, nights: _nights);

  /// Đã giữ chỗ thì giữ nguyên kênh lúc giữ, kể cả khi danh sách kênh tải lại.
  SaleChannel? get _channel =>
      _heldChannel ??
      _store.entryChannels?.where((c) => c.code == _channelCode).firstOrNull;

  int get _roomCount => _rooms.values.fold(0, (sum, n) => sum + n);

  /// Hạng đã chọn nhiều phòng hơn số còn trống (khung giờ đổi, hoặc tải lại).
  /// Không tự bớt: lễ tân phải thấy và tự sửa, để không lưu thiếu phòng.
  String? get _roomsError {
    final types = _types;
    if (types == null) return null;
    for (final t in types) {
      final n = _rooms[t.roomTypeId] ?? 0;
      if (n > t.available) {
        return t.available > 0
            ? 'Hạng ${t.name} chỉ còn ${t.available} phòng, hãy bớt lại.'
            : 'Hạng ${t.name} đã hết phòng ở khung giờ này, hãy bỏ chọn.';
      }
    }
    return null;
  }

  /// Mỗi phần tử một phòng, theo thứ tự hạng. `null` khi chưa chọn phòng nào hoặc
  /// số phòng không hợp lệ.
  List<String>? get _roomTypeIds {
    final types = _types;
    if (types == null || _roomCount == 0 || _roomsError != null) return null;
    return [
      for (final t in types)
        for (var i = 0; i < (_rooms[t.roomTypeId] ?? 0); i++) t.roomTypeId,
    ];
  }

  void _setRooms(RoomTypeAvailability type, int count) => setState(() {
    if (count <= 0) {
      _rooms.remove(type.roomTypeId);
    } else {
      _rooms[type.roomTypeId] = count;
    }
  });

  Future<void> _loadTypes() async {
    final sequence = ++_typesSequence;
    if (_typesError != null) setState(() => _typesError = null);
    try {
      final types = await _store.availability(_start, _end);
      if (!mounted || sequence != _typesSequence) return;
      setState(() {
        _types = types;
        final preset = types
            .where((t) => t.code == _presetType && t.available > 0)
            .firstOrNull;
        _presetType = null;
        if (preset != null) _rooms[preset.roomTypeId] = 1;
        // Hạng không còn trong danh sách thì bỏ; hạng còn mà thiếu phòng thì giữ số
        // đã chọn và báo ở [_roomsError].
        _rooms.removeWhere((id, _) => !types.any((t) => t.roomTypeId == id));
      });
    } on FrontDeskException catch (error) {
      if (!mounted || sequence != _typesSequence) return;
      setState(() {
        // Giữ số phòng đã chọn; chưa tải lại được thì không lưu được.
        _types = null;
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
    final first = _firstDate;
    final picked = await showDatePicker(
      // Bản dịch có sẵn gợi ý mm/dd/yyyy trong khi ô gõ tay đọc ngày trước.
      fieldHintText: 'ngày/tháng/năm',
      context: context,
      initialDate: _start.isBefore(first)
          ? first
          : _start.isAfter(_lastDate)
          ? _lastDate
          : _start,
      firstDate: first,
      lastDate: _lastDate,
      currentDate: now,
    );
    if (picked == null || !mounted) return;
    _changeWindow(
      () => _start = DateTime.utc(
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
      () => _start = DateTime.utc(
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
      (_held != null || (_channel != null && _roomTypeIds != null));

  Future<void> _submit() async {
    if (!_canSubmit) return;
    final navigator = Navigator.of(context);
    // Đang giữ chỗ mà giờ ra đã qua cũng không xác nhận nữa, chỉ còn bỏ đơn.
    final windowError = _windowError;
    if (windowError != null) {
      setState(() {});
      await showDeskError(navigator, windowError);
      return;
    }
    final route = ModalRoute.of(context)!;
    final channel = _channel;
    // Chốt theo ô đang hiện lúc bấm: Chủ tắt kênh giữa chừng thì máy chủ từ chối và màn
    // báo rõ, không lặng lẽ bỏ dấu.
    final mark =
        _nonRefundable &&
        channel != null &&
        _store.canMarkNonRefundableChannel(channel.code);
    final roomsNote = _roomCount > 1 ? ' ($_roomCount phòng)' : '';
    setState(() => _sending = true);
    try {
      var pending = _held;
      if (pending == null) {
        try {
          pending = await _store.holdChannelBooking(
            channel: channel!,
            roomTypeIds: _roomTypeIds!,
            stayType: _stayType,
            startsAt: _start,
            endsAt: _end,
            nickname: _nickname.text,
          );
        } on FrontDeskException catch (error) {
          unawaited(_loadTypes());
          await showDeskError(
            navigator,
            error.outcomeUnknown
                ? '${error.message}\nNếu danh sách đơn có đơn đang giữ giống hệt '
                      'đơn này, hãy xác nhận hoặc huỷ đơn đó trong danh sách thay vì '
                      'bấm "Lưu đơn" lại. Giữ chỗ không ai xác nhận tự hết hạn sau '
                      '10 phút.'
                : error.message,
          );
          return;
        }
        if (!mounted) return;
        final fresh = pending; // né lỗi dart2js, xem apps/README.md
        setState(() {
          _held = fresh;
          _heldChannel = channel;
        });
      }

      final held = pending;

      // Kênh không cấp mã (hoặc chưa biết) thì không gửi mã.
      final code = (channel?.hasExternalCode ?? false)
          ? _externalCode.text
          : '';
      try {
        await _store.confirmHeld(held.bookingId, externalCode: code);
      } on FrontDeskException catch (error) {
        final seen = _store.booking(held.bookingId)?.status;
        // Mất mạng nhưng máy chủ đã ghi: coi như xong.
        if (!(error.outcomeUnknown && seen == BookingStatus.confirmed)) {
          final expired =
              seen == BookingStatus.expired || seen == BookingStatus.cancelled;
          if (error.outcomeUnknown) _confirmUnknown = true;
          if (expired) _confirmUnknown = false;
          if (expired && mounted) {
            // Giữ chỗ đã mất: lần bấm sau giữ chỗ lại từ đầu.
            setState(() {
              _held = null;
              _heldChannel = null;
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

      // Đơn đã xác nhận: từ đây không giữ chỗ lại, không xác nhận lại. Đánh dấu hỏng
      // thì vẫn đóng màn và báo, để không ai bấm "Lưu đơn" thành đơn thứ hai.
      String? markError;
      if (mark) {
        try {
          await _store.markNonRefundable(held.bookingId, true);
        } on FrontDeskException catch (error) {
          final marked = _store.booking(held.bookingId)?.nonRefundable;
          // Mất mạng nhưng máy chủ đã ghi (danh sách tải lại thấy cờ): coi như xong.
          if (!(error.outcomeUnknown && marked == true)) {
            markError = error.outcomeUnknown
                ? 'Đã lưu đơn ${held.code}$roomsNote, nhưng chưa rõ đã đánh dấu '
                      'không hoàn tiền hay chưa.\n${error.message}\n'
                      'Không nhập lại đơn này; mở đơn ${held.code} trong danh sách '
                      'để xem và đánh dấu nếu cần.'
                : 'Đã lưu đơn ${held.code}$roomsNote, nhưng chưa đánh dấu được '
                      'không hoàn tiền: ${error.message}\n'
                      'Không nhập lại đơn này; mở đơn ${held.code} trong danh sách '
                      'để đánh dấu.';
          }
        }
      }

      if (route.isActive) navigator.removeRoute(route);
      if (navigator.mounted) {
        final markNote = mark && markError == null ? ', không hoàn tiền' : '';
        ScaffoldMessenger.maybeOf(navigator.context)?.showSnackBar(
          SnackBar(content: Text('Đã lưu đơn ${held.code}$roomsNote$markNote')),
        );
      }
      if (markError != null) await showDeskError(navigator, markError);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _close() async {
    final held = _held;
    final navigator = Navigator.of(context);
    if (held == null) {
      navigator.pop();
      return;
    }
    final route = ModalRoute.of(context)!;
    // Máy chủ chỉ huỷ khi đơn còn đang giữ, nên bấm sau một lần xác nhận chưa rõ kết
    // quả cũng không huỷ nhầm đơn đã thành.
    setState(() => _sending = true);
    // Mất phản hồi mà danh sách tải lại được thì lấy trạng thái trong danh sách.
    final status =
        await _store.releaseHold(held.bookingId) ??
        _store.booking(held.bookingId)?.status;
    // Hết phiên trong lúc chờ thì màn đã bị gỡ (có khi còn đang đóng dở):
    // `pop` lúc này sẽ gỡ nhầm màn chính.
    if (!mounted || !route.isActive) return;
    navigator.removeRoute(route);
    final message = switch (status) {
      BookingStatus.cancelled || BookingStatus.expired => null,
      BookingStatus.confirmed =>
        'Đơn ${held.code} đã được xác nhận trước đó nên không bỏ. '
            'Muốn huỷ thì huỷ trong danh sách đơn.',
      // Có thể đã xác nhận: đơn như vậy không tự hết hạn, nhập lại là thành hai đơn.
      _ when _confirmUnknown =>
        'Chưa rõ đơn ${held.code} đã lưu hay chưa. Có mạng lại thì xem danh sách '
            'đơn: đơn đã xác nhận thì không nhập lại, muốn bỏ thì huỷ trong danh '
            'sách; đơn còn giữ chỗ thì tự hết hạn sau 10 phút.',
      _ =>
        'Chưa bỏ được giữ chỗ đơn ${held.code}. Giữ chỗ tự hết hạn sau '
            '10 phút; hãy xem lại danh sách đơn.',
    };
    if (message != null) await showDeskError(navigator, message);
  }

  @override
  Widget build(BuildContext context) {
    final store = _store;
    final channels = store.entryChannels;
    final channel = _channel;
    final held = _held;
    final locked = held != null || _sending;

    setPopBlockReason(
      context,
      _sending || held == null
          ? null
          : 'Đang giữ chỗ đơn ${held.code}: lưu đơn hoặc bỏ đơn rồi bấm lại',
    );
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
                    '${_roomCount > 1 ? ' ($_roomCount phòng)' : ''}'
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
                            : (_) => _selectStayType(type),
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
                        onPressed: locked || _nights >= maxNights
                            ? null
                            : () => _changeWindow(() => _nights++),
                        icon: const Icon(Icons.add),
                      ),
                    ],
                  ),
                Text('Trả phòng lúc ${formatMoment(_end, _start)}'),
                if (_windowError != null)
                  Text(
                    _windowError!,
                    key: const ValueKey('windowError'),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  )
                else if (held == null) ...[
                  if (_lastNightStart case final lastNight?)
                    Wrap(
                      key: const ValueKey('lastNight'),
                      spacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          'Giờ vào đang là tối nay. Khách vào từ '
                          '${formatMoment(lastNight, _start)}?',
                        ),
                        TextButton(
                          key: const ValueKey('pickLastNight'),
                          onPressed: locked
                              ? null
                              : () => _changeWindow(() => _start = lastNight),
                          child: const Text('Chọn tối qua'),
                        ),
                      ],
                    ),
                  if (_lateWarning != null)
                    Text(
                      _lateWarning!,
                      key: const ValueKey('lateEntry'),
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  if (_shortStayWarning != null)
                    Text(
                      _shortStayWarning!,
                      key: const ValueKey('shortStay'),
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                ],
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
                else ...[
                  for (final t in _types!)
                    _RoomTypeRow(
                      key: ValueKey('type-${t.code}'),
                      type: t,
                      count: _rooms[t.roomTypeId] ?? 0,
                      onChanged: locked ? null : (count) => _setRooms(t, count),
                      canAdd: _roomCount < maxRooms,
                    ),
                  if (_roomsError != null)
                    Text(
                      _roomsError!,
                      key: const ValueKey('roomsError'),
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    )
                  else if (_roomCount > 1)
                    Text(
                      'Tổng $_roomCount phòng',
                      key: const ValueKey('roomCount'),
                    ),
                ],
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
                if (channel != null &&
                    store.canMarkNonRefundableChannel(channel.code))
                  CheckboxListTile(
                    key: const ValueKey('nonRefundable'),
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    value: _nonRefundable,
                    onChanged: _sending
                        ? null
                        : (value) =>
                              setState(() => _nonRefundable = value ?? false),
                    title: const Text('Không hoàn tiền'),
                    subtitle: Text(
                      channel.paysHotel
                          ? 'Khách huỷ hay không đến mà chưa thu đồng nào thì '
                                'không tính doanh thu. Có ghi nhật ký.'
                          : 'Khách huỷ hay không đến vẫn tính công nợ đối soát. '
                                'Có ghi nhật ký.',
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
            onPressed: _canSubmit && _windowError == null ? _submit : null,
            child: const Text('Lưu đơn'),
          ),
        ],
      ),
    );
  }
}

/// Một hạng phòng: số còn trống và nút bớt, thêm phòng.
class _RoomTypeRow extends StatelessWidget {
  const _RoomTypeRow({
    super.key,
    required this.type,
    required this.count,
    required this.onChanged,
    required this.canAdd,
  });

  final RoomTypeAvailability type;
  final int count;

  /// `null` khi đã khoá (đang gửi hoặc đã giữ chỗ).
  final ValueChanged<int>? onChanged;

  /// Còn dưới số phòng tối đa của một đơn.
  final bool canAdd;

  @override
  Widget build(BuildContext context) {
    final change = onChanged;
    return Row(
      children: [
        Expanded(
          child: Text(
            type.available > 0
                ? '${type.name} · còn ${type.available}'
                : '${type.name} · hết',
          ),
        ),
        IconButton(
          key: ValueKey('less-${type.code}'),
          tooltip: 'Bớt một phòng ${type.name}',
          onPressed: change == null || count <= 0
              ? null
              : () => change(count - 1),
          icon: const Icon(Icons.remove),
        ),
        SizedBox(width: 24, child: Text('$count', textAlign: TextAlign.center)),
        IconButton(
          key: ValueKey('more-${type.code}'),
          tooltip: 'Thêm một phòng ${type.name}',
          onPressed: change == null || !canAdd || count >= type.available
              ? null
              : () => change(count + 1),
          icon: const Icon(Icons.add),
        ),
      ],
    );
  }
}
