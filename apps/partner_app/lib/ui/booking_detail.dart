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
      BookingStatus.cancelled => 'Đã huỷ',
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

  Future<void> _cancel(BuildContext context, Booking booking) async {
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

Future<bool> confirmAction(
  BuildContext context, {
  required String title,
  required String body,
  required String action,
}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: Text(body),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Quay lại'),
        ),
        FilledButton(
          key: const ValueKey('confirm'),
          onPressed: () => Navigator.pop(context, true),
          child: Text(action),
        ),
      ],
    ),
  );
  return ok ?? false;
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
            if (stay.status == StayStatus.checkedIn)
              OutlinedButton(
                onPressed: store.busy
                    ? null
                    : () => _pickRoom(context, PickPurpose.move),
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
      ],
    );
  }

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
