import 'dart:math';
import 'dart:ui' show PointerDeviceKind;

import 'package:material_ui/material_ui.dart';

import '../data/front_desk_store.dart';
import '../data/models.dart';
import 'booking_detail.dart';
import 'inventory_screen.dart';
import 'desk_action.dart';
import 'format.dart';
import 'motion.dart';
import 'room_board.dart';
import 'theme.dart';
import 'walk_in_dialog.dart';

const _hourWidth = 56.0;
const _rowHeight = 44.0;
const _labelWidth = 64.0;
const _headerHeight = 28.0;
const _headingHeight = 28.0;
const _dayWidth = 24 * _hourWidth;

/// Một thanh trên sơ đồ: lượt ở, khoảng khách dùng phòng và phần dọn phòng sau đó.
class _Bar {
  _Bar(this.booking, this.stay, this.from, this.to, this.cleaning);

  final Booking booking;
  final Stay stay;
  final DateTime from;
  final DateTime to;

  /// Phần dọn phòng database đã giữ, null khi không có phút dọn.
  final (DateTime, DateTime)? cleaning;

  /// Hết chỗ thanh chiếm trên sơ đồ, kể cả phần dọn.
  DateTime get end {
    final clean = cleaning?.$2;
    return clean != null && clean.isAfter(to) ? clean : to;
  }
}

/// Một hàng của sơ đồ: tiêu đề hạng ([heading]) hoặc hàng phòng, hàng chưa xếp.
typedef _Line = ({String? heading, Widget label, Room? room, List<_Bar> bars});

/// Khoảng khách dùng phòng: đến sớm tính từ lúc đến, đã trả tính tới lúc trả, khách
/// quá giờ còn trong phòng thì tính tới bây giờ.
///
/// Phần dọn lấy đúng như database ghi (`occupiedUntil`, phút dọn chụp lúc thêm lượt):
/// bắt đầu từ giờ ra, hoặc giờ trả nếu trả sớm. Trả muộn, quá giờ thì database không
/// kéo dài khoảng chiếm, nên phần dọn nằm dưới thanh khách.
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

  // Cùng công thức với trigger `booking_rooms`: giờ ra hoặc giờ trả sớm, không trước
  // giờ vào.
  final occupiedFrom = arrived ?? stay.startsAt;
  final out = stay.checkedOutAt;
  var cleanFrom = out != null && out.isBefore(stay.endsAt) ? out : stay.endsAt;
  if (cleanFrom.isBefore(occupiedFrom)) cleanFrom = occupiedFrom;
  final until = stay.occupiedUntil;
  final cleaning = until != null && until.isAfter(cleanFrom)
      ? (cleanFrom, until)
      : null;
  return _Bar(booking, stay, from, to, cleaning);
}

/// Sơ đồ phòng theo giờ của một ngày: không kéo thả, không sửa giờ. Bấm vào thanh
/// thì mở chi tiết đơn. Chạm ô trống của một phòng: khối 30 phút hiện tại thì nhận
/// khách vãng lai vào phòng đó, khối sau này thì nhập đơn kênh điền sẵn giờ, hạng.
///
/// Từ hôm nay trở đi dùng danh sách đơn [FrontDeskStore] đã tải. Ngày đã qua tải
/// riêng từ máy chủ: lượt đã trả tô xám, chạm ô trống không tạo đơn. Bấm thanh mở
/// chi tiết đơn tải riêng (đơn cũ đã rời danh sách vẫn ghi thu, sửa được), đóng lại
/// thì tải lại ngày đang xem.
/// Đơn huỷ, hết hạn giữ chỗ và lượt huỷ, không đến không chiếm phòng nên không vẽ.
class RoomTimeline extends StatefulWidget {
  const RoomTimeline({
    super.key,
    required this.store,
    this.lockedRoomCodes = const {},
    this.onNewChannelBooking,
    this.onAddRooms,
  });

  final FrontDeskStore store;

  /// Phòng đang khoá bán trên app.
  final Set<String> lockedRoomCodes;

  /// Mở màn nhập đơn kênh với giờ vào và mã hạng; `null` là không có quyền.
  final void Function(DateTime start, String typeCode)? onNewChannelBooking;

  /// Như [RoomBoard.onAddRooms].
  final VoidCallback? onAddRooms;

  @override
  State<RoomTimeline> createState() => _RoomTimelineState();
}

class _RoomTimelineState extends State<RoomTimeline> {
  /// Số ngày sau hôm nay, âm là ngày đã qua. Giữ theo số ngày để qua nửa đêm vẫn
  /// đúng "hôm nay".
  int _ahead = 0;

  /// Ngày đã qua đang xem và đơn của ngày đó (`null` là đang tải hoặc lỗi).
  DateTime? _pastDay;
  List<Booking>? _pastBookings;
  String? _pastError;
  int _pastSequence = 0;
  bool _pastLoading = false;

  /// [FrontDeskStore.loadedAt] lúc tải ngày đang xem: quầy tải lại thì ngày này cũng
  /// tải lại, để tên khách ẩn đi khi khách sạn vừa bật ẩn danh.
  DateTime? _pastStamp;

  bool get _past => _ahead < 0;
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

  /// Về hôm nay, cuộn tới quanh giờ hiện tại.
  void _goToNow() {
    setState(() => _ahead = 0);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_body.hasClients) return;
      final offset = min(
        max(0, widget.store.now.hour - 2) * _hourWidth,
        _body.position.maxScrollExtent,
      );
      if (MediaQuery.disableAnimationsOf(context)) {
        _body.jumpTo(offset);
      } else {
        _body.animateTo(
          offset,
          duration: stateChangeDuration,
          curve: Curves.easeOutCubic,
        );
      }
    });
  }

  /// Tải đơn của một ngày đã qua. Lần tải cũ về muộn không đè lên ngày đang xem.
  /// [keep]: tải lại ngày đang xem, giữ sơ đồ cũ (và chỗ cuộn) tới khi có bản mới.
  void _loadPast(DateTime day, {bool keep = false}) {
    final sequence = ++_pastSequence;
    _pastDay = day;
    if (!keep) _pastBookings = null;
    _pastError = null;
    _pastLoading = true;
    _pastStamp = widget.store.loadedAt;
    final end = DateTime.utc(day.year, day.month, day.day + 1);
    widget.store
        .bookingsBetween(day, end)
        .then(
          (bookings) {
            if (!mounted || sequence != _pastSequence) return;
            setState(() {
              _pastLoading = false;
              _pastBookings = bookings;
            });
          },
          onError: (Object error) {
            if (!mounted || sequence != _pastSequence) return;
            setState(() {
              _pastLoading = false;
              _pastError = error is FrontDeskException
                  ? error.message
                  : 'Không tải được sơ đồ ngày này';
            });
          },
        );
  }

  /// Đơn ngày đã qua thường không còn trong danh sách của quầy nên tải riêng.
  Future<void> _openPast(String bookingId) async {
    await showFetchedBookingDetail(context, widget.store, bookingId);
    // Đóng hộp khi đang gửi: chờ ghi xong mới tải lại sơ đồ.
    await widget.store.whenIdle();
    final day = _pastDay;
    if (mounted && _past && day != null) {
      setState(() => _loadPast(day, keep: true));
    }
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
      return NoRooms(onAdd: widget.onAddRooms);
    }
    final now = store.now;
    final day = DateTime.utc(now.year, now.month, now.day + _ahead);
    final end = DateTime.utc(day.year, day.month, day.day + 1);

    final List<Booking> source;
    if (_past) {
      if (_pastDay != day) {
        _loadPast(day);
      } else if (_pastBookings != null &&
          !_pastLoading &&
          _pastStamp != store.loadedAt) {
        _loadPast(day, keep: true);
      }
      final loaded = _pastBookings;
      if (loaded == null) {
        return Column(
          children: [
            _dayPicker(day),
            Expanded(
              child: Center(
                child: _pastError == null
                    ? const CircularProgressIndicator()
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(_pastError!, textAlign: TextAlign.center),
                          TextButton(
                            onPressed: () => setState(() => _loadPast(day)),
                            child: const Text('Thử lại'),
                          ),
                        ],
                      ),
              ),
            ),
          ],
        );
      }
      source = loaded;
    } else {
      // Rời ngày đã qua: lần sau mở lại thì tải mới, đơn có thể đã đổi.
      _pastDay = null;
      source = store.bookings;
    }

    final byRoom = <String, List<_Bar>>{};
    final unassigned = <_Bar>[];
    for (final booking in source) {
      if (booking.status != BookingStatus.confirmed &&
          booking.status != BookingStatus.held) {
        continue;
      }
      // Gồm cả lượt ở phòng cũ của khách đã chuyển phòng.
      for (final stay in [...booking.stays, ...booking.vacated]) {
        if (stay.status == StayStatus.cancelled ||
            stay.status == StayStatus.noShow) {
          continue;
        }
        final bar = _barFor(booking, stay, now);
        if (!bar.from.isBefore(end) || !bar.end.isAfter(day)) continue;
        final room = stay.roomId;
        room == null ? unassigned.add(bar) : (byRoom[room] ??= []).add(bar);
      }
    }

    // Đơn chưa xếp phòng: các lượt không chồng giờ dùng chung một hàng.
    unassigned.sort((a, b) => a.from.compareTo(b.from));
    final lanes = <List<_Bar>>[];
    for (final bar in unassigned) {
      final lane = lanes
          .where((l) => !l.last.end.isAfter(bar.from))
          .firstOrNull;
      lane == null ? lanes.add([bar]) : lane.add(bar);
    }

    final rooms = [...store.rooms]..sort((a, b) => a.code.compareTo(b.code));
    // Phòng gom theo hạng; hạng xếp theo mã phòng nhỏ nhất của hạng.
    final types = {for (final r in rooms) r.type};
    String heading(RoomType type) {
      if (_ahead != 0) return type.label;
      final ofType = rooms.where((r) => r.type == type);
      final free = ofType.where(store.canWalkIn).length;
      return '${type.label} · Trống $free/${ofType.length}';
    }

    final rows = <_Line>[
      for (var i = 0; i < lanes.length; i++)
        (
          heading: null,
          label: Text(i == 0 ? 'Chưa xếp' : '', textAlign: TextAlign.center),
          room: null,
          bars: lanes[i],
        ),
      for (final type in types) ...[
        (
          heading: heading(type),
          label: const SizedBox(),
          room: null,
          bars: const <_Bar>[],
        ),
        for (final room in rooms.where((r) => r.type == type))
          (
            heading: null,
            label: _roomLabel(room),
            room: room,
            bars: byRoom[room.id] ?? const <_Bar>[],
          ),
      ],
    ];
    final line = BorderSide(
      color: Theme.of(context).colorScheme.outlineVariant,
    );
    // Phóng chữ thì hàng cao theo, chữ không bị cắt.
    final scaler = MediaQuery.textScalerOf(context);
    final rowHeight = scaler.scale(_rowHeight);
    final headingHeight = scaler.scale(_headingHeight);
    // Tiêu đề hạng nằm đè lên cả hai cột nên không trôi khi kéo ngang.
    final headings = <(double, String)>[];
    var top = 0.0;
    for (final row in rows) {
      if (row.heading case final text?) headings.add((top, text));
      top += row.heading == null ? rowHeight : headingHeight;
    }

    return Column(
      children: [
        _dayPicker(day),
        // Tải lại hỏng: sơ đồ đang hiện là số cũ, phải nói ra.
        if (_past && _pastError != null)
          Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(_pastError!),
              TextButton(
                onPressed: () => setState(() => _loadPast(day, keep: true)),
                child: const Text('Thử lại'),
              ),
            ],
          ),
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
                  height: scaler.scale(_headerHeight),
                  child: Row(
                    children: [
                      for (var hour = 0; hour < 24; hour++)
                        SizedBox(
                          width: _hourWidth,
                          child: Text(
                            scaler.scale(1) > 1.5 ? '${hour}h' : '$hour giờ',
                            maxLines: 1,
                            softWrap: false,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
        Expanded(
          child: SingleChildScrollView(
            child: Stack(
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: _labelWidth,
                      child: Column(
                        children: [
                          for (final row in rows)
                            if (row.heading != null)
                              SizedBox(height: headingHeight)
                            else
                              Container(
                                height: rowHeight,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  border: Border(bottom: line),
                                ),
                                child: _cleanTap(
                                  row.room,
                                  FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: row.label,
                                  ),
                                ),
                              ),
                        ],
                      ),
                    ),
                    Expanded(
                      // Web và máy tính: kéo ngang bằng chuột được.
                      child: ScrollConfiguration(
                        behavior: ScrollConfiguration.of(context).copyWith(
                          dragDevices: PointerDeviceKind.values.toSet(),
                        ),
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
                                  for (final row in rows)
                                    if (row.heading != null)
                                      SizedBox(height: headingHeight)
                                    else
                                      RepaintBoundary(
                                        child: _row(
                                          row.room,
                                          row.bars,
                                          day,
                                          now,
                                          line,
                                          rowHeight,
                                        ),
                                      ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                for (final (top, text) in headings)
                  Positioned(
                    left: 0,
                    right: 0,
                    top: top,
                    height: headingHeight,
                    // Không chắn kéo ngang trên sơ đồ bên dưới.
                    child: IgnorePointer(child: _heading(text)),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _heading(String text) {
    final theme = Theme.of(context);
    return ColoredBox(
      color: theme.colorScheme.surfaceContainerHigh,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Align(
          alignment: Alignment.centerLeft,
          child: Text(
            text,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleSmall?.copyWith(
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ),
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
          onPressed: () => setState(() => _ahead--),
          icon: const Icon(Icons.chevron_left),
        ),
        Flexible(
          child: Text(
            switch (_ahead) {
              0 => 'Hôm nay $date',
              < 0 => '$date · Đã qua',
              _ => date,
            },
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleSmall,
          ),
        ),
        IconButton(
          key: const ValueKey('timelineNext'),
          tooltip: 'Ngày sau',
          onPressed: () => setState(() => _ahead++),
          icon: const Icon(Icons.chevron_right),
        ),
        IconButton(
          key: const ValueKey('timelineInventory'),
          tooltip: 'Lưới tồn phòng',
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => InventoryScreen(store: widget.store),
            ),
          ),
          icon: const Icon(Icons.grid_on),
        ),
        IconButton(
          key: const ValueKey('timelineNow'),
          tooltip: 'Về giờ hiện tại',
          onPressed: _goToNow,
          icon: const Icon(Icons.schedule),
        ),
      ],
    );
  }

  Widget _roomLabel(Room room) {
    final store = widget.store;
    final uncleaned = store.uncleaned(room) != null;
    final rush = store.needsRushCleaning(room);
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text(room.code, style: const TextStyle(fontWeight: FontWeight.w700)),
        if (!room.active)
          const Text('Ngừng', style: TextStyle(fontSize: 11))
        else if (widget.lockedRoomCodes.contains(room.code))
          const Icon(Icons.lock, size: 14, semanticLabel: 'Đang khoá trên app'),
        if (uncleaned)
          Text(
            rush ? 'Dọn gấp' : 'Chưa dọn',
            style: TextStyle(
              fontSize: 11,
              fontWeight: rush ? FontWeight.w700 : null,
              decoration: TextDecoration.underline,
            ),
          ),
      ],
    );
  }

  /// Phòng "Chưa dọn" (câu 101: A): chạm vào đâu trong ô tên phòng cũng báo đã dọn
  /// xong. Riêng dòng chữ nhỏ thì khó bấm trúng.
  Widget _cleanTap(Room? room, Widget label) {
    final store = widget.store;
    if (room == null || store.uncleaned(room) == null) return label;
    return Tooltip(
      message: 'Bấm khi đã dọn xong',
      child: InkWell(
        key: ValueKey('timelineCleaned-${room.code}'),
        onTap: store.busy ? null : () => markRoomCleaned(context, store, room),
        child: SizedBox.expand(child: Center(child: label)),
      ),
    );
  }

  /// Chạm chỗ trống ở toạ độ ngang [dx]. Khối đã qua hoặc đang có lượt, đang dọn
  /// thì bỏ qua.
  void _tapEmpty(Room room, List<_Bar> bars, DateTime day, double dx) {
    final now = widget.store.now;
    final from = day.add(Duration(minutes: (dx / _hourWidth * 2).floor() * 30));
    final to = from.add(const Duration(minutes: 30));
    if (!to.isAfter(now)) return;
    // Khối hiện tại: lượt đã trả hay đã chuyển đi trước bây giờ thì không chắn nữa.
    final free = from.isAfter(now) ? from : now;
    if (bars.any((b) => b.from.isBefore(to) && b.end.isAfter(free))) return;
    if (from.isAfter(now)) {
      widget.onNewChannelBooking?.call(from, room.type.code);
    } else if (widget.store.canWalkIn(room)) {
      showWalkInDialog(context, widget.store, room);
    }
  }

  Widget _row(
    Room? room,
    List<_Bar> bars,
    DateTime day,
    DateTime now,
    BorderSide line,
    double height,
  ) {
    final scheme = Theme.of(context).colorScheme;
    double x(DateTime t) =>
        (t.difference(day).inMinutes / 60 * _hourWidth).clamp(0, _dayWidth);
    final content = Container(
      height: height,
      decoration: BoxDecoration(border: Border(bottom: line)),
      child: Stack(
        children: [
          if (room != null &&
              room.active &&
              widget.lockedRoomCodes.contains(room.code))
            Positioned.fill(
              child: CustomPaint(
                key: ValueKey('timelineLocked-${room.code}'),
                painter: _Stripes(scheme.outlineVariant),
              ),
            ),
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
          // Phần dọn vẽ trước để thanh khách luôn nằm trên.
          for (final bar in bars)
            if (bar.cleaning case (final from, final until))
              Positioned(
                left: x(from),
                width: x(until) - x(from),
                top: 4,
                bottom: 4,
                child: _cleaningView(bar.stay, from, until, scheme),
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
    // Phòng ngừng và ngày đã qua không tạo đơn. Thanh nằm trên nên nhận chạm trước.
    if (room == null || !room.active || _past) return content;
    return GestureDetector(
      key: ValueKey('timelineRow-${room.code}'),
      behavior: HitTestBehavior.opaque,
      // Trình đọc màn hình bấm thì không có toạ độ, sẽ mở nhầm khối 00:00.
      excludeFromSemantics: true,
      onTapUp: (tap) => _tapEmpty(room, bars, day, tap.localPosition.dx),
      child: Semantics(
        container: true,
        explicitChildNodes: true,
        label: 'Phòng ${room.code}, hàng giờ',
        child: content,
      ),
    );
  }

  Widget _cleaningView(
    Stay stay,
    DateTime from,
    DateTime until,
    ColorScheme scheme,
  ) => Tooltip(
    message: 'Dọn phòng ${until.difference(from).inMinutes} phút',
    child: DecoratedBox(
      key: ValueKey('timeline-clean-${stay.id}'),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        border: Border.all(color: scheme.outline),
        borderRadius: const BorderRadius.horizontal(right: Radius.circular(6)),
      ),
    ),
  );

  Widget _barView(_Bar bar, DateTime now, ColorScheme scheme) {
    final stay = bar.stay;
    final state = switch (stay.status) {
      StayStatus.checkedIn =>
        stay.isOverdue(now) ? RoomState.overdue : RoomState.occupied,
      StayStatus.checkedOut => RoomState.inactive,
      _ => RoomState.awaiting,
    };
    // Hổ phách chỉ cho khách trễ (tới giờ mà chưa nhận); đơn chưa tới giờ dùng màu dịu.
    final reserved = stay.status == StayStatus.reserved;
    final late = reserved && !stay.startsAt.isAfter(now);
    final (background, foreground) = reserved && !late
        ? (scheme.secondaryContainer, scheme.onSecondaryContainer)
        : state.colors(scheme);
    final moved = bar.booking.vacated.contains(stay);
    final label = switch (stay.status) {
      _ when moved => 'Đã chuyển phòng',
      StayStatus.checkedOut => 'Đã trả',
      StayStatus.checkedIn => state.label,
      _ when bar.booking.status == BookingStatus.held =>
        late ? 'Giữ chỗ, khách trễ' : 'Giữ chỗ',
      _ => late ? 'Khách trễ' : 'Đã đặt',
    };
    final text =
        '$label · ${bar.booking.guestLabel} · '
        '${formatRange(moved ? bar.from : stay.startsAt, moved ? bar.to : stay.endsAt, now)}';
    return Tooltip(
      message: text,
      child: Material(
        color: background,
        borderRadius: BorderRadius.circular(6),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey('timeline-${stay.id}'),
          onTap: _past
              ? () => _openPast(bar.booking.id)
              : () => showBookingDetail(context, widget.store, bar.booking.id),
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

/// Sọc chéo cho hàng phòng đang khoá bán trên app.
class _Stripes extends CustomPainter {
  _Stripes(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1;
    canvas.clipRect(Offset.zero & size);
    for (var x = 0.0; x < size.width + size.height; x += 10) {
      canvas.drawLine(
        Offset(x, 0),
        Offset(x - size.height, size.height),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_Stripes old) => old.color != color;
}
