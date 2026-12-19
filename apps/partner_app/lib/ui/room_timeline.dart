import 'dart:math';
import 'dart:ui' show PointerDeviceKind;

import 'package:material_ui/material_ui.dart';

import '../data/front_desk_store.dart';
import '../data/models.dart';
import 'booking_detail.dart';
import 'format.dart';
import 'theme.dart';

const _hourWidth = 56.0;
const _rowHeight = 44.0;
const _labelWidth = 64.0;
const _headerHeight = 28.0;
const _dayWidth = 24 * _hourWidth;

/// Một thanh trên sơ đồ: lượt ở và khoảng nó chiếm phòng.
class _Bar {
  _Bar(this.booking, this.stay, this.from, this.to);

  final Booking booking;
  final Stay stay;
  final DateTime from;
  final DateTime to;
}

/// Khoảng chiếm phòng thật: đến sớm tính từ lúc đến, đã trả tính tới lúc trả, khách
/// quá giờ còn trong phòng thì tính tới bây giờ.
_Bar _barFor(Booking booking, Stay stay, DateTime now) {
  final arrived = stay.checkedInAt;
  final from = arrived != null && arrived.isBefore(stay.startsAt)
      ? arrived
      : stay.startsAt;
  final to = switch (stay.status) {
    StayStatus.checkedOut => stay.checkedOutAt ?? stay.endsAt,
    StayStatus.checkedIn when stay.isOverdue(now) => now,
    _ => stay.endsAt,
  };
  return _Bar(booking, stay, from, to);
}

/// Sơ đồ phòng theo giờ của một ngày, chỉ để xem: không kéo thả, không sửa giờ.
/// Bấm vào thanh thì mở chi tiết đơn.
///
/// Dùng danh sách đơn [FrontDeskStore] đã tải, nên chỉ xem từ hôm nay trở đi.
/// Thanh chưa vẽ phút dọn phòng.
class RoomTimeline extends StatefulWidget {
  const RoomTimeline({
    super.key,
    required this.store,
    this.lockedRoomCodes = const {},
  });

  final FrontDeskStore store;

  /// Phòng đang khoá bán trên app.
  final Set<String> lockedRoomCodes;

  @override
  State<RoomTimeline> createState() => _RoomTimelineState();
}

class _RoomTimelineState extends State<RoomTimeline> {
  /// Số ngày sau hôm nay. Giữ theo số ngày để qua nửa đêm vẫn đúng "hôm nay".
  int _ahead = 0;
  late final ScrollController _body;
  late final ScrollController _header;

  @override
  void initState() {
    super.initState();
    // Mở ra thấy ngay quanh giờ hiện tại.
    final offset = max(0, widget.store.now.hour - 2) * _hourWidth;
    _body = ScrollController(initialScrollOffset: offset)..addListener(_sync);
    _header = ScrollController(initialScrollOffset: offset);
  }

  void _sync() {
    if (_header.hasClients) _header.jumpTo(_body.offset);
  }

  @override
  void dispose() {
    _body.dispose();
    _header.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    if (store.rooms.isEmpty) {
      return const Center(child: Text('Khách sạn chưa có phòng nào'));
    }
    final now = store.now;
    final day = DateTime(now.year, now.month, now.day + _ahead);
    final end = DateTime(day.year, day.month, day.day + 1);

    final byRoom = <String, List<_Bar>>{};
    final unassigned = <_Bar>[];
    for (final booking in store.bookings) {
      if (booking.status != BookingStatus.confirmed &&
          booking.status != BookingStatus.held) {
        continue;
      }
      for (final stay in booking.stays) {
        if (stay.status == StayStatus.cancelled ||
            stay.status == StayStatus.noShow) {
          continue;
        }
        final bar = _barFor(booking, stay, now);
        if (!bar.from.isBefore(end) || !bar.to.isAfter(day)) continue;
        final room = stay.roomId;
        room == null ? unassigned.add(bar) : (byRoom[room] ??= []).add(bar);
      }
    }

    // Đơn chưa xếp phòng: các lượt không chồng giờ dùng chung một hàng.
    unassigned.sort((a, b) => a.from.compareTo(b.from));
    final lanes = <List<_Bar>>[];
    for (final bar in unassigned) {
      final lane = lanes.where((l) => !l.last.to.isAfter(bar.from)).firstOrNull;
      lane == null ? lanes.add([bar]) : lane.add(bar);
    }

    final rooms = [...store.rooms]..sort((a, b) => a.code.compareTo(b.code));
    final rows = <(Widget, List<_Bar>)>[
      for (var i = 0; i < lanes.length; i++)
        (Text(i == 0 ? 'Chưa xếp' : '', textAlign: TextAlign.center), lanes[i]),
      for (final room in rooms)
        (_roomLabel(room), byRoom[room.id] ?? const <_Bar>[]),
    ];
    final line = BorderSide(
      color: Theme.of(context).colorScheme.outlineVariant,
    );

    return Column(
      children: [
        _dayPicker(day),
        Row(
          children: [
            const SizedBox(width: _labelWidth),
            Expanded(
              child: SingleChildScrollView(
                controller: _header,
                scrollDirection: Axis.horizontal,
                physics: const NeverScrollableScrollPhysics(),
                child: SizedBox(
                  width: _dayWidth,
                  height: _headerHeight,
                  child: Row(
                    children: [
                      for (var hour = 0; hour < 24; hour++)
                        SizedBox(width: _hourWidth, child: Text('$hour giờ')),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
        Expanded(
          child: SingleChildScrollView(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: _labelWidth,
                  child: Column(
                    children: [
                      for (final (label, _) in rows)
                        Container(
                          height: _rowHeight,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            border: Border(bottom: line),
                          ),
                          child: label,
                        ),
                    ],
                  ),
                ),
                Expanded(
                  // Web và máy tính: kéo ngang bằng chuột được.
                  child: ScrollConfiguration(
                    behavior: ScrollConfiguration.of(
                      context,
                    ).copyWith(dragDevices: PointerDeviceKind.values.toSet()),
                    child: Scrollbar(
                      controller: _body,
                      thumbVisibility: true,
                      child: SingleChildScrollView(
                        controller: _body,
                        scrollDirection: Axis.horizontal,
                        // Chừa chỗ cho thanh cuộn, không đè lên hàng cuối.
                        child: Container(
                          width: _dayWidth,
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Column(
                            children: [
                              for (final (_, bars) in rows)
                                _row(bars, day, now, line),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _dayPicker(DateTime day) {
    final date =
        '${day.day.toString().padLeft(2, '0')}/'
        '${day.month.toString().padLeft(2, '0')}';
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        IconButton(
          key: const ValueKey('timelinePrevious'),
          tooltip: 'Ngày trước',
          onPressed: _ahead == 0 ? null : () => setState(() => _ahead--),
          icon: const Icon(Icons.chevron_left),
        ),
        Text(
          _ahead == 0 ? 'Hôm nay $date' : date,
          style: Theme.of(context).textTheme.titleSmall,
        ),
        IconButton(
          key: const ValueKey('timelineNext'),
          tooltip: 'Ngày sau',
          onPressed: () => setState(() => _ahead++),
          icon: const Icon(Icons.chevron_right),
        ),
      ],
    );
  }

  Widget _roomLabel(Room room) => Column(
    mainAxisAlignment: MainAxisAlignment.center,
    children: [
      Text(room.code, style: const TextStyle(fontWeight: FontWeight.w700)),
      if (!room.active)
        const Text('Ngừng', style: TextStyle(fontSize: 11))
      else if (widget.lockedRoomCodes.contains(room.code))
        const Icon(Icons.lock, size: 14, semanticLabel: 'Đang khoá trên app'),
    ],
  );

  Widget _row(List<_Bar> bars, DateTime day, DateTime now, BorderSide line) {
    final scheme = Theme.of(context).colorScheme;
    double x(DateTime t) =>
        (t.difference(day).inMinutes / 60 * _hourWidth).clamp(0, _dayWidth);
    return Container(
      height: _rowHeight,
      decoration: BoxDecoration(border: Border(bottom: line)),
      child: Stack(
        children: [
          for (var hour = 1; hour < 24; hour++)
            Positioned(
              left: hour * _hourWidth,
              top: 0,
              bottom: 0,
              child: SizedBox(
                width: 1,
                child: ColoredBox(color: line.color.withValues(alpha: 0.5)),
              ),
            ),
          for (final bar in bars)
            Positioned(
              left: x(bar.from),
              // Lượt rất ngắn vẫn phải bấm được.
              width: max(x(bar.to) - x(bar.from), 12),
              top: 4,
              bottom: 4,
              child: _barView(bar, now, scheme),
            ),
          if (_ahead == 0)
            Positioned(
              left: x(now),
              top: 0,
              bottom: 0,
              child: IgnorePointer(
                child: SizedBox(
                  width: 2,
                  child: ColoredBox(color: scheme.error),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _barView(_Bar bar, DateTime now, ColorScheme scheme) {
    final stay = bar.stay;
    final state = switch (stay.status) {
      StayStatus.checkedIn =>
        stay.isOverdue(now) ? RoomState.overdue : RoomState.occupied,
      StayStatus.checkedOut => RoomState.inactive,
      _ => RoomState.awaiting,
    };
    final (background, foreground) = state.colors(scheme);
    final label = switch (stay.status) {
      StayStatus.checkedOut => 'Đã trả',
      StayStatus.checkedIn => state.label,
      _ => bar.booking.status == BookingStatus.held ? 'Giữ chỗ' : 'Đã đặt',
    };
    final text =
        '$label · ${bar.booking.guestLabel} · '
        '${formatRange(stay.startsAt, stay.endsAt, now)}';
    return Tooltip(
      message: text,
      child: Material(
        color: background,
        borderRadius: BorderRadius.circular(6),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey('timeline-${stay.id}'),
          onTap: () => showBookingDetail(context, widget.store, bar.booking.id),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                text,
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: foreground, fontSize: 12),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
