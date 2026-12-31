import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../data/front_desk_store.dart';
import '../data/models.dart';
import 'booking_detail.dart';
import 'desk_action.dart';
import 'format.dart';
import 'motion.dart';
import 'theme.dart';
import 'walk_in_dialog.dart';

/// Khách sạn mới mở chưa có phòng: chỉ chỗ thêm, vì mọi việc khác đều cần có phòng.
class NoRooms extends StatelessWidget {
  const NoRooms({super.key, this.onAdd});

  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 12,
        children: [
          const Text('Khách sạn chưa có phòng nào'),
          if (onAdd == null)
            const Text(
              'Chủ hoặc Quản lý thêm phòng ở mục "Hạng phòng và phòng".',
              textAlign: TextAlign.center,
            )
          else
            FilledButton(
              key: const ValueKey('addFirstRooms'),
              onPressed: onAdd,
              child: const Text('Thêm hạng phòng và phòng'),
            ),
        ],
      ),
    ),
  );
}

/// Sơ đồ phòng theo tầng, lọc được theo tầng, hạng, trạng thái. Lọc và cỡ ô chỉ
/// đổi cách xem, không đổi trạng thái phòng hay đơn.
class RoomBoard extends StatefulWidget {
  const RoomBoard({
    super.key,
    required this.store,
    this.lockedRoomCodes = const {},
    this.onAddRooms,
  });

  final FrontDeskStore store;

  /// Phòng đang khoá bán trên app.
  final Set<String> lockedRoomCodes;

  /// Mở màn thêm phòng khi khách sạn chưa có phòng; null: người này không có quyền.
  final VoidCallback? onAddRooms;

  @override
  State<RoomBoard> createState() => _RoomBoardState();
}

class _RoomBoardState extends State<RoomBoard> {
  int? _floor;
  RoomType? _type;
  RoomState? _state;
  bool _compact = false;

  /// Lọc tầng, hạng và cỡ ô gập lại để phòng lên gần đầu màn.
  bool _more = false;

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    if (store.rooms.isEmpty) {
      return NoRooms(onAdd: widget.onAddRooms);
    }
    final floors = store.rooms.map((r) => r.floor).toSet().toList()
      ..sort((a, b) => b.compareTo(a));
    final types = {for (final r in store.rooms) r.type}.toList();
    final states = {for (final r in store.rooms) r: store.stateOf(r)};
    // Lựa chọn không còn trong dữ liệu thì bỏ qua, không để sơ đồ trống mãi.
    final floor = floors.length > 1 && floors.contains(_floor) ? _floor : null;
    final type = types.length > 1 && types.contains(_type) ? _type : null;
    final state = _state;
    // Đơn mới chờ nhận của từng phòng, giữ đơn đứng đầu newBookings.
    final newByRoom = <String, Booking>{};
    for (final booking in store.newBookings) {
      for (final stay in booking.stays) {
        final room = stay.roomId;
        if (stay.status == StayStatus.reserved && room != null) {
          newByRoom.putIfAbsent(room, () => booking);
        }
      }
    }
    // Phòng cần quầy xử lý thì bộ lọc nào cũng không được giấu.
    bool urgent(Room r) {
      if (newByRoom.containsKey(r.id)) return true;
      final current = store.currentStay(r);
      return states[r] == RoomState.overdue ||
          states[r] == RoomState.awaiting ||
          store.needsRushCleaning(r) ||
          current != null && store.isEndingSoon(current);
    }

    bool matches(Room r) =>
        (floor == null || r.floor == floor) &&
        (type == null || r.type == type) &&
        (state == null || states[r] == state);
    final visible = store.rooms.where((r) => urgent(r) || matches(r)).toList();
    final keptOutsideFilter = visible.any((r) => !matches(r));
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final minTile = (_compact ? 68.0 : 84.0) * scale;

    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = 8.0;
        final columns = max(
          1,
          (constraints.maxWidth - 24 + gap) ~/ (minTile + gap),
        );
        final rows = <List<Room>>[];
        for (final floor in floors) {
          final onFloor = visible.where((r) => r.floor == floor).toList();
          for (var i = 0; i < onFloor.length; i += columns) {
            rows.add(onFloor.sublist(i, min(i + columns, onFloor.length)));
          }
        }
        // Tầng ít phòng hơn số cột thì ô giãn ra, không chừa chỗ trống.
        final widest = floors
            .map((f) => visible.where((r) => r.floor == f).length)
            .fold(1, max);
        final perRow = min(columns, widest);
        return FadeOnChange(
          value: (floor, type, state, _compact),
          child: ListView.builder(
            padding: const EdgeInsets.all(12),
            itemCount: 1 + max(1, rows.length),
            itemBuilder: (context, index) {
              if (index == 0) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _header(context, floors, types, states, floor, type),
                    if (keptOutsideFilter)
                      const Padding(
                        padding: EdgeInsets.only(bottom: 4),
                        child: Text(
                          'Phòng cần xử lý vẫn hiện dù đang lọc',
                          key: ValueKey('room-filter-kept'),
                        ),
                      ),
                  ],
                );
              }
              if (rows.isEmpty) return _noMatch();
              final row = rows[index - 1];
              return Padding(
                padding: const EdgeInsets.only(bottom: gap),
                child: IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: gap,
                    children: [
                      for (final room in row)
                        Expanded(
                          child: RepaintBoundary(
                            child: _RoomTile(
                              store: store,
                              room: room,
                              compact: _compact,
                              locked: widget.lockedRoomCodes.contains(
                                room.code,
                              ),
                              newBooking: newByRoom[room.id],
                            ),
                          ),
                        ),
                      // Hàng lẻ cuối tầng giữ cỡ ô như hàng trên.
                      for (var i = row.length; i < perRow; i++) const Spacer(),
                    ],
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }

  Widget _noMatch() => Column(
    children: [
      const Text('Không có phòng khớp bộ lọc', textAlign: TextAlign.center),
      TextButton(
        key: const ValueKey('room-filter-clear'),
        onPressed: () => setState(() {
          _floor = null;
          _type = null;
          _state = null;
        }),
        child: const Text('Bỏ lọc'),
      ),
    ],
  );

  Widget _header(
    BuildContext context,
    List<int> floors,
    List<RoomType> types,
    Map<Room, RoomState> states,
    int? floor,
    RoomType? type,
  ) {
    Widget chips(List<Widget> children) => Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Wrap(spacing: 8, runSpacing: 4, children: children),
    );
    // Bấm lại chip đang chọn là bỏ lọc.
    Widget chip(String key, String label, bool selected, VoidCallback onTap) =>
        ChoiceChip(
          key: ValueKey(key),
          label: Text(label),
          selected: selected,
          onSelected: (_) => setState(onTap),
        );
    int count(bool Function(Room) test) =>
        widget.store.rooms.where(test).length;

    // Đang lọc tầng hay hạng thì nút ghi ra, gập lại vẫn biết.
    final active = [
      if (floor != null) _floorLabel(floor),
      if (type != null) type.label,
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _FreeSummary(store: widget.store),
        const SizedBox(height: 4),
        // Một hàng cuộn ngang: phòng không bị đẩy xuống trên điện thoại.
        SingleChildScrollView(
          key: const ValueKey('room-status-filters'),
          scrollDirection: Axis.horizontal,
          child: Row(
            spacing: 8,
            children: [
              FilterChip(
                key: const ValueKey('room-filter-more'),
                avatar: const Icon(Icons.tune, size: 18),
                showCheckmark: false,
                label: Text(active.isEmpty ? 'Lọc, cỡ ô' : active.join(', ')),
                selected: _more || active.isNotEmpty,
                onSelected: (_) => setState(() => _more = !_more),
              ),
              for (final s in RoomState.values)
                if (_state == s || states.containsValue(s))
                  chip(
                    'state-${s.name}',
                    '${s.label} (${states.values.where((v) => v == s).length})',
                    _state == s,
                    () => _state = _state == s ? null : s,
                  ),
            ],
          ),
        ),
        if (_more) ...[
          if (floors.length > 1)
            chips([
              for (final f in floors)
                chip(
                  'floor-$f',
                  '${_floorLabel(f)} (${count((r) => r.floor == f)})',
                  floor == f,
                  () => _floor = floor == f ? null : f,
                ),
            ]),
          if (types.length > 1)
            chips([
              for (final t in types)
                chip(
                  'type-${t.code}',
                  '${t.label} (${count((r) => r.type == t)})',
                  type == t,
                  () => _type = type == t ? null : t,
                ),
            ]),
          chips([
            chip('cell-compact', 'Ô gọn', _compact, () => _compact = true),
            chip('cell-medium', 'Ô vừa', !_compact, () => _compact = false),
          ]),
        ],
        const SizedBox(height: 4),
      ],
    );
  }

  /// Mã phòng không theo kiểu số thì không biết tầng.
  static String _floorLabel(int floor) =>
      floor == 0 ? 'Không rõ tầng' : 'Tầng $floor';
}

class _FreeSummary extends StatelessWidget {
  const _FreeSummary({required this.store});

  final FrontDeskStore store;

  @override
  Widget build(BuildContext context) {
    String count(RoomType type) {
      final rooms = store.rooms.where((r) => r.type == type);
      // Chưa dọn vẫn bán được (câu 101: A), nên vẫn tính là trống.
      final free = rooms.where(store.canWalkIn);
      final dirty = free.where((r) => store.uncleaned(r) != null).length;
      final note = dirty == 0 ? '' : ' ($dirty chưa dọn)';
      return '${type.label} ${free.length}/${rooms.length}$note';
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
  const _RoomTile({
    required this.store,
    required this.room,
    required this.compact,
    required this.locked,
    required this.newBooking,
  });

  final FrontDeskStore store;
  final Room room;

  /// Ô gọn bỏ hạng và khách kế tiếp.
  final bool compact;

  /// Đang khoá bán trên app; quầy vẫn xếp khách được.
  final bool locked;

  /// Đơn mới chưa nhận đã xếp phòng này. Có thì chạm ô mở đơn đó.
  final Booking? newBooking;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final now = store.now;
    final state = store.stateOf(room);
    final (background, foreground) = state.colors(scheme);
    final current = store.currentStay(room);
    final next = store.nextStay(room);
    final cleaning = state == RoomState.cleaning || state == RoomState.uncleaned
        ? store.cleaningStay(room)
        : null;
    final stay = current ?? cleaning ?? next;
    // "Chưa dọn" nhắc cả khi phòng đã có khách kế tiếp chờ (trạng thái chính là "Chờ khách").
    final uncleaned = store.uncleaned(room);
    final rush = store.needsRushCleaning(room);
    final endingSoon = current != null && store.isEndingSoon(current);

    // Khoảng trắng không ngắt: ô hẹp chỉ xuống dòng sau "Còn", "Trễ".
    String span(Duration d) => formatDuration(d).replaceAll(' ', '\u00a0');
    final timing = switch (state) {
      RoomState.occupied => 'Còn ${span(current!.endsAt.difference(now))}',
      RoomState.overdue => span(now.difference(current!.endsAt)),
      RoomState.awaiting => 'Trễ ${span(now.difference(next!.startsAt))}',
      RoomState.cleaning =>
        'Còn ${span(cleaning!.occupiedUntil!.difference(now))}',
      RoomState.uncleaned => switch (cleaning?.occupiedUntil) {
        final until? => 'Giữ ${span(until.difference(now))}',
        null => 'Trả ${formatMoment(uncleaned!.vacatedAt, now)}',
      },
      RoomState.free || RoomState.inactive => null,
    };
    // Giờ ra của khách đang trong phòng.
    final checkout = current == null
        ? null
        : 'Ra ${formatMoment(current.endsAt, now)}';
    // Với phòng đang ở hoặc trống, báo trước khách kế tiếp.
    final upcoming = state == RoomState.awaiting || compact ? null : next;

    final newBooking = this.newBooking;
    final walkIn = store.canWalkIn(room);
    final currentBooking = walkIn || stay == null
        ? null
        : store.bookingOf(stay);
    // Việc theo trạng thái phòng: trống (kể cả chưa dọn mà hết giờ dọn) thì nhận khách vãng
    // lai, có khách thì xem đơn.
    final VoidCallback? stateAction = switch (state) {
      _ when walkIn => () => showWalkInDialog(context, store, room),
      RoomState.inactive => null,
      _ => () => showBookingDetail(context, store, currentBooking!.id),
    };
    // Tên khách của lượt đang ở hoặc đang chờ; [Booking.guestLabel] đã theo ẩn danh.
    final guestStay = current ?? (state == RoomState.awaiting ? next : null);
    final guest = guestStay == null
        ? null
        : store.bookingOf(guestStay).guestLabel;
    // Ô đang mở đơn mới thì việc theo trạng thái nằm ở nút phụ, không mất đi.
    final otherLabel = newBooking == null || currentBooking?.id == newBooking.id
        ? null
        : switch (state) {
            _ when walkIn => 'Vãng lai',
            RoomState.awaiting => 'Đơn đến',
            RoomState.occupied || RoomState.overdue => 'Đơn đang ở',
            RoomState.cleaning || RoomState.uncleaned => 'Đơn vừa trả',
            RoomState.free || RoomState.inactive => null,
          };
    final busy = store.busy;

    return Material(
      color: background,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: rush
            ? BorderSide(color: scheme.error, width: 4)
            : endingSoon
            ? BorderSide(color: scheme.tertiary, width: 4)
            : state == RoomState.free
            ? BorderSide(color: scheme.outlineVariant)
            : BorderSide.none,
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: ValueKey('room-${room.code}'),
        onTap: newBooking == null
            ? stateAction
            : () => showBookingDetail(context, store, newBooking.id),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: compact ? 72 : 92),
          child: Padding(
            padding: EdgeInsets.all(compact ? 8 : 10),
            child: DefaultTextStyle(
              style: text.bodyMedium!.copyWith(
                color: foreground,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        room.code,
                        style: (compact ? text.titleMedium! : text.titleLarge!)
                            .copyWith(
                              color: foreground,
                              fontWeight: FontWeight.w700,
                            ),
                      ),
                      // Phòng ngừng dùng đã ghi ở trạng thái, như sơ đồ theo giờ.
                      if (locked && room.active)
                        Tooltip(
                          message: 'Đang khoá trên app',
                          excludeFromSemantics: true,
                          child: Icon(
                            Icons.lock,
                            size: 16,
                            color: foreground,
                            semanticLabel: 'Đang khoá trên app',
                          ),
                        ),
                    ],
                  ),
                  if (!compact) ...[
                    // Tên khách chung dòng với hạng để ô không cao thêm: điện thoại vẫn
                    // thấy phòng khi có nhiều lời nhắc.
                    Text(
                      guest == null
                          ? room.type.label
                          : '$guest · ${room.type.label}',
                      key: guest == null
                          ? null
                          : ValueKey('room-guest-${room.code}'),
                      maxLines: guest == null ? null : 1,
                      overflow: guest == null ? null : TextOverflow.ellipsis,
                      style: text.bodySmall!.copyWith(color: foreground),
                    ),
                    const SizedBox(height: 4),
                  ],
                  if (newBooking != null)
                    const Text(
                      'Đơn mới',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                  Text(
                    endingSoon ? 'Sắp hết giờ' : state.label,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  if (compact && guest != null)
                    Text(
                      guest,
                      key: ValueKey('room-guest-${room.code}'),
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                    ),
                  if (timing != null) Text(timing),
                  if (uncleaned != null && state != RoomState.uncleaned)
                    const Text('Chưa dọn'),
                  if (rush)
                    Text(
                      'Dọn gấp',
                      key: ValueKey('room-rush-${room.code}'),
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  if (checkout != null) Text(checkout),
                  if (upcoming != null)
                    Text('Kế tiếp ${formatMoment(upcoming.startsAt, now)}'),
                  if (otherLabel != null)
                    TextButton(
                      key: ValueKey('room-other-${room.code}'),
                      style: TextButton.styleFrom(
                        foregroundColor: foreground,
                        padding: EdgeInsets.zero,
                        minimumSize: const Size(48, 48),
                        textStyle: const TextStyle(
                          fontWeight: FontWeight.w700,
                          decoration: TextDecoration.underline,
                        ),
                      ),
                      onPressed: stateAction,
                      child: Text(otherLabel),
                    ),
                  if (uncleaned != null)
                    TextButton(
                      key: ValueKey('room-cleaned-${room.code}'),
                      style: TextButton.styleFrom(
                        foregroundColor: foreground,
                        padding: EdgeInsets.zero,
                        minimumSize: const Size(48, 48),
                        textStyle: const TextStyle(
                          fontWeight: FontWeight.w700,
                          decoration: TextDecoration.underline,
                        ),
                      ),
                      onPressed: busy
                          ? null
                          : () => markRoomCleaned(context, store, room),
                      child: const Text('Đã dọn xong'),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
