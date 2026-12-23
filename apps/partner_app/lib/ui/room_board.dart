import 'package:material_ui/material_ui.dart';

import '../data/front_desk_store.dart';
import '../data/models.dart';
import 'booking_detail.dart';
import 'format.dart';
import 'theme.dart';
import 'walk_in_dialog.dart';

class RoomBoard extends StatelessWidget {
  const RoomBoard({super.key, required this.store});

  final FrontDeskStore store;

  @override
  Widget build(BuildContext context) {
    if (store.rooms.isEmpty) {
      return const Center(child: Text('Khách sạn chưa có phòng nào'));
    }
    final floors = store.rooms.map((r) => r.floor).toSet().toList()
      ..sort((a, b) => b.compareTo(a));
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        _FreeSummary(store: store),
        const SizedBox(height: 12),
        for (final floor in floors)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 8,
                children: [
                  for (final room in store.rooms.where((r) => r.floor == floor))
                    Expanded(
                      child: _RoomTile(store: store, room: room),
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _FreeSummary extends StatelessWidget {
  const _FreeSummary({required this.store});

  final FrontDeskStore store;

  @override
  Widget build(BuildContext context) {
    String count(RoomType type) {
      final rooms = store.rooms.where((r) => r.type == type);
      final free = rooms.where((r) => store.stateOf(r) == RoomState.free);
      return '${type.label} ${free.length}/${rooms.length}';
    }

    return Wrap(
      spacing: 16,
      runSpacing: 4,
      children: [
        Text('Đang trống', style: Theme.of(context).textTheme.titleSmall),
        for (final type in {for (final r in store.rooms) r.type})
          Text(count(type)),
      ],
    );
  }
}

class _RoomTile extends StatelessWidget {
  const _RoomTile({required this.store, required this.room});

  final FrontDeskStore store;
  final Room room;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final now = store.now;
    final state = store.stateOf(room);
    final (background, foreground) = state.colors(scheme);
    final current = store.currentStay(room);
    final next = store.nextStay(room);
    final cleaning = state == RoomState.cleaning
        ? store.cleaningStay(room)
        : null;
    final stay = current ?? cleaning ?? next;
    final endingSoon = current != null && store.isEndingSoon(current);

    final timing = switch (state) {
      RoomState.occupied =>
        'Còn ${formatDuration(current!.endsAt.difference(now))}',
      RoomState.overdue => formatDuration(now.difference(current!.endsAt)),
      RoomState.awaiting =>
        'Trễ ${formatDuration(now.difference(next!.startsAt))}',
      RoomState.cleaning =>
        'Còn ${formatDuration(cleaning!.occupiedUntil!.difference(now))}',
      RoomState.free || RoomState.inactive => null,
    };
    // Với phòng đang ở hoặc trống, báo trước khách kế tiếp.
    final upcoming = state == RoomState.awaiting ? null : next;

    return Material(
      color: background,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: endingSoon
            ? BorderSide(color: scheme.tertiary, width: 4)
            : state == RoomState.free
            ? BorderSide(color: scheme.outlineVariant)
            : BorderSide.none,
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: ValueKey('room-${room.code}'),
        // Phòng trống thì nhận khách vãng lai, phòng có khách thì xem đơn.
        onTap: switch (state) {
          RoomState.free => () => showWalkInDialog(context, store, room),
          RoomState.inactive => null,
          _ => () => showBookingDetail(
            context,
            store,
            store.bookingOf(stay!).id,
          ),
        },
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 92),
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: DefaultTextStyle(
              style: text.bodyMedium!.copyWith(color: foreground),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    room.code,
                    style: text.titleLarge!.copyWith(
                      color: foreground,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    room.type.label,
                    style: text.bodySmall!.copyWith(color: foreground),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    endingSoon ? 'Sắp hết giờ' : state.label,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  if (timing != null) Text(timing),
                  if (upcoming != null)
                    Text('Kế tiếp ${formatMoment(upcoming.startsAt, now)}'),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
