import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/front_desk_store.dart';
import '../data/models.dart';
import 'desk_action.dart';
import 'format.dart';
import 'payments_dialog.dart';
import 'room_picker.dart';
import 'stay_guests_dialog.dart';

Future<void> showBookingDetail(
  BuildContext context,
  FrontDeskStore store,
  String bookingId,
) => showDialog<void>(
  context: context,
  builder: (_) => Dialog(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 520),
      child: ListenableBuilder(
        listenable: store,
        // Tra lại theo id: mỗi lần tải là một bộ dữ liệu mới.
        builder: (_, _) =>
            _BookingDetail(store: store, booking: store.booking(bookingId)),
      ),
    ),
  ),
);

class _BookingDetail extends StatelessWidget {
  const _BookingDetail({required this.store, required this.booking});

  final FrontDeskStore store;
  final Booking? booking;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final booking = this.booking;
    if (booking == null) {
      return Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 12,
          children: [
            const Text('Đơn này không còn trong danh sách.'),
            FilledButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Đóng'),
            ),
          ],
        ),
      );
    }
    final statusText = switch (booking.status) {
      BookingStatus.held => 'Đang giữ chỗ, chờ xác nhận',
      BookingStatus.confirmed => null,
      BookingStatus.cancelled => switch (booking.cancelledBy) {
        CancelledBy.guest => 'Đã huỷ (khách huỷ)',
        CancelledBy.hotel => 'Đã huỷ (khách sạn huỷ)',
        null => 'Đã huỷ',
      },
      BookingStatus.expired => 'Hết hạn giữ chỗ',
    };
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(booking.guestLabel, style: text.headlineSmall),
              ),
              IconButton(
                tooltip: 'Đóng',
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close),
              ),
            ],
          ),
          Text('${booking.code} · ${booking.channel}'),
          if (booking.externalCode != null)
            Text('Mã của kênh: ${booking.externalCode}'),
          if (store.canAddExternalCode(booking))
            _AddExternalCode(store: store, booking: booking),
          if (booking.checkinCode != null &&
              booking.status != BookingStatus.cancelled)
            Text(
              'Mã check-in: ${booking.checkinCode}',
              style: text.titleMedium,
            ),
          if (booking.quotedPriceVnd case final price?)
            Text('Giá đã báo khách: ${formatVnd(price)}'),
          if (booking.nonRefundable)
            Text(
              _paysHotel(booking)
                  ? 'Không hoàn tiền: đã thu tiền thì huỷ hay không đến vẫn '
                        'tính doanh thu'
                  : 'Không hoàn tiền: huỷ hay không đến vẫn tính công nợ',
              key: const ValueKey('non-refundable'),
              style: text.titleSmall,
            ),
          if (statusText != null) Text(statusText, style: text.titleSmall),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (store.payments case final api?
                  when canViewPayments(store.role?.call()))
                OutlinedButton(
                  key: ValueKey('payments-${booking.id}'),
                  onPressed: () => showPayments(
                    context,
                    api,
                    booking.id,
                    canRecord: canRecordPayments(store.role?.call()),
                    canEditLockedPrice: canEditLockedPrice(store.role?.call()),
                    cancelled: booking.status == BookingStatus.cancelled,
                    neverConfirmed:
                        booking.status == BookingStatus.cancelled &&
                        booking.confirmedAt == null,
                  ),
                  child: const Text('Giá và khoản thu'),
                ),
              if (store.isNew(booking))
                FilledButton(
                  onPressed: store.busy
                      ? null
                      : () => runDeskAction(
                          context,
                          () => store.acknowledge(booking),
                        ),
                  child: const Text('Nhận đơn'),
                ),
              if (store.canConfirm(booking))
                FilledButton(
                  onPressed: store.busy
                      ? null
                      : () => _confirmHold(context, booking),
                  child: const Text('Xác nhận đơn'),
                ),
              if (store.canMarkNonRefundable(booking))
                OutlinedButton(
                  key: const ValueKey('toggle-non-refundable'),
                  onPressed: store.busy
                      ? null
                      : () => _toggleNonRefundable(context, booking),
                  child: Text(
                    booking.nonRefundable
                        ? 'Bỏ đánh dấu không hoàn tiền'
                        : 'Đánh dấu không hoàn tiền',
                  ),
                ),
              if (store.canSetCancelledBy(booking))
                OutlinedButton(
                  key: const ValueKey('edit-cancelled-by'),
                  onPressed: store.busy
                      ? null
                      : () => _editCancelledBy(context, booking),
                  child: Text(
                    booking.cancelledBy == null ? 'Ghi bên huỷ' : 'Sửa bên huỷ',
                  ),
                ),
              if (store.canCancel(booking))
                TextButton(
                  onPressed: store.busy
                      ? null
                      : () => _cancel(context, booking),
                  child: const Text('Huỷ đơn'),
                ),
            ],
          ),
          for (final stay in booking.stays) ...[
            const Divider(height: 32),
            _StaySection(store: store, stay: stay),
          ],
        ],
      ),
    );
  }

  /// Khách nhắn tin trả thẳng khách sạn: chưa thu thì không tính (câu 71).
  static bool _paysHotel(Booking booking) =>
      booking.channelCode == 'zalo' || booking.channelCode == 'facebook';

  Future<void> _confirmHold(BuildContext context, Booking booking) async {
    // Theo danh sách kênh đang bật trên máy chủ. Chưa biết (chưa tải được, kênh đã tắt)
    // thì vẫn hiện ô mã: máy chủ từ chối mã của kênh không cấp mã.
    final hasExternalCode = store.channelHasExternalCode(booking);
    final String? externalCode;
    if (hasExternalCode == false) {
      final ok = await confirmAction(
        context,
        title: 'Xác nhận đơn?',
        body: 'Kênh ${booking.channel} không cấp mã đơn.',
        action: 'Xác nhận',
      );
      externalCode = ok ? '' : null;
    } else {
      externalCode = await showDialog<String>(
        context: context,
        builder: (_) => _ConfirmHoldDialog(
          helperText: hasExternalCode == true
              ? 'Mã đơn kênh ${booking.channel} cấp'
              : 'Chỉ nhập nếu kênh có cấp mã đơn',
        ),
      );
    }
    if (externalCode case final code? when context.mounted) {
      await runDeskAction(
        context,
        () => store.confirm(booking, externalCode: code),
      );
    }
  }

  Future<void> _toggleNonRefundable(
    BuildContext context,
    Booking booking,
  ) async {
    final mark = !booking.nonRefundable;
    final ok = await confirmAction(
      context,
      title: mark
          ? 'Đơn ${booking.code} không hoàn tiền?'
          : 'Bỏ đánh dấu không hoàn tiền của đơn ${booking.code}?',
      body: mark
          ? _paysHotel(booking)
                ? 'Đơn ${booking.channel} đã thu tiền thì khách huỷ hay không '
                      'đến vẫn tính doanh thu; chưa thu thì không tính. '
                      'Có ghi nhật ký.'
                : 'Theo đơn kênh ${booking.channel}: khách huỷ hay không đến '
                      'vẫn tính công nợ đối soát. Có ghi nhật ký.'
          : 'Khách huỷ hay không đến sẽ đối soát như đơn thường. Có ghi nhật ký.',
      action: mark ? 'Đánh dấu' : 'Bỏ đánh dấu',
    );
    if (!ok || !context.mounted) return;
    await _runEndedPeriod(
      context,
      (confirm) =>
          store.setNonRefundable(booking, mark, confirmEndedPeriod: confirm),
    );
  }

  Future<void> _editCancelledBy(BuildContext context, Booking booking) async {
    final by = await _askCancelledBy(
      context,
      title: 'Ai huỷ đơn ${booking.code}?',
      body: _cancelledByHint,
    );
    if (by == null || by == booking.cancelledBy || !context.mounted) return;
    await _runEndedPeriod(
      context,
      (confirm) =>
          store.setCancelledBy(booking, by, confirmEndedPeriod: confirm),
    );
  }

  /// Chạy [action]; đơn thuộc kỳ đối soát đã qua thì hỏi lại rồi gửi kèm xác nhận.
  Future<void> _runEndedPeriod(
    BuildContext context,
    Future<void> Function(bool confirmEndedPeriod) action,
  ) async {
    final navigator = Navigator.of(context);
    try {
      await action(false);
    } on FrontDeskException catch (error) {
      if (error.errorCode != settlementPeriodEnded) {
        return showDeskError(navigator, error.message);
      }
      if (!navigator.mounted) return;
      final proceed = await confirmEndedPeriod(
        navigator.context,
        error.message,
      );
      if (!proceed || !navigator.mounted) return;
      await runDeskAction(navigator.context, () => action(true));
    }
  }

  static const _cancelledByHint =
      'Khách sạn huỷ thì kênh không còn nợ tiền đơn này, kể cả đơn không hoàn '
      'tiền (còn giữ tiền khách thì cần xem lại). Có ghi nhật ký.';

  Future<void> _cancel(BuildContext context, Booking booking) async {
    if (store.asksCancelledBy(booking)) {
      final by = await _askCancelledBy(
        context,
        title: 'Huỷ đơn ${booking.code}: ai huỷ?',
        body:
            'Mọi phòng của đơn được nhả ra. Không hoàn lại được.\n\n'
            '$_cancelledByHint',
      );
      if (by == null || !context.mounted) return;
      await _runEndedPeriod(
        context,
        (confirm) => store.cancel(booking, by: by, confirmEndedPeriod: confirm),
      );
      return;
    }
    final ok = await confirmAction(
      context,
      title: 'Huỷ đơn ${booking.code}?',
      body: 'Mọi phòng của đơn được nhả ra. Không hoàn lại được.',
      action: 'Huỷ đơn',
    );
    if (!ok || !context.mounted) return;
    await runDeskAction(context, () => store.cancel(booking));
  }
}

/// Hỏi bên huỷ đơn; `null` nếu quay lại.
Future<CancelledBy?> _askCancelledBy(
  BuildContext context, {
  required String title,
  required String body,
}) => showDialog<CancelledBy>(
  context: context,
  builder: (context) => AlertDialog(
    title: Text(title),
    content: Text(body),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Quay lại'),
      ),
      FilledButton.tonal(
        key: const ValueKey('cancelled-by-hotel'),
        onPressed: () => Navigator.pop(context, CancelledBy.hotel),
        child: const Text('Khách sạn huỷ'),
      ),
      FilledButton(
        key: const ValueKey('cancelled-by-guest'),
        onPressed: () => Navigator.pop(context, CancelledBy.guest),
        child: const Text('Khách huỷ'),
      ),
    ],
  ),
);

/// Đơn đã xác nhận mà quên nhập mã của kênh: nhập bổ sung. Lưu rồi thì không sửa được.
class _AddExternalCode extends StatefulWidget {
  const _AddExternalCode({required this.store, required this.booking});

  final FrontDeskStore store;
  final Booking booking;

  @override
  State<_AddExternalCode> createState() => _AddExternalCodeState();
}

class _AddExternalCodeState extends State<_AddExternalCode> {
  final _code = TextEditingController();

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final code = _code.text.trim();
    if (code.isEmpty) return;
    final booking = widget.booking;
    final ok = await confirmAction(
      context,
      title: 'Lưu mã $code?',
      body:
          'Mã đơn kênh ${booking.channel} cho đơn ${booking.code}. '
          'Lưu rồi thì không sửa được.',
      action: 'Lưu mã',
    );
    if (!ok || !mounted) return;
    await runDeskAction(
      context,
      () => widget.store.addExternalCode(booking, code),
    );
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        Expanded(
          child: TextField(
            key: const ValueKey('add-external-code'),
            controller: _code,
            autocorrect: false,
            decoration: InputDecoration(
              labelText: 'Mã đơn của kênh',
              helperText: 'Đơn chưa có mã kênh ${widget.booking.channel} cấp',
            ),
          ),
        ),
        ListenableBuilder(
          listenable: _code,
          builder: (context, _) => FilledButton(
            key: const ValueKey('add-external-code-save'),
            onPressed: widget.store.busy || _code.text.trim().isEmpty
                ? null
                : _save,
            child: const Text('Bổ sung mã'),
          ),
        ),
      ],
    ),
  );
}

/// Trả về mã đơn của kênh (có thể rỗng), `null` nếu quay lại.
class _ConfirmHoldDialog extends StatefulWidget {
  const _ConfirmHoldDialog({required this.helperText});

  final String helperText;

  @override
  State<_ConfirmHoldDialog> createState() => _ConfirmHoldDialogState();
}

class _ConfirmHoldDialogState extends State<_ConfirmHoldDialog> {
  final _code = TextEditingController();

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Xác nhận đơn?'),
    content: TextField(
      key: const ValueKey('external-code'),
      controller: _code,
      autocorrect: false,
      decoration: InputDecoration(
        labelText: 'Mã đơn của kênh (không bắt buộc)',
        helperText: widget.helperText,
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Quay lại'),
      ),
      FilledButton(
        key: const ValueKey('confirm'),
        onPressed: () => Navigator.pop(context, _code.text),
        child: const Text('Xác nhận'),
      ),
    ],
  );
}

class _StaySection extends StatelessWidget {
  const _StaySection({required this.store, required this.stay});

  final FrontDeskStore store;
  final Stay stay;

  String get _statusText {
    final now = store.now;
    return switch (stay.status) {
      StayStatus.reserved when now.isAfter(stay.startsAt) =>
        'Trễ ${formatDuration(now.difference(stay.startsAt))}',
      StayStatus.reserved => 'Chưa đến',
      StayStatus.checkedIn when stay.isOverdue(now) =>
        'Quá giờ ${formatDuration(now.difference(stay.endsAt))}',
      StayStatus.checkedIn =>
        'Đang ở, vào lúc ${formatMoment(stay.checkedInAt!, now)}',
      StayStatus.checkedOut =>
        'Đã trả phòng lúc ${formatMoment(stay.checkedOutAt!, now)}',
      StayStatus.noShow => 'Khách không đến',
      StayStatus.cancelled => 'Đã huỷ',
    };
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 4,
      children: [
        Text(
          stay.roomCode == null
              ? '${stay.type.label} · chưa xếp phòng'
              : 'Phòng ${stay.roomCode} · đặt hạng ${stay.type.label}',
          style: text.titleMedium,
        ),
        Text(
          '${stay.stayType.label} · '
          '${formatRange(stay.startsAt, stay.endsAt, store.now)}',
        ),
        Text(
          _statusText,
          style: stay.isOverdue(store.now)
              ? TextStyle(color: scheme.error, fontWeight: FontWeight.w600)
              : null,
        ),
        const SizedBox(height: 4),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (store.stayGuests case final api?
                when stay.status != StayStatus.cancelled &&
                    stay.status != StayStatus.noShow)
              OutlinedButton(
                key: ValueKey('stay-guests-${stay.id}'),
                onPressed: () => showStayGuests(
                  context,
                  api,
                  stay.id,
                  stay.roomCode == null
                      ? stay.type.label
                      : 'Phòng ${stay.roomCode}',
                  canDelete: store.canDeleteStayGuests,
                ),
                child: const Text('Hồ sơ lưu trú'),
              ),
            if (store.canCheckIn(stay))
              FilledButton(
                onPressed: store.busy
                    ? null
                    : () => _pickRoom(context, PickPurpose.checkIn),
                child: const Text('Check-in'),
              ),
            if (store.canAssign(stay))
              OutlinedButton(
                onPressed: store.busy
                    ? null
                    : () => _pickRoom(context, PickPurpose.assign),
                child: Text(stay.roomCode == null ? 'Xếp phòng' : 'Đổi phòng'),
              ),
            if (store.canMarkNoShow(stay))
              TextButton(
                onPressed: store.busy
                    ? null
                    : () => _confirm(
                        context,
                        title: 'Khách không đến?',
                        body:
                            'Phòng được nhả để bán tiếp. '
                            'Nếu khách đến muộn vẫn check-in được khi còn phòng.',
                        action: 'Không đến',
                        run: () => store.markNoShow(stay),
                      ),
                child: const Text('Không đến'),
              ),
            if (store.canExtend(stay))
              OutlinedButton(
                onPressed: store.busy ? null : () => _extend(context),
                child: const Text('Thêm giờ'),
              ),
            if (store.canAmend(stay))
              OutlinedButton(
                key: ValueKey('amend-${stay.id}'),
                onPressed: store.busy
                    ? null
                    : () => showDialog<void>(
                        context: context,
                        builder: (_) =>
                            _AmendStayDialog(store: store, stay: stay),
                      ),
                child: const Text('Sửa giờ'),
              ),
            if (stay.status == StayStatus.checkedIn)
              OutlinedButton(
                onPressed: store.busy || stay.isOverdue(store.now)
                    ? null
                    : () => _move(context),
                child: const Text('Chuyển phòng'),
              ),
            if (stay.status == StayStatus.checkedIn)
              FilledButton(
                onPressed: store.busy
                    ? null
                    : () => _confirm(
                        context,
                        title: 'Trả phòng ${stay.roomCode}?',
                        body: 'Thao tác này chưa có cách hoàn lại.',
                        action: 'Trả phòng',
                        run: () => store.checkOut(stay),
                      ),
                child: const Text('Trả phòng'),
              ),
          ],
        ),
        if (stay.isOverdue(store.now))
          Text(_overdueMoveHint, key: ValueKey('move-overdue-${stay.id}')),
      ],
    );
  }

  /// Máy chủ không cho chuyển phòng khi khách quá giờ: phải dời giờ ra trước.
  String get _overdueMoveHint {
    final actions = [
      if (store.canExtend(stay)) '"Thêm giờ"',
      if (store.canAmend(stay)) '"Sửa giờ"',
    ].join(' hoặc ');
    return 'Muốn chuyển phòng thì bấm $actions để dời giờ ra trước.';
  }

  /// Hộp chi tiết có thể chưa vẽ lại từ lúc khách quá giờ, nên xét lại khi bấm.
  Future<void> _move(BuildContext context) => stay.isOverdue(store.now)
      ? showDeskError(Navigator.of(context), _overdueMoveHint)
      : _pickRoom(context, PickPurpose.move);

  Future<void> _extend(BuildContext context) {
    // Chốt giờ ra mới lúc mở hộp thoại, đúng giờ lễ tân nhìn thấy.
    final end = store.extensionEnd(stay);
    final hours = end.difference(stay.endsAt).inHours;
    return _confirm(
      context,
      title: 'Thêm $hours giờ cho phòng ${stay.roomCode}?',
      body: 'Giờ ra mới: ${formatMoment(end, store.now)}.',
      action: 'Thêm giờ',
      run: () => store.extend(stay, end),
    );
  }

  Future<void> _pickRoom(BuildContext context, PickPurpose purpose) async {
    final room = await showDialog<Room>(
      context: context,
      builder: (_) => RoomPicker(store: store, stay: stay, purpose: purpose),
    );
    if (room == null || !context.mounted) return;
    await runDeskAction(
      context,
      () => switch (purpose) {
        PickPurpose.checkIn => store.checkIn(stay, room),
        PickPurpose.assign => store.assignRoom(stay, room),
        PickPurpose.move => store.moveRoom(stay, room),
      },
    );
  }

  Future<void> _confirm(
    BuildContext context, {
    required String title,
    required String body,
    required String action,
    required Future<void> Function() run,
  }) async {
    final ok = await confirmAction(
      context,
      title: title,
      body: body,
      action: action,
    );
    if (!ok || !context.mounted) return;
    await runDeskAction(context, run);
  }
}

/// Sửa giờ vào/ra dự kiến của lượt đã chốt, bắt buộc lý do (mục 8 "Sửa lượt ở đã
/// chốt"). Lỗi hiện ngay trong hộp để không mất lý do đã gõ.
class _AmendStayDialog extends StatefulWidget {
  const _AmendStayDialog({required this.store, required this.stay});

  final FrontDeskStore store;

  /// Lượt lúc mở hộp: giờ so sánh để chỉ gửi giờ đã đổi.
  final Stay stay;

  @override
  State<_AmendStayDialog> createState() => _AmendStayDialogState();
}

class _AmendStayDialogState extends State<_AmendStayDialog> {
  final _reason = TextEditingController();
  late DateTime _start = widget.stay.startsAt;
  late DateTime _end = widget.stay.endsAt;
  String? _error;
  bool _busy = false;

  /// Lần gửi trước chưa rõ kết quả: máy chủ có thể đã sửa, giờ trong hộp này đã cũ.
  /// Khoá Lưu, lễ tân đóng hộp xem giờ đang có rồi mở lại.
  bool _outcomeUnknown = false;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  bool get _changed =>
      !_start.isAtSameMomentAs(widget.stay.startsAt) ||
      !_end.isAtSameMomentAs(widget.stay.endsAt);

  /// Bộ chọn chỉ tới phút: chọn lại đúng giờ cũ thì giữ nguyên giờ cũ (kể cả giây),
  /// để không thành "đã đổi".
  static DateTime _keep(DateTime original, DateTime picked) {
    final minute = DateTime.utc(
      original.year,
      original.month,
      original.day,
      original.hour,
      original.minute,
    );
    return picked.isAtSameMomentAs(minute) ? original : picked;
  }

  Future<void> _pickDate(
    DateTime value,
    DateTime original,
    ValueChanged<DateTime> set,
  ) async {
    final now = widget.store.now;
    final picked = await showDatePicker(
      // Bản dịch có sẵn gợi ý mm/dd/yyyy trong khi ô gõ tay đọc ngày trước.
      fieldHintText: 'ngày/tháng/năm',
      context: context,
      initialDate: value,
      firstDate: DateTime.utc(value.year - 1),
      lastDate: DateTime.utc(now.year + 2),
      currentDate: now,
    );
    if (picked == null || !mounted) return;
    final next = DateTime.utc(
      picked.year,
      picked.month,
      picked.day,
      value.hour,
      value.minute,
    );
    setState(() => set(_keep(original, next)));
  }

  Future<void> _pickTime(
    DateTime value,
    DateTime original,
    ValueChanged<DateTime> set,
  ) async {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(value),
    );
    if (picked == null || !mounted) return;
    final next = DateTime.utc(
      value.year,
      value.month,
      value.day,
      picked.hour,
      picked.minute,
    );
    setState(() => set(_keep(original, next)));
  }

  Future<void> _save({bool confirmEndedPeriod = false}) async {
    // Hai lần bấm trong cùng một khung hình: lần sau không được ghi đè lỗi hay mở
    // khoá nút khi lần đầu còn đang gửi.
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    String? endedPeriod;
    try {
      await widget.store.amendStay(
        widget.stay,
        reason: _reason.text,
        startsAt: _start,
        endsAt: _end,
        confirmEndedPeriod: confirmEndedPeriod,
      );
      if (mounted) Navigator.pop(context);
    } on FrontDeskException catch (error) {
      if (error.errorCode == settlementPeriodEnded && !confirmEndedPeriod) {
        endedPeriod = error.message;
      } else if (mounted) {
        setState(() {
          _outcomeUnknown = error.outcomeUnknown;
          _error = error.outcomeUnknown
              ? '${error.message} Đóng hộp này để xem giờ đang có.'
              : error.message;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (endedPeriod == null || !mounted) return;
    if (await _askEndedPeriod(endedPeriod) && mounted) {
      await _save(confirmEndedPeriod: true);
    }
  }

  Future<bool> _askEndedPeriod(String message) =>
      confirmEndedPeriod(context, message);

  Widget _moment(
    String label,
    String key,
    DateTime value,
    DateTime original,
    ValueChanged<DateTime> set,
  ) => Wrap(
    spacing: 8,
    runSpacing: 8,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      SizedBox(width: 64, child: Text(label)),
      OutlinedButton(
        key: ValueKey('amend-$key-date'),
        onPressed: _busy ? null : () => _pickDate(value, original, set),
        child: Text(
          '${value.day.toString().padLeft(2, '0')}/'
          '${value.month.toString().padLeft(2, '0')}/${value.year}',
        ),
      ),
      OutlinedButton(
        key: ValueKey('amend-$key-time'),
        onPressed: _busy ? null : () => _pickTime(value, original, set),
        child: Text(formatTime(value)),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final stay = widget.stay;
    final now = widget.store.now;
    return PopScope(
      // Đang gửi thì không cho đóng, để lỗi (nếu có) còn chỗ hiện.
      canPop: !_busy,
      child: AlertDialog(
        title: Text(
          stay.roomCode == null
              ? 'Sửa giờ lượt ${stay.type.label}'
              : 'Sửa giờ phòng ${stay.roomCode}',
        ),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            spacing: 8,
            children: [
              Text(
                'Đang ghi: ${formatRange(stay.startsAt, stay.endsAt, now)}. '
                'Chỉ sửa giờ vào/ra dự kiến; phòng, trạng thái và tiền không đổi.',
              ),
              if (stay.status == StayStatus.checkedIn)
                const Text('Khách đang ở: giờ ra mới phải sau bây giờ.'),
              _moment(
                'Giờ vào',
                'start',
                _start,
                stay.startsAt,
                (v) => _start = v,
              ),
              _moment('Giờ ra', 'end', _end, stay.endsAt, (v) => _end = v),
              TextField(
                key: const ValueKey('amend-reason'),
                controller: _reason,
                enabled: !_busy,
                maxLength: FrontDeskStore.amendReasonMaxLength,
                // Máy chủ không nhận ký tự điều khiển, kể cả xuống dòng.
                inputFormatters: [
                  FilteringTextInputFormatter.deny(
                    RegExp(r'[\x00-\x1F\x7F-\x9F]'),
                  ),
                ],
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  labelText: 'Lý do sửa (bắt buộc)',
                  helperText:
                      'Ghi vào nhật ký. Không ghi tên, số điện thoại khách.',
                ),
              ),
              if (_error case final error?)
                Text(
                  error,
                  key: const ValueKey('amend-error'),
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _busy ? null : () => Navigator.pop(context),
            child: const Text('Đóng'),
          ),
          FilledButton(
            key: const ValueKey('amend-save'),
            onPressed:
                _busy ||
                    _outcomeUnknown ||
                    !_changed ||
                    _reason.text.trim().isEmpty
                ? null
                : _save,
            child: const Text('Lưu'),
          ),
        ],
      ),
    );
  }
}
