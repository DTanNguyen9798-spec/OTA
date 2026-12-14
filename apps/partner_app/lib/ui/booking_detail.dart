import 'package:material_ui/material_ui.dart';

import '../data/front_desk_store.dart';
import '../data/models.dart';
import 'format.dart';
import 'room_picker.dart';

Future<void> showBookingDetail(
  BuildContext context,
  FrontDeskStore store,
  Booking booking,
) => showDialog<void>(
  context: context,
  builder: (_) => Dialog(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 520),
      child: ListenableBuilder(
        listenable: store,
        builder: (_, _) => _BookingDetail(store: store, booking: booking),
      ),
    ),
  ),
);

class _BookingDetail extends StatelessWidget {
  const _BookingDetail({required this.store, required this.booking});

  final FrontDeskStore store;
  final Booking booking;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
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
          const SizedBox(height: 12),
          Text('Mã check-in', style: text.labelMedium),
          SelectableText(
            booking.checkInCode,
            style: text.headlineMedium!.copyWith(
              fontWeight: FontWeight.w700,
              letterSpacing: 4,
            ),
          ),
          if (booking.isNew) ...[
            const SizedBox(height: 12),
            FilledButton(
              onPressed: () => store.acknowledge(booking),
              child: const Text('Nhận đơn'),
            ),
          ],
          for (final stay in booking.stays) ...[
            const Divider(height: 32),
            _StaySection(store: store, stay: stay),
          ],
        ],
      ),
    );
  }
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
            if (store.canCheckIn(stay))
              FilledButton(
                onPressed: () => _pickRoom(context, forCheckIn: true),
                child: const Text('Check-in'),
              ),
            if (stay.status == StayStatus.reserved)
              OutlinedButton(
                onPressed: () => _pickRoom(context, forCheckIn: false),
                child: Text(stay.roomCode == null ? 'Xếp phòng' : 'Đổi phòng'),
              ),
            if (store.canMarkNoShow(stay))
              TextButton(
                onPressed: () => _confirm(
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
            if (stay.status == StayStatus.checkedIn)
              FilledButton(
                onPressed: () => _confirm(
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

  Future<void> _pickRoom(
    BuildContext context, {
    required bool forCheckIn,
  }) async {
    final room = await showDialog<Room>(
      context: context,
      builder: (_) =>
          RoomPicker(store: store, stay: stay, forCheckIn: forCheckIn),
    );
    if (room == null || !context.mounted) return;
    _run(
      context,
      () =>
          forCheckIn ? store.checkIn(stay, room) : store.assignRoom(stay, room),
    );
  }

  Future<void> _confirm(
    BuildContext context, {
    required String title,
    required String body,
    required String action,
    required VoidCallback run,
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
    if (ok != true || !context.mounted) return;
    _run(context, run);
  }

  /// Báo lỗi bằng hộp thoại, vì SnackBar sẽ nằm khuất sau chi tiết đơn.
  void _run(BuildContext context, VoidCallback action) {
    try {
      action();
    } on FrontDeskException catch (error) {
      showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Chưa thực hiện được'),
          content: Text(error.message),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Đã hiểu'),
            ),
          ],
        ),
      );
    }
  }
}
